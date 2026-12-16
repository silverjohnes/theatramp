'use strict';

const { app, BrowserWindow, ipcMain, dialog, Menu, shell, clipboard, globalShortcut, protocol } = require('electron');
const path = require('path');
const fs = require('fs');
const { pathToFileURL } = require('url');
const { Readable } = require('stream');
const { spawn } = require('child_process');
const crypto = require('crypto');
const { TagIO, trimTags } = require('./src/tagio');
const { migrateLegacyUserData, LEGACY_APP_NAME } = require('./legacy-migration');

const MEDIA_SCHEME = 'theatramp-media';
protocol.registerSchemesAsPrivileged([
  {
    scheme: MEDIA_SCHEME,
    privileges: {
      standard: true,
      secure: true,
      supportFetchAPI: true,
      stream: true,
      bypassCSP: true,
      corsEnabled: true,
    },
  },
]);

const MIME_TYPES = {
  mp3: 'audio/mpeg',
  m4a: 'audio/mp4',
  m4b: 'audio/mp4',
  mp4: 'audio/mp4',
  aac: 'audio/aac',
  alac: 'audio/mp4',
  flac: 'audio/flac',
  wav: 'audio/wav',
  wave: 'audio/wav',
  aif: 'audio/aiff',
  aiff: 'audio/aiff',
  aifc: 'audio/aiff',
  caf: 'audio/x-caf',
  ogg: 'audio/ogg',
  oga: 'audio/ogg',
  opus: 'audio/ogg',
  wma: 'audio/x-ms-wma',
};

const APP_TITLE = 'Театральный проигрыватель';
const APP_VERSION = '0.1';
const BUILD_NUMBER = '86';

const AUDIO_EXTENSIONS = [
  'mp3', 'm4a', 'm4b', 'aac', 'alac', 'flac', 'wav', 'wave',
  'aif', 'aiff', 'aifc', 'caf', 'ogg', 'oga', 'opus', 'wma',
];
const AUDIO_EXT_SET = new Set(AUDIO_EXTENSIONS);

let mainWindow = null;
let tagWindow = null;
let settingsWindow = null;
let pendingTagTrack = null;
let allowMainClose = false;
let closeFallbackTimer = null;

const collator = new Intl.Collator('ru', { numeric: true, sensitivity: 'base' });

function userFile(name) {
  return path.join(app.getPath('userData'), name);
}

function readJSONFile(file) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch (_) {
    return null;
  }
}

function writeJSONFileAtomic(file, data) {
  const dir = path.dirname(file);
  fs.mkdirSync(dir, { recursive: true });
  const tmp = file + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(data, null, 2), 'utf8');
  fs.renameSync(tmp, file);
}

// MARK: - Расположение state.json и относительные пути треков

/// Папка программы: рядом с переносимым .exe (или папкой .app), иначе папка запуска.
function appFolderDirectory() {
  try {
    if (process.env.PORTABLE_EXECUTABLE_DIR) return process.env.PORTABLE_EXECUTABLE_DIR;
    if (app.isPackaged) return path.dirname(app.getPath('exe'));
  } catch (_) { /* ignore */ }
  return __dirname;
}

let resolvedStateFile = null;

/// Ищет state.json в папке запуска, затем в папке программы, затем в userData.
function resolveStateFile() {
  if (resolvedStateFile) return resolvedStateFile;
  const candidates = [];
  try { candidates.push(path.join(process.cwd(), 'state.json')); } catch (_) { /* ignore */ }
  try {
    const folder = appFolderDirectory();
    if (folder) candidates.push(path.join(folder, 'state.json'));
  } catch (_) { /* ignore */ }
  for (const candidate of candidates) {
    try {
      if (fs.existsSync(candidate)) {
        resolvedStateFile = candidate;
        return candidate;
      }
    } catch (_) { /* ignore */ }
  }
  resolvedStateFile = path.join(app.getPath('userData'), 'state.json');
  return resolvedStateFile;
}

function looksAbsoluteTrackPath(p) {
  if (!p) return false;
  if (path.isAbsolute(p)) return true;
  return /^[A-Za-z]:[\\/]/.test(p) || p.startsWith('\\\\');
}

function resolveTrackPath(p, directory) {
  if (!p) return p;
  if (looksAbsoluteTrackPath(p)) return p;
  try {
    return path.resolve(directory, p);
  } catch (_) {
    return p;
  }
}

function pathRelativeToDirectory(p, directory) {
  if (!p || !looksAbsoluteTrackPath(p)) return p;
  const normalizeCase = (value) => (process.platform === 'win32' ? value.toLowerCase() : value);
  const tryRelative = (dirPath, filePath) => {
    const dirNorm = normalizeCase(path.resolve(dirPath));
    const fileNorm = path.resolve(filePath);
    const cmpFile = normalizeCase(fileNorm);
    const prefix = dirNorm.endsWith(path.sep) ? dirNorm : dirNorm + path.sep;
    if (!cmpFile.startsWith(prefix)) return null;
    return fileNorm.slice(path.resolve(dirPath).length + (path.resolve(dirPath).endsWith(path.sep) ? 0 : 1));
  };
  let relative = tryRelative(directory, p);
  if (relative != null) return relative;
  try {
    const realDir = fs.realpathSync(directory);
    const realFile = fs.realpathSync(p);
    relative = tryRelative(realDir, realFile);
    if (relative != null) return relative;
  } catch (_) { /* ignore */ }
  return p;
}

function mapTrackPaths(data, fn) {
  if (!data || typeof data !== 'object' || !Array.isArray(data.playlists)) return data;
  return {
    ...data,
    playlists: data.playlists.map((playlist) => {
      if (!playlist || typeof playlist !== 'object' || !Array.isArray(playlist.tracks)) return playlist;
      return {
        ...playlist,
        tracks: playlist.tracks.map((track) => {
          if (!track || typeof track !== 'object' || typeof track.path !== 'string') return track;
          return { ...track, path: fn(track.path) };
        }),
      };
    }),
  };
}

function loadStateFile() {
  const file = resolveStateFile();
  const data = readJSONFile(file);
  if (!data) return null;
  const directory = path.dirname(file);
  return mapTrackPaths(data, (p) => resolveTrackPath(p, directory));
}

function saveStateSync(state) {
  try {
    const file = resolveStateFile();
    const directory = path.dirname(file);
    const portable = mapTrackPaths(state, (p) => pathRelativeToDirectory(p, directory));
    writeJSONFileAtomic(file, portable);
  } catch (_) { /* тихо игнорируем */ }
}

// MARK: - Системная громкость (Windows Core Audio через PowerShell)

class SystemVolumeHook {
  constructor() {
    this.proc = null;
    this.ready = false;
    this.available = false;
    this.lastVolume = null;
    this.lastSetValue = null;
    this.lastSetTime = 0;
    this.pendingSet = null;
    this.setTimer = null;
    this.pollTimer = null;
    this.readyWaiters = [];
    this.volumeWaiters = [];
  }

  start() {
    if (process.platform !== 'win32') {
      this.finishReady();
      return;
    }
    const isPackaged = app.isPackaged;
    const script = isPackaged
      ? path.join(process.resourcesPath, 'sysvolume.ps1')
      : path.join(__dirname, 'resources', 'sysvolume.ps1');
    if (!fs.existsSync(script)) {
      this.finishReady();
      return;
    }
    try {
      this.proc = spawn('powershell.exe', [
        '-NoLogo', '-NoProfile', '-NonInteractive',
        '-ExecutionPolicy', 'Bypass', '-File', script,
      ], { windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'] });
    } catch (_) {
      this.finishReady();
      return;
    }
    let buffer = '';
    this.proc.stdout.setEncoding('utf8');
    this.proc.stdout.on('data', (chunk) => {
      buffer += chunk;
      let idx;
      while ((idx = buffer.indexOf('\n')) >= 0) {
        const line = buffer.slice(0, idx).trim();
        buffer = buffer.slice(idx + 1);
        this.handleLine(line);
      }
    });
    this.proc.stderr.on('data', () => { /* ignore */ });
    this.proc.on('error', () => this.fail());
    this.proc.on('exit', () => this.fail());
  }

  finishReady() {
    const waiters = this.readyWaiters.splice(0);
    for (const w of waiters) w(this.available);
  }

  fail() {
    if (this.proc) {
      try { this.proc.kill(); } catch (_) { /* ignore */ }
      this.proc = null;
    }
    this.ready = false;
    this.available = false;
    if (this.pollTimer) { clearInterval(this.pollTimer); this.pollTimer = null; }
    this.finishReady();
    this.resolveVolumeWaiters();
    this.broadcast('sysvol:availability', false);
  }

  handleLine(line) {
    if (!line) return;
    if (line === 'READY') {
      this.ready = true;
      this.available = true;
      this.finishReady();
      this.send('get');
      this.pollTimer = setInterval(() => {
        if (!this.ready) return;
        if (Date.now() - this.lastSetTime < 750) return;
        this.send('get');
      }, 600);
      return;
    }
    if (line.startsWith('V ')) {
      const value = parseFloat(line.slice(2).replace(',', '.'));
      if (!Number.isFinite(value)) return;
      const clamped = Math.min(Math.max(value, 0), 1);
      const now = Date.now();
      const isEcho = this.lastSetValue != null && now - this.lastSetTime < 750 &&
        Math.abs(clamped - this.lastSetValue) < 0.03;
      if (!isEcho) {
        const changed = this.lastVolume == null || Math.abs(clamped - this.lastVolume) > 0.005;
        this.lastVolume = clamped;
        if (this.volumeWaiters.length) {
          this.resolveVolumeWaiters();
        } else if (changed) {
          this.broadcast('sysvol:value', clamped);
        }
      } else {
        this.lastVolume = clamped;
        if (this.volumeWaiters.length) this.resolveVolumeWaiters();
      }
      return;
    }
    if (line.startsWith('ERR ')) {
      // Ошибка одной команды не обязательно означает, что процесс умер.
    }
  }

  resolveVolumeWaiters() {
    const waiters = this.volumeWaiters.splice(0);
    for (const w of waiters) w({ available: this.available, volume: this.lastVolume });
  }

  send(command) {
    if (!this.proc || !this.ready) return false;
    try {
      this.proc.stdin.write(command + '\n');
      return true;
    } catch (_) {
      return false;
    }
  }

  broadcast(channel, payload) {
    if (mainWindow && !mainWindow.isDestroyed()) {
      mainWindow.webContents.send(channel, payload);
    }
  }

  waitReady(timeoutMs) {
    if (this.ready || !this.proc) return Promise.resolve(this.available);
    return new Promise((resolve) => {
      let done = false;
      const timer = setTimeout(() => {
        if (!done) { done = true; resolve(this.available); }
      }, timeoutMs);
      this.readyWaiters.push((ok) => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        resolve(ok);
      });
    });
  }

  async getInitial() {
    const ok = await this.waitReady(2500);
    if (!ok || !this.available) return { available: false, volume: null };
    if (this.lastVolume != null) return { available: true, volume: this.lastVolume };
    return new Promise((resolve) => {
      let done = false;
      const timer = setTimeout(() => {
        if (!done) {
          done = true;
          resolve({ available: this.available, volume: this.lastVolume });
        }
      }, 1200);
      this.volumeWaiters.push((res) => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        resolve(res);
      });
      this.send('get');
    });
  }

  set(value) {
    if (!this.ready || !this.available) return false;
    const clamped = Math.min(Math.max(value, 0), 1);
    this.pendingSet = clamped;
    const now = Date.now();
    if (this.setTimer == null && now - this.lastSetTime >= 35) {
      this.flushSet();
    } else if (this.setTimer == null) {
      this.setTimer = setTimeout(() => {
        this.setTimer = null;
        this.flushSet();
      }, 40);
    }
    return true;
  }

  flushSet() {
    if (this.pendingSet == null) return;
    const value = this.pendingSet;
    this.pendingSet = null;
    this.lastSetValue = value;
    this.lastSetTime = Date.now();
    this.lastVolume = value;
    this.send('set ' + value.toFixed(4));
  }

  stop() {
    if (this.pollTimer) clearInterval(this.pollTimer);
    if (this.setTimer) clearTimeout(this.setTimer);
    if (this.proc) {
      try {
        this.proc.stdin.end();
        this.proc.kill();
      } catch (_) { /* ignore */ }
    }
    this.proc = null;
  }
}

const sysvol = new SystemVolumeHook();

// MARK: - Окна

function createMainWindow() {
  mainWindow = new BrowserWindow({
    width: 1150,
    height: 700,
    minWidth: 560,
    minHeight: 380,
    title: APP_TITLE,
    backgroundColor: '#ececec',
    show: false,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
    },
  });
  mainWindow.setMenuBarVisibility(true);
  mainWindow.loadFile(path.join(__dirname, 'src', 'index.html'));
  mainWindow.once('ready-to-show', () => mainWindow.show());
  mainWindow.on('close', (e) => {
    if (allowMainClose) return;
    e.preventDefault();
    if (!mainWindow.webContents.isDestroyed()) {
      mainWindow.webContents.send('app:request-state');
      clearTimeout(closeFallbackTimer);
      closeFallbackTimer = setTimeout(() => {
        allowMainClose = true;
        if (mainWindow && !mainWindow.isDestroyed()) mainWindow.destroy();
      }, 900);
    } else {
      allowMainClose = true;
      mainWindow.destroy();
    }
  });
  mainWindow.on('closed', () => {
    mainWindow = null;
    if (tagWindow && !tagWindow.isDestroyed()) tagWindow.close();
    if (settingsWindow && !settingsWindow.isDestroyed()) settingsWindow.close();
  });
}

function createTagWindow(track) {
  if (tagWindow && !tagWindow.isDestroyed()) {
    tagWindow.close();
  }
  pendingTagTrack = track;
  tagWindow = new BrowserWindow({
    width: 480,
    height: 468,
    parent: mainWindow || undefined,
    resizable: false,
    minimizable: false,
    maximizable: false,
    fullscreenable: false,
    title: `Редактор тегов — ${APP_TITLE}`,
    backgroundColor: '#ececec',
    show: false,
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
    },
  });
  tagWindow.setMenu(null);
  tagWindow.loadFile(path.join(__dirname, 'src', 'tag-editor.html'));
  tagWindow.once('ready-to-show', () => {
    if (mainWindow && !mainWindow.isDestroyed()) {
      const b = mainWindow.getBounds();
      const tb = tagWindow.getBounds();
      tagWindow.setPosition(
        Math.round(b.x + (b.width - tb.width) / 2),
        Math.round(b.y + (b.height - tb.height) / 2)
      );
    }
    tagWindow.show();
    tagWindow.focus();
  });
  tagWindow.on('closed', () => { tagWindow = null; pendingTagTrack = null; });
}

function createSettingsWindow(tab) {
  if (settingsWindow && !settingsWindow.isDestroyed()) {
    settingsWindow.focus();
    if (tab === 'about') settingsWindow.webContents.send('settings:tab', 'about');
    return;
  }
  settingsWindow = new BrowserWindow({
    width: 580,
    height: 580,
    parent: mainWindow || undefined,
    resizable: false,
    minimizable: false,
    maximizable: false,
    fullscreenable: false,
    title: 'Настройки',
    backgroundColor: '#ececec',
    show: false,
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
    },
  });
  settingsWindow.setMenu(null);
  settingsWindow.loadFile(path.join(__dirname, 'src', 'settings.html'), { query: { tab: tab || 'hotkeys' } });
  settingsWindow.once('ready-to-show', () => {
    if (mainWindow && !mainWindow.isDestroyed()) {
      const b = mainWindow.getBounds();
      const sb = settingsWindow.getBounds();
      settingsWindow.setPosition(
        Math.round(b.x + (b.width - sb.width) / 2),
        Math.round(b.y + (b.height - sb.height) / 2)
      );
    }
    settingsWindow.show();
    settingsWindow.focus();
  });
  settingsWindow.on('closed', () => { settingsWindow = null; });
}

// MARK: - Меню

function sendMain(channel, payload) {
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.webContents.send(channel, payload);
  }
}

function hotkeyLabel(hotkey, fallback) {
  if (hotkey === null) return '';
  const hk = hotkey && typeof hotkey === 'object'
    ? hotkey
    : { code: 'KeyZ', key: 'Z', ctrl: true };
  let prefix = '';
  if (hk.ctrl) prefix += 'Ctrl+';
  if (hk.alt) prefix += 'Alt+';
  if (hk.shift) prefix += 'Shift+';
  if (hk.meta) prefix += 'Win+';
  return prefix + (hk.key || fallback || '?');
}

function undoMenuLabel() {
  let saved = null;
  try { saved = readJSONFile(userFile('hotkeys.json')); } catch (_) { /* ignore */ }
  if (saved && Object.prototype.hasOwnProperty.call(saved, 'undo')) {
    const display = hotkeyLabel(saved.undo, 'Z');
    return display
      ? `Отменить изменение плейлиста (${display})`
      : 'Отменить изменение плейлиста';
  }
  return 'Отменить изменение плейлиста (Ctrl+Z)';
}

function buildMenu() {
  const template = [
    {
      label: 'Файл',
      submenu: [
        { label: 'Добавить файлы…', click: () => sendMain('menu:action', 'addFiles') },
        { label: 'Добавить папку…', click: () => sendMain('menu:action', 'addFolder') },
        { type: 'separator' },
        { label: 'Новый плейлист', click: () => sendMain('menu:action', 'newPlaylist') },
        { type: 'separator' },
        {
          label: 'Экспорт плейлиста',
          submenu: [
            { label: 'M3U8 (UTF-8)', click: () => sendMain('menu:action', 'export:m3u8') },
            { label: 'M3U', click: () => sendMain('menu:action', 'export:m3u') },
            { label: 'PLS', click: () => sendMain('menu:action', 'export:pls') },
            { label: 'XSPF', click: () => sendMain('menu:action', 'export:xspf') },
            { label: 'JSON', click: () => sendMain('menu:action', 'export:json') },
            { label: 'CSV (таблица)', click: () => sendMain('menu:action', 'export:csv') },
          ],
        },
        { type: 'separator' },
        { label: 'Настройки…', click: () => createSettingsWindow('hotkeys') },
        { type: 'separator' },
        { label: 'Выход', role: 'quit' },
      ],
    },
    {
      label: 'Правка',
      submenu: [
        { label: undoMenuLabel(), click: () => sendMain('menu:action', 'undo') },
        { type: 'separator' },
        { label: 'Вырезать', role: 'cut' },
        { label: 'Копировать', role: 'copy' },
        { label: 'Вставить', role: 'paste' },
        { label: 'Выделить всё', role: 'selectAll' },
      ],
    },
    {
      label: 'Воспроизведение',
      submenu: [
        { label: 'Пауза / продолжить', click: () => sendMain('menu:action', 'playPause') },
        { label: 'Остановить трек', click: () => sendMain('menu:action', 'stop') },
        { label: 'Следующий трек', click: () => sendMain('menu:action', 'nextTrack') },
        { label: 'Предыдущий трек', click: () => sendMain('menu:action', 'previousTrack') },
        { type: 'separator' },
        { label: 'Вперёд на 5 секунд', click: () => sendMain('menu:action', 'seekForward') },
        { label: 'Назад на 5 секунд', click: () => sendMain('menu:action', 'seekBackward') },
        { type: 'separator' },
        { label: 'Повтор плейлиста', click: () => sendMain('menu:action', 'repeatAll') },
        { label: 'Повтор одного трека', click: () => sendMain('menu:action', 'repeatOne') },
        { label: 'Перемешать', click: () => sendMain('menu:action', 'shuffle') },
        { type: 'separator' },
        { label: 'Громче', click: () => sendMain('menu:action', 'volumeUp') },
        { label: 'Тише', click: () => sendMain('menu:action', 'volumeDown') },
        { label: 'Без звука', click: () => sendMain('menu:action', 'mute') },
      ],
    },
    {
      label: 'Вид',
      submenu: [
        { label: 'Во весь экран', role: 'togglefullscreen' },
      ],
    },
    {
      label: 'Справка',
      submenu: [
        { label: `О «${APP_TITLE}»`, click: () => createSettingsWindow('about') },
      ],
    },
  ];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
}

// MARK: - Санитизация комментария (порт CommentText.sanitized)

function isEmojiScalar(cp, ch) {
  if (cp === 0xFE0E || cp === 0xFE0F || cp === 0x200D || cp === 0x20E3) return true;
  if (cp >= 0x1F3FB && cp <= 0x1F3FF) return true;
  try {
    if (/\p{Emoji_Presentation}/u.test(ch)) return true;
    if (cp > 0x7F && /\p{Emoji}/u.test(ch)) return true;
  } catch (_) { /* ignore */ }
  return false;
}

function sanitizeComment(text) {
  const value = text == null ? '' : String(text);
  let result = '';
  for (const ch of value) {
    if (isEmojiScalar(ch.codePointAt(0), ch)) continue;
    result += ch;
  }
  return result;
}

// MARK: - Импорт треков

function expandPaths(paths) {
  const result = [];
  const seen = new Set();
  const append = (p) => {
    const key = path.resolve(p);
    if (seen.has(key)) return;
    seen.add(key);
    result.push(p);
  };
  const walk = (dir) => {
    const found = [];
    const visit = (current) => {
      let entries;
      try {
        entries = fs.readdirSync(current, { withFileTypes: true });
      } catch (_) { return; }
      for (const entry of entries) {
        if (entry.name.startsWith('.')) continue;
        const full = path.join(current, entry.name);
        if (entry.isDirectory()) {
          visit(full);
        } else if (entry.isFile()) {
          const ext = path.extname(entry.name).slice(1).toLowerCase();
          if (AUDIO_EXT_SET.has(ext)) found.push(full);
        }
      }
    };
    visit(dir);
    found.sort((a, b) => collator.compare(path.basename(a), path.basename(b)));
    found.forEach(append);
  };

  for (const p of paths || []) {
    let stat;
    try { stat = fs.statSync(p); } catch (_) { continue; }
    if (stat.isDirectory()) {
      walk(p);
    } else {
      const ext = path.extname(p).slice(1).toLowerCase();
      if (AUDIO_EXT_SET.has(ext)) append(p);
    }
  }
  return result;
}

function extractYear(raw) {
  const digits = [...String(raw || '')].filter((c) => /\d/.test(c)).join('');
  return digits.length >= 4 ? digits.slice(0, 4) : String(raw || '');
}

let metadataModulePromise = null;
function getMetadataModule() {
  if (!metadataModulePromise) metadataModulePromise = import('music-metadata');
  return metadataModulePromise;
}

async function loadOneTrack(filePath) {
  let stat;
  try { stat = fs.statSync(filePath); } catch (_) { return null; }
  const size = stat.size;
  if (!(size > 0)) return null;
  const ext = path.extname(filePath).slice(1).toLowerCase();
  const fileName = path.basename(filePath);
  const fallbackTitle = path.basename(filePath, path.extname(filePath));

  let title = '';
  let artist = '';
  let album = '';
  let genre = '';
  let year = '';
  let trackNumber = '';
  let comment = '';
  let duration = 0;
  let sampleRate = 0;

  try {
    const mod = await getMetadataModule();
    const metadata = await mod.parseFile(filePath, { duration: true, skipCovers: true });
    const common = metadata.common || {};
    const format = metadata.format || {};
    const str = (v) => (v == null ? '' : String(v).trim());
    title = str(common.title);
    if (Array.isArray(common.artists) && common.artists.length) artist = str(common.artist || common.artists.join(', '));
    else artist = str(common.artist);
    album = str(common.album);
    if (Array.isArray(common.genre) && common.genre.length) genre = str(common.genre[0]);
    else genre = str(common.genre);
    if (common.year != null) year = extractYear(common.year);
    else if (common.date) year = extractYear(common.date);
    if (common.track && typeof common.track === 'object') {
      const no = common.track.no;
      const of = common.track.of;
      if (no) trackNumber = of ? `${no}/${of}` : String(no);
    }
    if (Array.isArray(common.comment) && common.comment.length) {
      comment = str(common.comment.find((c) => typeof c === 'string' && c.trim()) || '');
    } else {
      comment = str(common.comment);
    }
    const d = Number(format.duration);
    if (Number.isFinite(d) && d > 0) duration = d;
    const sr = Number(format.sampleRate);
    if (Number.isFinite(sr) && sr > 0) sampleRate = Math.round(sr);
  } catch (_) { /* пробуем запасное чтение тегов */ }

  const fallback = TagIO.readTags(filePath);
  if (fallback) {
    if (!title && fallback.title) title = fallback.title;
    if (!artist && fallback.artist) artist = fallback.artist;
    if (!album && fallback.album) album = fallback.album;
    if (!genre && fallback.genre) genre = fallback.genre;
    if (!year && fallback.year) year = fallback.year;
    if (!trackNumber && fallback.trackNumber) trackNumber = fallback.trackNumber;
    if (!comment && fallback.comment) comment = fallback.comment;
  }
  comment = sanitizeComment(comment);

  const bitrate = duration > 0 ? Math.trunc((size * 8.0) / duration / 1000.0) : 0;

  return {
    id: crypto.randomUUID(),
    path: filePath,
    title: title || fallbackTitle,
    artist,
    album,
    genre,
    year,
    trackNumber,
    fileName,
    format: ext.toUpperCase(),
    duration,
    bitrate,
    sampleRate,
    fileSize: size,
    dateAdded: new Date().toISOString(),
    playCount: 0,
    lastPlayed: null,
    comment,
    gain: 1.0,
    startOffset: 0,
    endOffset: 0,
    fadeIn: false,
    fadeOut: true,
    noiseReduction: false,
    noiseReductionIntensity: 0.5,
    repeatUntilStop: false,
  };
}

// MARK: - IPC

function registerIPC() {
  ipcMain.handle('state:load', () => loadStateFile());

  ipcMain.on('state:save', (_e, state) => {
    saveStateSync(state);
  });

  ipcMain.on('state:snapshot', (_e, state) => {
    saveStateSync(state);
    clearTimeout(closeFallbackTimer);
    allowMainClose = true;
    if (mainWindow && !mainWindow.isDestroyed()) mainWindow.close();
  });

  ipcMain.handle('hotkeys:load', () => readJSONFile(userFile('hotkeys.json')));
  ipcMain.handle('hotkeys:save', (_e, hotkeys) => {
    try {
      writeJSONFileAtomic(userFile('hotkeys.json'), hotkeys);
    } catch (_) { /* ignore */ }
    buildMenu();
    sendMain('hotkeys:changed', hotkeys);
    return true;
  });

  ipcMain.handle('dialog:openFiles', async () => {
    const res = await dialog.showOpenDialog(mainWindow, {
      title: 'Добавить аудиофайлы',
      buttonLabel: 'Добавить',
      properties: ['openFile', 'multiSelections'],
      filters: [
        { name: 'Аудиофайлы', extensions: AUDIO_EXTENSIONS },
        { name: 'Все файлы', extensions: ['*'] },
      ],
    });
    return res.canceled ? [] : res.filePaths;
  });

  ipcMain.handle('dialog:openFolder', async () => {
    const res = await dialog.showOpenDialog(mainWindow, {
      title: 'Добавить папку с музыкой',
      buttonLabel: 'Добавить',
      properties: ['openDirectory', 'multiSelections'],
    });
    return res.canceled ? [] : res.filePaths;
  });

  ipcMain.handle('fs:expand', (_e, paths) => expandPaths(paths));
  ipcMain.handle('track:load', (_e, filePath) => loadOneTrack(filePath));

  ipcMain.handle('playback:prepare', (_e, filePath) => {
    try {
      if (!filePath || !fs.existsSync(filePath)) return null;
      return `${MEDIA_SCHEME}://local/?path=${encodeURIComponent(filePath)}`;
    } catch (_) {
      return null;
    }
  });

  ipcMain.handle('dialog:saveExport', async (_e, payload) => {
    const { defaultName, content, ext } = payload;
    const res = await dialog.showSaveDialog(mainWindow, {
      title: 'Экспорт плейлиста',
      buttonLabel: 'Экспортировать',
      defaultPath: path.join(app.getPath('music'), defaultName),
      filters: [{ name: ext.toUpperCase(), extensions: [ext] }],
    });
    if (res.canceled || !res.filePath) return null;
    try {
      fs.writeFileSync(res.filePath, content, 'utf8');
      return path.basename(res.filePath);
    } catch (err) {
      return { error: String(err && err.message ? err.message : err) };
    }
  });

  ipcMain.handle('tags:read', (_e, filePath) => TagIO.readTags(filePath));

  ipcMain.handle('tags:save', (_e, payload) => {
    const { trackID, path: filePath, tags, fallbackTitle } = payload;
    try {
      const clean = trimTags(tags);
      clean.comment = sanitizeComment(clean.comment);
      TagIO.write(clean, filePath);
      const update = { trackID, path: filePath, tags: clean, fallbackTitle };
      sendMain('tags:saved', update);
      return { ok: true };
    } catch (err) {
      const message = err && err.message ? err.message : String(err);
      return { ok: false, error: message };
    }
  });

  ipcMain.handle('tag:open', (_e, track) => {
    createTagWindow(track);
    return true;
  });
  ipcMain.handle('tag:getInitial', () => pendingTagTrack);
  ipcMain.handle('tag:close', () => {
    if (tagWindow && !tagWindow.isDestroyed()) tagWindow.close();
    return true;
  });

  ipcMain.handle('settings:open', (_e, tab) => {
    createSettingsWindow(tab || 'hotkeys');
    return true;
  });
  ipcMain.handle('settings:close', () => {
    if (settingsWindow && !settingsWindow.isDestroyed()) settingsWindow.close();
    return true;
  });
  ipcMain.handle('app:version', () => ({ version: APP_VERSION, build: BUILD_NUMBER }));

  ipcMain.handle('shell:showInFolder', (_e, filePath) => {
    shell.showItemInFolder(filePath);
    return true;
  });
  ipcMain.handle('clipboard:writeText', (_e, text) => {
    clipboard.writeText(String(text || ''));
    return true;
  });

  ipcMain.handle('sysvol:get', async () => sysvol.getInitial());
  ipcMain.on('sysvol:set', (_e, value) => {
    if (!sysvol.set(value)) {
      sendMain('sysvol:availability', false);
    }
  });
  ipcMain.handle('dialog:error', async (_e, payload) => {
    await dialog.showMessageBox(mainWindow, {
      type: 'warning',
      title: payload.title || 'Ошибка',
      message: payload.title || 'Ошибка',
      detail: payload.message || '',
      buttons: ['OK'],
    });
    return true;
  });
}

function serveMedia(request) {
  try {
    const url = new URL(request.url);
    const filePath = url.searchParams.get('path');
    if (!filePath) return new Response('Not found', { status: 404 });
    let stat;
    try { stat = fs.statSync(filePath); } catch (_) {
      return new Response('Not found', { status: 404 });
    }
    if (!stat.isFile()) return new Response('Not found', { status: 404 });
    const ext = path.extname(filePath).slice(1).toLowerCase();
    const mime = MIME_TYPES[ext] || 'application/octet-stream';
    const total = stat.size;
    const headers = {
      'Content-Type': mime,
      'Accept-Ranges': 'bytes',
      'Cache-Control': 'no-store',
      'Access-Control-Allow-Origin': '*',
    };
    const range = request.headers.get('range');
    if (range) {
      const match = /bytes=(\d*)-(\d*)/.exec(range);
      if (match) {
        let start = match[1] === '' ? null : parseInt(match[1], 10);
        let end = match[2] === '' ? null : parseInt(match[2], 10);
        if (start == null && end != null) {
          start = Math.max(total - end, 0);
          end = total - 1;
        } else {
          if (start == null) start = 0;
          if (end == null || end >= total) end = total - 1;
        }
        if (!Number.isFinite(start) || !Number.isFinite(end) || start < 0 || start >= total || start > end) {
          return new Response('', {
            status: 416,
            headers: { 'Content-Range': `bytes */${total}` },
          });
        }
        const length = end - start + 1;
        const stream = fs.createReadStream(filePath, { start, end });
        return new Response(Readable.toWeb(stream), {
          status: 206,
          headers: {
            ...headers,
            'Content-Range': `bytes ${start}-${end}/${total}`,
            'Content-Length': String(length),
          },
        });
      }
    }
    const stream = fs.createReadStream(filePath);
    return new Response(Readable.toWeb(stream), {
      status: 200,
      headers: { ...headers, 'Content-Length': String(total) },
    });
  } catch (err) {
    return new Response(String(err && err.message ? err.message : err), { status: 500 });
  }
}

// MIGRATION(megamp -> theatramp): сборки 85–89.
// После сборки 89 вызов и блок миграции можно закомментировать.
function migrateLegacyUserDataIfNeeded() {
  try {
    const oldDir = path.join(app.getPath('appData'), LEGACY_APP_NAME);
    const newDir = app.getPath('userData');
    const result = migrateLegacyUserData({
      oldDir,
      newDir,
      buildNumber: BUILD_NUMBER,
      logger: console,
    });
    if (result.migrated.length) {
      console.log(`Перенесены данные ${LEGACY_APP_NAME}: ${result.migrated.join(', ')}`);
    }
  } catch (err) {
    console.warn('Не удалось выполнить миграцию данных:', err && err.message ? err.message : err);
  }
}

app.commandLine.appendSwitch('autoplay-policy', 'no-user-gesture-required');

app.whenReady().then(() => {
  migrateLegacyUserDataIfNeeded();
  app.setAppUserModelId('com.theatramp.player');
  protocol.handle(MEDIA_SCHEME, serveMedia);
  buildMenu();
  registerIPC();
  sysvol.start();
  createMainWindow();

  if (process.platform === 'win32') {
    const sendMedia = (action) => sendMain('media-key', action);
    try {
      globalShortcut.register('MediaPlayPause', () => sendMedia('togglePlayPause'));
      globalShortcut.register('MediaNextTrack', () => sendMedia('nextTrack'));
      globalShortcut.register('MediaPreviousTrack', () => sendMedia('previousTrack'));
      globalShortcut.register('MediaStop', () => sendMedia('stop'));
    } catch (_) { /* ignore */ }
  }
});

app.on('activate', () => {
  if (BrowserWindow.getAllWindows().length === 0) createMainWindow();
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') app.quit();
});

app.on('will-quit', () => {
  sysvol.stop();
  try { globalShortcut.unregisterAll(); } catch (_) { /* ignore */ }
});
