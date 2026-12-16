// Окно настроек: горячие клавиши и «О программе».
import {
  HOTKEY_ACTIONS, HOTKEY_SECTIONS, normalizeHotkeys, defaultHotkeys,
  hotkeyFromEvent, hotkeyDisplay,
} from './js/hotkeys.js';
import { icon } from './js/icons.js';

const api = window.theatramp;
const $ = (id) => document.getElementById(id);

let current = defaultHotkeys();
let recordingID = null;

function loadHotkeys(raw) {
  return normalizeHotkeys(raw);
}

function serializeHotkeys() {
  const out = {};
  for (const action of HOTKEY_ACTIONS) {
    const value = current[action.id];
    out[action.id] = value ? { ...value } : null;
  }
  return out;
}

async function persist() {
  try {
    await api.hotkeysSave(serializeHotkeys());
  } catch (_) { /* ignore */ }
}

function renderHotkeys() {
  const scroll = $('hotkeys-scroll');
  scroll.innerHTML = '';
  for (const section of HOTKEY_SECTIONS) {
    const sectionEl = document.createElement('div');
    sectionEl.className = 'hotkey-section';
    const title = document.createElement('div');
    title.className = 'hotkey-section-title';
    title.textContent = section;
    sectionEl.appendChild(title);

    for (const action of HOTKEY_ACTIONS.filter((a) => a.section === section)) {
      const row = document.createElement('div');
      row.className = 'hotkey-row';

      const label = document.createElement('div');
      label.className = 'hotkey-row-title';
      label.textContent = action.title;

      const recorder = document.createElement('button');
      recorder.className = 'recorder-btn';
      const isRecording = recordingID === action.id;
      const hotkey = current[action.id];
      if (isRecording) {
        recorder.classList.add('recording');
        recorder.textContent = 'Нажмите комбинацию…';
      } else if (hotkey) {
        recorder.textContent = hotkeyDisplay(hotkey);
      } else {
        recorder.classList.add('empty');
        recorder.textContent = 'Не задано';
      }
      recorder.title = 'Нажмите, чтобы записать новую комбинацию. Esc — отмена.';
      recorder.addEventListener('click', () => {
        recordingID = action.id;
        renderHotkeys();
      });

      const clear = document.createElement('button');
      clear.className = 'clear-hotkey-btn';
      clear.title = 'Убрать комбинацию';
      clear.innerHTML = icon('xCircle', 15);
      clear.addEventListener('click', () => {
        current[action.id] = null;
        recordingID = null;
        persist();
        renderHotkeys();
      });

      row.append(label, recorder, clear);
      sectionEl.appendChild(row);
    }
    scroll.appendChild(sectionEl);
  }
}

function switchTab(tab) {
  const isAbout = tab === 'about';
  $('tab-hotkeys').classList.toggle('active', !isAbout);
  $('tab-about').classList.toggle('active', isAbout);
  $('pane-hotkeys').classList.toggle('hidden', isAbout);
  $('pane-about').classList.toggle('hidden', !isAbout);
}

async function renderAbout() {
  $('about-icon').innerHTML = icon('note', 42);
  const isWindows = /Windows/i.test(navigator.userAgent || '');
  const bullets = [
    'Плейлисты с автозапоминанием',
    'Группировка по тегам и именам файлов',
    'Настраиваемые столбцы списка',
    'Комментарии поверх строки трека',
    'Редактор тегов (Ctrl+T)',
    isWindows ? 'Громкость привязана к системной' : 'Плавные затухания и шумодав трека',
    isWindows ? 'Медиаклавиши и горячие клавиши' : 'Горячие клавиши с настройкой',
    'Экспорт в M3U8, M3U, PLS, XSPF, JSON и CSV',
  ];
  const container = $('about-bullets');
  container.innerHTML = '';
  for (const text of bullets) {
    const row = document.createElement('div');
    row.className = 'about-bullet';
    const dot = document.createElement('span');
    dot.textContent = '•';
    const span = document.createElement('span');
    span.textContent = text;
    row.append(dot, span);
    container.appendChild(row);
  }
  try {
    const info = await api.getVersion();
    accountVersion(info);
  } catch (_) {
    $('about-version').textContent = 'Версия 0.1';
  }
}

function accountVersion(info) {
  const version = info && info.version ? info.version : '0.1';
  const build = info && info.build ? String(info.build) : '';
  $('about-version').textContent =
    build && build !== '0' ? `Версия ${version} (${build})` : `Версия ${version}`;
}

async function boot() {
  $('tab-hotkeys-icon').innerHTML = icon('keyboard', 14);
  $('tab-about-icon').innerHTML = icon('info', 14);

  try {
    const saved = await api.hotkeysLoad();
    current = loadHotkeys(saved);
  } catch (_) {
    current = defaultHotkeys();
  }

  renderHotkeys();
  renderAbout();

  $('tab-hotkeys').addEventListener('click', () => switchTab('hotkeys'));
  $('tab-about').addEventListener('click', () => switchTab('about'));

  $('btn-reset-hotkeys').addEventListener('click', () => {
    current = defaultHotkeys();
    recordingID = null;
    persist();
    renderHotkeys();
  });

  api.onSettingsTab((tab) => switchTab(tab));

  const params = new URLSearchParams(window.location.search);
  switchTab(params.get('tab') === 'about' ? 'about' : 'hotkeys');

  document.addEventListener('mousedown', (e) => {
    if (!recordingID) return;
    const target = e.target;
    if (target && target.closest && target.closest('.recorder-btn')) return;
    recordingID = null;
    renderHotkeys();
  });

  window.addEventListener('keydown', (e) => {
    if (recordingID) {
      e.preventDefault();
      e.stopPropagation();
      if (e.key === 'Escape') {
        recordingID = null;
        renderHotkeys();
        return;
      }
      if (['Shift', 'Control', 'Alt', 'Meta', 'CapsLock'].includes(e.key)) return;
      const recorded = hotkeyFromEvent(e);
      current[recordingID] = recorded;
      recordingID = null;
      persist();
      renderHotkeys();
      return;
    }
    if (e.key === 'Escape') {
      e.preventDefault();
      api.closeSettingsWindow();
    }
  }, true);
}

boot();
