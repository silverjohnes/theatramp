// Порт Hotkeys.swift: действия, комбинации, подписи и сопоставление событий.

export const HOTKEY_ACTIONS = [
  { id: 'playPause', title: 'Пауза / продолжить', section: 'Воспроизведение' },
  { id: 'stop', title: 'Остановить трек', section: 'Воспроизведение' },
  { id: 'nextTrack', title: 'Следующий трек', section: 'Воспроизведение' },
  { id: 'previousTrack', title: 'Предыдущий трек', section: 'Воспроизведение' },
  { id: 'volumeUp', title: 'Громче', section: 'Воспроизведение' },
  { id: 'volumeDown', title: 'Тише', section: 'Воспроизведение' },
  { id: 'mute', title: 'Без звука', section: 'Воспроизведение' },
  { id: 'seekForward', title: 'Вперёд на 5 секунд', section: 'Воспроизведение' },
  { id: 'seekBackward', title: 'Назад на 5 секунд', section: 'Воспроизведение' },
  { id: 'repeatAll', title: 'Повтор плейлиста', section: 'Воспроизведение' },
  { id: 'repeatOne', title: 'Повтор одного трека', section: 'Воспроизведение' },
  { id: 'shuffle', title: 'Перемешать', section: 'Воспроизведение' },
  { id: 'renamePlaylist', title: 'Переименовать плейлист', section: 'Плейлист' },
  { id: 'newPlaylist', title: 'Новый плейлист', section: 'Плейлист' },
  { id: 'addFiles', title: 'Добавить файлы', section: 'Плейлист' },
  { id: 'exportPlaylist', title: 'Экспорт плейлиста', section: 'Плейлист' },
  { id: 'focusSearch', title: 'Поиск по списку', section: 'Навигация' },
  { id: 'editComment', title: 'Редактировать комментарий', section: 'Плейлист' },
  { id: 'editTag', title: 'Редактировать тег', section: 'Плейлист' },
  { id: 'deleteTrack', title: 'Удалить трек', section: 'Плейлист' },
  { id: 'moveUp', title: 'Переместить трек вверх', section: 'Плейлист' },
  { id: 'moveDown', title: 'Переместить трек вниз', section: 'Плейлист' },
  { id: 'undo', title: 'Отменить изменение плейлиста', section: 'Плейлист' },
];

export const HOTKEY_SECTIONS = ['Воспроизведение', 'Плейлист', 'Навигация'];

export const REPEATABLE_ACTIONS = new Set(['volumeUp', 'volumeDown', 'seekForward', 'seekBackward']);

function hk(code, key, mods = {}) {
  return {
    code,
    key,
    ctrl: !!mods.ctrl,
    alt: !!mods.alt,
    shift: !!mods.shift,
    meta: !!mods.meta,
  };
}

export const DEFAULT_HOTKEYS = {
  playPause: hk('Space', 'Space'),
  stop: hk('KeyS', 'S'),
  nextTrack: hk('ArrowRight', '→', { ctrl: true }),
  previousTrack: hk('ArrowLeft', '←', { ctrl: true }),
  volumeUp: hk('ArrowUp', '↑', { ctrl: true }),
  volumeDown: hk('ArrowDown', '↓', { ctrl: true }),
  mute: hk('KeyM', 'M'),
  seekForward: hk('ArrowRight', '→', { alt: true }),
  seekBackward: hk('ArrowLeft', '←', { alt: true }),
  repeatAll: hk('KeyR', 'R'),
  repeatOne: hk('KeyR', 'R', { shift: true }),
  shuffle: hk('KeyS', 'S', { shift: true }),
  renamePlaylist: hk('KeyR', 'R', { ctrl: true }),
  newPlaylist: hk('KeyN', 'N', { ctrl: true }),
  addFiles: hk('KeyO', 'O', { ctrl: true }),
  exportPlaylist: hk('KeyE', 'E', { ctrl: true }),
  focusSearch: hk('KeyF', 'F', { ctrl: true }),
  editComment: hk('KeyC', 'C', { ctrl: true, shift: true }),
  editTag: hk('KeyT', 'T', { ctrl: true }),
  deleteTrack: hk('Delete', 'Delete'),
  moveUp: hk('ArrowUp', '↑', { ctrl: true, alt: true }),
  moveDown: hk('ArrowDown', '↓', { ctrl: true, alt: true }),
  undo: hk('KeyZ', 'Z', { ctrl: true }),
};

export function keyDisplayFromEvent(e) {
  const code = e.code || '';
  if (code === 'Space') return 'Space';
  if (code === 'Enter' || code === 'NumpadEnter') return 'Enter';
  if (code === 'Tab') return 'Tab';
  if (code === 'Delete' || code === 'Backspace') return 'Delete';
  if (code === 'Escape') return 'Esc';
  if (code === 'ArrowLeft') return '←';
  if (code === 'ArrowRight') return '→';
  if (code === 'ArrowUp') return '↑';
  if (code === 'ArrowDown') return '↓';
  if (code === 'Home') return 'Home';
  if (code === 'End') return 'End';
  if (code === 'PageUp') return 'PageUp';
  if (code === 'PageDown') return 'PageDown';
  if (/^F\d{1,2}$/.test(code)) return code;
  if (/^Key[A-Z]$/.test(code)) return code.slice(3);
  if (/^Digit\d$/.test(code)) return code.slice(5);
  if (/^Numpad\d$/.test(code)) return code.slice(6);
  const punct = {
    Minus: '-', Equal: '=', BracketLeft: '[', BracketRight: ']',
    Backslash: '\\', Semicolon: ';', Quote: "'", Backquote: '`',
    Comma: ',', Period: '.', Slash: '/',
  };
  if (punct[code]) return punct[code];
  if (e.key && e.key.length === 1) return e.key.toUpperCase();
  return code || '?';
}

export function hotkeyFromEvent(e) {
  const code = e.code || '';
  if (code === 'Backspace') {
    return hk('Delete', 'Delete', {
      ctrl: e.ctrlKey,
      alt: e.altKey,
      shift: e.shiftKey,
      meta: e.metaKey,
    });
  }
  return hk(code, keyDisplayFromEvent(e), {
    ctrl: e.ctrlKey,
    alt: e.altKey,
    shift: e.shiftKey,
    meta: e.metaKey,
  });
}

export function hotkeyDisplay(hotkey) {
  if (!hotkey) return '';
  let s = '';
  if (hotkey.ctrl) s += 'Ctrl+';
  if (hotkey.alt) s += 'Alt+';
  if (hotkey.shift) s += 'Shift+';
  if (hotkey.meta) s += 'Win+';
  return s + (hotkey.key || '?');
}

export function hotkeyKeyToken(hotkey) {
  return hotkey ? hotkey.key || '?' : '';
}

function codesEqual(hotkeyCode, eventCode) {
  if (hotkeyCode === eventCode) return true;
  if (hotkeyCode === 'Delete' && eventCode === 'Backspace') return true;
  if (hotkeyCode === 'Backspace' && eventCode === 'Delete') return true;
  if (hotkeyCode === 'Enter' && eventCode === 'NumpadEnter') return true;
  return false;
}

export function hotkeyMatches(hotkey, e) {
  if (!hotkey) return false;
  if (!codesEqual(hotkey.code, e.code || '')) return false;
  return !!hotkey.ctrl === !!e.ctrlKey &&
    !!hotkey.alt === !!e.altKey &&
    !!hotkey.shift === !!e.shiftKey &&
    !!hotkey.meta === !!e.metaKey;
}

export function normalizeHotkeys(saved) {
  const source = saved && typeof saved === 'object' ? saved : {};
  const result = {};
  for (const action of HOTKEY_ACTIONS) {
    const id = action.id;
    if (Object.prototype.hasOwnProperty.call(source, id)) {
      const value = source[id];
      if (value === null) {
        result[id] = null;
        continue;
      }
      if (value && typeof value === 'object' && typeof value.code === 'string') {
        result[id] = {
          code: value.code,
          key: value.key || value.code,
          ctrl: !!value.ctrl,
          alt: !!value.alt,
          shift: !!value.shift,
          meta: !!value.meta,
        };
        continue;
      }
    }
    result[id] = { ...DEFAULT_HOTKEYS[id] };
  }
  if (!Object.prototype.hasOwnProperty.call(source, 'stop')) {
    if (result.shuffle && result.shuffle.code === 'KeyS' && !result.shuffle.shift &&
        !result.shuffle.ctrl && !result.shuffle.alt) {
      result.shuffle = { ...DEFAULT_HOTKEYS.shuffle };
    }
  }
  return result;
}

export function defaultHotkeys() {
  const out = {};
  for (const action of HOTKEY_ACTIONS) out[action.id] = { ...DEFAULT_HOTKEYS[action.id] };
  return out;
}
