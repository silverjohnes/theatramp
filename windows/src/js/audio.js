// Порт PlayerEngine.swift на Web Audio API.

export const FADE_IN_DURATION = 0.16;
export const FADE_OUT_DURATION = 0.09;
export const MAX_TRACK_GAIN = 5.0;
export const MAX_NOISE_REDUCTION_DECIBELS = 54.0;
export const POSITION_UPDATE_INTERVAL_MS = 40;

function clamp(v, lo, hi) {
  return Math.min(Math.max(v, lo), hi);
}

class PlaybackGraph {
  constructor(ctx, url) {
    this.ctx = ctx;
    this.audio = new Audio();
    this.audio.preload = 'auto';
    this.audio.volume = 1;
    this.audio.crossOrigin = 'anonymous';
    this.audio.src = url;
    this.source = ctx.createMediaElementSource(this.audio);
    // Три полки высоких частот (2,5 / 5 / 9 кГц, суммарно до -54 дБ)
    // и плавное сужение полосы низкочастотным фильтром.
    this.shelfSetup = [
      { frequency: 2500, level: -12 },
      { frequency: 5000, level: -18 },
      { frequency: 9000, level: -24 },
    ];
    this.shelves = this.shelfSetup.map((setup) => {
      const filter = ctx.createBiquadFilter();
      filter.type = 'highshelf';
      filter.frequency.value = setup.frequency;
      filter.gain.value = 0;
      return filter;
    });
    this.lowPass = ctx.createBiquadFilter();
    this.lowPass.type = 'lowpass';
    this.lowPass.frequency.value = 20000;
    this.lowPass.Q.value = 0.7;
    this.gainNode = ctx.createGain();
    this.gainNode.gain.value = 0;
    let previous = this.source;
    for (const shelf of this.shelves) {
      previous.connect(shelf);
      previous = shelf;
    }
    previous.connect(this.lowPass);
    this.lowPass.connect(this.gainNode);
    this.gainNode.connect(ctx.destination);
    this.duration = 0;
    this.playing = false;
    this.noiseReductionDecibels = 0;
    this.noiseReductionLowPassFrequency = 20000;
    this.closed = false;
  }

  init() {
    return new Promise((resolve, reject) => {
      let settled = false;
      const cleanup = () => {
        this.audio.removeEventListener('loadedmetadata', onLoaded);
        this.audio.removeEventListener('error', onError);
      };
      const onLoaded = () => {
        if (settled) return;
        settled = true;
        cleanup();
        const d = Number(this.audio.duration);
        this.duration = Number.isFinite(d) && d > 0 ? d : 0;
        resolve();
      };
      const onError = () => {
        if (settled) return;
        settled = true;
        cleanup();
        const err = new Error('Не удалось открыть аудиофайл (формат не поддерживается или файл повреждён)');
        reject(err);
      };
      if (this.audio.readyState >= 1) {
        onLoaded();
        return;
      }
      this.audio.addEventListener('loadedmetadata', onLoaded);
      this.audio.addEventListener('error', onError);
      try { this.audio.load(); } catch (_) { onError(); }
    });
  }

  setGain(linear) {
    if (this.closed) return;
    const value = Math.max(linear, 0);
    this.gainNode.gain.value = value;
  }

  setNoiseReduction(enabled, intensity) {
    const amount = clamp(Number(intensity) || 0, 0, 1);
    // Три полки высоких частот (суммарно до -54 дБ) + плавное сужение полосы
    // низкочастотным фильтром: от 20 кГц до 3,5 кГц.
    const shelvesActive = enabled && amount > 0.0001;
    this.noiseReductionDecibels = 0;
    for (let i = 0; i < this.shelves.length; i++) {
      const gain = shelvesActive ? this.shelfSetup[i].level * amount : 0;
      this.shelves[i].gain.value = gain;
      this.noiseReductionDecibels += gain;
    }
    if (enabled && amount > 0.01) {
      this.noiseReductionLowPassFrequency = 20000 * Math.pow(3500 / 20000, amount);
    } else {
      this.noiseReductionLowPassFrequency = 20000;
    }
    this.lowPass.frequency.value = this.noiseReductionLowPassFrequency;
  }

  setRate(rate) {
    const r = clamp(Number(rate) || 1, 0.25, 4);
    this.audio.playbackRate = r;
    this.audio.preservesPitch = true;
  }

  shutdown() {
    if (this.closed) return;
    this.closed = true;
    this.playing = false;
    try { this.audio.pause(); } catch (_) { /* ignore */ }
    try {
      this.source.disconnect();
      for (const shelf of this.shelves) shelf.disconnect();
      this.lowPass.disconnect();
      this.gainNode.disconnect();
    } catch (_) { /* ignore */ }
    try {
      this.audio.removeAttribute('src');
      this.audio.load();
    } catch (_) { /* ignore */ }
  }
}

export class PlayerEngine {
  constructor() {
    this.ctx = null;
    this.isPlaying = false;
    this.currentTime = 0;
    this.duration = 0;
    this._playbackRate = 1.0;
    this._volume = 0.8;
    this._trackGain = 1.0;
    this.startOffset = 0;
    this.endOffset = 0;
    this.fadeInEnabled = false;
    this.fadeOutEnabled = true;
    this.stopFadeIntensity = 1.0;
    this.endFadeStarted = false;
    this.endFadeActive = false;

    this.onFinish = null;
    this.onTick = null;
    this.onStateChange = null;

    this.activeGraph = null;
    this.outgoing = [];
    this.fadeLevel = 1.0;
    this.fadeFrom = 1.0;
    this.fadeTo = 1.0;
    this.fadeStartTime = null;
    this.fadeSpan = 0.001;
    this.fadeCompletion = null;
    this.stopping = false;
    this.fadeTimer = null;
    this.tickTimer = null;
    this.loadingToken = 0;
  }

  ensureContext() {
    if (!this.ctx) {
      const AudioCtor = window.AudioContext || window.webkitAudioContext;
      this.ctx = new AudioCtor();
    }
    if (this.ctx.state === 'suspended') {
      this.ctx.resume().catch(() => {});
    }
    return this.ctx;
  }

  get playbackRate() {
    return this._playbackRate;
  }

  set playbackRate(value) {
    const clamped = clamp(Number(value) || 1, 0.25, 4);
    this._playbackRate = clamped;
    if (this.activeGraph) this.activeGraph.setRate(clamped);
    if (this.onStateChange) this.onStateChange();
  }

  get volume() {
    return this._volume;
  }

  set volume(value) {
    const clamped = clamp(Number(value) || 0, 0, 1);
    this._volume = clamped;
    this.applyCurrentGain();
  }

  get trackGain() {
    return this._trackGain;
  }

  set trackGain(value) {
    const clamped = clamp(Number(value) || 0, 0, MAX_TRACK_GAIN);
    this._trackGain = clamped;
    this.applyCurrentGain();
  }

  get effectiveVolume() {
    return this._volume * this.fadeLevel * this._trackGain;
  }

  get appliedGainDecibels() {
    if (!this.activeGraph || this.effectiveVolume <= 0.0001) return -96;
    return Math.min(24, 20 * Math.log10(this.effectiveVolume));
  }

  get appliedNoiseReductionDecibels() {
    return this.activeGraph ? this.activeGraph.noiseReductionDecibels : 0;
  }

  get appliedNoiseReductionLowPassFrequency() {
    return this.activeGraph ? this.activeGraph.noiseReductionLowPassFrequency : 20000;
  }

  get hasTrack() {
    return this.activeGraph != null && !this.stopping;
  }

  playableStart() {
    return Math.min(Math.max(this.startOffset, 0), Math.max(this.duration, 0));
  }

  playableEnd() {
    const end = Math.max(this.playableStart(), this.duration - Math.max(this.endOffset, 0));
    return Math.min(end, Math.max(this.duration, 0));
  }

  clampedPosition(value) {
    return clamp(value, this.playableStart(), this.playableEnd());
  }

  async load(url, options = {}) {
    const {
      startAt = 0,
      startOffset = 0,
      endOffset = 0,
      fadeIn = false,
      fadeOut = true,
      noiseReduction = false,
      noiseReductionIntensity = 0.5,
    } = options;
    const myToken = ++this.loadingToken;
    const ctx = this.ensureContext();
    const graph = new PlaybackGraph(ctx, url);
    graph.setNoiseReduction(noiseReduction, noiseReductionIntensity);
    await graph.init();
    if (myToken !== this.loadingToken) {
      graph.shutdown();
      return false;
    }

    // Останавливаем возможный предыдущий процесс загрузки: активный граф не трогаем до успеха.
    this.cancelMainFade();
    if (this.activeGraph) {
      const old = this.activeGraph;
      if (old.playing) {
        this.outgoing.push({
          graph: old,
          trackGain: this._trackGain,
          fromFade: this.fadeLevel,
          startTime: performance.now(),
          factor: this.fadeLevel,
        });
        this.ensureFadeTimer();
      } else {
        old.shutdown();
      }
    }
    this.activeGraph = graph;
    this.stopping = false;
    graph.setRate(this._playbackRate);
    this.duration = graph.duration;
    this.startOffset = Math.max(Number(startOffset) || 0, 0);
    this.endOffset = Math.max(Number(endOffset) || 0, 0);
    this.fadeInEnabled = !!fadeIn;
    this.fadeOutEnabled = !!fadeOut;
    this.endFadeStarted = false;
    this.endFadeActive = false;
    const start = this.clampedPosition(startAt);
    this.currentTime = start;
    try { graph.audio.currentTime = start; } catch (_) { /* ignore */ }
    this.isPlaying = false;
    this.fadeLevel = 1.0;
    this.applyCurrentGain();
    this.stopTickTimer();
    this.emitTick();
    this.emitState();
    return true;
  }

  play() {
    const graph = this.activeGraph;
    if (!graph || this.stopping || graph.closed) return;
    if (graph.playing) {
      // Возобновление во время затухания: разворачиваем громкость обратно,
      // если для трека включён фейд начала.
      this.isPlaying = true;
      if (this.fadeInEnabled) {
        this.startFade(1.0, FADE_IN_DURATION, null);
      } else {
        this.cancelMainFade();
        this.fadeLevel = 1.0;
        this.applyCurrentGain();
      }
      this.resetEndFade();
      this.emitState();
      return;
    }
    this.ensureContext();
    if (this.duration > 0 && this.currentTime >= this.playableEnd() - 0.05) {
      this.currentTime = this.playableStart();
      try { graph.audio.currentTime = this.currentTime; } catch (_) { /* ignore */ }
    }
    this.cancelMainFade();
    this.fadeLevel = this.fadeInEnabled ? 0 : 1.0;
    this.applyCurrentGain();
    graph.setRate(this._playbackRate);
    try { graph.audio.currentTime = this.clampedPosition(this.currentTime); } catch (_) { /* ignore */ }
    graph.playing = true;
    this.isPlaying = true;
    this.resetEndFade();
    const promise = graph.audio.play();
    if (promise && promise.catch) {
      promise.catch((err) => {
        if (this.activeGraph === graph) {
          graph.playing = false;
          this.isPlaying = false;
          this.emitState();
          if (this.onError) this.onError(err);
        }
      });
    }
    this.emitState();
    this.startTickTimer();
    if (this.fadeInEnabled) {
      this.startFade(1.0, FADE_IN_DURATION, null);
    }
  }

  pause() {
    const graph = this.activeGraph;
    if (!graph || !graph.playing || this.stopping) {
      if (this.isPlaying) {
        this.isPlaying = false;
        this.emitState();
      }
      return;
    }
    this.isPlaying = false;
    this.resetEndFade();
    this.emitState();
    this.startFade(0, FADE_OUT_DURATION, () => {
      if (this.activeGraph !== graph) return;
      const pos = this.clampedPosition(graph.audio.currentTime || 0);
      graph.audio.pause();
      graph.playing = false;
      this.currentTime = pos;
      this.isPlaying = false;
      this.stopTickTimer();
      this.emitTick();
      this.emitState();
    });
  }

  stop() {
    const graph = this.activeGraph;
    if (!graph || this.stopping) {
      if (!this.activeGraph) this.finalizeStop();
      return;
    }
    this.isPlaying = false;
    this.stopping = true;
    this.resetEndFade();
    this.stopTickTimer();
    this.emitState();
    const rawIntensity = Number(this.stopFadeIntensity);
    const intensity = Number.isFinite(rawIntensity) ? clamp(rawIntensity, 0, 5) : 1;
    // Значение ползунка — длительность затухания в секундах (1 → 1 с, 5 → 5 с).
    const duration = intensity;
    if (graph.playing && duration > 0.001) {
      this.startFade(0, duration, () => {
        if (this.activeGraph !== graph) return;
        this.finalizeStop();
      });
    } else {
      this.finalizeStop();
    }
  }

  finalizeStop() {
    if (this.activeGraph) this.activeGraph.shutdown();
    this.activeGraph = null;
    this.stopping = false;
    this.isPlaying = false;
    this.currentTime = 0;
    this.duration = 0;
    this.cancelMainFade();
    this.resetEndFade();
    this.fadeLevel = 1.0;
    this.applyCurrentGain();
    this.stopTickTimer();
    this.stopFadeTimerIfIdle();
    this.emitTick();
    this.emitState();
  }

  seek(to) {
    const graph = this.activeGraph;
    if (!graph) return;
    const target = this.clampedPosition(Number(to) || 0);
    const shouldPlay = this.isPlaying && !this.stopping;
    this.cancelEndFadeIfActive();
    this.resetEndFade();
    if (!shouldPlay) this.cancelMainFade();
    this.currentTime = target;
    try { graph.audio.currentTime = target; } catch (_) { /* ignore */ }
    if (shouldPlay) {
      if (!graph.playing) {
        graph.playing = true;
        const p = graph.audio.play();
        if (p && p.catch) p.catch(() => {});
      }
    } else {
      this.emitTick();
    }
  }

  seekBy(delta) {
    this.seek(this.currentTime + delta);
  }

  updateNoiseReduction(enabled, intensity) {
    if (this.activeGraph) this.activeGraph.setNoiseReduction(enabled, intensity);
  }

  /// Обновляет индивидуальные настройки затухания активного трека.
  updateFades(fadeIn, fadeOut) {
    const endChanged = this.fadeOutEnabled !== !!fadeOut;
    this.fadeInEnabled = !!fadeIn;
    this.fadeOutEnabled = !!fadeOut;
    if (!this.fadeOutEnabled) {
      this.cancelEndFadeIfActive();
      this.resetEndFade();
    } else if (endChanged && this.isPlaying && !this.stopping) {
      this.endFadeStarted = false;
      this.endFadeActive = false;
    }
  }

  updateOffsets(startOffset, endOffset) {
    const newStart = Math.max(Number(startOffset) || 0, 0);
    const newEnd = Math.max(Number(endOffset) || 0, 0);
    if (Math.abs(newStart - this.startOffset) <= 0.0000001 &&
        Math.abs(newEnd - this.endOffset) <= 0.0000001) return;
    this.startOffset = newStart;
    this.endOffset = newEnd;
    const graph = this.activeGraph;
    if (!graph || this.stopping) return;
    const wasPlaying = this.isPlaying && !this.stopping;
    const oldPosition = this.currentTime;
    const target = this.clampedPosition(oldPosition);
    this.cancelEndFadeIfActive();
    this.resetEndFade();
    if (!wasPlaying) this.cancelMainFade();
    this.currentTime = target;
    try { graph.audio.currentTime = target; } catch (_) { /* ignore */ }
    if (wasPlaying) {
      if (!graph.playing) {
        graph.playing = true;
        const p = graph.audio.play();
        if (p && p.catch) p.catch(() => {});
      }
    } else {
      this.emitTick();
    }
  }

  // MARK: - Завершение трека

  handleTrackFinished() {
    const graph = this.activeGraph;
    this.cancelMainFade();
    this.resetEndFade();
    this.fadeLevel = 1.0;
    this.isPlaying = false;
    this.currentTime = this.playableEnd();
    if (graph) {
      graph.playing = false;
      try { graph.audio.pause(); } catch (_) { /* ignore */ }
    }
    this.stopTickTimer();
    this.stopFadeTimerIfIdle();
    this.emitTick();
    this.emitState();
    if (this.onFinish) this.onFinish();
  }

  // MARK: - Фейд и громкость

  applyCurrentGain() {
    if (this.activeGraph && !this.activeGraph.closed) {
      this.activeGraph.setGain(this.effectiveVolume);
    }
  }

  resetEndFade() {
    this.endFadeStarted = false;
    this.endFadeActive = false;
  }

  cancelEndFadeIfActive() {
    if (!this.endFadeActive) return;
    this.cancelMainFade();
    this.fadeLevel = 1.0;
    this.applyCurrentGain();
  }

  /// Планирует плавное затухание так, чтобы оно закончилось ровно на
  /// конечном отступе (или в конце трека), если оно включено для трека.
  updateEndFade() {
    if (!this.fadeOutEnabled || !this.isPlaying || this.stopping || !this.activeGraph) return;
    if (this.endFadeStarted) return;
    const remaining = this.playableEnd() - this.currentTime;
    if (remaining <= 0) return;
    const wallRemaining = remaining / Math.max(this._playbackRate, 0.25);
    if (wallRemaining > FADE_OUT_DURATION) return;
    this.endFadeStarted = true;
    this.endFadeActive = true;
    this.startFade(0, Math.max(wallRemaining, 0.01), null);
  }

  startFade(to, duration, completion) {
    this.fadeFrom = this.fadeLevel;
    this.fadeTo = to;
    this.fadeStartTime = performance.now();
    this.fadeSpan = Math.max(duration, 0.001);
    this.fadeCompletion = completion || null;
    this.ensureFadeTimer();
  }

  cancelMainFade() {
    this.fadeStartTime = null;
    this.fadeCompletion = null;
    this.fadeTo = this.fadeLevel;
  }

  ensureFadeTimer() {
    if (this.fadeTimer != null) return;
    this.fadeTimer = setInterval(() => this.tickFade(), 16);
  }

  stopFadeTimerIfIdle() {
    if (this.fadeStartTime != null || this.outgoing.length) return;
    if (this.fadeTimer != null) {
      clearInterval(this.fadeTimer);
      this.fadeTimer = null;
    }
  }

  tickFade() {
    const now = performance.now();
    const baseVolume = clamp(this._volume, 0, 1);

    if (this.fadeStartTime != null) {
      const progress = clamp((now - this.fadeStartTime) / (this.fadeSpan * 1000), 0, 1);
      const eased = progress * progress * (3 - 2 * progress);
      this.fadeLevel = this.fadeFrom + (this.fadeTo - this.fadeFrom) * eased;
      this.applyCurrentGain();
      if (progress >= 1) {
        this.fadeStartTime = null;
        const completion = this.fadeCompletion;
        this.fadeCompletion = null;
        if (completion) completion();
      } else {
        this.emitTick();
      }
    }

    let index = 0;
    while (index < this.outgoing.length) {
      const item = this.outgoing[index];
      const elapsed = now - item.startTime;
      const progress = clamp(elapsed / (FADE_OUT_DURATION * 1000), 0, 1);
      const eased = 1 - progress * progress * (3 - 2 * progress);
      item.factor = item.fromFade * eased;
      const gain = baseVolume * item.trackGain * item.factor;
      item.graph.setGain(gain);
      if (progress >= 1) {
        item.graph.shutdown();
        this.outgoing.splice(index, 1);
      } else {
        index++;
      }
    }
    this.stopFadeTimerIfIdle();
  }

  // MARK: - Таймер позиции

  startTickTimer() {
    this.stopTickTimer();
    this.tickTimer = setInterval(() => this.tickPosition(), POSITION_UPDATE_INTERVAL_MS);
  }

  stopTickTimer() {
    if (this.tickTimer != null) {
      clearInterval(this.tickTimer);
      this.tickTimer = null;
    }
  }

  tickPosition() {
    const graph = this.activeGraph;
    if (!graph || this.stopping) return;
    if (graph.playing) {
      const pos = graph.audio.currentTime;
      const end = this.playableEnd();
      if (graph.audio.ended || (this.duration > 0 && pos >= end - 0.004)) {
        this.handleTrackFinished();
        return;
      }
      this.currentTime = this.clampedPosition(pos);
      this.updateEndFade();
      this.emitTick();
    }
  }

  emitTick() {
    if (this.onTick) this.onTick(this.currentTime, this.duration);
  }

  emitState() {
    if (this.onStateChange) this.onStateChange();
  }
}
