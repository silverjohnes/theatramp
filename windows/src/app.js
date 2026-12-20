// Основной рендерер theatramp для Windows (порт SwiftUI-интерфейса).
import { AppState, deleteConfirmationMessage } from './js/state.js';
import {
  Format, displayValue, sanitizeComment, commentRowHeight,
  COLUMN_SPECS, COLUMN_BY_ID, GROUP_MODES,
} from './js/format.js';
import {
  HOTKEY_ACTIONS, REPEATABLE_ACTIONS, hotkeyMatches, hotkeyDisplay,
} from './js/hotkeys.js';
import { EXPORT_FORMATS } from './js/exporter.js';
import { icon } from './js/icons.js';

const api = window.theatramp;
const $ = (id) => document.getElementById(id);
const state = new AppState();
window.__theatramp = { state };

function clamp(v, lo, hi) {
  return Math.min(Math.max(v, lo), hi);
}

// MARK: - Измерение многострочного комментария

let commentMeasureCtx = null;
let commentMeasureFont = null;

function measureCommentText(text) {
  if (!commentMeasureCtx) {
    const canvas = document.createElement('canvas');
    commentMeasureCtx = canvas.getContext('2d');
    if (commentMeasureCtx) {
      const family = getComputedStyle(document.body).fontFamily ||
        '-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif';
      commentMeasureFont = `500 11px ${family}`;
      commentMeasureCtx.font = commentMeasureFont;
    }
  }
  if (!commentMeasureCtx) return String(text).length * 6.2;
  return commentMeasureCtx.measureText(String(text)).width;
}

function commentColumnWidth() {
  const spec = COLUMN_BY_ID.comment;
  return state.columnWidths.comment ?? (spec ? spec.width : 200);
}

function rowHeightForTrack(track, cols) {
  if (!cols || !cols.includes('comment')) return 24;
  const clean = sanitizeComment(track && track.comment ? track.comment : '');
  if (!clean) return 24;
  return commentRowHeight(clean, commentColumnWidth(), measureCommentText);
}

// MARK: - Подсказка (HoverBubble)

const tooltipEl = $('tooltip-bubble');

function showTooltip(text, x, y) {
  tooltipEl.textContent = text;
  tooltipEl.hidden = false;
  const half = 36;
  tooltipEl.style.left = `${clamp(x, half, window.innerWidth - half)}px`;
  tooltipEl.style.top = `${Math.max(y - 8, 22)}px`;
}

function hideTooltip() {
  tooltipEl.hidden = true;
}

// MARK: - VolumePad

class VolumePad {
  constructor(el, onChange, options = {}) {
    this.el = el;
    this.onChange = onChange;
    this.maxPercent = Number(options.maxPercent) > 0 ? Number(options.maxPercent) : 100;
    this.fill = el.querySelector('.vp-fill');
    this.hoverLine = el.querySelector('.vp-hover-line');
    this.percent = el.querySelector('.vp-percent');
    this.iconEl = el.querySelector('.vp-icon');
    this.value = 0.8;
    this.enabled = true;
    this.dragging = false;
    this.dragStartY = 0;
    this.dragStartValue = 0;
    this.bind();
  }

  bind() {
    const el = this.el;
    el.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 || !this.enabled) return;
      e.preventDefault();
      el.focus();
      this.hideHover();
      const frac = this.fractionFromEvent(e);
      this.dragging = true;
      this.dragStartY = e.clientY;
      this.dragStartValue = frac;
      this.value = frac;
      this.onChange(frac);
      const onMove = (ev) => {
        if (!this.dragging) return;
        const rect = el.getBoundingClientRect();
        const delta = (this.dragStartY - ev.clientY) / Math.max(rect.height, 1);
        const next = clamp(this.dragStartValue + delta, 0, 1);
        this.value = next;
        this.onChange(next);
      };
      const onUp = (ev) => {
        this.dragging = false;
        window.removeEventListener('pointermove', onMove);
        window.removeEventListener('pointerup', onUp);
        const rect = el.getBoundingClientRect();
        if (this.enabled &&
            ev.clientX >= rect.left && ev.clientX <= rect.right &&
            ev.clientY >= rect.top && ev.clientY <= rect.bottom) {
          this.updateHover(ev);
        } else {
          this.hideHover();
        }
      };
      window.addEventListener('pointermove', onMove);
      window.addEventListener('pointerup', onUp);
    });

    el.addEventListener('pointermove', (e) => {
      if (this.dragging || !this.enabled) return;
      this.updateHover(e);
    });

    el.addEventListener('pointerleave', () => {
      if (!this.dragging) this.hideHover();
    });

    el.addEventListener('wheel', (e) => {
      if (!this.enabled) return;
      e.preventDefault();
      const delta = e.deltaMode === 1 ? -e.deltaY * 0.04 : -e.deltaY * 0.0009;
      if (delta === 0) return;
      const next = clamp(this.value + delta, 0, 1);
      this.value = next;
      this.onChange(next);
    }, { passive: false });

    el.addEventListener('keydown', (e) => {
      if (!this.enabled) return;
      if (e.key === 'ArrowUp') {
        e.preventDefault();
        e.stopPropagation();
        const next = clamp(this.value + 0.05, 0, 1);
        this.value = next;
        this.onChange(next);
      } else if (e.key === 'ArrowDown') {
        e.preventDefault();
        e.stopPropagation();
        const next = clamp(this.value - 0.05, 0, 1);
        this.value = next;
        this.onChange(next);
      }
    });
  }

  fractionFromEvent(e) {
    const rect = this.el.getBoundingClientRect();
    const y = clamp(e.clientY, rect.top, rect.bottom);
    return clamp((rect.bottom - y) / Math.max(rect.height, 1), 0, 1);
  }

  updateHover(e) {
    const frac = this.fractionFromEvent(e);
    this.hoverLine.style.display = 'block';
    this.hoverLine.style.top = `${(1 - frac) * 100}%`;
    showTooltip(`${Math.round(frac * this.maxPercent)}%`, e.clientX, e.clientY);
  }

  hideHover() {
    this.hoverLine.style.display = 'none';
    hideTooltip();
  }

  setEnabled(enabled) {
    const next = !!enabled;
    if (next === this.enabled) return;
    this.enabled = next;
    this.el.classList.toggle('disabled', !next);
    this.el.setAttribute('aria-disabled', next ? 'false' : 'true');
    if (!next) {
      this.dragging = false;
      this.hideHover();
    }
    this.update(this.value);
  }

  update(value) {
    const v = clamp(Number(value) || 0, 0, 1);
    this.value = v;
    if (!this.enabled) {
      this.fill.style.height = '0%';
      this.percent.textContent = '—';
      this.iconEl.innerHTML = icon('speakerSlash', 16);
      this.el.setAttribute('aria-valuenow', '0');
      this.el.setAttribute('aria-valuetext', '—');
      return;
    }
    this.fill.style.height = `${v * 100}%`;
    this.percent.textContent = `${Math.round(v * this.maxPercent)}%`;
    this.iconEl.innerHTML = icon(v > 0 ? 'speaker' : 'speakerSlash', 16);
    this.el.setAttribute('aria-valuenow', String(v));
    this.el.setAttribute('aria-valuetext', `${Math.round(v * this.maxPercent)}%`);
  }
}

// MARK: - SeekBar

class SeekBar {
  constructor(el, stateRef) {
    this.el = el;
    this.state = stateRef;
    this.track = el.querySelector('.sb-track');
    this.fill = el.querySelector('.sb-fill');
    this.thumb = el.querySelector('.sb-thumb');
    this.arrowStart = el.querySelector('.sb-arrow-start');
    this.arrowEnd = el.querySelector('.sb-arrow-end');
    this.hoverMarker = el.querySelector('.sb-hover-marker');
    this.dragging = false;
    this.currentTime = 0;
    this.duration = 0;
    this.startOffset = 0;
    this.endOffset = 0;
    this.enabled = false;
    this.bind();
  }

  bind() {
    const track = this.track;
    const el = this.el;

    track.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 || !this.enabled || this.duration <= 0) return;
      e.preventDefault();
      el.focus();
      this.dragging = true;
      this.applyFromPointer(e, true);
      const onMove = (ev) => {
        if (!this.dragging) return;
        this.applyFromPointer(ev, true);
      };
      const onUp = (ev) => {
        this.dragging = false;
        window.removeEventListener('pointermove', onMove);
        window.removeEventListener('pointerup', onUp);
        const rect = track.getBoundingClientRect();
        if (ev.clientX >= rect.left - 8 && ev.clientX <= rect.right + 8 &&
            ev.clientY >= el.getBoundingClientRect().top && ev.clientY <= el.getBoundingClientRect().bottom) {
          const frac = this.fractionFromX(ev.clientX);
          this.applyFromPointer(ev, true);
          this.showHover(frac, ev.clientX, track.getBoundingClientRect().top);
        } else {
          this.hideHover();
        }
      };
      window.addEventListener('pointermove', onMove);
      window.addEventListener('pointerup', onUp);
    });

    el.addEventListener('pointermove', (e) => {
      if (this.dragging || !this.enabled || this.duration <= 0) return;
      const frac = this.fractionFromX(e.clientX);
      this.showHover(frac, e.clientX, track.getBoundingClientRect().top);
    });

    el.addEventListener('pointerleave', () => {
      if (!this.dragging) this.hideHover();
    });

    el.addEventListener('keydown', (e) => {
      if (!this.enabled || this.duration <= 0) return;
      if (e.key === 'ArrowLeft') {
        e.preventDefault();
        e.stopPropagation();
        this.state.seekTo(this.currentTime - 5);
      } else if (e.key === 'ArrowRight') {
        e.preventDefault();
        e.stopPropagation();
        this.state.seekTo(this.currentTime + 5);
      }
    });
  }

  fractionFromX(clientX) {
    const rect = this.track.getBoundingClientRect();
    return clamp((clientX - rect.left) / Math.max(rect.width, 1), 0, 1);
  }

  applyFromPointer(e, seek) {
    const trackRect = this.track.getBoundingClientRect();
    const frac = this.fractionFromX(e.clientX);
    const time = frac * this.duration;
    this.setVisual(time, this.duration, this.startOffset, this.endOffset, this.enabled);
    showTooltip(Format.playbackTime(time), e.clientX, trackRect.top - 6);
    if (e.clientY >= 0) {
      this.hoverMarker.style.display = 'block';
      this.hoverMarker.style.left = `${frac * 100}%`;
    }
    if (seek) this.state.seekTo(time);
  }

  showHover(frac, clientX, trackTop) {
    this.hoverMarker.style.display = 'block';
    this.hoverMarker.style.left = `${frac * 100}%`;
    showTooltip(Format.playbackTime(frac * this.duration), clientX, trackTop - 6);
  }

  hideHover() {
    this.hoverMarker.style.display = 'none';
    hideTooltip();
  }

  update(time, duration, startOffset, endOffset, enabled) {
    this.currentTime = time;
    this.duration = duration;
    this.startOffset = startOffset;
    this.endOffset = endOffset;
    this.enabled = enabled;
    if (this.dragging) return;
    this.setVisual(time, duration, startOffset, endOffset, enabled);
  }

  setVisual(time, duration, startOffset, endOffset, enabled) {
    const progress = duration > 0 ? clamp(time / duration, 0, 1) : 0;
    this.el.classList.toggle('disabled', !enabled || duration <= 0);
    this.fill.style.width = `${progress * 100}%`;
    this.thumb.style.left = `${progress * 100}%`;
    const active = enabled && duration > 0;
    if (active && startOffset > 0) {
      this.arrowStart.style.display = 'block';
      this.arrowStart.style.left = `${clamp(startOffset / duration, 0, 1) * 100}%`;
    } else {
      this.arrowStart.style.display = 'none';
    }
    if (active && endOffset > 0) {
      this.arrowEnd.style.display = 'block';
      this.arrowEnd.style.left = `${clamp(1 - endOffset / duration, 0, 1) * 100}%`;
    } else {
      this.arrowEnd.style.display = 'none';
    }
    this.el.setAttribute('aria-valuemin', '0');
    this.el.setAttribute('aria-valuemax', String(Math.max(duration, 0.01)));
    this.el.setAttribute('aria-valuenow', String(clamp(time, 0, Math.max(duration, 0.01))));
    this.el.setAttribute('aria-valuetext', Format.playbackTime(time));
  }
}

// MARK: - Статические элементы

const playlistListEl = $('playlist-list');
const playlistNameInput = $('playlist-name');
const playlistMetaEl = $('playlist-meta');
const currentTrackInfoEl = $('current-track-info');
const searchInput = $('search-input');
const btnClearSearch = $('btn-clear-search');
const footerLeftEl = $('footer-left');
const statusSectionEl = $('status-section');
const ttHeaderEl = $('tt-header');
const ttBodyEl = $('tt-body');
const tableScrollEl = $('table-scroll');
const emptyStateEl = $('empty-state');
const dropIndicatorEl = $('drop-indicator');
const modalRootEl = $('modal-root');
const contextMenuEl = $('context-menu');
const timeCurrentEl = $('time-current');
const timeDurationEl = $('time-duration');

let lastRenameToken = 0;
let lastSearchFocusToken = 0;
let lastTableFocusToken = 0;
let lastTableSignature = '';
let selectionAnchorID = null;
let modalTrackID = null;
let renderScheduled = false;
let volumePad = null;
let individualVolumePad = null;
let seekBar = null;
let splitterDragging = false;

// MARK: - Инициализация значков

function initStaticIcons() {
  $('btn-add-playlist').innerHTML = icon('plus', 16);
  $('btn-settings').innerHTML = icon('gear', 15);
  $('btn-prev').innerHTML = icon('backward', 19);
  $('btn-stop').innerHTML = icon('stop', 13);
  $('btn-next').innerHTML = icon('forward', 19);
  $('volume-header-icon').innerHTML = icon('sliders', 12);
  $('btn-vol-down').innerHTML = icon('minus', 16);
  $('btn-vol-up').innerHTML = icon('plus', 16);
  $('btn-play-next').innerHTML = icon('forwardEnd', 16);
  $('btn-shuffle').innerHTML = icon('shuffle', 16);
  $('btn-add-files').innerHTML = `${icon('plus', 14)}<span>Добавить</span>`;
  $('btn-remove-selected').innerHTML = icon('minus', 16);
  $('btn-comment').innerHTML = icon('comment', 15);
  $('btn-edit-tag').innerHTML = icon('tag', 15);
  $('search-icon').innerHTML = icon('search', 13);
  $('btn-clear-search').innerHTML = icon('xCircle', 13);
  $('btn-sort-menu').innerHTML = icon('sort', 15);
  $('btn-columns-menu').innerHTML = icon('table', 15);
  $('empty-icon').innerHTML = icon('musicList', 40);
}

// MARK: - Фокус и таблица

function focusTable() {
  try {
    tableScrollEl.focus({ preventScroll: true });
  } catch (_) { /* ignore */ }
}

function focusTableAndScroll(focusTrackID = null) {
  focusTable();
  let selected = null;
  if (focusTrackID) {
    selected = ttBodyEl.querySelector(`.tt-row[data-id="${CSS.escape(focusTrackID)}"]`);
  }
  if (!selected) selected = ttBodyEl.querySelector('.tt-row.selected');
  if (selected) {
    try { selected.scrollIntoView({ block: 'nearest', inline: 'nearest' }); } catch (_) { /* ignore */ }
  }
}

function handleFocusTokens() {
  if (state.renameToken !== lastRenameToken) {
    lastRenameToken = state.renameToken;
    playlistNameInput.focus();
    playlistNameInput.select();
  }
  if (state.searchFocusToken !== lastSearchFocusToken) {
    lastSearchFocusToken = state.searchFocusToken;
    searchInput.focus();
    const len = searchInput.value.length;
    try { searchInput.setSelectionRange(len, len); } catch (_) { /* ignore */ }
  }
  if (state.tableFocusToken !== lastTableFocusToken) {
    lastTableFocusToken = state.tableFocusToken;
    const focusTrackID = state.tableFocusTrackID;
    requestAnimationFrame(() => focusTableAndScroll(focusTrackID));
  }
}

// MARK: - Левая панель

function renderPlaylists() {
  playlistListEl.innerHTML = '';
  for (const playlist of state.playlists) {
    const row = document.createElement('div');
    row.className = 'playlist-row' + (playlist.id === state.currentPlaylistID ? ' current' : '');
    row.dataset.id = playlist.id;

    const iconSpan = document.createElement('span');
    iconSpan.className = 'playlist-icon';
    iconSpan.innerHTML = icon(playlist.id === state.currentPlaylistID ? 'musicList' : 'list', 12);

    const nameSpan = document.createElement('span');
    nameSpan.className = 'playlist-name';
    nameSpan.textContent = playlist.name;

    const countSpan = document.createElement('span');
    countSpan.className = 'playlist-count';
    countSpan.textContent = String(playlist.tracks.length);

    row.append(iconSpan, nameSpan, countSpan);

    row.addEventListener('click', () => state.selectPlaylist(playlist.id));
    row.addEventListener('contextmenu', (e) => {
      e.preventDefault();
      e.stopPropagation();
      showPlaylistMenu(playlist.id, e.clientX, e.clientY);
    });

    row.addEventListener('dragover', (e) => {
      if (e.dataTransfer && e.dataTransfer.types && Array.from(e.dataTransfer.types).includes('Files')) {
        e.preventDefault();
        e.dataTransfer.dropEffect = 'copy';
        row.classList.add('drop-target');
      }
    });
    row.addEventListener('dragleave', () => row.classList.remove('drop-target'));
    row.addEventListener('drop', (e) => {
      row.classList.remove('drop-target');
      if (!e.dataTransfer || !e.dataTransfer.files || !e.dataTransfer.files.length) return;
      e.preventDefault();
      e.stopPropagation();
      const paths = Array.from(e.dataTransfer.files).map((f) => api.getPathForFile(f)).filter(Boolean);
      if (paths.length) state.importFiles(paths, null, playlist.id);
    });

    playlistListEl.appendChild(row);
  }
}

function renderName() {
  if (document.activeElement !== playlistNameInput) {
    playlistNameInput.value = state.currentPlaylist ? state.currentPlaylist.name : '';
  }
  const playlist = state.currentPlaylist;
  const count = playlist ? playlist.tracks.length : 0;
  const duration = playlist ? playlist.tracks.reduce((sum, t) => sum + (Number(t.duration) || 0), 0) : 0;
  playlistMetaEl.textContent = `${count} треков · ${Format.totalDuration(duration)}`;
}

function renderCurrentTrack() {
  currentTrackInfoEl.innerHTML = '';
  const track = state.currentTrack;
  if (!track) {
    const empty = document.createElement('div');
    empty.className = 'current-track-empty';
    empty.textContent = 'Ничего не играет';
    currentTrackInfoEl.appendChild(empty);
    return;
  }
  const title = document.createElement('div');
  title.className = 'current-track-title';
  title.textContent = track.title;
  const artist = document.createElement('div');
  artist.className = 'current-track-artist';
  artist.textContent = track.artist || '—';
  currentTrackInfoEl.append(title, artist);
  const cleanComment = sanitizeComment(track.comment || '');
  if (cleanComment) {
    const comment = document.createElement('div');
    comment.className = 'current-track-comment';
    comment.textContent = cleanComment;
    currentTrackInfoEl.appendChild(comment);
  }
}

function renderTransport() {
  const selected = state.selectedTrack;
  const selectedDifferent = !!(selected && selected.id !== state.currentTrackID);
  const playing = state.player.isPlaying && !selectedDifferent;
  const playBtn = $('btn-play');
  playBtn.innerHTML = icon(playing ? 'pause' : 'play', 24);
  const playKey = state.hotkeys.playPause ? hotkeyDisplay(state.hotkeys.playPause) : 'Space';
  const hasTrack = !!state.player.hasTrack;
  playBtn.title = playing
    ? `Пауза (${playKey})`
    : (selectedDifferent
      ? `Запустить выделенный трек (${playKey})`
      : (hasTrack ? `Продолжить (${playKey})` : `Плей (${playKey})`));
  playBtn.setAttribute('aria-label', playing
    ? 'Пауза'
    : (selectedDifferent ? 'Запустить выделенный трек' : (hasTrack ? 'Продолжить' : 'Плей')));

  const stopKey = state.hotkeys.stop ? hotkeyDisplay(state.hotkeys.stop) : 'S';
  $('btn-stop').title = `Остановить трек (${stopKey})`;
  const prevKey = state.hotkeys.previousTrack ? ` (${hotkeyDisplay(state.hotkeys.previousTrack)})` : '';
  const nextKey = state.hotkeys.nextTrack ? ` (${hotkeyDisplay(state.hotkeys.nextTrack)})` : '';
  $('btn-prev').title = `Предыдущий${prevKey}`;
  $('btn-next').title = `Следующий${nextKey}`;
}

function renderPlayerOptions() {
  const stop = $('stop-after-current-checkbox');
  if (stop) stop.checked = !!state.stopAfterCurrentEnabled;
  const next = $('select-next-on-play-checkbox');
  if (next) next.checked = !!state.selectNextOnPlayEnabled;
}

function renderStopFade() {
  const slider = $('stop-fade-slider');
  const value = Math.round((Number(state.stopFadeIntensity) || 0) * 10) / 10;
  if (slider && document.activeElement !== slider) {
    slider.value = String(value);
  }
  const label = $('stop-fade-value');
  if (label) label.textContent = `${value.toFixed(1)} с`;
  if (slider) {
    slider.title = 'Затухание при остановке: 0 — без затухания, 1 — 1 с, 2 — 2 с, ..., 5 — 5 с. Общее для всех треков';
    slider.setAttribute('aria-valuetext', `${value.toFixed(1)} с`);
  }
}

function renderOffsets() {
  const target = state.individualVolumeTrack;
  const enabled = target != null;
  const noiseEnabled = target ? !!target.noiseReduction : false;
  const noisePercent = Math.round(((target ? target.noiseReductionIntensity : 0.5) || 0) * 100);

  const checkbox = $('noise-checkbox');
  checkbox.checked = noiseEnabled;
  checkbox.disabled = !enabled;
  const noiseLabel = $('noise-check-label');
  noiseLabel.classList.toggle('disabled', !enabled);
  noiseLabel.title = target
    ? `Фильтрация шипения для «${target.title}»`
    : 'Выберите трек, чтобы включить фильтрацию шипения';

  const startField = $('start-offset-field');
  const endField = $('end-offset-field');
  const offsetHelp = 'Отступ в секундах, можно с точностью до 0,001 с';
  for (const [field, value, desc] of [
    [startField, target ? target.startOffset : null, `Отступ с начала трека «${target ? target.title : ''}»`],
    [endField, target ? target.endOffset : null, `Отступ в конце трека «${target ? target.title : ''}»`],
  ]) {
    if (document.activeElement !== field) {
      field.value = value == null ? '' : Format.seconds(value);
    }
    field.disabled = !enabled;
    field.placeholder = enabled ? '0' : '—';
    field.title = enabled ? `${desc}. ${offsetHelp}` : 'Выберите трек, чтобы задать отступы воспроизведения';
  }

  const slider = $('noise-slider');
  if (document.activeElement !== slider) slider.value = String(noisePercent);
  slider.disabled = !noiseEnabled;
  slider.title = noiseEnabled
    ? `Интенсивность шумодава: ${noisePercent}%`
    : 'Сначала включите «убрать шум»';
  $('noise-row').classList.toggle('disabled', !noiseEnabled);
  $('noise-percent').textContent = `${noisePercent}%`;
  $('noise-row').title = enabled
    ? `Шумодав трека «${target.title}»`
    : 'Выберите трек, чтобы настроить шумодав';

  const fadeInEnabled = target ? !!target.fadeIn : false;
  const fadeOutEnabled = target ? (target.fadeOut == null ? true : !!target.fadeOut) : true;
  const fadeIn = $('fade-in-checkbox');
  const fadeOut = $('fade-out-checkbox');
  fadeIn.checked = fadeInEnabled;
  fadeIn.disabled = !enabled;
  fadeIn.title = 'Плавное нарастание громкости в начале трека';
  fadeOut.checked = fadeOutEnabled;
  fadeOut.disabled = !enabled;
  fadeOut.title = 'Плавное затухание перед отступом в конце трека';
  $('fade-row').classList.toggle('disabled', !enabled);
  const trackParams = $('track-params');
  if (trackParams) {
    trackParams.title = target
      ? `Отступы трека «${target.title}»: с начала ${Format.seconds(target.startOffset)} с, в конце ${Format.seconds(target.endOffset)} с (до 0,001 с)`
      : 'Выберите трек, чтобы задать отступы воспроизведения';
  }

  const repeatCheckbox = $('repeat-until-stop-checkbox');
  if (repeatCheckbox) {
    repeatCheckbox.checked = target ? !!target.repeatUntilStop : false;
    repeatCheckbox.disabled = !enabled;
    repeatCheckbox.title = target
      ? `Повторять трек «${target.title}» по кругу, пока его не остановят`
      : 'Выберите трек, чтобы включить повтор до стопа';
  }
  const repeatLabel = $('repeat-until-label');
  if (repeatLabel) repeatLabel.classList.toggle('disabled', !enabled);

  const individualField = $('individual-volume-field');
  const percent = target ? Math.round(target.gain * 100) : null;
  if (document.activeElement !== individualField) {
    individualField.value = percent == null ? '' : String(percent);
  }
  individualField.disabled = !enabled;
  individualField.placeholder = enabled ? '100' : '—';
  individualField.title = target
    ? `Громкость трека «${target.title}» (0–500%)`
    : 'Выберите трек, чтобы задать индивидуальную громкость';
}

function renderVolume() {
  const vol = state.volume;
  $('mute-badge').classList.toggle('hidden', vol !== 0);

  const muteBtn = $('btn-mute');
  const muted = vol === 0;
  muteBtn.innerHTML = icon(muted ? 'speakerSlash' : 'speaker', 16);
  muteBtn.title = muted ? 'Включить звук (M)' : 'Без звука (M)';
  muteBtn.classList.toggle('orange', muted);

  volumePad.update(vol);

  if (individualVolumePad) {
    const target = state.individualVolumeTrack;
    const enabled = target != null;
    individualVolumePad.setEnabled(enabled);
    individualVolumePad.update(enabled ? clamp((Number(target.gain) || 0) / 5, 0, 1) : 0);
    individualVolumePad.el.title = target
      ? `Громкость трека «${target.title}» (0–500%) — клик, трекпад или перетаскивание`
      : 'Выберите трек, чтобы задать индивидуальную громкость';
  }

  for (const btn of document.querySelectorAll('.speed-btn')) {
    const rate = Number(btn.dataset.rate);
    const active = Math.abs(state.player.playbackRate - rate) < 0.001;
    btn.classList.toggle('accent', active);
    const titleText = btn.textContent;
    btn.title = active
      ? `Скорость ${titleText} — нажмите для обычной`
      : `Скорость воспроизведения ${titleText}`;
  }
}

function renderRepeat() {
  const repeatBtn = $('btn-repeat');
  const mode = state.repeatMode;
  repeatBtn.innerHTML = icon(mode === 'one' ? 'repeat1' : 'repeat', 16);
  repeatBtn.classList.toggle('accent', mode !== 'off');
  let repeatHelp;
  if (mode === 'off') repeatHelp = 'Повтор: выключен';
  else if (mode === 'all') repeatHelp = 'Повтор плейлиста (нажмите для повтора одного трека)';
  else repeatHelp = 'Повтор одного трека (нажмите, чтобы выключить)';
  repeatBtn.title = repeatHelp;
  repeatBtn.setAttribute('aria-valuetext', mode === 'off' ? 'выключен' : (mode === 'all' ? 'плейлист' : 'один трек'));

  const playNextBtn = $('btn-play-next');
  playNextBtn.classList.toggle('accent', state.playNextEnabled);
  playNextBtn.title = state.playNextEnabled
    ? 'Играть следующий: включено (нажмите, чтобы играть по одному)'
    : 'Играть следующий: выключено (треки играют по одному)';

  const shuffleBtn = $('btn-shuffle');
  shuffleBtn.classList.toggle('accent', state.shuffle);
  const shuffleKey = state.hotkeys.shuffle ? ` (${hotkeyDisplay(state.hotkeys.shuffle)})` : '';
  shuffleBtn.title = (state.shuffle ? 'Перемешивание включено' : 'Перемешать') + shuffleKey;
}

function renderStatus() {
  statusSectionEl.innerHTML = '';
  if (state.importState) {
    const { total, done } = state.importState;
    const bar = document.createElement('div');
    bar.className = 'import-progress';
    const fill = document.createElement('div');
    fill.className = 'import-progress-fill';
    fill.style.width = `${clamp((done / Math.max(total, 1)) * 100, 0, 100)}%`;
    bar.appendChild(fill);
    const label = document.createElement('div');
    label.textContent = `Импорт ${done} из ${total}`;
    statusSectionEl.append(bar, label);
    statusSectionEl.classList.remove('tertiary');
    return;
  }
  if (state.status) {
    statusSectionEl.textContent = state.status;
    statusSectionEl.classList.remove('tertiary');
  } else {
    const playDisplay = state.hotkeys.playPause ? hotkeyDisplay(state.hotkeys.playPause) : 'Space';
    const playLabel = playDisplay === 'Space' ? 'Пробел' : playDisplay;
    const stopLabel = state.hotkeys.stop ? hotkeyDisplay(state.hotkeys.stop) : 'S';
    const renameLabel = state.hotkeys.renamePlaylist ? hotkeyDisplay(state.hotkeys.renamePlaylist) : 'Ctrl+R';
    statusSectionEl.textContent = `${playLabel} — пауза / продолжить · ${stopLabel} — остановить трек · ${renameLabel} — имя · Ctrl+, — настройки`;
    statusSectionEl.classList.add('tertiary');
  }
}

// MARK: - Правая панель

function renderToolbar() {
  if (document.activeElement !== searchInput) {
    searchInput.value = state.search;
  }
  btnClearSearch.classList.toggle('hidden', !state.search);

  const hasSelection = state.selection.size > 0;
  $('btn-remove-selected').disabled = !hasSelection;
  $('btn-comment').disabled = !hasSelection;
  $('btn-edit-tag').disabled = !hasSelection;

  const mode = GROUP_MODES.find((g) => g.id === state.groupMode) || GROUP_MODES[0];
  const label = mode.id === 'none' ? 'Группировка' : mode.title;
  const groupBtn = $('btn-group-menu');
  groupBtn.innerHTML = `${icon('group', 14)}<span class="menu-label"></span>`;
  groupBtn.querySelector('.menu-label').textContent = label;
  groupBtn.title = 'Группировка списка';

  const sortBtn = $('btn-sort-menu');
  const activeSort = state.sortColumn ? COLUMN_BY_ID[state.sortColumn] : null;
  sortBtn.classList.toggle('accent', !!activeSort);
  sortBtn.title = activeSort
    ? `Сортировка: ${activeSort.title} ${state.sortAscending ? '↑' : '↓'} (клик по заголовку меняет направление)`
    : 'Сортировка списка (или клик по заголовку столбца)';
}

function renderFooter() {
  const playlist = state.currentPlaylist;
  const count = playlist ? playlist.tracks.length : 0;
  const duration = playlist ? playlist.tracks.reduce((sum, t) => sum + (Number(t.duration) || 0), 0) : 0;
  let text = `${count} треков · ${Format.totalDuration(duration)}`;
  if (state.selection.size > 0) text += ` · Выбрано: ${state.selection.size}`;
  footerLeftEl.textContent = text;
}

// MARK: - Таблица

function computeTableSignature() {
  const parts = [
    state.currentPlaylistID,
    state.search,
    state.groupMode,
    [...state.collapsedGroups].sort().join(','),
    state.sortColumn || '',
    state.sortAscending ? '1' : '0',
    state.currentTrackID,
    state.orderedVisibleColumns.join(','),
    JSON.stringify(state.columnWidths),
    state.selection.size,
    [...state.selection].sort().join(','),
  ];
  const playlist = state.currentPlaylist;
  if (!playlist) return parts.join('\u0001');
  parts.push(playlist.tracks.length);
  for (const t of playlist.tracks) {
    parts.push(
      t.id, t.title, t.artist, t.album, t.genre, t.year, t.trackNumber,
      t.format, t.duration, t.bitrate, t.sampleRate, t.fileSize, t.dateAdded,
      t.playCount, t.lastPlayed || '', sanitizeComment(t.comment || ''),
      t.startOffset || 0, t.endOffset || 0, t.gain == null ? 1 : t.gain,
      t.fadeIn ? 1 : 0, t.fadeOut === false ? 0 : 1,
      t.noiseReduction ? 1 : 0, t.noiseReductionIntensity == null ? 0.5 : t.noiseReductionIntensity,
      t.fileName, t.path
    );
  }
  return parts.join('\u0001');
}

function renderTable(force = false) {
  const signature = computeTableSignature();
  if (!force && signature === lastTableSignature) return;
  lastTableSignature = signature;

  const cols = state.orderedVisibleColumns;
  const playlist = state.currentPlaylist;
  const tracks = playlist ? playlist.tracks : [];
  const rows = state.rows();

  // Заголовок
  ttHeaderEl.innerHTML = '';
  for (const id of cols) {
    const spec = COLUMN_BY_ID[id];
    if (!spec) continue;
    const cell = document.createElement('div');
    cell.className = `tt-header-cell align-${spec.align}`;
    cell.dataset.col = id;
    cell.style.width = `${state.columnWidths[id] ?? spec.width}px`;
    cell.classList.add('sortable');
    cell.textContent = spec.title;
    const isSorted = state.sortColumn === id;
    if (isSorted) {
      cell.classList.add('sorted');
      const arrow = document.createElement('span');
      arrow.className = 'sort-arrow';
      arrow.textContent = state.sortAscending ? '▲' : '▼';
      cell.appendChild(arrow);
    }
    cell.setAttribute('aria-sort',
      isSorted ? (state.sortAscending ? 'ascending' : 'descending') : 'none');
    cell.addEventListener('click', (e) => {
      if (e.target.closest('.resizer')) return;
      state.toggleSort(id);
    });
    cell.draggable = true;

    const resizer = document.createElement('span');
    resizer.className = 'resizer';
    resizer.addEventListener('pointerdown', (e) => {
      if (e.button !== 0) return;
      e.preventDefault();
      e.stopPropagation();
      const startX = e.clientX;
      const startWidth = state.columnWidths[id] ?? spec.width;
      document.body.style.cursor = 'col-resize';
      const onMove = (ev) => {
        const width = Math.max(50, startWidth + (ev.clientX - startX));
        state.setColumnWidth(id, width);
        applyColumnWidth(id, width);
        if (id === 'comment') updateRowHeights();
      };
      const onUp = () => {
        window.removeEventListener('pointermove', onMove);
        window.removeEventListener('pointerup', onUp);
        document.body.style.cursor = '';
        state.scheduleSave();
      };
      window.addEventListener('pointermove', onMove);
      window.addEventListener('pointerup', onUp);
    });
    cell.appendChild(resizer);

    cell.addEventListener('dragstart', (e) => {
      if (e.target === resizer) { e.preventDefault(); return; }
      e.dataTransfer.setData('application/x-theatramp-column', id);
      e.dataTransfer.effectAllowed = 'move';
      cell.classList.add('col-dragging');
    });
    cell.addEventListener('dragend', () => {
      cell.classList.remove('col-dragging');
      for (const c of ttHeaderEl.querySelectorAll('.col-drag-over')) c.classList.remove('col-drag-over');
    });
    cell.addEventListener('dragover', (e) => {
      if (!e.dataTransfer || !Array.from(e.dataTransfer.types || []).includes('application/x-theatramp-column')) return;
      e.preventDefault();
      e.dataTransfer.dropEffect = 'move';
      cell.classList.add('col-drag-over');
    });
    cell.addEventListener('dragleave', () => cell.classList.remove('col-drag-over'));
    cell.addEventListener('drop', (e) => {
      cell.classList.remove('col-drag-over');
      const dragged = e.dataTransfer.getData('application/x-theatramp-column');
      if (!dragged || dragged === id) return;
      e.preventDefault();
      const order = state.orderedVisibleColumns.filter((c) => c !== dragged);
      const targetIdx = order.indexOf(id);
      if (targetIdx < 0) return;
      const rect = cell.getBoundingClientRect();
      const after = e.clientX > rect.left + rect.width / 2;
      order.splice(targetIdx + (after ? 1 : 0), 0, dragged);
      state.setColumnOrder(order);
    });
    cell.addEventListener('contextmenu', (e) => {
      e.preventDefault();
      e.stopPropagation();
      openColumnsMenu(e.clientX, e.clientY);
    });

    ttHeaderEl.appendChild(cell);
  }

  // Строки
  ttBodyEl.innerHTML = '';
  const frag = document.createDocumentFragment();
  rows.forEach((row, rowIndex) => {
    if (row.type === 'group') {
      const group = document.createElement('div');
      group.className = 'tt-group' + (state.collapsedGroups.has(row.key) && !state.search.trim() ? ' collapsed' : '');
      group.dataset.key = row.key;
      const chev = document.createElement('span');
      chev.className = 'group-chevron';
      chev.innerHTML = icon('chevronDown', 12);
      const text = document.createElement('span');
      text.className = 'tt-group-text';
      text.textContent = `${row.title}    ·    ${row.count}`;
      group.append(chev, text);
      frag.appendChild(group);
      return;
    }
    const track = tracks[row.index];
    if (!track) return;
    const isSelected = state.selection.has(track.id);
    const isCurrent = track.id === state.currentTrackID;
    const tr = document.createElement('div');
    tr.className = 'tt-row' + (isSelected ? ' selected' : '') + (isCurrent ? ' current' : '');
    tr.dataset.id = track.id;
    tr.dataset.index = String(row.index);
    tr.dataset.row = String(rowIndex);
    tr.draggable = true;
    tr.style.height = `${rowHeightForTrack(track, cols)}px`;

    for (const colId of cols) {
      const spec = COLUMN_BY_ID[colId];
      if (!spec) continue;
      const td = document.createElement('div');
      td.className = `tt-cell align-${spec.align}` + ((colId === 'path' || colId === 'comment') ? ' secondary-col' : '');
      td.dataset.col = colId;
      td.style.width = `${state.columnWidths[colId] ?? spec.width}px`;
      if (colId === 'comment') {
        const clean = sanitizeComment(track.comment || '');
        td.title = clean;
        if (clean) {
          const overlay = document.createElement('div');
          overlay.className = 'comment-overlay';
          const cIcon = document.createElement('span');
          cIcon.className = 'comment-icon';
          cIcon.textContent = '💬';
          const cText = document.createElement('span');
          cText.className = 'comment-text';
          cText.textContent = clean;
          overlay.append(cIcon, cText);
          td.appendChild(overlay);
        }
      } else {
        const span = document.createElement('span');
        span.className = 'cell-text';
        span.textContent = displayValue(track, colId);
        td.appendChild(span);
        if (colId === 'path') td.title = track.path;
      }
      tr.appendChild(td);
    }

    tr.addEventListener('dragstart', (e) => {
      const ids = state.selection.has(track.id) && state.selection.size > 0
        ? [...state.selection]
        : [track.id];
      e.dataTransfer.setData('application/x-theatramp-track', JSON.stringify(ids));
      e.dataTransfer.effectAllowed = 'move';
      tr.classList.add('dragging');
    });
    tr.addEventListener('dragend', () => {
      tr.classList.remove('dragging');
      hideDropIndicator();
    });

    frag.appendChild(tr);
  });
  ttBodyEl.appendChild(frag);

  emptyStateEl.classList.toggle('hidden', tracks.length > 0);
}

function applyColumnWidth(colId, width) {
  for (const el of ttHeaderEl.querySelectorAll(`[data-col="${CSS.escape(colId)}"]`)) {
    el.style.width = `${width}px`;
  }
  for (const el of ttBodyEl.querySelectorAll(`[data-col="${CSS.escape(colId)}"]`)) {
    el.style.width = `${width}px`;
  }
}

function updateRowHeights() {
  const cols = state.orderedVisibleColumns;
  const playlist = state.currentPlaylist;
  if (!playlist) return;
  for (const el of ttBodyEl.querySelectorAll('.tt-row')) {
    const index = Number(el.dataset.index);
    const track = playlist.tracks[index];
    if (!track) continue;
    el.style.height = `${rowHeightForTrack(track, cols)}px`;
  }
}

function hideDropIndicator() {
  dropIndicatorEl.style.display = 'none';
}

function computeDropInsertion(clientY) {
  const items = Array.from(ttBodyEl.children);
  const scrollRect = tableScrollEl.getBoundingClientRect();
  const toContentTop = (clientTop) => clientTop - scrollRect.top + tableScrollEl.scrollTop;
  if (!items.length) {
    const headerBottom = toContentTop(ttHeaderEl.getBoundingClientRect().bottom);
    return { index: 0, top: headerBottom };
  }
  for (let i = 0; i < items.length; i++) {
    const rect = items[i].getBoundingClientRect();
    if (clientY < rect.top + rect.height / 2) {
      return { index: i, top: toContentTop(rect.top) };
    }
  }
  const last = items[items.length - 1].getBoundingClientRect();
  return { index: items.length, top: toContentTop(last.bottom) };
}

function setupTableEvents() {
  ttBodyEl.addEventListener('click', (e) => {
    const group = e.target.closest('.tt-group');
    if (group) {
      state.toggleGroup(group.dataset.key);
      return;
    }
    const row = e.target.closest('.tt-row');
    if (!row) return;
    const id = row.dataset.id;
    if (e.shiftKey && selectionAnchorID) {
      const playlist = state.currentPlaylist;
      if (!playlist) return;
      const visibleIDs = state.rows()
        .filter((r) => r.type === 'track' && r.index < playlist.tracks.length)
        .map((r) => playlist.tracks[r.index].id);
      const a = visibleIDs.indexOf(selectionAnchorID);
      const b = visibleIDs.indexOf(id);
      if (a >= 0 && b >= 0) {
        const [lo, hi] = a <= b ? [a, b] : [b, a];
        state.selection = new Set(visibleIDs.slice(lo, hi + 1));
      } else {
        state.selection = new Set([id]);
        selectionAnchorID = id;
      }
    } else if (e.ctrlKey || e.metaKey) {
      const next = new Set(state.selection);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      state.selection = next;
      selectionAnchorID = id;
    } else {
      state.selection = new Set([id]);
      selectionAnchorID = id;
    }
    state.notify();
  });

  ttBodyEl.addEventListener('dblclick', (e) => {
    const row = e.target.closest('.tt-row');
    if (!row) return;
    const playlist = state.currentPlaylist;
    if (!playlist) return;
    const track = playlist.tracks[Number(row.dataset.index)];
    if (!track) return;
    if (e.target.closest('.tt-cell[data-col="comment"]')) {
      state.openCommentEditorForTrack(track);
      return;
    }
    state.play(track);
  });

  ttBodyEl.addEventListener('contextmenu', (e) => {
    const row = e.target.closest('.tt-row');
    if (!row) return;
    e.preventDefault();
    e.stopPropagation();
    const id = row.dataset.id;
    if (!state.selection.has(id)) {
      state.selection = new Set([id]);
      selectionAnchorID = id;
      state.notify();
    }
    const playlist = state.currentPlaylist;
    const track = playlist ? playlist.tracks[Number(row.dataset.index)] : null;
    if (track) showTrackMenu(track, e.clientX, e.clientY);
  });

  // Перетаскивание файлов и строк
  const hasFiles = (e) => e.dataTransfer && Array.from(e.dataTransfer.types || []).includes('Files');
  const hasTrack = (e) => e.dataTransfer && Array.from(e.dataTransfer.types || []).includes('application/x-theatramp-track');

  tableScrollEl.addEventListener('dragover', (e) => {
    if (!hasFiles(e) && !hasTrack(e)) return;
    e.preventDefault();
    e.dataTransfer.dropEffect = hasFiles(e) ? 'copy' : 'move';
    const { index, top } = computeDropInsertion(e.clientY);
    dropIndicatorEl.style.display = 'block';
    dropIndicatorEl.style.top = `${top - 1}px`;
    dropIndicatorEl.dataset.index = String(index);
  });

  tableScrollEl.addEventListener('dragleave', (e) => {
    if (!tableScrollEl.contains(e.relatedTarget)) {
      hideDropIndicator();
    }
  });

  tableScrollEl.addEventListener('drop', (e) => {
    if (!hasFiles(e) && !hasTrack(e)) return;
    e.preventDefault();
    e.stopPropagation();
    const { index } = computeDropInsertion(e.clientY);
    hideDropIndicator();
    const rows = state.rows();
    const target = state.playlistIndexForDisplayRow(index, rows);
    if (hasTrack(e)) {
      let ids = [];
      try { ids = JSON.parse(e.dataTransfer.getData('application/x-theatramp-track') || '[]'); } catch (_) { ids = []; }
      if (Array.isArray(ids) && ids.length) {
        state.moveTracks(new Set(ids), target);
        return;
      }
    }
    if (hasFiles(e)) {
      const paths = Array.from(e.dataTransfer.files || []).map((f) => api.getPathForFile(f)).filter(Boolean);
      if (paths.length) state.importFiles(paths, target);
    }
  });
}

// MARK: - Время и прогресс

function renderTimeControls() {
  const player = state.player;
  timeCurrentEl.textContent = Format.playbackTime(player.currentTime);
  timeDurationEl.textContent = Format.playbackTime(player.duration);
  seekBar.update(player.currentTime, player.duration, player.startOffset, player.endOffset, player.hasTrack);
}

function renderTime() {
  renderTimeControls();
}

// MARK: - Модальные окна (комментарий и подтверждение удаления)

let commentTextarea = null;
let commentTrackID = null;
let commentLinesBadge = null;
let deleteModalKey = null;

function clearModalRoot() {
  if (modalRootEl.firstChild) modalRootEl.innerHTML = '';
  commentTextarea = null;
  commentTrackID = null;
  commentLinesBadge = null;
  deleteModalKey = null;
}

function lineCountOf(text) {
  return Math.max(1, String(text || '').split('\n').length);
}

function renderDeleteModal() {
  const request = state.deleteTracksRequest;
  if (!request) return;
  const key = [
    request.playlistID,
    [...request.trackIDs].sort().join(','),
    request.titles.join('\u0001'),
  ].join('|');
  if (deleteModalKey === key && modalRootEl.querySelector('.confirm-modal')) return;
  clearModalRoot();
  deleteModalKey = key;

  const backdrop = document.createElement('div');
  backdrop.className = 'modal-backdrop';
  backdrop.addEventListener('mousedown', (e) => {
    if (e.target === backdrop) state.cancelDeleteTracks();
  });

  const modal = document.createElement('div');
  modal.className = 'confirm-modal';

  const title = document.createElement('div');
  title.className = 'confirm-title';
  title.textContent = 'Удалить треки?';

  const message = document.createElement('div');
  message.className = 'confirm-message';
  message.textContent = deleteConfirmationMessage(request);

  const footer = document.createElement('div');
  footer.className = 'modal-footer';
  const spacer = document.createElement('span');
  spacer.className = 'spacer';
  const cancelBtn = document.createElement('button');
  cancelBtn.className = 'btn';
  cancelBtn.textContent = 'Отмена';
  cancelBtn.addEventListener('click', () => state.cancelDeleteTracks());
  const deleteBtn = document.createElement('button');
  deleteBtn.className = 'btn danger';
  deleteBtn.textContent = 'Удалить';
  deleteBtn.addEventListener('click', () => state.confirmDeleteTracks());
  footer.append(spacer, cancelBtn, deleteBtn);

  modal.append(title, message, footer);
  backdrop.appendChild(modal);
  modalRootEl.appendChild(backdrop);
  requestAnimationFrame(() => {
    try { deleteBtn.focus(); } catch (_) { /* ignore */ }
  });
}

function renderCommentModal() {
  const track = state.commentEditorTrack;
  if (!track) return;
  if (commentTrackID === track.id && modalRootEl.querySelector('.comment-modal')) return;
  if (commentTrackID !== null || deleteModalKey !== null) clearModalRoot();
  commentTrackID = track.id;

  const backdrop = document.createElement('div');
  backdrop.className = 'modal-backdrop';
  const modal = document.createElement('div');
  modal.className = 'comment-modal';

  const header = document.createElement('div');
  header.className = 'modal-header';
  const hIcon = document.createElement('span');
  hIcon.className = 'modal-header-icon';
  hIcon.innerHTML = icon('comment', 16);
  const hText = document.createElement('div');
  hText.className = 'modal-header-text';
  const title = document.createElement('div');
  title.className = 'modal-title';
  title.textContent = track.title;
  const artist = document.createElement('div');
  artist.className = 'modal-artist';
  artist.textContent = track.artist || '—';
  hText.append(title, artist);
  const lines = document.createElement('div');
  lines.className = 'comment-lines';
  commentLinesBadge = lines;
  header.append(hIcon, hText, lines);

  const textarea = document.createElement('textarea');
  textarea.className = 'comment-textarea';
  textarea.value = track.comment || '';
  textarea.spellcheck = false;
  textarea.placeholder = 'Введите комментарий. Можно использовать несколько строк…';
  textarea.setAttribute('aria-label', 'Комментарий');
  lines.textContent = `Строк: ${lineCountOf(textarea.value)}`;
  textarea.addEventListener('input', () => {
    lines.textContent = `Строк: ${lineCountOf(textarea.value)}`;
  });
  commentTextarea = textarea;

  const footer = document.createElement('div');
  footer.className = 'modal-footer';
  const note = document.createElement('div');
  note.className = 'modal-note';
  note.textContent = 'Многострочный комментарий · Ctrl+Enter — сохранить';
  const cancelBtn = document.createElement('button');
  cancelBtn.className = 'btn';
  cancelBtn.textContent = 'Отмена';
  cancelBtn.addEventListener('click', cancelCommentEditor);
  const saveBtn = document.createElement('button');
  saveBtn.className = 'btn primary';
  saveBtn.textContent = 'Сохранить';
  saveBtn.addEventListener('click', saveCommentEditor);
  footer.append(note, cancelBtn, saveBtn);

  modal.append(header, textarea, footer);
  backdrop.appendChild(modal);
  modalRootEl.appendChild(backdrop);

  requestAnimationFrame(() => {
    try { textarea.focus(); } catch (_) { /* ignore */ }
  });
}

function renderModals() {
  if (state.deleteTracksRequest) {
    renderDeleteModal();
    return;
  }
  if (!state.commentEditorTrack) {
    if (commentTrackID !== null || deleteModalKey !== null) clearModalRoot();
    return;
  }
  renderCommentModal();
}

function cancelCommentEditor() {
  if (!state.commentEditorTrack) return;
  state.commentEditorTrack = null;
  state.notify();
}

function saveCommentEditor() {
  const track = state.commentEditorTrack;
  if (!track) return;
  const text = commentTextarea ? commentTextarea.value : '';
  state.saveComment(track.id, text);
}

// MARK: - Контекстные меню

function hk(actionId) {
  const key = state.hotkeys[actionId];
  return key ? hotkeyDisplay(key) : '';
}

function hideContextMenu() {
  contextMenuEl.classList.add('hidden');
  contextMenuEl.innerHTML = '';
}

function buildMenuItems(container, items) {
  for (const item of items) {
    if (!item) continue;
    if (item.separator) {
      const sep = document.createElement('div');
      sep.className = 'menu-sep';
      container.appendChild(sep);
      continue;
    }
    const el = document.createElement('div');
    el.className = 'menu-item' +
      (item.checked ? ' checked' : '') +
      (item.disabled ? ' disabled' : '') +
      (item.danger ? ' danger' : '');
    const label = document.createElement('span');
    label.textContent = item.label;
    el.appendChild(label);
    if (item.shortcut) {
      const sc = document.createElement('span');
      sc.className = 'menu-shortcut';
      sc.textContent = item.shortcut;
      el.appendChild(sc);
    }
    if (item.submenu) {
      const arrow = document.createElement('span');
      arrow.className = 'menu-arrow';
      arrow.innerHTML = icon('chevronRight', 12);
      el.appendChild(arrow);
      const sub = document.createElement('div');
      sub.className = 'menu-submenu';
      buildMenuItems(sub, item.submenu);
      el.appendChild(sub);
      el.addEventListener('mouseenter', () => {
        const r = sub.getBoundingClientRect();
        const parentR = contextMenuEl.getBoundingClientRect();
        if (parentR.right + r.width > window.innerWidth - 6) {
          sub.style.left = 'auto';
          sub.style.right = 'calc(100% - 2px)';
        } else {
          sub.style.left = '';
          sub.style.right = '';
        }
      });
    } else if (!item.disabled && item.action) {
      el.addEventListener('click', (e) => {
        e.stopPropagation();
        hideContextMenu();
        item.action();
      });
    }
    container.appendChild(el);
  }
}

function showContextMenu(items, x, y) {
  contextMenuEl.innerHTML = '';
  buildMenuItems(contextMenuEl, items);
  contextMenuEl.classList.remove('hidden');
  contextMenuEl.style.left = '0px';
  contextMenuEl.style.top = '0px';
  const rect = contextMenuEl.getBoundingClientRect();
  const maxX = Math.max(6, window.innerWidth - rect.width - 6);
  const maxY = Math.max(6, window.innerHeight - rect.height - 6);
  contextMenuEl.style.left = `${Math.min(Math.max(6, x), maxX)}px`;
  contextMenuEl.style.top = `${Math.min(Math.max(6, y), maxY)}px`;
}

function exportSubmenu(playlistID) {
  return EXPORT_FORMATS.map((format) => ({
    label: format.title,
    shortcut: format.id === 'm3u8' ? hk('exportPlaylist') : '',
    action: () => {
      if (playlistID) state.selectPlaylist(playlistID);
      state.exportCurrent(format.id);
    },
  }));
}

function showPlaylistMenu(playlistID, x, y) {
  const playlist = state.playlists.find((p) => p.id === playlistID);
  if (!playlist) return;
  showContextMenu([
    {
      label: 'Переименовать',
      shortcut: hk('renamePlaylist'),
      action: () => {
        state.selectPlaylist(playlistID);
        state.renameToken += 1;
        state.notify();
      },
    },
    {
      label: 'Дублировать',
      action: () => state.duplicatePlaylist(playlistID),
    },
    {
      label: 'Экспорт',
      submenu: exportSubmenu(playlistID),
    },
    { separator: true },
    {
      label: 'Удалить',
      danger: true,
      disabled: state.playlists.length <= 1,
      action: () => state.deletePlaylist(playlistID),
    },
  ], x, y);
}

function showCurrentPlaylistMenu(x, y) {
  const id = state.currentPlaylistID;
  if (!id) return;
  showContextMenu([
    {
      label: 'Переименовать',
      shortcut: hk('renamePlaylist'),
      action: () => {
        state.renameToken += 1;
        state.notify();
      },
    },
    {
      label: 'Дублировать плейлист',
      action: () => state.duplicatePlaylist(id),
    },
    {
      label: 'Экспорт',
      submenu: exportSubmenu(null),
    },
    { separator: true },
    {
      label: 'Удалить плейлист',
      danger: true,
      disabled: state.playlists.length <= 1,
      action: () => state.deletePlaylist(id),
    },
  ], x, y);
}

function showTrackMenu(track, x, y) {
  const stopKey = hk('stop') || 'S';
  showContextMenu([
    {
      label: 'Воспроизвести',
      shortcut: hk('playPause'),
      action: () => state.play(track),
    },
    {
      label: `Остановить трек (${stopKey})`,
      action: () => state.stopFromUserAction(),
    },
    {
      label: 'Редактировать комментарий…',
      shortcut: hk('editComment'),
      action: () => state.openCommentEditorForTrack(track),
    },
    {
      label: 'Редактировать тег…',
      shortcut: hk('editTag'),
      action: () => state.openTagEditor(track),
    },
    { separator: true },
    {
      label: /Windows/i.test(navigator.userAgent || '') ? 'Показать в Проводнике' : 'Показать в Finder',
      action: () => api.showInFolder(track.path),
    },
    {
      label: 'Скопировать путь',
      action: () => api.copyText(track.path),
    },
    { separator: true },
    {
      label: 'Переместить вверх',
      shortcut: hk('moveUp'),
      action: () => state.moveSelected(-1),
    },
    {
      label: 'Переместить вниз',
      shortcut: hk('moveDown'),
      action: () => state.moveSelected(1),
    },
    {
      label: 'Удалить из плейлиста…',
      shortcut: hk('deleteTrack'),
      action: () => state.requestDeleteSelected(),
    },
  ], x, y);
}

function openGroupMenu(x, y) {
  showContextMenu(GROUP_MODES.map((mode) => ({
    label: mode.title,
    checked: state.groupMode === mode.id,
    action: () => {
      state.groupMode = mode.id;
      state.notify();
    },
  })), x, y);
}

function openSortMenu(x, y) {
  const items = [{ label: 'Сортировка', disabled: true }, { separator: true }];
  for (const spec of COLUMN_SPECS) {
    const active = state.sortColumn === spec.id;
    items.push({
      label: active
        ? `${spec.title} ${state.sortAscending ? '↑' : '↓'}`
        : spec.title,
      checked: active,
      action: () => state.toggleSort(spec.id),
    });
  }
  items.push({ separator: true });
  items.push({
    label: 'По возрастанию',
    disabled: !state.sortColumn,
    checked: !!state.sortColumn && state.sortAscending,
    action: () => state.setSortAscending(true),
  });
  items.push({
    label: 'По убыванию',
    disabled: !state.sortColumn,
    checked: !!state.sortColumn && !state.sortAscending,
    action: () => state.setSortAscending(false),
  });
  items.push({ separator: true });
  items.push({
    label: 'Сбросить сортировку',
    disabled: !state.sortColumn,
    action: () => state.clearSort(),
  });
  showContextMenu(items, x, y);
}

function openColumnsMenu(x, y) {
  const items = [{ label: 'Столбцы', disabled: true }, { separator: true }];
  for (const spec of COLUMN_SPECS) {
    items.push({
      label: spec.title,
      checked: state.visibleColumns.has(spec.id),
      action: () => state.toggleColumn(spec.id),
    });
  }
  items.push({ separator: true });
  items.push({
    label: 'Сбросить набор столбцов',
    action: () => state.resetColumns(),
  });
  showContextMenu(items, x, y);
}

// MARK: - Настройка полей и кнопок

function setupOffsetField(field, key) {
  let cancel = false;

  field.addEventListener('input', () => {
    const value = field.value;
    if (!/[юЮ]/.test(value)) return;
    const pos = field.selectionStart == null ? value.length : field.selectionStart;
    const before = value.slice(0, pos);
    const removed = (before.match(/[юЮ]/g) || []).length;
    const replaced = value.replace(/[юЮ]/g, '.');
    field.value = replaced;
    const newPos = Math.max(0, pos - removed);
    try { field.setSelectionRange(newPos, newPos); } catch (_) { /* ignore */ }
  });

  field.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      e.stopPropagation();
      field.blur();
      focusTable();
    } else if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      cancel = true;
      field.blur();
      focusTable();
    }
  });

  field.addEventListener('blur', () => {
    if (cancel) {
      cancel = false;
      renderOffsets();
      return;
    }
    const target = state.individualVolumeTrack;
    if (!target) { renderOffsets(); return; }
    const raw = field.value
      .replace(/[юЮ]/g, '.')
      .replace(/,/g, '.')
      .trim();
    let value;
    if (raw === '') value = 0;
    else {
      value = Number(raw);
      if (!Number.isFinite(value)) { renderOffsets(); return; }
    }
    const clamped = Math.min(Math.max(Math.round(value * 1000) / 1000, 0), 1000000);
    const oldValue = key === 'start' ? target.startOffset : target.endOffset;
    if (Math.abs(clamped - oldValue) > 1e-7) {
      const start = key === 'start' ? clamped : target.startOffset;
      const end = key === 'end' ? clamped : target.endOffset;
      state.setIndividualOffsets(start, end, target.id);
    }
    field.value = Format.seconds(clamped);
  });
}

function setupIndividualVolumeField() {
  const field = $('individual-volume-field');
  let cancel = false;

  field.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      e.stopPropagation();
      field.blur();
      focusTable();
    } else if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      cancel = true;
      field.blur();
      focusTable();
    }
  });

  field.addEventListener('blur', () => {
    if (cancel) {
      cancel = false;
      renderOffsets();
      return;
    }
    const target = state.individualVolumeTrack;
    if (!target) { renderOffsets(); return; }
    const raw = field.value
      .replace(/%/g, '')
      .replace(/,/g, '.')
      .trim();
    const value = Number(raw);
    if (raw === '' || !Number.isFinite(value)) {
      renderOffsets();
      return;
    }
    const clamped = Math.min(Math.max(Math.round(value), 0), 500);
    const percent = Math.round(target.gain * 100);
    if (clamped !== percent) {
      state.setIndividualVolume(clamped, target.id);
    }
    field.value = String(clamped);
  });
}

function setupUI() {
  volumePad = new VolumePad($('volume-pad'), (value) => state.setVolume(value));
  individualVolumePad = new VolumePad($('individual-volume-pad'), (fraction) => {
    const target = state.individualVolumeTrack;
    if (!target) return;
    const percent = Math.round(clamp(fraction, 0, 1) * 500);
    state.setIndividualVolume(percent, target.id);
  }, { maxPercent: 500 });
  individualVolumePad.setEnabled(false);
  seekBar = new SeekBar($('seekbar'), state);

  $('btn-add-playlist').addEventListener('click', () => state.addPlaylist());
  $('btn-settings').addEventListener('click', () => api.openSettings('hotkeys'));

  $('btn-prev').addEventListener('click', () => state.previous(true));
  $('btn-play').addEventListener('click', () => state.playSelectedOrToggle());
  $('stop-fade-slider').addEventListener('input', (e) => {
    state.setStopFadeIntensity(Number(e.target.value));
  });
  $('repeat-until-stop-checkbox').addEventListener('change', (e) => {
    const target = state.individualVolumeTrack;
    if (target) state.setRepeatUntilStop(e.target.checked, target.id);
  });
  $('btn-stop').addEventListener('click', () => state.stopFromUserAction());
  $('btn-next').addEventListener('click', () => state.next(true));

  $('btn-vol-down').addEventListener('click', () => state.setVolume(state.volume - 0.06));
  $('btn-mute').addEventListener('click', () => state.toggleMute());
  $('btn-vol-up').addEventListener('click', () => state.setVolume(state.volume + 0.06));
  for (const btn of document.querySelectorAll('.speed-btn')) {
    btn.addEventListener('click', () => state.togglePlaybackRate(Number(btn.dataset.rate)));
  }

  $('btn-repeat').addEventListener('click', () => state.cycleRepeatMode());
  $('btn-play-next').addEventListener('click', () => state.togglePlayNext());
  $('btn-shuffle').addEventListener('click', () => state.toggleShuffle());

  $('btn-add-files').addEventListener('click', () => state.openFilesPanel());
  $('btn-remove-selected').addEventListener('click', () => state.requestDeleteSelected());
  $('stop-after-current-checkbox').addEventListener('change', () => state.toggleStopAfterCurrent());
  $('select-next-on-play-checkbox').addEventListener('change', () => state.toggleSelectNextOnPlay());
  $('fade-in-checkbox').addEventListener('change', (e) => {
    const target = state.individualVolumeTrack;
    if (!target) return;
    state.setTrackFades(e.target.checked, target.fadeOut == null ? true : !!target.fadeOut, target.id);
  });
  $('fade-out-checkbox').addEventListener('change', (e) => {
    const target = state.individualVolumeTrack;
    if (!target) return;
    state.setTrackFades(!!target.fadeIn, e.target.checked, target.id);
  });
  $('btn-comment').addEventListener('click', () => state.openCommentEditorForSelection());
  $('btn-edit-tag').addEventListener('click', () => state.openTagEditorForSelection());

  $('btn-group-menu').addEventListener('click', (e) => {
    const rect = e.currentTarget.getBoundingClientRect();
    openGroupMenu(rect.left, rect.bottom + 3);
  });
  $('btn-sort-menu').addEventListener('click', (e) => {
    const rect = e.currentTarget.getBoundingClientRect();
    openSortMenu(rect.right - 210, rect.bottom + 3);
  });
  $('btn-columns-menu').addEventListener('click', (e) => {
    const rect = e.currentTarget.getBoundingClientRect();
    openColumnsMenu(rect.right - 190, rect.bottom + 3);
  });

  playlistNameInput.addEventListener('input', () => {
    state.renameCurrentPlaylist(playlistNameInput.value);
  });
  playlistNameInput.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' || e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      state.renameCurrentPlaylist(playlistNameInput.value);
      playlistNameInput.blur();
      focusTable();
    }
  });
  document.querySelector('.name-section').addEventListener('contextmenu', (e) => {
    if (e.target === playlistNameInput) return;
    e.preventDefault();
    showCurrentPlaylistMenu(e.clientX, e.clientY);
  });

  searchInput.addEventListener('input', () => {
    state.search = searchInput.value;
    state.notify();
  });
  searchInput.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      state.search = '';
      searchInput.value = '';
      searchInput.blur();
      state.notify();
      focusTable();
    } else if (e.key === 'Enter') {
      e.preventDefault();
      e.stopPropagation();
      searchInput.blur();
      focusTable();
    }
  });
  btnClearSearch.addEventListener('click', () => {
    state.search = '';
    searchInput.value = '';
    state.notify();
    searchInput.focus();
  });

  $('noise-checkbox').addEventListener('change', (e) => {
    const target = state.individualVolumeTrack;
    if (target) state.setNoiseReduction(e.target.checked, target.id);
  });
  $('noise-slider').addEventListener('input', (e) => {
    const target = state.individualVolumeTrack;
    if (target) state.setNoiseReductionIntensity(Number(e.target.value) / 100, target.id);
  });

  setupOffsetField($('start-offset-field'), 'start');
  setupOffsetField($('end-offset-field'), 'end');
  setupIndividualVolumeField();

  tableScrollEl.addEventListener('scroll', hideContextMenu, true);
  window.addEventListener('resize', hideContextMenu);
  window.addEventListener('blur', hideContextMenu);

  document.addEventListener('mousedown', (e) => {
    if (!contextMenuEl.classList.contains('hidden')) {
      if (!contextMenuEl.contains(e.target)) hideContextMenu();
    }
    const btn = e.target.closest && e.target.closest('button');
    if (btn && !btn.closest('.context-menu')) {
      e.preventDefault();
    }
  }, true);

  // Разделитель левой и правой панели
  const vdivider = document.querySelector('.vertical-divider');
  const leftEl = $('left');
  vdivider.addEventListener('pointerdown', (e) => {
    if (e.button !== 0) return;
    e.preventDefault();
    splitterDragging = true;
    const startX = e.clientX;
    const startWidth = leftEl.getBoundingClientRect().width;
    vdivider.classList.add('dragging');
    document.body.style.cursor = 'col-resize';
    const onMove = (ev) => {
      if (!splitterDragging) return;
      const maxWidth = Math.max(215, Math.min(380, window.innerWidth - 280));
      const width = clamp(startWidth + (ev.clientX - startX), 215, maxWidth);
      leftEl.style.width = `${width}px`;
    };
    const onUp = () => {
      splitterDragging = false;
      vdivider.classList.remove('dragging');
      document.body.style.cursor = '';
      window.removeEventListener('pointermove', onMove);
      window.removeEventListener('pointerup', onUp);
    };
    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', onUp);
  });

  // Горячие клавиши
  window.addEventListener('keydown', onGlobalKeyDown);
}

// MARK: - Глобальные горячие клавиши

function onGlobalKeyDown(e) {
  if (state.deleteTracksRequest) {
    if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      state.cancelDeleteTracks();
      return;
    }
    if (e.key === 'Enter' && !e.ctrlKey && !e.altKey && !e.shiftKey && !e.metaKey) {
      e.preventDefault();
      e.stopPropagation();
      state.confirmDeleteTracks();
      return;
    }
    if (['Shift', 'Control', 'Alt', 'Meta'].includes(e.key)) return;
    e.preventDefault();
    e.stopPropagation();
    return;
  }

  if (state.commentEditorTrack) {
    if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      cancelCommentEditor();
      return;
    }
    if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
      e.preventDefault();
      e.stopPropagation();
      saveCommentEditor();
      return;
    }
    return;
  }

  if (e.key === ',' && (e.ctrlKey || e.metaKey) && !e.altKey && !e.shiftKey) {
    e.preventDefault();
    api.openSettings('hotkeys');
    return;
  }

  if (e.key === 'Escape') {
    if (!contextMenuEl.classList.contains('hidden')) {
      e.preventDefault();
      hideContextMenu();
      return;
    }
    hideTooltip();
  }

  const target = e.target;
  const tag = target && target.tagName ? target.tagName : '';
  const inputType = target && tag === 'INPUT' ? (target.type || 'text') : '';
  const editingText = (tag === 'INPUT' && !['checkbox', 'radio', 'range', 'button'].includes(inputType)) ||
    tag === 'TEXTAREA' || (target && target.isContentEditable);
  if (editingText) {
    const anyMod = e.ctrlKey || e.altKey || e.metaKey;
    if (!anyMod) return;
  }

  // Стрелки вверх/вниз перемещают выделение (фокус) по списку треков,
  // а не прокручивают таблицу.
  if ((e.key === 'ArrowUp' || e.key === 'ArrowDown') &&
      !e.ctrlKey && !e.altKey && !e.metaKey) {
    const controlOwnsArrows = target && target.closest &&
      target.closest('#volume-pad, #seekbar, select, input[type="range"]');
    if (!controlOwnsArrows && contextMenuEl.classList.contains('hidden')) {
      const visibleIDs = state.visibleTrackIDs();
      if (visibleIDs.length) {
        e.preventDefault();
        e.stopPropagation();
        const offset = e.key === 'ArrowUp' ? -1 : 1;
        const anchor = state.moveFocus(offset, {
          extend: e.shiftKey,
          anchorID: selectionAnchorID,
        });
        if (anchor) selectionAnchorID = anchor;
        return;
      }
    }
  }

  let actionId = null;
  for (const action of HOTKEY_ACTIONS) {
    if (hotkeyMatches(state.hotkeys[action.id], e)) {
      actionId = action.id;
      break;
    }
  }
  if (!actionId) return;
  if (editingText && actionId === 'undo') return;
  if (e.repeat && !REPEATABLE_ACTIONS.has(actionId)) return;
  e.preventDefault();
  e.stopPropagation();
  if (!contextMenuEl.classList.contains('hidden')) hideContextMenu();
  state.handleHotkey(actionId);
}

// MARK: - Рендер

function render() {
  renderPlaylists();
  renderName();
  renderCurrentTrack();
  renderTransport();
  renderPlayerOptions();
  renderStopFade();
  renderOffsets();
  renderVolume();
  renderRepeat();
  renderStatus();
  renderToolbar();
  renderTable();
  renderFooter();
  renderModals();
  renderTimeControls();
  handleFocusTokens();
}

function scheduleRender() {
  if (renderScheduled) return;
  renderScheduled = true;
  requestAnimationFrame(() => {
    renderScheduled = false;
    render();
  });
}

// MARK: - Меню и медиаклавиши из главного процесса

function handleMenuAction(action) {
  if (!action) return;
  if (action.startsWith('export:')) {
    state.exportCurrent(action.slice('export:'.length));
    return;
  }
  switch (action) {
    case 'addFiles': state.openFilesPanel(); break;
    case 'addFolder': state.openFolderPanel(); break;
    case 'newPlaylist': state.addPlaylist(); break;
    case 'playPause': state.playSelectedOrToggle(); break;
    case 'stop': state.stopFromUserAction(); break;
    case 'nextTrack': state.next(true); break;
    case 'previousTrack': state.previous(true); break;
    case 'seekForward': state.seekBy(5); break;
    case 'seekBackward': state.seekBy(-5); break;
    case 'repeatAll': state.toggleRepeatAll(); break;
    case 'repeatOne': state.toggleRepeatOne(); break;
    case 'shuffle': state.toggleShuffle(); break;
    case 'volumeUp': state.setVolume(state.volume + 0.05); break;
    case 'volumeDown': state.setVolume(state.volume - 0.05); break;
    case 'mute': state.toggleMute(); break;
    case 'undo': state.undo(); break;
    default: break;
  }
}

function handleMediaKey(action) {
  switch (action) {
    case 'togglePlayPause': state.togglePlayPause(); break;
    case 'play': state.resumePlayback(); break;
    case 'pause': state.pausePlayback(); break;
    case 'nextTrack': state.next(true); break;
    case 'previousTrack': state.previous(true); break;
    case 'stop': state.stopFromUserAction(); break;
    default: break;
  }
}

// MARK: - Запуск

async function boot() {
  initStaticIcons();
  setupUI();
  setupTableEvents();
  api.onMenuAction(handleMenuAction);
  api.onMediaKey(handleMediaKey);

  state.onChange(scheduleRender);
  state.onTime(renderTime);

  try {
    await state.init();
  } catch (err) {
    console.error(err);
    await api.showError('Ошибка запуска', String(err && err.message ? err.message : err));
  }
  lastRenameToken = state.renameToken;
  lastSearchFocusToken = state.searchFocusToken;
  lastTableFocusToken = state.tableFocusToken;
  render();
  renderTable(true);
}

boot();
