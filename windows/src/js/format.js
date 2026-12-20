// Форматирование значений — порт Models.swift / Format.

const dateFormatter = new Intl.DateTimeFormat('ru-RU', {
  day: '2-digit',
  month: '2-digit',
  year: 'numeric',
  hour: '2-digit',
  minute: '2-digit',
  hour12: false,
});

function toDate(value) {
  if (value == null) return null;
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value;
  if (typeof value === 'number') {
    const d = new Date(value);
    return Number.isNaN(d.getTime()) ? null : d;
  }
  if (typeof value === 'string') {
    const d = new Date(value);
    return Number.isNaN(d.getTime()) ? null : d;
  }
  return null;
}

export const Format = {
  duration(seconds) {
    if (!Number.isFinite(seconds) || seconds <= 0) return '—';
    const total = Math.round(seconds);
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    const s = total % 60;
    if (h > 0) {
      return `${h}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
    }
    return `${m}:${String(s).padStart(2, '0')}`;
  },

  seconds(value) {
    const rounded = Math.round(value * 1000) / 1000;
    if (rounded === Math.round(rounded)) return String(Math.round(rounded));
    let text = rounded.toFixed(3);
    while (text.endsWith('0')) text = text.slice(0, -1);
    if (text.endsWith('.')) text = text.slice(0, -1);
    return text;
  },

  playbackTime(seconds) {
    const clamped = Number.isFinite(seconds) ? Math.max(seconds, 0) : 0;
    const totalMillis = Math.round(clamped * 1000);
    const total = Math.floor(totalMillis / 1000);
    const ms = totalMillis % 1000;
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    const s = total % 60;
    if (h > 0) {
      return `${h}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}.${String(ms).padStart(3, '0')}`;
    }
    return `${m}:${String(s).padStart(2, '0')}.${String(ms).padStart(3, '0')}`;
  },

  size(bytes) {
    const n = Number(bytes);
    if (!Number.isFinite(n) || n <= 0) return '—';
    const units = ['Б', 'КБ', 'МБ', 'ГБ', 'ТБ'];
    let value = n;
    let idx = 0;
    while (value >= 1000 && idx < units.length - 1) {
      value /= 1000;
      idx++;
    }
    const num = new Intl.NumberFormat('ru-RU', { maximumFractionDigits: value >= 100 || idx === 0 ? 0 : 1 }).format(value);
    return `${num} ${units[idx]}`;
  },

  date(value) {
    const d = toDate(value);
    if (!d) return '—';
    try {
      return dateFormatter.format(d).replace(',', '');
    } catch (_) {
      return '—';
    }
  },

  totalDuration(seconds) {
    const total = Math.round(Number(seconds) || 0);
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    if (h > 0) return `${h} ч ${m} мин`;
    if (m > 0) return `${m} мин`;
    return `${total} сек`;
  },
};

export function folderName(filePath) {
  const normalized = String(filePath || '').replace(/\\/g, '/');
  const trimmed = normalized.length > 1 && normalized.endsWith('/') ? normalized.slice(0, -1) : normalized;
  const idx = trimmed.lastIndexOf('/');
  if (idx < 0) return '';
  const parent = trimmed.slice(0, idx);
  const parentIdx = parent.lastIndexOf('/');
  return parentIdx >= 0 ? parent.slice(parentIdx + 1) : parent;
}

export function baseName(filePath) {
  const normalized = String(filePath || '').replace(/\\/g, '/');
  const idx = normalized.lastIndexOf('/');
  return idx >= 0 ? normalized.slice(idx + 1) : normalized;
}

export function baseNameNoExt(filePath) {
  const name = baseName(filePath);
  const dot = name.lastIndexOf('.');
  return dot > 0 ? name.slice(0, dot) : name;
}


// MARK: - Комментарий (порт CommentText.sanitized из Models.swift)

function isEmojiScalar(cp, ch) {
  if (cp === 0xFE0E || cp === 0xFE0F || cp === 0x200D || cp === 0x20E3) return true;
  if (cp >= 0x1F3FB && cp <= 0x1F3FF) return true;
  try {
    if (/\p{Emoji_Presentation}/u.test(ch)) return true;
    if (cp > 0x7F && /\p{Emoji}/u.test(ch)) return true;
  } catch (_) { /* старый движок без Unicode Property Escapes */ }
  return false;
}

/// Убирает эмодзи/смайлики и связанные с ними модификаторы
/// (вариативные селекторы, ZWJ, тон кожи), сохраняя обычный текст и переносы строк.
export function sanitizeComment(text) {
  const value = text == null ? '' : String(text);
  if (!value) return value;
  let result = '';
  for (const ch of value) {
    const cp = ch.codePointAt(0);
    if (isEmojiScalar(cp, ch)) continue;
    result += ch;
  }
  return result;
}

// MARK: - Измерение многострочного комментария

/// Количество визуальных строк после переноса по словам.
function wrappedLineCount(text, maxWidth, measureText) {
  let total = 0;
  for (const paragraph of String(text).split('\n')) {
    if (!paragraph) { total += 1; continue; }
    const words = paragraph.split(/\s+/).filter(Boolean);
    if (!words.length) { total += 1; continue; }
    let lines = 1;
    let current = '';
    for (const word of words) {
      const candidate = current ? `${current} ${word}` : word;
      if (current && measureText(candidate) > maxWidth) {
        lines++;
        current = word;
      } else {
        current = candidate;
      }
      // Очень длинное слово без пробелов разбиваем по символам.
      if (!current || measureText(current) > maxWidth) {
        let piece = '';
        let extra = 0;
        for (const ch of current) {
          if (piece && measureText(piece + ch) > maxWidth) {
            extra++;
            piece = ch;
          } else {
            piece += ch;
          }
        }
        if (extra > 0) {
          lines += extra;
          current = piece;
        }
      }
    }
    total += lines;
  }
  return Math.max(total, 1);
}

/// Требуемая высота строки таблицы для комментария при заданной ширине
/// столбца комментария (аналог CommentOverlay.requiredRowHeight).
export function commentRowHeight(comment, columnWidth, measureText) {
  const clean = sanitizeComment(comment);
  if (!clean) return 24;
  const width = Math.max(Number(columnWidth) - 24 - 8, 30);
  const measure = typeof measureText === 'function'
    ? measureText
    : (s) => s.length * 6.2;
  const lines = wrappedLineCount(clean, width, measure);
  const height = Math.ceil(lines * 14);
  const padding = height > 16 ? 14 : 8;
  return Math.max(24, height + padding);
}

// MARK: - Группировка «По треку»

/// Убирает номер трека в начале названия: «01 Песня», «2. Песня»,
/// «11 - Песня», «11 2 Песня» → «Песня».
export function trackTitleWithoutNumber(title) {
  let result = String(title == null ? '' : title).trim();
  const pattern = /^\s*\d{1,4}\s*(?:[\.\)\-–—:]\s*|\s+)/;
  while (true) {
    const match = pattern.exec(result);
    if (!match) break;
    const rest = result.slice(match[0].length).trim();
    if (!rest) break;
    result = rest;
  }
  return result;
}

/// Группа для режима «По треку»: первая буква названия без начального номера.
export function trackGroupTitle(title) {
  const base = trackTitleWithoutNumber(title);
  if (!base) return '#';
  const first = Array.from(base)[0];
  if (/\p{L}/u.test(first)) return first.toUpperCase();
  if (/\p{N}/u.test(first)) return '0–9';
  return '#';
}

const naturalCollator = new Intl.Collator('ru', { numeric: true, sensitivity: 'base' });

/// Натуральное сравнение строк: числа внутри имён файлов («2» и «10»,
/// «1.1» и «1.2») сравниваются как числа, а не как последовательность цифр.
export function naturalCompare(lhs, rhs) {
  const a = String(lhs ?? '').normalize('NFC');
  const b = String(rhs ?? '').normalize('NFC');
  return naturalCollator.compare(a, b);
}

export function displayValue(track, columnID) {
  switch (columnID) {
    case 'title': return track.title || '';
    case 'artist': return track.artist || '—';
    case 'trackNumber': return track.trackNumber || '—';
    case 'album': return track.album || '—';
    case 'genre': return track.genre || '—';
    case 'year': return track.year || '—';
    case 'duration': return Format.duration(track.duration);
    case 'format': return track.format || '—';
    case 'bitrate': return track.bitrate > 0 ? `${track.bitrate} kbps` : '—';
    case 'sampleRate': return track.sampleRate > 0 ? `${Math.trunc(track.sampleRate / 1000)} kHz` : '—';
    case 'size': return Format.size(track.fileSize);
    case 'dateAdded': return Format.date(track.dateAdded);
    case 'playCount': return String(track.playCount || 0);
    case 'lastPlayed': return Format.date(track.lastPlayed);
    case 'comment': return sanitizeComment(track.comment || '');
    case 'fileName': return track.fileName || '';
    case 'path': return track.path || '';
    default: return '';
  }
}

export const COLUMN_SPECS = [
  { id: 'comment', title: 'Комментарий', width: 200, align: 'left' },
  { id: 'artist', title: 'Исполнитель', width: 160, align: 'left' },
  { id: 'trackNumber', title: 'Трек', width: 56, align: 'center' },
  { id: 'title', title: 'Название', width: 230, align: 'left' },
  { id: 'duration', title: 'Время', width: 70, align: 'right' },
  { id: 'fileName', title: 'Имя файла', width: 200, align: 'left' },
  { id: 'album', title: 'Альбом', width: 160, align: 'left' },
  { id: 'genre', title: 'Жанр', width: 110, align: 'left' },
  { id: 'year', title: 'Год', width: 60, align: 'right' },
  { id: 'format', title: 'Формат', width: 70, align: 'center' },
  { id: 'bitrate', title: 'Битрейт', width: 80, align: 'right' },
  { id: 'sampleRate', title: 'Частота', width: 80, align: 'right' },
  { id: 'size', title: 'Размер', width: 80, align: 'right' },
  { id: 'dateAdded', title: 'Добавлен', width: 130, align: 'left' },
  { id: 'playCount', title: 'Прослушиваний', width: 105, align: 'right' },
  { id: 'lastPlayed', title: 'Последний раз', width: 130, align: 'left' },
  { id: 'path', title: 'Путь', width: 320, align: 'left' },
];

export const COLUMN_BY_ID = Object.fromEntries(COLUMN_SPECS.map((c) => [c.id, c]));
/// Полный порядок столбцов, включая скрытые по умолчанию.
export const DEFAULT_COLUMN_ORDER = [
  'comment', 'artist', 'trackNumber', 'title', 'duration', 'fileName',
  'album', 'genre', 'year', 'format', 'bitrate', 'sampleRate',
  'size', 'dateAdded', 'playCount', 'lastPlayed', 'path',
];
export const DEFAULT_VISIBLE_COLUMNS = new Set([
  'comment', 'trackNumber', 'title', 'duration', 'fileName',
]);
/// Старый набор по умолчанию — для однократной миграции состояния.
export const LEGACY_DEFAULT_VISIBLE = new Set([
  'title', 'artist', 'album', 'duration', 'format', 'dateAdded',
]);
export const LEGACY_DEFAULT_ORDER = [
  'title', 'artist', 'album', 'duration', 'format', 'dateAdded',
];
export const COLUMN_DEFAULTS_VERSION = 2;

export const GROUP_MODES = [
  { id: 'none', title: 'Без группировки' },
  { id: 'artist', title: 'По исполнителю' },
  { id: 'album', title: 'По альбому' },
  { id: 'genre', title: 'По жанру' },
  { id: 'year', title: 'По году' },
  { id: 'folder', title: 'По папке' },
  { id: 'filename', title: 'По имени файла' },
  { id: 'track', title: 'По треку' },
  { id: 'format', title: 'По формату' },
];
