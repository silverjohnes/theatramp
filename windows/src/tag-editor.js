// Окно редактора тегов.
import { icon } from './js/icons.js';

const api = window.theatramp;
const $ = (id) => document.getElementById(id);

const WRITABLE = new Set([
  'mp3', 'm4a', 'm4b', 'mp4', 'flac', 'wav', 'wave', 'aif', 'aiff', 'aifc',
]);

const FIELDS = ['title', 'artist', 'album', 'genre', 'year', 'trackNumber', 'comment'];
const FIELD_IDS = {
  title: 'tag-title',
  artist: 'tag-artist',
  album: 'tag-album',
  genre: 'tag-genre',
  year: 'tag-year',
  trackNumber: 'tag-track-number',
  comment: 'tag-comment',
};

let track = null;
let writable = false;

function baseNameNoExt(filePath) {
  const normalized = String(filePath || '').replace(/\\/g, '/');
  const name = normalized.slice(normalized.lastIndexOf('/') + 1);
  const dot = name.lastIndexOf('.');
  return dot > 0 ? name.slice(0, dot) : name;
}

function collectTags() {
  const tags = {};
  for (const key of FIELDS) tags[key] = $(FIELD_IDS[key]).value;
  return tags;
}

async function save() {
  if (!track || !writable) return;
  const result = await api.saveTags({
    trackID: track.id,
    path: track.path,
    tags: collectTags(),
    fallbackTitle: baseNameNoExt(track.path),
  });
  if (result && result.ok) {
    api.closeTagWindow();
  } else {
    const message = result && result.error ? result.error : 'Не удалось сохранить теги';
    $('tag-warning').classList.remove('hidden');
    $('tag-warning-text').textContent = 'Не удалось сохранить теги: ' + message;
  }
}

function cancel() {
  api.closeTagWindow();
}

async function boot() {
  $('tag-header-icon').innerHTML = icon('tag', 17);
  $('tag-warning-icon').innerHTML = icon('warning', 15);

  track = await api.getTagInitial();
  if (!track) {
    cancel();
    return;
  }

  const extMatch = /\.([^.\\/]+)$/.exec(track.path || '');
  const ext = extMatch ? extMatch[1].toLowerCase() : '';
  writable = WRITABLE.has(ext);
  const formatLabel = track.format || ext.toUpperCase();

  $('tag-file-name').textContent = track.fileName || baseNameNoExt(track.path);
  $('tag-format').textContent = formatLabel;

  for (const key of FIELDS) {
    const el = $(FIELD_IDS[key]);
    el.value = track[key] == null ? '' : String(track[key]);
    el.disabled = !writable;
  }

  if (!writable) {
    $('tag-warning').classList.remove('hidden');
    $('tag-warning-text').textContent = `Формат ${formatLabel} не поддерживает запись тегов`;
    $('tag-save').disabled = true;
  }

  $('tag-cancel').addEventListener('click', cancel);
  $('tag-save').addEventListener('click', save);

  for (const key of FIELDS) {
    const el = $(FIELD_IDS[key]);
    if (key === 'comment') continue;
    el.addEventListener('keydown', (e) => {
      if (e.key === 'Enter') {
        e.preventDefault();
        e.stopPropagation();
        save();
      }
    });
  }

  window.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      cancel();
      return;
    }
    if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
      e.preventDefault();
      e.stopPropagation();
      save();
      return;
    }
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 's') {
      e.preventDefault();
      e.stopPropagation();
      save();
    }
  }, true);

  if (writable) {
    requestAnimationFrame(() => {
      try { $('tag-title').focus(); $('tag-title').select(); } catch (_) { /* ignore */ }
    });
  }
}

boot();
