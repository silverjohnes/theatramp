// Порт Exporter.swift: M3U8, M3U, PLS, XSPF, JSON, CSV.
import { Format } from './format.js';

export const EXPORT_FORMATS = [
  { id: 'm3u8', ext: 'm3u8', title: 'M3U8 (UTF-8)' },
  { id: 'm3u', ext: 'm3u', title: 'M3U' },
  { id: 'pls', ext: 'pls', title: 'PLS' },
  { id: 'xspf', ext: 'xspf', title: 'XSPF' },
  { id: 'json', ext: 'json', title: 'JSON' },
  { id: 'csv', ext: 'csv', title: 'CSV (таблица)' },
];

function label(track) {
  return track.artist ? `${track.artist} - ${track.title}` : track.title;
}

function m3u(playlist) {
  const lines = ['#EXTM3U', `#PLAYLIST:${playlist.name}`];
  for (const track of playlist.tracks) {
    lines.push(`#EXTINF:${Math.round(track.duration || 0)},${label(track)}`);
    lines.push(track.path);
  }
  return lines.join('\n') + '\n';
}

function pls(playlist) {
  const lines = ['[playlist]', `NumberOfEntries=${playlist.tracks.length}`];
  playlist.tracks.forEach((track, i) => {
    const n = i + 1;
    lines.push(`File${n}=${track.path}`);
    lines.push(`Title${n}=${label(track)}`);
    lines.push(`Length${n}=${Math.round(track.duration || 0)}`);
  });
  lines.push('Version=2');
  return lines.join('\n') + '\n';
}

function xmlEscape(value) {
  return String(value == null ? '' : value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

function fileURLString(filePath) {
  let p = String(filePath || '').replace(/\\/g, '/');
  if (/^[A-Za-z]:\//.test(p)) {
    return 'file:///' + p.split('/').map((part, idx) => (idx === 0 ? part : encodeURIComponent(part))).join('/');
  }
  if (!p.startsWith('/')) p = '/' + p;
  return 'file://' + p.split('/').map(encodeURIComponent).join('/');
}

function xspf(playlist) {
  let out = `<?xml version="1.0" encoding="UTF-8"?>\n` +
    `<playlist version="1" xmlns="http://xspf.org/ns/0/">\n` +
    `  <title>${xmlEscape(playlist.name)}</title>\n` +
    `  <trackList>\n\n`;
  for (const track of playlist.tracks) {
    out += '    <track>\n';
    out += `      <location>${xmlEscape(fileURLString(track.path))}</location>\n`;
    out += `      <title>${xmlEscape(track.title)}</title>\n`;
    if (track.artist) out += `      <creator>${xmlEscape(track.artist)}</creator>\n`;
    if (track.album) out += `      <album>${xmlEscape(track.album)}</album>\n`;
    if (track.genre) out += `      <genre>${xmlEscape(track.genre)}</genre>\n`;
    out += `      <duration>${Math.trunc((track.duration || 0) * 1000)}</duration>\n`;
    out += '    </track>\n';
  }
  out += '  </trackList>\n</playlist>\n';
  return out;
}

function sortedJSON(value) {
  if (Array.isArray(value)) return value.map(sortedJSON);
  if (value && typeof value === 'object') {
    const out = {};
    for (const key of Object.keys(value).sort()) out[key] = sortedJSON(value[key]);
    return out;
  }
  return value;
}

function json(playlist) {
  return JSON.stringify(sortedJSON(playlist), null, 2).replace(/\\\//g, '/') + '\n';
}

function csvEscape(value) {
  return `"${String(value == null ? '' : value).replace(/"/g, '""')}"`;
}

function csv(playlist) {
  const header = ['Название', 'Исполнитель', 'Альбом', 'Жанр', 'Год', 'Время',
    'Формат', 'Битрейт', 'Размер', 'Добавлен', 'Комментарий', 'Файл', 'Путь'];
  const rows = [header.map(csvEscape).join(',')];
  for (const track of playlist.tracks) {
    const values = [
      track.title, track.artist, track.album, track.genre, track.year,
      Format.duration(track.duration), track.format,
      track.bitrate > 0 ? String(track.bitrate) : '',
      track.fileSize > 0 ? String(track.fileSize) : '',
      Format.date(track.dateAdded), track.comment, track.fileName, track.path,
    ];
    rows.push(values.map(csvEscape).join(','));
  }
  return rows.join('\n') + '\n';
}

export function exportPlaylist(playlist, formatId) {
  switch (formatId) {
    case 'm3u8':
    case 'm3u': return m3u(playlist);
    case 'pls': return pls(playlist);
    case 'xspf': return xspf(playlist);
    case 'json': return json(playlist);
    case 'csv': return csv(playlist);
    default: return '';
  }
}
