// Порт AppState.swift: состояние, плейлисты, импорт, воспроизведение, сохранение, экспорт.
import { Format, folderName, baseName, baseNameNoExt, displayValue, sanitizeComment, trackGroupTitle, naturalCompare, COLUMN_SPECS, COLUMN_BY_ID, DEFAULT_COLUMN_ORDER, DEFAULT_VISIBLE_COLUMNS, GROUP_MODES, COLUMN_DEFAULTS_VERSION } from './format.js';
import { exportPlaylist, EXPORT_FORMATS } from './exporter.js';
import { PlayerEngine } from './audio.js';
import { defaultHotkeys, normalizeHotkeys } from './hotkeys.js';

const api = window.theatramp;

function uid() {
  if (window.crypto && typeof window.crypto.randomUUID === 'function') return window.crypto.randomUUID();
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    const v = c === 'x' ? r : (r & 0x3) | 0x8;
    return v.toString(16);
  });
}

function clamp(v, lo, hi) {
  return Math.min(Math.max(v, lo), hi);
}

/// Текст подтверждения удаления треков (порт ContentView.deleteMessage).
export function deleteConfirmationMessage(request) {
  if (!request) return '';
  const titles = Array.isArray(request.titles) ? request.titles : [];
  const count = request.trackIDs && typeof request.trackIDs.size === 'number'
    ? request.trackIDs.size
    : titles.length;
  if (count === 1) {
    const title = titles.length ? titles[0] : '';
    return `Трек «${title}» будет удалён из плейлиста. Файл на диске останется.`;
  }
  const preview = titles.slice(0, 3).map((title) => `«${title}»`).join(', ');
  const suffix = count > 3 ? ` и ещё ${count - 3}` : '';
  return `Будет удалено треков из плейлиста: ${count} — ${preview}${suffix}.\nФайлы на диске останутся.`;
}

function makePlaylist(name, tracks = []) {
  return { id: uid(), name, tracks };
}

function normalizeTrack(raw) {
  const r = raw && typeof raw === 'object' ? raw : {};
  const num = (v, def) => (Number.isFinite(Number(v)) ? Number(v) : def);
  return {
    id: typeof r.id === 'string' && r.id ? r.id : uid(),
    path: String(r.path || ''),
    title: String(r.title || ''),
    artist: String(r.artist || ''),
    album: String(r.album || ''),
    genre: String(r.genre || ''),
    year: r.year == null ? '' : String(r.year),
    trackNumber: r.trackNumber == null ? '' : String(r.trackNumber),
    fileName: String(r.fileName || baseName(r.path || '')),
    format: String(r.format || ''),
    duration: Math.max(num(r.duration, 0), 0),
    bitrate: Math.max(num(r.bitrate, 0), 0),
    sampleRate: Math.max(num(r.sampleRate, 0), 0),
    fileSize: Math.max(num(r.fileSize, 0), 0),
    dateAdded: r.dateAdded || new Date().toISOString(),
    playCount: Math.max(num(r.playCount, 0), 0),
    lastPlayed: r.lastPlayed || null,
    comment: sanitizeComment(String(r.comment || '')),
    gain: clamp(num(r.gain, 1.0), 0, 5),
    startOffset: Math.max(num(r.startOffset, 0), 0),
    endOffset: Math.max(num(r.endOffset, 0), 0),
    fadeIn: !!r.fadeIn,
    fadeOut: r.fadeOut == null ? true : !!r.fadeOut,
    noiseReduction: !!r.noiseReduction,
    noiseReductionIntensity: clamp(num(r.noiseReductionIntensity, 0.5), 0, 1),
    repeatUntilStop: !!r.repeatUntilStop,
  };
}

function normalizePlaylist(raw) {
  const r = raw && typeof raw === 'object' ? raw : {};
  return {
    id: typeof r.id === 'string' && r.id ? r.id : uid(),
    name: typeof r.name === 'string' ? r.name : 'Плейлист',
    tracks: Array.isArray(r.tracks) ? r.tracks.map(normalizeTrack) : [],
  };
}

function playlistMoveTracks(playlist, ids, targetIndex) {
  const moving = playlist.tracks.filter((t) => ids.has(t.id));
  if (!moving.length) return;
  const removedBefore = playlist.tracks.slice(0, Math.max(targetIndex, 0)).filter((t) => ids.has(t.id)).length;
  const remaining = playlist.tracks.filter((t) => !ids.has(t.id));
  const insertAt = clamp(targetIndex - removedBefore, 0, remaining.length);
  playlist.tracks = [...remaining.slice(0, insertAt), ...moving, ...remaining.slice(insertAt)];
}

const groupCollator = new Intl.Collator('ru', { numeric: true, sensitivity: 'base' });

const NUMERIC_SORT_COLUMNS = {
  duration: 'duration',
  bitrate: 'bitrate',
  sampleRate: 'sampleRate',
  size: 'fileSize',
  playCount: 'playCount',
};

function parseSortTimestamp(value) {
  if (value == null || value === '') return null;
  const time = value instanceof Date ? value.getTime() : Date.parse(value);
  return Number.isFinite(time) ? time : null;
}

function compareNumbers(a, b) {
  return a < b ? -1 : (a > b ? 1 : 0);
}

/// Сравнение треков по столбцу для сортировки таблицы.
export function compareTracks(a, b, columnID) {
  if (NUMERIC_SORT_COLUMNS[columnID]) {
    const field = NUMERIC_SORT_COLUMNS[columnID];
    return compareNumbers(Number(a[field]) || 0, Number(b[field]) || 0);
  }
  if (columnID === 'dateAdded') {
    return compareNumbers(parseSortTimestamp(a.dateAdded) ?? 0,
      parseSortTimestamp(b.dateAdded) ?? 0);
  }
  if (columnID === 'lastPlayed') {
    const ta = parseSortTimestamp(a.lastPlayed);
    const tb = parseSortTimestamp(b.lastPlayed);
    if (ta == null && tb == null) return 0;
    if (ta == null) return 1;
    if (tb == null) return -1;
    return compareNumbers(ta, tb);
  }
  return naturalCompare(displayValue(a, columnID), displayValue(b, columnID));
}
const MAX_UNDO_STEPS = 10;
const UNDO_COALESCE_MS = 1000;

function clonePlaylists(playlists) {
  try {
    if (typeof structuredClone === 'function') return structuredClone(playlists);
  } catch (_) { /* fallback */ }
  return JSON.parse(JSON.stringify(playlists));
}

export class AppState {
  constructor() {
    this.playlists = [];
    this.currentPlaylistID = null;
    this._selection = new Set();

    this.search = '';
    this.groupMode = 'none';
    this.visibleColumns = new Set(DEFAULT_VISIBLE_COLUMNS);
    this.columnOrder = [...DEFAULT_COLUMN_ORDER];
    this.columnWidths = {};
    this.collapsedGroups = new Set();
    this.sortColumn = null;
    this.sortAscending = true;

    this.currentTrackID = null;
    this.volume = 0.8;
    this.repeatMode = 'off';
    this.shuffle = false;
    this.playNextEnabled = true;
    this.stopAfterCurrentEnabled = true;
    this.selectNextOnPlayEnabled = false;
    this.stopFadeIntensity = 1.0;

    this.status = '';
    this.deleteTracksRequest = null;
    this.commentEditorTrack = null;
    this.renameToken = 0;
    this.searchFocusToken = 0;
    this.tableFocusToken = 0;
    this.importState = null;

    this.player = new PlayerEngine();
    this.player.stopFadeIntensity = this.stopFadeIntensity;
    this.hotkeys = defaultHotkeys();

    this.listeners = new Set();
    this.timeListeners = new Set();

    this.initialized = false;
    this.saveTimer = null;
    this.savedCurrentTime = 0;
    this.lastVolume = 0.8;
    this.usesSystemVolume = false;
    this.systemVolumeAvailable = false;
    this.appliedVolume = 0.8;
    this.volumeTimer = null;
    this.lastVolumeTick = null;
    this.recentSystemWrites = [];
    this.autoFocusedSelectionID = null;
    this.tableFocusToken = 0;
    this.tableFocusTrackID = null;
    this.playToken = 0;

    this.undoStack = [];
    this.lastUndoCoalescingKey = null;
    this.lastUndoTime = 0;

    this.player.onTick = (time, duration) => {
      for (const fn of this.timeListeners) {
        try { fn(time, duration); } catch (_) { /* ignore */ }
      }
    };
    this.player.onStateChange = () => {
      if (this.initialized) this.notify();
    };
    this.player.onFinish = () => {
      this.trackDidFinish();
    };
    this.player.onError = (err) => {
      this.presentError('Не удалось воспроизвести', String(err && err.message ? err.message : err));
    };
  }

  get canUndo() {
    return this.undoStack.length > 0;
  }

  get selection() {
    return this._selection;
  }

  set selection(value) {
    this._selection = value instanceof Set ? value : new Set(value);
    if (this.autoFocusedSelectionID &&
        this._selection.size === 1 &&
        this._selection.has(this.autoFocusedSelectionID)) {
      return;
    }
    this.autoFocusedSelectionID = null;
  }

  // MARK: - Подписки

  onChange(fn) {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  onTime(fn) {
    this.timeListeners.add(fn);
    return () => this.timeListeners.delete(fn);
  }

  notify() {
    if (!this.initialized) return;
    for (const fn of this.listeners) {
      try { fn(this); } catch (err) { console.error(err); }
    }
    this.scheduleSave();
  }

  scheduleSave() {
    if (!this.initialized) return;
    clearTimeout(this.saveTimer);
    this.saveTimer = setTimeout(() => this.saveNow(), 500);
  }

  // MARK: - Инициализация

  async init() {
    const saved = await api.stateLoad();
    if (saved && typeof saved === 'object') {
      this.playlists = Array.isArray(saved.playlists) ? saved.playlists.map(normalizePlaylist) : [];
      this.currentPlaylistID = saved.currentPlaylistID || null;
      this.volume = clamp(Number.isFinite(Number(saved.volume)) ? Number(saved.volume) : 0.8, 0, 1);
      this.repeatMode = ['off', 'all', 'one'].includes(saved.repeatMode) ? saved.repeatMode : 'off';
      this.shuffle = !!saved.shuffle;
      this.playNextEnabled = saved.playNext == null ? true : !!saved.playNext;
      this.stopAfterCurrentEnabled = saved.stopAfterCurrent == null ? true : !!saved.stopAfterCurrent;
      this.selectNextOnPlayEnabled = saved.selectNextOnPlay == null ? false : !!saved.selectNextOnPlay;
      const rawStopFade = saved.stopFadeIntensity;
      const savedStopFade = rawStopFade == null || rawStopFade === '' ? NaN : Number(rawStopFade);
      this.stopFadeIntensity = Number.isFinite(savedStopFade)
        ? Math.round(clamp(savedStopFade, 0, 5) * 10) / 10
        : 1.0;
      if (this.player) this.player.stopFadeIntensity = this.stopFadeIntensity;
      this.groupMode = GROUP_MODES.some((g) => g.id === saved.groupMode) ? saved.groupMode : 'none';
      const columnVersion = Number(saved.columnDefaultsVersion) || 1;
      if (columnVersion < COLUMN_DEFAULTS_VERSION) {
        // Однократно применяем новый набор столбцов по умолчанию.
        this.visibleColumns = new Set(DEFAULT_VISIBLE_COLUMNS);
        this.columnOrder = [...DEFAULT_COLUMN_ORDER];
      } else {
        this.visibleColumns = new Set(Array.isArray(saved.visibleColumns) ? saved.visibleColumns : []);
        this.columnOrder = Array.isArray(saved.columnOrder) ? [...saved.columnOrder] : [...DEFAULT_COLUMN_ORDER];
      }
      this.columnWidths = saved.columnWidths && typeof saved.columnWidths === 'object' ? { ...saved.columnWidths } : {};
      this.collapsedGroups = new Set(Array.isArray(saved.collapsedGroups) ? saved.collapsedGroups : []);
      this.sortColumn = typeof saved.sortColumn === 'string' && COLUMN_BY_ID[saved.sortColumn]
        ? saved.sortColumn
        : null;
      this.sortAscending = saved.sortAscending == null ? true : !!saved.sortAscending;
      this.currentTrackID = saved.currentTrackID || null;
      this.savedCurrentTime = Number.isFinite(Number(saved.currentTime)) ? Number(saved.currentTime) : 0;
    }

    if (!this.playlists.length) {
      this.playlists = [makePlaylist('Мой плейлист')];
    }
    if (!this.currentPlaylistID || !this.playlists.some((p) => p.id === this.currentPlaylistID)) {
      this.currentPlaylistID = this.playlists[0].id;
    }
    if (!this.visibleColumns.size) {
      this.visibleColumns = new Set(DEFAULT_VISIBLE_COLUMNS);
    }
    this.normalizeColumnState();

    // Горячие клавиши
    try {
      const savedHotkeys = await api.hotkeysLoad();
      this.hotkeys = normalizeHotkeys(savedHotkeys);
    } catch (_) {
      this.hotkeys = defaultHotkeys();
    }

    // Системная громкость
    try {
      const sys = await api.sysvolGet();
      this.systemVolumeAvailable = !!(sys && sys.available);
      if (sys && sys.available && Number.isFinite(Number(sys.volume))) {
        this.volume = clamp(Number(sys.volume), 0, 1);
        this.usesSystemVolume = true;
        this.player.volume = 1.0;
      } else {
        this.usesSystemVolume = false;
        this.player.volume = this.volume;
      }
    } catch (_) {
      this.systemVolumeAvailable = false;
      this.usesSystemVolume = false;
      this.player.volume = this.volume;
    }
    this.appliedVolume = this.volume;
    if (this.volume > 0) this.lastVolume = this.volume;

    api.onTagsSaved((update) => this.applySavedTags(update));
    api.onHotkeysChanged((savedHotkeys) => {
      this.hotkeys = normalizeHotkeys(savedHotkeys);
      this.notify();
    });
    api.onSysvolValue((value) => this.systemVolumeDidChange(value));
    api.onSysvolAvailability((available) => this.systemVolumeAvailabilityDidChange(available));
    api.onRequestState(() => {
      clearTimeout(this.saveTimer);
      this.saveNow(true);
    });

    await this.restoreCurrentTrack();
    this.initialized = true;
  }

  // MARK: - Плейлисты

  get currentPlaylist() {
    if (!this.currentPlaylistID) return null;
    return this.playlists.find((p) => p.id === this.currentPlaylistID) || null;
  }

  get currentPlaylistIndex() {
    return this.playlists.findIndex((p) => p.id === this.currentPlaylistID);
  }

  get currentTrack() {
    return this.currentTrackID ? this.track(this.currentTrackID) : null;
  }

  track(id) {
    for (const playlist of this.playlists) {
      const found = playlist.tracks.find((t) => t.id === id);
      if (found) return found;
    }
    return null;
  }

  // MARK: - Отмена изменений (Ctrl+Z)

  pushUndo(coalescingKey = null) {
    const now = Date.now();
    if (coalescingKey != null && coalescingKey === this.lastUndoCoalescingKey &&
        now - this.lastUndoTime <= UNDO_COALESCE_MS) {
      this.lastUndoTime = now;
      return;
    }
    this.undoStack.push({
      playlists: clonePlaylists(this.playlists),
      currentPlaylistID: this.currentPlaylistID,
      selection: new Set(this.selection),
    });
    if (this.undoStack.length > MAX_UNDO_STEPS) {
      this.undoStack.splice(0, this.undoStack.length - MAX_UNDO_STEPS);
    }
    this.lastUndoCoalescingKey = coalescingKey;
    this.lastUndoTime = now;
  }

  undo() {
    const snapshot = this.undoStack.pop();
    if (!snapshot) {
      this.status = 'Нет изменений для отмены';
      this.notify();
      return;
    }
    this.playlists = snapshot.playlists;
    this.currentPlaylistID = snapshot.currentPlaylistID;
    this.autoFocusedSelectionID = null;
    this.selection = new Set(snapshot.selection);
    this.lastUndoCoalescingKey = null;
    this.lastUndoTime = 0;
    if (this.currentTrackID && !this.track(this.currentTrackID)) {
      this.stopPlayback();
    }
    this.status = 'Изменение отменено';
    this.notify();
  }

  selectPlaylist(id) {
    if (id === this.currentPlaylistID) return;
    if (!this.playlists.some((p) => p.id === id)) return;
    this.currentPlaylistID = id;
    this.selection = new Set();
    this.notify();
  }

  renameCurrentPlaylist(name) {
    const index = this.currentPlaylistIndex;
    if (index < 0) return;
    if (this.playlists[index].name === name) return;
    this.pushUndo(`playlist-name-${this.playlists[index].id}`);
    this.playlists[index].name = name;
    this.notify();
  }

  renamePlaylist(id, name) {
    const index = this.playlists.findIndex((p) => p.id === id);
    if (index < 0 || this.playlists[index].name === name) return;
    this.pushUndo(`playlist-name-${id}`);
    this.playlists[index].name = name;
    this.notify();
  }

  addPlaylist() {
    this.pushUndo();
    const playlist = makePlaylist(`Плейлист ${this.playlists.length + 1}`);
    this.playlists.push(playlist);
    this.currentPlaylistID = playlist.id;
    this.selection = new Set();
    this.renameToken += 1;
    this.notify();
  }

  duplicatePlaylist(id) {
    const index = this.playlists.findIndex((p) => p.id === id);
    if (index < 0) return;
    this.pushUndo();
    const copies = this.playlists[index].tracks.map((t) => ({ ...t, id: uid() }));
    const copy = makePlaylist(`${this.playlists[index].name} (копия)`, copies);
    this.playlists.splice(index + 1, 0, copy);
    this.currentPlaylistID = copy.id;
    this.selection = new Set();
    this.notify();
  }

  deletePlaylist(id) {
    if (this.playlists.length <= 1) return;
    this.pushUndo();
    const removed = this.playlists.find((p) => p.id === id);
    if (this.currentTrackID && removed && removed.tracks.some((t) => t.id === this.currentTrackID)) {
      this.stopPlayback();
    }
    this.playlists = this.playlists.filter((p) => p.id !== id);
    if (this.currentPlaylistID === id) {
      this.currentPlaylistID = this.playlists.length ? this.playlists[0].id : null;
    }
    this.selection = new Set();
    this.notify();
  }

  // MARK: - Импорт

  async openFilesPanel() {
    const paths = await api.openFilesDialog();
    if (paths && paths.length) await this.importFiles(paths, null);
  }

  async openFolderPanel() {
    const paths = await api.openFolderDialog();
    if (paths && paths.length) await this.importFiles(paths, null);
  }

  async importFiles(urls, index = null, playlistID = null) {
    let files = [];
    try {
      files = await api.expandPaths(urls);
    } catch (_) {
      files = [];
    }
    if (!files || !files.length) {
      this.status = 'Аудиофайлы не найдены';
      this.notify();
      return;
    }
    const targetID = playlistID || this.currentPlaylistID;
    if (!targetID) return;
    this.importState = { total: files.length, done: 0 };
    this.notify();

    const results = new Array(files.length).fill(null);
    let nextIndex = 0;
    let doneCount = 0;
    const worker = async () => {
      while (true) {
        const i = nextIndex++;
        if (i >= files.length) break;
        try {
          results[i] = await api.loadTrack(files[i]);
        } catch (_) {
          results[i] = null;
        }
        doneCount++;
        this.importState = { total: files.length, done: doneCount };
        this.notify();
      }
    };
    const workers = [];
    for (let i = 0; i < Math.min(4, files.length); i++) workers.push(worker());
    await Promise.all(workers);

    const tracks = results.filter(Boolean);
    if (!tracks.length) {
      this.importState = null;
      this.status = 'Не удалось прочитать файлы';
      this.notify();
      return;
    }
    const pi = this.playlists.findIndex((p) => p.id === targetID);
    if (pi >= 0) {
      this.pushUndo();
      const playlist = this.playlists[pi];
      const insertAt = Math.min(index == null ? playlist.tracks.length : index, playlist.tracks.length);
      playlist.tracks.splice(insertAt, 0, ...tracks);
    }
    this.importState = null;
    this.status = `Добавлено треков: ${tracks.length}`;
    this.notify();
  }

  // MARK: - Строки таблицы

  rows() {
    const playlist = this.currentPlaylist;
    if (!playlist) return [];
    const matching = playlist.tracks.map((_, i) => i).filter((i) => this.matches(playlist.tracks[i]));
    const indices = this.sortIndices(matching, playlist.tracks);
    if (this.groupMode === 'none') {
      return indices.map((index) => ({ type: 'track', index }));
    }
    const order = [];
    const buckets = new Map();
    for (const i of indices) {
      const track = playlist.tracks[i];
      const key = this.groupKey(track);
      if (!buckets.has(key)) {
        buckets.set(key, { title: this.groupTitle(track), indices: [] });
        order.push(key);
      }
      buckets.get(key).indices.push(i);
    }
    order.sort((lhs, rhs) => {
      const a = buckets.get(lhs)?.title || '';
      const b = buckets.get(rhs)?.title || '';
      return groupCollator.compare(a, b);
    });
    const result = [];
    const searching = this.search.trim().length > 0;
    for (const key of order) {
      const bucket = buckets.get(key);
      result.push({
        type: 'group',
        key,
        title: bucket.title,
        count: bucket.indices.length,
        firstIndex: bucket.indices.length ? bucket.indices[0] : 0,
      });
      if (!this.collapsedGroups.has(key) || searching) {
        for (const index of bucket.indices) result.push({ type: 'track', index });
      }
    }
    return result;
  }

  /// Сортирует индексы треков по выбранному столбцу. При равенстве
  /// сохраняется исходный порядок плейлиста.
  sortIndices(indices, tracks) {
    if (!this.sortColumn) return indices;
    const columnID = this.sortColumn;
    const direction = this.sortAscending ? 1 : -1;
    return indices.slice().sort((i, j) => {
      const result = compareTracks(tracks[i], tracks[j], columnID);
      if (result === 0) return i - j;
      return result * direction;
    });
  }

  /// Порядок воспроизведения «следующий/предыдущий» с учётом сортировки:
  /// треки идут в том же порядке, в котором показаны в таблице.
  playbackOrderIndices(tracks) {
    return this.sortIndices(tracks.map((_, i) => i), tracks);
  }

  playlistIndexForDisplayRow(row, rows) {
    const playlist = this.currentPlaylist;
    if (!playlist) return 0;
    if (row >= rows.length) return playlist.tracks.length;
    const item = rows[row];
    if (!item) return playlist.tracks.length;
    return item.type === 'track' ? item.index : item.firstIndex;
  }

  toggleGroup(key) {
    if (this.collapsedGroups.has(key)) this.collapsedGroups.delete(key);
    else this.collapsedGroups.add(key);
    this.notify();
  }

  matches(track) {
    const query = this.search.trim().toLowerCase();
    if (!query) return true;
    return (track.title || '').toLowerCase().includes(query) ||
      (track.artist || '').toLowerCase().includes(query) ||
      (track.album || '').toLowerCase().includes(query) ||
      (track.fileName || '').toLowerCase().includes(query) ||
      (track.comment || '').toLowerCase().includes(query);
  }

  groupKey(track) {
    return `${this.groupMode}|${this.groupTitle(track).toLowerCase()}`;
  }

  groupTitle(track) {
    switch (this.groupMode) {
      case 'artist': return track.artist || 'Без исполнителя';
      case 'album': return track.album || 'Без альбома';
      case 'genre': return track.genre || 'Без жанра';
      case 'year': return track.year || 'Без года';
      case 'folder': return folderName(track.path) || 'Без папки';
      case 'filename': {
        const first = (track.fileName || '')[0];
        if (first && /\p{L}/u.test(first)) return first.toUpperCase();
        if (first && /\d/.test(first)) return '0–9';
        return '#';
      }
      case 'track': return trackGroupTitle(track.title);
      case 'format': return track.format ? track.format.toUpperCase() : 'Без формата';
      default: return '';
    }
  }

  // MARK: - Столбцы

  get orderedVisibleColumns() {
    const order = this.columnOrder.filter((id) => this.visibleColumns.has(id));
    for (const spec of COLUMN_SPECS) {
      if (this.visibleColumns.has(spec.id) && !order.includes(spec.id)) order.push(spec.id);
    }
    return order;
  }

  toggleColumn(id) {
    if (this.visibleColumns.has(id)) {
      if (this.visibleColumns.size <= 1) return;
      this.visibleColumns.delete(id);
      this.columnOrder = this.columnOrder.filter((c) => c !== id);
    } else {
      this.visibleColumns.add(id);
      if (!this.columnOrder.includes(id)) {
        // Скрытый столбец возвращается на своё место по порядку по умолчанию
        // (например, «Исполнитель» — перед «Треком» и «Названием»).
        const specIndex = DEFAULT_COLUMN_ORDER.indexOf(id);
        let nextVisible = null;
        if (specIndex >= 0) {
          nextVisible = DEFAULT_COLUMN_ORDER.slice(specIndex + 1).find((candidate) =>
            this.visibleColumns.has(candidate) && this.columnOrder.includes(candidate)) || null;
        }
        if (nextVisible && this.columnOrder.includes(nextVisible)) {
          this.columnOrder.splice(this.columnOrder.indexOf(nextVisible), 0, id);
        } else {
          this.columnOrder.push(id);
        }
      }
    }
    this.notify();
  }

  setColumnOrder(ids) {
    const order = ids.filter((id) => this.visibleColumns.has(id));
    for (const spec of COLUMN_SPECS) {
      if (this.visibleColumns.has(spec.id) && !order.includes(spec.id)) order.push(spec.id);
    }
    this.columnOrder = order;
    this.notify();
  }

  setColumnWidth(id, width) {
    const clamped = Math.max(50, width);
    if (Math.abs((this.columnWidths[id] || 0) - clamped) <= 0.5) return;
    this.columnWidths[id] = clamped;
    this.scheduleSave();
  }

  resetColumns() {
    this.visibleColumns = new Set(DEFAULT_VISIBLE_COLUMNS);
    this.columnOrder = [...DEFAULT_COLUMN_ORDER];
    this.notify();
  }

  // MARK: - Сортировка

  get sortColumnTitle() {
    return this.sortColumn && COLUMN_BY_ID[this.sortColumn]
      ? COLUMN_BY_ID[this.sortColumn].title
      : null;
  }

  /// Клик по заголовку столбца или выбор столбца в кнопке сортировки:
  /// новый столбец — по возрастанию, повторный клик меняет направление.
  toggleSort(columnID) {
    if (!COLUMN_BY_ID[columnID]) return;
    if (this.sortColumn === columnID) {
      this.sortAscending = !this.sortAscending;
    } else {
      this.sortColumn = columnID;
      this.sortAscending = true;
    }
    this.notify();
  }

  setSort(columnID, ascending = true) {
    if (!COLUMN_BY_ID[columnID]) return;
    if (this.sortColumn === columnID && this.sortAscending === !!ascending) return;
    this.sortColumn = columnID;
    this.sortAscending = !!ascending;
    this.notify();
  }

  setSortAscending(ascending) {
    const next = !!ascending;
    if (!this.sortColumn || this.sortAscending === next) return;
    this.sortAscending = next;
    this.notify();
  }

  clearSort() {
    if (!this.sortColumn) return;
    this.sortColumn = null;
    this.sortAscending = true;
    this.notify();
  }

  normalizeColumnState() {
    const order = this.columnOrder.filter((id) => COLUMN_BY_ID[id] && this.visibleColumns.has(id));
    for (const spec of COLUMN_SPECS) {
      if (this.visibleColumns.has(spec.id) && !order.includes(spec.id)) order.push(spec.id);
    }
    this.columnOrder = order;
  }

  // MARK: - Изменение списка

  /// Запрашивает подтверждение удаления выбранных треков.
  removeSelected() {
    this.requestDeleteSelected();
  }

  requestDeleteSelected() {
    if (!this.selection.size) return;
    this.requestDelete(new Set(this.selection));
  }

  requestDelete(ids) {
    const playlist = this.currentPlaylist;
    if (!playlist || !ids || !ids.size) return;
    const tracks = playlist.tracks.filter((t) => ids.has(t.id));
    if (!tracks.length) return;
    this.deleteTracksRequest = {
      playlistID: playlist.id,
      trackIDs: new Set(ids),
      titles: tracks.map((t) => t.title),
    };
    this.notify();
  }

  cancelDeleteTracks() {
    if (!this.deleteTracksRequest) return;
    this.deleteTracksRequest = null;
    this.notify();
  }

  confirmDeleteTracks() {
    const request = this.deleteTracksRequest;
    if (!request) return;
    this.deleteTracksRequest = null;
    const index = this.playlists.findIndex((p) => p.id === request.playlistID);
    if (index < 0) {
      this.notify();
      return;
    }
    this.pushUndo();
    if (this.currentTrackID && request.trackIDs.has(this.currentTrackID)) {
      this.stopPlayback();
    }
    const before = this.playlists[index].tracks.length;
    this.playlists[index].tracks = this.playlists[index].tracks.filter((t) => !request.trackIDs.has(t.id));
    const nextSelection = new Set(this.selection);
    for (const id of request.trackIDs) nextSelection.delete(id);
    this.selection = nextSelection;
    const removed = before - this.playlists[index].tracks.length;
    if (removed > 0) this.status = `Удалено треков: ${removed}`;
    this.notify();
  }

  removeTrack(id) {
    const index = this.currentPlaylistIndex;
    if (index < 0) return;
    this.pushUndo();
    if (this.currentTrackID === id) this.stopPlayback();
    this.playlists[index].tracks = this.playlists[index].tracks.filter((t) => t.id !== id);
    const next = new Set(this.selection);
    next.delete(id);
    this.selection = next;
    this.notify();
  }

  moveTracks(ids, targetIndex) {
    const index = this.currentPlaylistIndex;
    if (index < 0 || !ids || !ids.size) return;
    const playlist = this.playlists[index];
    const before = playlist.tracks.map((t) => t.id);
    const original = playlist.tracks.slice();
    playlistMoveTracks(playlist, ids, targetIndex);
    const after = playlist.tracks.map((t) => t.id);
    if (before.length === after.length && before.every((id, i) => id === after[i])) {
      this.selection = new Set(ids);
      this.notify();
      return;
    }
    playlist.tracks = original;
    this.pushUndo();
    playlistMoveTracks(playlist, ids, targetIndex);
    this.selection = new Set(ids);
    this.notify();
  }

  moveSelected(offset) {
    const index = this.currentPlaylistIndex;
    if (index < 0 || !this.selection.size) return;
    const tracks = this.playlists[index].tracks;
    if (tracks.length <= 1) return;
    const before = tracks.map((t) => t.id);
    const rearrange = (list) => {
      if (offset < 0) {
        for (let i = 1; i < list.length; i++) {
          if (this.selection.has(list[i].id) && !this.selection.has(list[i - 1].id)) {
            [list[i], list[i - 1]] = [list[i - 1], list[i]];
          }
        }
      } else if (offset > 0) {
        for (let i = list.length - 2; i >= 0; i--) {
          if (this.selection.has(list[i].id) && !this.selection.has(list[i + 1].id)) {
            [list[i], list[i + 1]] = [list[i + 1], list[i]];
          }
        }
      }
    };
    const candidate = tracks.slice();
    rearrange(candidate);
    const after = candidate.map((t) => t.id);
    if (before.every((id, i) => id === after[i])) {
      this.notify();
      return;
    }
    this.pushUndo();
    this.playlists[index].tracks = candidate;
    this.notify();
  }

  saveComment(trackID, text) {
    const cleanText = sanitizeComment(text);
    const existing = this.track(trackID);
    if (!existing || existing.comment === cleanText) {
      this.commentEditorTrack = null;
      this.notify();
      return;
    }
    this.pushUndo(`comment-${trackID}`);
    for (const playlist of this.playlists) {
      for (const track of playlist.tracks) {
        if (track.id === trackID) track.comment = cleanText;
      }
    }
    this.commentEditorTrack = null;
    this.status = 'Комментарий сохранён';
    this.notify();
  }

  openCommentEditorForTrack(track) {
    if (!track) return;
    this.commentEditorTrack = { ...track };
    this.notify();
  }

  openCommentEditorForSelection() {
    const id = this.selection.values().next().value;
    const track = id ? this.track(id) : null;
    if (!track) {
      this.status = 'Выберите трек для редактирования комментария';
      this.notify();
      return;
    }
    this.openCommentEditorForTrack(track);
  }

  // MARK: - Редактор тегов

  openTagEditorForSelection() {
    const id = this.selection.values().next().value;
    const track = id ? this.track(id) : null;
    if (!track) {
      this.status = 'Выберите трек для редактирования тегов';
      this.notify();
      return;
    }
    this.openTagEditor(track);
  }

  openTagEditor(track) {
    api.openTagEditor({ ...track });
  }

  applySavedTags(update) {
    const clean = update.tags || {};
    const fallbackTitle = update.fallbackTitle || baseNameNoExt(update.path);
    const cleanComment = sanitizeComment(clean.comment || '');
    this.pushUndo(`tags-${update.trackID}`);
    for (const playlist of this.playlists) {
      for (const candidate of playlist.tracks) {
        if (candidate.id !== update.trackID && candidate.path !== update.path) continue;
        candidate.title = clean.title ? clean.title : fallbackTitle;
        candidate.artist = clean.artist || '';
        candidate.album = clean.album || '';
        candidate.genre = clean.genre || '';
        candidate.year = clean.year || '';
        candidate.trackNumber = clean.trackNumber || '';
        candidate.comment = cleanComment;
      }
    }
    this.status = `Теги сохранены: ${baseName(update.path)}`;
    this.notify();
  }

  // MARK: - Воспроизведение

  get selectedTrack() {
    const playlist = this.currentPlaylist;
    if (!playlist) return null;
    return playlist.tracks.find((t) => this.selection.has(t.id)) || null;
  }

  playSelectedOrToggle() {
    // Пробел и кнопка Play всегда запускают выделенный трек:
    // если выделен другой трек — начинаем его, даже если текущий на паузе;
    // если выделен текущий — переключаем паузу/воспроизведение.
    const track = this.selectedTrack;
    if (track) {
      if (this.currentTrackID === track.id && this.player.hasTrack) {
        this.togglePlayPause();
      } else {
        this.play(track);
      }
      return;
    }
    if (this.player.hasTrack) {
      this.togglePlayPause();
    } else {
      const playlist = this.currentPlaylist;
      if (!playlist) return;
      const order = this.playbackOrderIndices(playlist.tracks);
      if (order.length) this.play(playlist.tracks[order[0]]);
    }
  }

  async play(track, options = {}) {
    const { startAt = null, countPlay = true } = options;
    const token = ++this.playToken;
    try {
      const url = await api.preparePlayback(track.path);
      if (!url) throw new Error('Не удалось открыть файл');
      const ok = await this.player.load(url, {
        startAt: startAt != null ? startAt : track.startOffset,
        startOffset: track.startOffset,
        endOffset: track.endOffset,
        fadeIn: !!track.fadeIn,
        fadeOut: track.fadeOut == null ? true : !!track.fadeOut,
        noiseReduction: track.noiseReduction,
        noiseReductionIntensity: track.noiseReductionIntensity,
      });
      if (ok === false || token !== this.playToken) return;
    } catch (err) {
      if (token !== this.playToken) return;
      this.presentError('Не удалось воспроизвести', `${track.title}\n${err && err.message ? err.message : err}`);
      return;
    }
    this.currentTrackID = track.id;
    this.player.trackGain = track.gain;
    this.focusNextTrack(track.id);
    if (countPlay) this.incrementPlayCount(track.id);
    this.player.play();
    this.notify();
  }

  nextFocusTrackID(afterId) {
    const playlist = this.currentPlaylist;
    if (!playlist) return null;
    const visible = this.rows()
      .filter((row) => row.type === 'track' && row.index < playlist.tracks.length)
      .map((row) => playlist.tracks[row.index].id);
    const position = visible.indexOf(afterId);
    if (position >= 0 && position + 1 < visible.length) {
      return visible[position + 1];
    }
    const index = playlist.tracks.findIndex((t) => t.id === afterId);
    if (index >= 0 && index + 1 < playlist.tracks.length) {
      return playlist.tracks[index + 1].id;
    }
    return null;
  }

  focusNextTrack(afterId) {
    let targetID = afterId;
    if (this.selectNextOnPlayEnabled) {
      targetID = this.nextFocusTrackID(afterId) || afterId;
      this.autoFocusedSelectionID = targetID;
      this.selection = new Set([targetID]);
    } else {
      this.autoFocusedSelectionID = afterId;
      if (!(this.selection.size === 1 && this.selection.has(afterId))) {
        this.selection = new Set([afterId]);
      }
    }
    this.tableFocusTrackID = targetID;
    this.tableFocusToken += 1;
  }

  visibleTrackIDs() {
    const playlist = this.currentPlaylist;
    if (!playlist) return [];
    return this.rows()
      .filter((row) => row.type === 'track' && row.index < playlist.tracks.length)
      .map((row) => playlist.tracks[row.index].id);
  }

  /// Перемещает выделение (фокус) по видимым трекам на offset строк.
  /// Возвращает актуальный якорь выделения для Shift+стрелки или null,
  /// если перемещать некуда.
  moveFocus(offset, options = {}) {
    const { extend = false, anchorID = null } = options;
    if (!offset) return null;
    const visible = this.visibleTrackIDs();
    if (!visible.length) return null;

    const anchor = anchorID && visible.includes(anchorID) && this.selection.has(anchorID)
      ? anchorID
      : null;
    const selectedIndices = [];
    for (let i = 0; i < visible.length; i++) {
      if (this.selection.has(visible[i])) selectedIndices.push(i);
    }
    const anchorIndex = anchor ? visible.indexOf(anchor) : -1;
    let currentIndex = -1;
    if (selectedIndices.length) {
      if (extend && anchorIndex >= 0) {
        // При Shift+стрелке фокус находится на противоположном от якоря конце.
        currentIndex = anchorIndex === selectedIndices[0]
          ? selectedIndices[selectedIndices.length - 1]
          : selectedIndices[0];
      } else {
        currentIndex = offset < 0
          ? selectedIndices[0]
          : selectedIndices[selectedIndices.length - 1];
      }
    }

    const targetIndex = currentIndex < 0
      ? (offset < 0 ? visible.length - 1 : 0)
      : currentIndex + offset;
    if (targetIndex < 0 || targetIndex >= visible.length) {
      return anchor;
    }
    const targetID = visible[targetIndex];

    if (extend) {
      const baseAnchor = anchor || visible[currentIndex >= 0 ? currentIndex : targetIndex];
      const baseIndex = visible.indexOf(baseAnchor);
      const [lo, hi] = baseIndex <= targetIndex ? [baseIndex, targetIndex] : [targetIndex, baseIndex];
      this.selection = new Set(visible.slice(lo, hi + 1));
      this.tableFocusTrackID = targetID;
      this.tableFocusToken += 1;
      this.notify();
      return baseAnchor;
    }

    this.selection = new Set([targetID]);
    this.tableFocusTrackID = targetID;
    this.tableFocusToken += 1;
    this.notify();
    return targetID;
  }

  get individualVolumeTrack() {
    if (this.autoFocusedSelectionID &&
        this.selection.size === 1 &&
        this.selection.has(this.autoFocusedSelectionID) &&
        this.currentTrack) {
      return this.currentTrack;
    }
    return this.selectedTrack || this.currentTrack;
  }

  setIndividualVolume(percent, trackID) {
    const clamped = clamp(Math.round(Number(percent) || 0), 0, 500);
    const gain = clamped / 100.0;
    const existing = this.track(trackID);
    if (existing && Math.abs(existing.gain - gain) < 0.0001) return;
    this.pushUndo(`gain-${trackID}`);
    let found = false;
    for (const playlist of this.playlists) {
      for (const track of playlist.tracks) {
        if (track.id === trackID) {
          track.gain = gain;
          found = true;
        }
      }
    }
    if (this.currentTrackID === trackID) this.player.trackGain = gain;
    if (found) {
      const target = this.track(trackID);
      if (target) this.status = `Индивидуальная громкость «${target.title}»: ${clamped}%`;
    }
    this.notify();
  }

  setNoiseReduction(enabled, trackID) {
    const existing = this.track(trackID);
    if (existing && existing.noiseReduction === !!enabled) return;
    this.pushUndo(`noise-${trackID}`);
    let found = false;
    let intensity = 0.5;
    for (const playlist of this.playlists) {
      for (const track of playlist.tracks) {
        if (track.id === trackID) {
          track.noiseReduction = !!enabled;
          intensity = track.noiseReductionIntensity;
          found = true;
        }
      }
    }
    if (this.currentTrackID === trackID) {
      this.player.updateNoiseReduction(!!enabled, intensity);
    }
    if (found) {
      const target = this.track(trackID);
      if (target) {
        const percent = Math.round(intensity * 100);
        this.status = enabled
          ? `Шумодав «${target.title}»: ${percent}%`
          : `Шумодав «${target.title}»: выключен`;
      }
    }
    this.notify();
  }

  setNoiseReductionIntensity(intensity, trackID) {
    const clamped = Math.round(clamp(Number(intensity) || 0, 0, 1) * 100) / 100;
    const existing = this.track(trackID);
    if (existing && Math.abs(existing.noiseReductionIntensity - clamped) < 0.0001) return;
    this.pushUndo(`noise-${trackID}`);
    let found = false;
    let enabled = false;
    for (const playlist of this.playlists) {
      for (const track of playlist.tracks) {
        if (track.id === trackID) {
          track.noiseReductionIntensity = clamped;
          enabled = track.noiseReduction;
          found = true;
        }
      }
    }
    if (this.currentTrackID === trackID) {
      this.player.updateNoiseReduction(enabled, clamped);
    }
    if (found) {
      const target = this.track(trackID);
      if (target) this.status = `Шумодав «${target.title}»: ${Math.round(clamped * 100)}%`;
    }
    this.notify();
  }

  setIndividualOffsets(startOffset, endOffset, trackID) {
    const start = Math.round(Math.max(Number(startOffset) || 0, 0) * 1000) / 1000;
    const end = Math.round(Math.max(Number(endOffset) || 0, 0) * 1000) / 1000;
    const existing = this.track(trackID);
    if (existing &&
        Math.abs(existing.startOffset - start) < 0.000001 &&
        Math.abs(existing.endOffset - end) < 0.000001) return;
    this.pushUndo(`offsets-${trackID}`);
    let found = false;
    for (const playlist of this.playlists) {
      for (const track of playlist.tracks) {
        if (track.id === trackID) {
          track.startOffset = start;
          track.endOffset = end;
          found = true;
        }
      }
    }
    if (this.currentTrackID === trackID) {
      this.player.updateOffsets(start, end);
    }
    if (found) {
      const target = this.track(trackID);
      if (target) this.status = `Отступы «${target.title}»: ${Format.seconds(start)} с / ${Format.seconds(end)} с`;
    }
    this.notify();
  }

  setTrackFades(fadeIn, fadeOut, trackID) {
    const existing = this.track(trackID);
    if (existing && existing.fadeIn === !!fadeIn && existing.fadeOut === !!fadeOut) return;
    this.pushUndo(`fades-${trackID}`);
    let found = false;
    for (const playlist of this.playlists) {
      for (const track of playlist.tracks) {
        if (track.id === trackID) {
          track.fadeIn = !!fadeIn;
          track.fadeOut = !!fadeOut;
          found = true;
        }
      }
    }
    if (this.currentTrackID === trackID) {
      this.player.updateFades(!!fadeIn, !!fadeOut);
    }
    if (found) {
      const target = this.track(trackID);
      if (target) {
        this.status = `Затухание «${target.title}»: начало ${fadeIn ? 'вкл' : 'выкл'}, конец ${fadeOut ? 'вкл' : 'выкл'}`;
      }
    }
    this.notify();
  }

  setRepeatUntilStop(enabled, trackID) {
    const existing = this.track(trackID);
    if (existing && existing.repeatUntilStop === !!enabled) return;
    this.pushUndo(`repeat-until-stop-${trackID}`);
    let found = false;
    for (const playlist of this.playlists) {
      for (const track of playlist.tracks) {
        if (track.id === trackID) {
          track.repeatUntilStop = !!enabled;
          found = true;
        }
      }
    }
    if (found) {
      const target = this.track(trackID);
      if (target) {
        this.status = `Повтор трека «${target.title}» до стопа: ${enabled ? 'вкл' : 'выкл'}`;
      }
    }
    this.notify();
  }

  setStopFadeIntensity(value) {
    const clamped = Math.round(clamp(Number(value) || 0, 0, 5) * 10) / 10;
    if (Math.abs(clamped - this.stopFadeIntensity) < 0.0001) return;
    this.stopFadeIntensity = clamped;
    if (this.player) this.player.stopFadeIntensity = clamped;
    this.notify();
  }

  togglePlayPause() {
    if (!this.player.hasTrack) {
      this.playSelectedOrToggle();
      return;
    }
    if (this.player.isPlaying) {
      this.player.pause();
    } else {
      this.player.play();
      if (this.currentTrackID) this.focusNextTrack(this.currentTrackID);
    }
    this.notify();
  }

  pausePlayback() {
    this.player.pause();
    this.notify();
  }

  resumePlayback() {
    if (this.player.hasTrack) {
      this.player.play();
      if (this.currentTrackID) this.focusNextTrack(this.currentTrackID);
      this.notify();
    } else {
      this.playSelectedOrToggle();
    }
  }

  stopPlayback() {
    this.player.stop();
    this.currentTrackID = null;
    this.notify();
  }

  // Остановка по действию пользователя: кнопка Стоп, клавиша S,
  // пункт меню и медиаклавиша используют этот же путь.
  stopFromUserAction() {
    this.stopPlayback();
    this.status = 'Остановлено';
    this.notify();
  }

  next(manual = false) {
    const playlist = this.currentPlaylist;
    if (!playlist || !playlist.tracks.length) return;
    if (!manual && this.repeatMode === 'one') {
      this.replayCurrent();
      return;
    }
    const order = this.playbackOrderIndices(playlist.tracks);
    if (!order.length) return;
    const currentID = this.currentTrackID;
    const position = order.findIndex((i) => playlist.tracks[i].id === currentID);
    if (position < 0) {
      this.play(playlist.tracks[order[0]]);
      return;
    }
    let nextPosition = null;
    if (this.shuffle && order.length > 1) {
      let candidate = position;
      while (candidate === position) candidate = Math.floor(Math.random() * order.length);
      nextPosition = candidate;
    } else if (position + 1 < order.length) {
      nextPosition = position + 1;
    } else if (manual || this.repeatMode === 'all') {
      nextPosition = 0;
    }
    if (nextPosition != null) {
      this.play(playlist.tracks[order[nextPosition]]);
    } else {
      this.stopPlayback();
    }
  }

  previous(manual = false) {
    const playlist = this.currentPlaylist;
    if (!playlist || !playlist.tracks.length) return;
    if (this.player.currentTime > 3 && !manual) {
      this.player.seek(0);
      this.notify();
      return;
    }
    const order = this.playbackOrderIndices(playlist.tracks);
    if (!order.length) return;
    const currentID = this.currentTrackID;
    const position = order.findIndex((i) => playlist.tracks[i].id === currentID);
    if (position < 0) {
      this.play(playlist.tracks[order[0]]);
      return;
    }
    if (position > 0) {
      this.play(playlist.tracks[order[position - 1]]);
    } else if (this.repeatMode === 'all' || manual) {
      this.play(playlist.tracks[order[order.length - 1]]);
    } else {
      this.player.seek(0);
      this.notify();
    }
  }

  replayCurrent() {
    this.player.seek(0);
    this.player.play();
    if (this.currentTrackID) this.focusNextTrack(this.currentTrackID);
    this.notify();
  }

  trackDidFinish() {
    const current = this.currentTrack;
    if (current && current.repeatUntilStop) {
      this.replayCurrent();
      return;
    }
    if (this.repeatMode === 'one') {
      this.replayCurrent();
      return;
    }
    if (this.stopAfterCurrentEnabled) {
      this.stopPlayback();
      this.status = 'Остановлено после текущего трека';
      this.notify();
      return;
    }
    if (!this.playNextEnabled) {
      this.status = 'Трек завершён';
      this.notify();
      return;
    }
    this.next(false);
  }

  seek(byOrTo, maybeTo) {
    if (maybeTo === undefined) {
      this.player.seek(byOrTo);
    } else {
      this.player.seekBy(byOrTo);
    }
    this.notify();
  }

  seekBy(delta) {
    this.player.seekBy(delta);
    this.notify();
  }

  seekTo(time) {
    this.player.seek(time);
    this.notify();
  }

  togglePlaybackRate(rate) {
    if (Math.abs(this.player.playbackRate - rate) < 0.001) {
      this.player.playbackRate = 1.0;
      this.status = 'Скорость воспроизведения: обычная';
    } else {
      this.player.playbackRate = rate;
      const label = rate === Math.round(rate) ? String(rate) : rate.toFixed(1);
      this.status = `Скорость воспроизведения: ×${label}`;
    }
    this.notify();
  }

  // MARK: - Громкость

  setVolume(value, animated = true) {
    const clamped = clamp(Number(value) || 0, 0, 1);
    this.volume = clamped;
    if (clamped > 0) this.lastVolume = clamped;
    if (!animated || Math.abs(clamped - this.appliedVolume) < 0.0005) {
      this.stopVolumeTimer();
      this.appliedVolume = clamped;
      this.applyVolume(clamped);
    } else {
      this.startVolumeTimer();
    }
    this.notify();
  }

  startVolumeTimer() {
    if (this.volumeTimer != null) return;
    this.lastVolumeTick = Date.now();
    this.volumeTimer = setInterval(() => this.stepVolume(), 16);
  }

  stopVolumeTimer() {
    if (this.volumeTimer != null) {
      clearInterval(this.volumeTimer);
      this.volumeTimer = null;
    }
    this.lastVolumeTick = null;
  }

  stepVolume() {
    const now = Date.now();
    const dt = clamp((now - (this.lastVolumeTick == null ? now : this.lastVolumeTick)) / 1000, 1 / 240, 0.05);
    this.lastVolumeTick = now;
    const diff = this.volume - this.appliedVolume;
    const maxStep = 3.2 * dt;
    if (Math.abs(diff) <= maxStep) {
      this.appliedVolume = this.volume;
      this.stopVolumeTimer();
    } else {
      this.appliedVolume += diff > 0 ? maxStep : -maxStep;
    }
    this.applyVolume(this.appliedVolume);
  }

  applyVolume(value) {
    const clamped = clamp(value, 0, 1);
    if (this.systemVolumeAvailable) {
      this.usesSystemVolume = true;
      api.sysvolSet(clamped);
      if (this.player.volume !== 1.0) this.player.volume = 1.0;
      const now = Date.now();
      this.recentSystemWrites.push({ value: clamped, date: now });
      this.recentSystemWrites = this.recentSystemWrites.filter((w) => now - w.date <= 350);
    } else {
      this.usesSystemVolume = false;
      this.player.volume = clamped;
    }
  }

  systemVolumeAvailabilityDidChange(available) {
    this.systemVolumeAvailable = !!available;
    if (!available) {
      this.stopVolumeTimer();
      this.appliedVolume = this.volume;
      this.usesSystemVolume = false;
      this.player.volume = this.volume;
      this.notify();
    }
  }

  systemVolumeDidChange(newValue) {
    if (newValue == null) return;
    const clamped = clamp(Number(newValue), 0, 1);
    const now = Date.now();
    this.recentSystemWrites = this.recentSystemWrites.filter((w) => now - w.date <= 350);
    if (this.recentSystemWrites.some((w) => Math.abs(w.value - clamped) < 0.01)) return;
    this.stopVolumeTimer();
    this.appliedVolume = clamped;
    if (Math.abs(clamped - this.volume) > 0.0005) {
      this.volume = clamped;
      if (clamped > 0) this.lastVolume = clamped;
    }
    this.usesSystemVolume = true;
    if (this.player.volume !== 1.0) this.player.volume = 1.0;
    this.notify();
  }

  toggleMute() {
    if (this.volume > 0) {
      this.lastVolume = this.volume;
      this.setVolume(0);
    } else {
      this.setVolume(this.lastVolume > 0 ? this.lastVolume : 0.8);
    }
  }

  toggleRepeatAll() {
    this.repeatMode = this.repeatMode === 'all' ? 'off' : 'all';
    this.notify();
  }

  toggleRepeatOne() {
    this.repeatMode = this.repeatMode === 'one' ? 'off' : 'one';
    this.notify();
  }

  cycleRepeatMode() {
    if (this.repeatMode === 'off') this.repeatMode = 'all';
    else if (this.repeatMode === 'all') this.repeatMode = 'one';
    else this.repeatMode = 'off';
    this.notify();
  }

  togglePlayNext() {
    this.playNextEnabled = !this.playNextEnabled;
    this.notify();
  }

  toggleStopAfterCurrent() {
    this.stopAfterCurrentEnabled = !this.stopAfterCurrentEnabled;
    this.notify();
  }

  toggleSelectNextOnPlay() {
    this.selectNextOnPlayEnabled = !this.selectNextOnPlayEnabled;
    this.notify();
  }

  toggleShuffle() {
    this.shuffle = !this.shuffle;
    this.notify();
  }

  incrementPlayCount(id) {
    for (const playlist of this.playlists) {
      const track = playlist.tracks.find((t) => t.id === id);
      if (track) {
        track.playCount += 1;
        track.lastPlayed = new Date().toISOString();
      }
    }
  }

  // MARK: - Горячие клавиши

  handleHotkey(action) {
    switch (action) {
      case 'playPause': this.playSelectedOrToggle(); break;
      case 'stop': this.stopFromUserAction(); break;
      case 'nextTrack': this.next(true); break;
      case 'previousTrack': this.previous(true); break;
      case 'volumeUp': this.setVolume(this.volume + 0.05); break;
      case 'volumeDown': this.setVolume(this.volume - 0.05); break;
      case 'mute': this.toggleMute(); break;
      case 'seekForward': this.seekBy(5); break;
      case 'seekBackward': this.seekBy(-5); break;
      case 'repeatAll': this.toggleRepeatAll(); break;
      case 'repeatOne': this.toggleRepeatOne(); break;
      case 'shuffle': this.toggleShuffle(); break;
      case 'renamePlaylist': this.renameToken += 1; this.notify(); break;
      case 'newPlaylist': this.addPlaylist(); break;
      case 'addFiles': this.openFilesPanel(); break;
      case 'exportPlaylist': this.exportCurrent('m3u8'); break;
      case 'focusSearch': this.searchFocusToken += 1; this.notify(); break;
      case 'editComment': this.openCommentEditorForSelection(); break;
      case 'editTag': this.openTagEditorForSelection(); break;
      case 'undo': this.undo(); break;
      case 'deleteTrack': this.requestDeleteSelected(); break;
      case 'moveUp': this.moveSelected(-1); break;
      case 'moveDown': this.moveSelected(1); break;
      default: break;
    }
    return true;
  }

  // MARK: - Экспорт

  async exportCurrent(formatId) {
    const playlist = this.currentPlaylist;
    if (!playlist) return;
    const format = EXPORT_FORMATS.find((f) => f.id === formatId);
    if (!format) return;
    const content = exportPlaylist(playlist, formatId);
    const trimmed = playlist.name.trim();
    const base = (trimmed || 'playlist').replace(/\//g, '-').replace(/:/g, '-');
    const defaultName = `${base}.${format.ext}`;
    const result = await api.saveExport({ defaultName, content, ext: format.ext });
    if (result == null) return;
    if (typeof result === 'object' && result.error) {
      this.presentError('Не удалось экспортировать', result.error);
      return;
    }
    this.status = `Экспортировано: ${result}`;
    this.notify();
  }

  // MARK: - Сохранение состояния

  persistedState() {
    return {
      playlists: this.playlists,
      currentPlaylistID: this.currentPlaylistID,
      volume: this.volume,
      repeatMode: this.repeatMode,
      shuffle: this.shuffle,
      playNext: this.playNextEnabled,
      stopAfterCurrent: this.stopAfterCurrentEnabled,
      selectNextOnPlay: this.selectNextOnPlayEnabled,
      stopFadeIntensity: this.stopFadeIntensity,
      groupMode: this.groupMode,
      visibleColumns: [...this.visibleColumns],
      columnOrder: this.orderedVisibleColumns,
      columnWidths: this.columnWidths,
      columnDefaultsVersion: COLUMN_DEFAULTS_VERSION,
      collapsedGroups: [...this.collapsedGroups],
      sortColumn: this.sortColumn,
      sortAscending: this.sortAscending,
      currentTrackID: this.currentTrackID,
      currentTime: this.player.currentTime,
    };
  }

  saveNow(snapshot = false) {
    if (!this.initialized) return;
    const data = this.persistedState();
    if (snapshot) api.stateSnapshot(data);
    else api.stateSave(data);
  }

  async restoreCurrentTrack() {
    if (!this.currentTrackID) return;
    const track = this.track(this.currentTrackID);
    if (!track) {
      this.currentTrackID = null;
      return;
    }
    try {
      const url = await api.preparePlayback(track.path);
      if (!url) throw new Error('missing');
      const ok = await this.player.load(url, {
        startAt: this.savedCurrentTime,
        startOffset: track.startOffset,
        endOffset: track.endOffset,
        fadeIn: !!track.fadeIn,
        fadeOut: track.fadeOut == null ? true : !!track.fadeOut,
        noiseReduction: track.noiseReduction,
        noiseReductionIntensity: track.noiseReductionIntensity,
      });
      if (ok === false) throw new Error('stale');
      this.player.trackGain = track.gain;
    } catch (_) {
      this.currentTrackID = null;
    }
  }

  presentError(title, message) {
    api.showError(title, String(message || ''));
  }
}
