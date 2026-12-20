'use strict';

// Автотесты бизнес-логики theatramp (без Electron).
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const TagIO = require('../src/tagio.js');
const LegacyMigration = require('../legacy-migration.js');

// Заглушка window.theatramp для тестов AppState без Electron.
const mockApi = {
  stateLoad: async () => null,
  stateSave: () => {},
  stateSnapshot: () => {},
  hotkeysLoad: async () => null,
  hotkeysSave: async () => true,
  onHotkeysChanged: () => {},
  onTagsSaved: () => {},
  sysvolGet: async () => ({ available: false, volume: null }),
  sysvolSet: () => {},
  onSysvolValue: () => {},
  onSysvolAvailability: () => {},
  onRequestState: () => {},
  showError: async () => {},
  preparePlayback: async () => null,
  openTagEditor: async () => {},
  saveExport: async () => null,
  openFilesDialog: async () => [],
  openFolderDialog: async () => [],
  expandPaths: async (paths) => paths,
  loadTrack: async () => null,
};
globalThis.window = { theatramp: mockApi, crypto: globalThis.crypto };

let passed = 0;
let failed = 0;

async function test(name, fn) {
  try {
    await fn();
    passed++;
    console.log(`  ok  ${name}`);
  } catch (err) {
    failed++;
    console.error(`FAIL  ${name}`);
    console.error(`      ${err && err.stack ? err.stack.split('\n').slice(0, 4).join('\n      ') : err}`);
  }
}

function samplePlaylist() {
  return {
    id: 'p1',
    name: 'Театр & Сцена',
    tracks: [
      {
        id: 't1',
        title: 'Увертюра',
        artist: 'Оркестр',
        album: 'Спектакль',
        genre: 'Классика',
        year: '1999',
        duration: 125.4,
        format: 'MP3',
        bitrate: 320,
        sampleRate: 44100,
        fileSize: 12345678,
        dateAdded: new Date('2025-01-02T03:04:00Z').getTime(),
        comment: 'Начало, "акт 1"',
        fileName: '01.mp3',
        path: 'C:\\Театр\\01.mp3',
      },
      {
        id: 't2',
        title: 'Антракт',
        artist: '',
        album: '',
        genre: '',
        year: '',
        duration: 61.2,
        format: 'FLAC',
        bitrate: 0,
        sampleRate: 48000,
        fileSize: 0,
        dateAdded: null,
        comment: '',
        fileName: '02.flac',
        path: 'C:\\Театр\\02.flac',
      },
    ],
  };
}

(async () => {
  const {
    Format, folderName, baseName, baseNameNoExt, displayValue, sanitizeComment,
    commentRowHeight, trackTitleWithoutNumber, trackGroupTitle, naturalCompare,
    COLUMN_SPECS, COLUMN_BY_ID, DEFAULT_COLUMN_ORDER, DEFAULT_VISIBLE_COLUMNS,
    LEGACY_DEFAULT_VISIBLE, COLUMN_DEFAULTS_VERSION, GROUP_MODES,
  } = await import('../src/js/format.js');
  const { HOTKEY_ACTIONS, DEFAULT_HOTKEYS, hotkeyDisplay, hotkeyMatches, hotkeyFromEvent, normalizeHotkeys, defaultHotkeys } =
    await import('../src/js/hotkeys.js');
  const { EXPORT_FORMATS, exportPlaylist } = await import('../src/js/exporter.js');
  const { AppState, deleteConfirmationMessage } = await import('../src/js/state.js');
  const Audio = await import('../src/js/audio.js');

  console.log('Format');

  await test('playbackTime форматирует M:SS.mmm и H:MM:SS.mmm', () => {
    assert.strictEqual(Format.playbackTime(0), '0:00.000');
    assert.strictEqual(Format.playbackTime(65.4321), '1:05.432');
    assert.strictEqual(Format.playbackTime(3661.5), '1:01:01.500');
    assert.strictEqual(Format.playbackTime(-5), '0:00.000');
  });

  await test('seconds сохраняет до 0,001 с без лишних нулей', () => {
    assert.strictEqual(Format.seconds(1.2345), '1.235');
    assert.strictEqual(Format.seconds(2.10), '2.1');
    assert.strictEqual(Format.seconds(3), '3');
    assert.strictEqual(Format.seconds(0), '0');
  });

  await test('duration и totalDuration', () => {
    assert.strictEqual(Format.duration(0), '—');
    assert.strictEqual(Format.duration(62.6), '1:03');
    assert.strictEqual(Format.duration(3725), '1:02:05');
    assert.strictEqual(Format.totalDuration(0), '0 сек');
    assert.strictEqual(Format.totalDuration(180), '3 мин');
    assert.strictEqual(Format.totalDuration(7260), '2 ч 1 мин');
  });

  await test('size и пути', () => {
    assert.strictEqual(Format.size(0), '—');
    assert.strictEqual(Format.size(1234567), '1,2 МБ');
    assert.strictEqual(folderName('C:\\Music\\album\\track.mp3'), 'album');
    assert.strictEqual(baseName('C:\\Music\\track.mp3'), 'track.mp3');
    assert.strictEqual(baseNameNoExt('C:\\Music\\track.mp3'), 'track');
  });

  await test('displayValue и описание столбцов', () => {
    const t = { ...samplePlaylist().tracks[0], trackNumber: '4', comment: 'Текст 😀' };
    assert.strictEqual(displayValue(t, 'title'), 'Увертюра');
    assert.strictEqual(displayValue(t, 'trackNumber'), '4');
    assert.strictEqual(displayValue(t, 'comment'), 'Текст ');
    assert.strictEqual(displayValue({ ...t, trackNumber: '' }, 'trackNumber'), '—');
    assert.strictEqual(displayValue(t, 'duration'), '2:05');
    assert.strictEqual(displayValue(t, 'bitrate'), '320 kbps');
    assert.strictEqual(displayValue(t, 'sampleRate'), '44 kHz');
    assert.strictEqual(displayValue(t, 'size'), '12,3 МБ');
    for (const id of DEFAULT_COLUMN_ORDER) assert.ok(COLUMN_BY_ID[id], `нет столбца ${id}`);
    assert.strictEqual(COLUMN_SPECS.length, 17);
    assert.deepStrictEqual(COLUMN_SPECS.map((c) => c.id), DEFAULT_COLUMN_ORDER);
    assert.strictEqual(DEFAULT_COLUMN_ORDER[0], 'comment');
    assert.strictEqual(DEFAULT_COLUMN_ORDER[2], 'trackNumber');
    assert.strictEqual(DEFAULT_COLUMN_ORDER[16], 'path');
    assert.deepStrictEqual([...DEFAULT_VISIBLE_COLUMNS], ['comment', 'trackNumber', 'title', 'duration', 'fileName']);
    assert.deepStrictEqual([...LEGACY_DEFAULT_VISIBLE], ['title', 'artist', 'album', 'duration', 'format', 'dateAdded']);
    assert.strictEqual(COLUMN_DEFAULTS_VERSION, 2);
    assert.ok(GROUP_MODES.some((g) => g.id === 'filename'));
    assert.ok(GROUP_MODES.some((g) => g.id === 'track'));
  });

  await test('naturalCompare сортирует числовые префиксы имён файлов как числа', () => {
    const names = [
      '10 трек.mp3', '2 Будильник.mp3', '1.2 Снегурочка.mp3',
      '11 Волшебный.mp3', '1.1 Три коня.mp3', '3 Частушки.mp3',
      '13.10.mp3', '13.2.mp3',
    ];
    assert.deepStrictEqual(names.slice().sort(naturalCompare), [
      '1.1 Три коня.mp3', '1.2 Снегурочка.mp3', '2 Будильник.mp3',
      '3 Частушки.mp3', '10 трек.mp3', '11 Волшебный.mp3',
      '13.2.mp3', '13.10.mp3',
    ]);
  });

  await test('sanitizeComment удаляет эмодзи и модификаторы, сохраняя текст и переносы', () => {
    assert.strictEqual(sanitizeComment('Привет 😀 мир'), 'Привет  мир');
    assert.strictEqual(sanitizeComment('Строка 1\nСтрока 2 ✅'), 'Строка 1\nСтрока 2 ');
    assert.strictEqual(sanitizeComment('👨‍👩‍👧‍👦семья'), 'семья');
    assert.strictEqual(sanitizeComment(null), '');
    assert.strictEqual(sanitizeComment(''), '');
  });

  await test('commentRowHeight растёт с числом строк и при переносе', () => {
    assert.strictEqual(commentRowHeight('', 200), 24);
    assert.strictEqual(commentRowHeight('Коротко', 200), 24);
    assert.strictEqual(commentRowHeight('Строка 1\nСтрока 2', 200), 42);
    const measure = (text) => text.length * 10;
    const narrow = commentRowHeight('abcdefghijklmnopqrstuvwxyz', 80, measure);
    const wide = commentRowHeight('abcdefghijklmnopqrstuvwxyz', 400, measure);
    assert.ok(narrow > wide, `narrow=${narrow} wide=${wide}`);
    assert.ok(narrow > 24);
  });

  await test('trackTitleWithoutNumber и trackGroupTitle', () => {
    assert.strictEqual(trackTitleWithoutNumber('01 Песня'), 'Песня');
    assert.strictEqual(trackTitleWithoutNumber('2. Песня'), 'Песня');
    assert.strictEqual(trackTitleWithoutNumber('11 - Песня'), 'Песня');
    assert.strictEqual(trackTitleWithoutNumber('11 2 Песня'), 'Песня');
    assert.strictEqual(trackTitleWithoutNumber('Без номера'), 'Без номера');
    assert.strictEqual(trackTitleWithoutNumber('123'), '123');
    assert.strictEqual(trackGroupTitle('01 apple'), 'A');
    assert.strictEqual(trackGroupTitle('42 бал'), 'Б');
    assert.strictEqual(trackGroupTitle('!!!'), '#');
    assert.strictEqual(trackGroupTitle('123'), '0–9');
  });

  console.log('Hotkeys');

  await test('по умолчанию Ctrl-комбинации и подписи', () => {
    const d = defaultHotkeys();
    assert.strictEqual(hotkeyDisplay(d.playPause), 'Space');
    assert.strictEqual(hotkeyDisplay(d.stop), 'S');
    assert.strictEqual(hotkeyDisplay(DEFAULT_HOTKEYS.nextTrack), 'Ctrl+→');
    assert.strictEqual(hotkeyDisplay(DEFAULT_HOTKEYS.shuffle), 'Shift+S');
    assert.strictEqual(hotkeyDisplay(DEFAULT_HOTKEYS.deleteTrack), 'Delete');
    assert.strictEqual(hotkeyDisplay(DEFAULT_HOTKEYS.editComment), 'Ctrl+Shift+C');
    assert.strictEqual(hotkeyDisplay(DEFAULT_HOTKEYS.undo), 'Ctrl+Z');
    assert.strictEqual(hotkeyDisplay({ ...DEFAULT_HOTKEYS.stop, meta: true }), 'Win+S');
    assert.strictEqual(HOTKEY_ACTIONS.length, 23);
    assert.strictEqual(HOTKEY_ACTIONS.find((a) => a.id === 'playPause').title, 'Пауза / продолжить');
    assert.strictEqual(HOTKEY_ACTIONS.find((a) => a.id === 'stop').title, 'Остановить трек');
    assert.strictEqual(HOTKEY_ACTIONS[HOTKEY_ACTIONS.length - 1].id, 'undo');
    const ids = HOTKEY_ACTIONS.map((a) => a.id);
    assert.ok(ids.indexOf('focusSearch') < ids.indexOf('editComment'));
    assert.ok(ids.indexOf('editTag') < ids.indexOf('deleteTrack'));
  });

  await test('hotkeyMatches различает модификаторы и code', () => {
    assert.strictEqual(hotkeyMatches(DEFAULT_HOTKEYS.stop, { code: 'KeyS', ctrlKey: false, altKey: false, shiftKey: false }), true);
    assert.strictEqual(hotkeyMatches(DEFAULT_HOTKEYS.stop, { code: 'KeyS', ctrlKey: false, altKey: false, shiftKey: true }), false);
    assert.strictEqual(hotkeyMatches(DEFAULT_HOTKEYS.nextTrack, { code: 'ArrowRight', ctrlKey: true, altKey: false, shiftKey: false }), true);
    assert.strictEqual(hotkeyMatches(DEFAULT_HOTKEYS.deleteTrack, { code: 'Backspace', ctrlKey: false, altKey: false, shiftKey: false }), true);
    assert.strictEqual(hotkeyMatches(null, { code: 'KeyS' }), false);
  });

  await test('hotkeyFromEvent: Backspace → Delete', () => {
    const hk = hotkeyFromEvent({ code: 'Backspace', key: 'Backspace', ctrlKey: false, altKey: false, shiftKey: false });
    assert.strictEqual(hk.code, 'Delete');
    assert.strictEqual(hk.key, 'Delete');
  });

  await test('normalizeHotkeys сохраняет пользовательские и null (отключённую клавишу)', () => {
    const norm = normalizeHotkeys({
      playPause: { code: 'KeyP', key: 'P', ctrl: true, alt: false, shift: false, meta: false },
      mute: null,
    });
    assert.strictEqual(norm.playPause.code, 'KeyP');
    assert.strictEqual(norm.mute, null);
    assert.strictEqual(hotkeyMatches(norm.mute, { code: 'KeyM', ctrlKey: false, altKey: false, shiftKey: false }), false);
    assert.strictEqual(norm.stop.code, 'KeyS');
  });

  await test('normalizeHotkeys мигрирует старый Shift+S при отсутствии stop', () => {
    const legacy = normalizeHotkeys({
      shuffle: { code: 'KeyS', key: 'S', ctrl: false, alt: false, shift: false, meta: false },
    });
    assert.strictEqual(legacy.stop.code, 'KeyS');
    assert.strictEqual(legacy.shuffle.shift, true);
  });

  await test('миграция Electron-данных megamp -> theatramp: сборки 85–89', async () => {
    assert.strictEqual(LegacyMigration.isLegacyMigrationBuild(84), false);
    assert.strictEqual(LegacyMigration.isLegacyMigrationBuild(85), true);
    assert.strictEqual(LegacyMigration.isLegacyMigrationBuild(89), true);
    assert.strictEqual(LegacyMigration.isLegacyMigrationBuild(90), false);
    assert.strictEqual(LegacyMigration.LEGACY_APP_NAME, 'megamp');

    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'theatramp-migration-test-'));
    try {
      const oldDir = path.join(dir, 'old');
      const newDir = path.join(dir, 'new');
      fs.mkdirSync(oldDir, { recursive: true });
      const oldState = {
        playlists: [{
          name: 'Старый',
          tracks: [
            { id: 't1', title: 'Относительный', path: 'музыка/трек.mp3' },
            { id: 't2', title: 'Абсолютный', path: '/music/abs.mp3' },
            { id: 't3', title: 'Windows', path: 'C:\\Music\\win.mp3' },
          ],
        }],
      };
      const stateText = JSON.stringify(oldState);
      fs.writeFileSync(path.join(oldDir, 'state.json'), stateText);
      fs.writeFileSync(path.join(oldDir, 'hotkeys.json'), JSON.stringify({ stop: { code: 'KeyS' } }));

      const early = LegacyMigration.migrateLegacyUserData({ oldDir, newDir, buildNumber: 84 });
      assert.deepStrictEqual(early.migrated, []);
      assert.strictEqual(fs.existsSync(newDir), false);

      const result = LegacyMigration.migrateLegacyUserData({ oldDir, newDir, buildNumber: 85 });
      assert.deepStrictEqual(result.migrated, ['state.json', 'hotkeys.json']);
      assert.deepStrictEqual(result.errors, []);
      const migrated = JSON.parse(fs.readFileSync(path.join(newDir, 'state.json'), 'utf8'));
      assert.strictEqual(migrated.playlists[0].tracks[0].path, path.resolve(oldDir, 'музыка/трек.mp3'));
      assert.strictEqual(migrated.playlists[0].tracks[1].path, '/music/abs.mp3');
      assert.strictEqual(migrated.playlists[0].tracks[2].path, 'C:\\Music\\win.mp3');
      assert.strictEqual(fs.readFileSync(path.join(newDir, 'hotkeys.json'), 'utf8'),
        JSON.stringify({ stop: { code: 'KeyS' } }));
      // Старые данные не изменяются и не удаляются.
      assert.strictEqual(fs.readFileSync(path.join(oldDir, 'state.json'), 'utf8'), stateText);
      assert.strictEqual(fs.existsSync(path.join(oldDir, 'hotkeys.json')), true);

      // Повторный запуск не перезаписывает новые файлы.
      fs.writeFileSync(path.join(newDir, 'state.json'), '{"new":true}');
      const again = LegacyMigration.migrateLegacyUserData({ oldDir, newDir, buildNumber: 86 });
      assert.deepStrictEqual(again.migrated, []);
      assert.deepStrictEqual(again.skipped, ['state.json', 'hotkeys.json']);
      assert.strictEqual(fs.readFileSync(path.join(newDir, 'state.json'), 'utf8'), '{"new":true}');

      // После сборки 89 миграция не запускается.
      const lateDir = path.join(dir, 'late');
      const late = LegacyMigration.migrateLegacyUserData({ oldDir, newDir: lateDir, buildNumber: 90 });
      assert.deepStrictEqual(late.migrated, []);
      assert.strictEqual(fs.existsSync(lateDir), false);

      // Повреждённый state.json всё равно переносится без потери байтов.
      const badOld = path.join(dir, 'bad-old');
      const badNew = path.join(dir, 'bad-new');
      fs.mkdirSync(badOld, { recursive: true });
      fs.writeFileSync(path.join(badOld, 'state.json'), '{broken json');
      const bad = LegacyMigration.migrateLegacyUserData({ oldDir: badOld, newDir: badNew, buildNumber: 87 });
      assert.deepStrictEqual(bad.migrated, ['state.json']);
      assert.strictEqual(fs.readFileSync(path.join(badNew, 'state.json'), 'utf8'), '{broken json');
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  console.log('Exporter');

  await test('все форматы экспорта непустые и содержат треки', () => {
    const playlist = samplePlaylist();
    for (const f of EXPORT_FORMATS) {
      const text = exportPlaylist(playlist, f.id);
      assert.ok(text.length > 0, `пустой экспорт ${f.id}`);
      assert.ok(text.includes('Увертюра'), `нет названия в ${f.id}`);
      if (f.id === 'm3u8' || f.id === 'm3u') {
        assert.ok(text.startsWith('#EXTM3U'));
        assert.ok(text.includes('#EXTINF:125,Оркестр - Увертюра'));
      }
      if (f.id === 'pls') {
        assert.ok(text.includes('NumberOfEntries=2'));
        assert.ok(text.includes('File1=C:\\Театр\\01.mp3'));
        assert.ok(text.includes('Length2=61'));
      }
      if (f.id === 'xspf') {
        assert.ok(text.includes('<title>Театр &amp; Сцена</title>'));
        assert.ok(text.includes('<location>file:///C:/'));
        assert.ok(text.includes('<duration>125400</duration>'));
      }
      if (f.id === 'json') {
        const obj = JSON.parse(text);
        assert.strictEqual(obj.tracks.length, 2);
      }
      if (f.id === 'csv') {
        assert.ok(text.includes('"Начало, ""акт 1"""'));
        assert.ok(text.includes('"2:05"'));
      }
    }
    assert.strictEqual(exportPlaylist(playlist, 'unknown'), '');
  });

  console.log('TagIO');

  await test('ID3v2.3: сборка и разбор туда-обратно', () => {
    const tags = {
      title: 'Название',
      artist: 'Исполнитель',
      album: 'Альбом',
      genre: 'Жанр',
      year: '2024',
      trackNumber: '3/10',
      comment: 'Комментарий',
    };
    const buf = TagIO.ID3Tag.build(tags);
    const parsed = TagIO.ID3Tag.parse(buf);
    assert.ok(parsed);
    assert.strictEqual(parsed.title, tags.title);
    assert.strictEqual(parsed.artist, tags.artist);
    assert.strictEqual(parsed.album, tags.album);
    assert.strictEqual(parsed.genre, tags.genre);
    assert.strictEqual(parsed.year, tags.year);
    assert.strictEqual(parsed.trackNumber, tags.trackNumber);
    assert.ok(String(parsed.comment || '').includes('Комментарий'));
  });

  await test('запись тегов в MP3/WAV/FLAC и чтение с диска', () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'theatramp-test-'));
    try {
      const tags = { title: 'T', artist: 'A', album: 'B', genre: 'G', year: '2001', trackNumber: '2', comment: 'C' };

      // MP3: минимальный файл с ID3-заголовком.
      const mp3Path = path.join(dir, 'a.mp3');
      fs.writeFileSync(mp3Path, Buffer.concat([Buffer.alloc(500, 0xff), Buffer.from('audio')]));
      TagIO.TagIO.write(tags, mp3Path);
      const mp3 = TagIO.TagIO.readTags(mp3Path);
      assert.strictEqual(mp3.title, 'T');
      assert.strictEqual(mp3.comment, 'C');

      // WAV: корректный RIFF с fmt/data.
      const wavPath = path.join(dir, 'a.wav');
      const fmt = Buffer.alloc(24);
      fmt.write('fmt ', 0, 'ascii');
      fmt.writeUInt32LE(16, 4);
      fmt.writeUInt16LE(1, 8);
      fmt.writeUInt16LE(1, 10);
      fmt.writeUInt32LE(8000, 12);
      fmt.writeUInt32LE(16000, 16);
      fmt.writeUInt16LE(2, 20);
      fmt.writeUInt16LE(16, 22);
      const data = Buffer.concat([Buffer.from('data', 'ascii'), Buffer.from([4, 0, 0, 0]), Buffer.alloc(4)]);
      const wavBody = Buffer.concat([Buffer.from('WAVE'), fmt, data]);
      const riff = Buffer.concat([Buffer.from('RIFF'), Buffer.from([wavBody.length & 255, (wavBody.length >> 8) & 255, (wavBody.length >> 16) & 255, (wavBody.length >> 24) & 255]), wavBody]);
      fs.writeFileSync(wavPath, riff);
      TagIO.TagIO.write(tags, wavPath);
      const wav = TagIO.TagIO.readTags(wavPath);
      assert.strictEqual(wav.title, 'T');
      assert.strictEqual(wav.artist, 'A');

      // FLAC: минимальный контейнер fLaC + STREAMINFO.
      const flacPath = path.join(dir, 'a.flac');
      const streamInfo = Buffer.alloc(34);
      streamInfo.writeUInt32BE(0, 0);
      const metaHeader = Buffer.from([0x80, 0x00, 0x00, 0x22]); // last-block, type 0, length 34
      fs.writeFileSync(flacPath, Buffer.concat([Buffer.from('fLaC'), metaHeader, streamInfo, Buffer.alloc(64, 0x11)]));
      TagIO.TagIO.write(tags, flacPath);
      const flac = TagIO.TagIO.readTags(flacPath);
      assert.strictEqual(flac.title, 'T');
      assert.strictEqual(flac.comment, 'C');

      // Неподдерживаемый формат.
      assert.strictEqual(TagIO.TagIO.isWritable('a.ogg'), false);
      assert.throws(() => TagIO.TagIO.write(tags, path.join(dir, 'a.ogg')), /не поддерживается/);
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  console.log('Audio');

  await test('константы фейдов, шумодава и частоты обновления', () => {
    assert.strictEqual(Audio.FADE_IN_DURATION, 0.16);
    assert.strictEqual(Audio.FADE_OUT_DURATION, 0.09);
    assert.strictEqual(Audio.MAX_NOISE_REDUCTION_DECIBELS, 54);
    assert.strictEqual(Audio.POSITION_UPDATE_INTERVAL_MS, 40);
    const engine = new Audio.PlayerEngine();
    assert.strictEqual(engine.fadeInEnabled, false);
    assert.strictEqual(engine.fadeOutEnabled, true);
    assert.strictEqual(engine.effectiveVolume, 0.8);
    assert.strictEqual(engine.stopFadeIntensity, 1);
  });

  await test('интенсивность затухания при стопе равна длительности в секундах', () => {
    const cases = [[1, 1], [2, 2], [5, 5], [2.5, 2.5]];
    for (const [intensity, expected] of cases) {
      const engine = new Audio.PlayerEngine();
      const faded = [];
      engine.startFade = (to, duration) => faded.push({ to, duration });
      engine.activeGraph = { playing: true, shutdown() {} };
      engine.isPlaying = true;
      engine.stopFadeIntensity = intensity;
      engine.stop();
      assert.strictEqual(faded.length, 1);
      assert.strictEqual(faded[0].to, 0);
      assert.ok(Math.abs(faded[0].duration - expected) < 1e-9,
        `ожидалось ${expected} с, получено ${faded[0].duration}`);
    }

    const abrupt = new Audio.PlayerEngine();
    const abruptFades = [];
    let shutdown = false;
    abrupt.startFade = (to, duration) => abruptFades.push(duration);
    abrupt.activeGraph = { playing: true, shutdown() { shutdown = true; } };
    abrupt.isPlaying = true;
    abrupt.stopFadeIntensity = 0;
    abrupt.stop();
    assert.strictEqual(abruptFades.length, 0);
    assert.strictEqual(shutdown, true);
    assert.strictEqual(abrupt.activeGraph, null);
  });

  console.log('AppState');

  async function stateFromSaved(saved) {
    mockApi.stateLoad = async () => saved;
    mockApi.hotkeysLoad = async () => null;
    mockApi.sysvolGet = async () => ({ available: false, volume: null });
    const st = new AppState();
    await st.init();
    st.initialized = false;
    return st;
  }

  function savedState(extra = {}) {
    return {
      playlists: [{
        id: 'p1',
        name: 'Плейлист',
        tracks: [
          { id: 't1', title: 'Первый', comment: 'Привет 😀', path: 'C:\\Music\\1.mp3', fileName: '1.mp3' },
          { id: 't2', title: 'Второй', comment: '', path: 'C:\\Music\\2.mp3', fileName: '2.mp3' },
        ],
      }],
      currentPlaylistID: 'p1',
      volume: 0.7,
      ...extra,
    };
  }

  await test('загрузка состояния: нормы трека, дефолты фейдов и миграция столбцов', async () => {
    const saved = savedState({
      columnDefaultsVersion: 1,
      visibleColumns: ['title'],
      columnOrder: ['title'],
      selectNextOnPlay: true,
    });
    const st = await stateFromSaved(saved);
    const track = st.currentPlaylist.tracks[0];
    assert.strictEqual(track.comment, 'Привет ');
    assert.strictEqual(track.fadeIn, false);
    assert.strictEqual(track.fadeOut, true);
    assert.strictEqual(track.noiseReduction, false);
    assert.strictEqual(track.noiseReductionIntensity, 0.5);
    assert.strictEqual(track.gain, 1);
    assert.strictEqual(track.repeatUntilStop, false);
    assert.strictEqual(st.stopAfterCurrentEnabled, true);
    assert.strictEqual(st.selectNextOnPlayEnabled, true);
    assert.strictEqual(st.stopFadeIntensity, 1);
    assert.strictEqual(st.player.stopFadeIntensity, 1);
    assert.deepStrictEqual([...st.visibleColumns], ['comment', 'trackNumber', 'title', 'duration', 'fileName']);
    assert.deepStrictEqual(st.orderedVisibleColumns, ['comment', 'trackNumber', 'title', 'duration', 'fileName']);
  });

  await test('загрузка состояния: версия столбцов 2 сохраняет пользовательский набор', async () => {
    const st = await stateFromSaved(savedState({
      columnDefaultsVersion: 2,
      visibleColumns: ['title', 'artist'],
      columnOrder: ['title', 'artist'],
      stopAfterCurrent: false,
    }));
    assert.deepStrictEqual(st.orderedVisibleColumns, ['title', 'artist']);
    assert.strictEqual(st.stopAfterCurrentEnabled, false);
    assert.strictEqual(st.selectNextOnPlayEnabled, false);
  });

  await test('undo хранит до 10 шагов и отменяет переименование', () => {
    const st = new AppState();
    st.playlists = [{ id: 'p1', name: 'Старое', tracks: [] }];
    st.currentPlaylistID = 'p1';
    st.renameCurrentPlaylist('Новое');
    assert.strictEqual(st.currentPlaylist.name, 'Новое');
    assert.strictEqual(st.canUndo, true);
    st.undo();
    assert.strictEqual(st.currentPlaylist.name, 'Старое');
    assert.strictEqual(st.status, 'Изменение отменено');
    assert.strictEqual(st.canUndo, false);
    st.undo();
    assert.strictEqual(st.status, 'Нет изменений для отмены');
  });

  await test('undo объединяет непрерывное переименование в один шаг', () => {
    const st = new AppState();
    st.playlists = [{ id: 'p1', name: 'Исходное', tracks: [] }];
    st.currentPlaylistID = 'p1';
    st.renameCurrentPlaylist('А');
    st.renameCurrentPlaylist('Б');
    st.renameCurrentPlaylist('В');
    assert.strictEqual(st.undoStack.length, 1);
    st.undo();
    assert.strictEqual(st.currentPlaylist.name, 'Исходное');
    assert.strictEqual(st.canUndo, false);
  });

  await test('undo ограничен 10 последними изменениями', () => {
    const st = new AppState();
    st.playlists = [{ id: 'p0', name: 'Начальный', tracks: [] }];
    st.currentPlaylistID = 'p0';
    for (let i = 0; i < 12; i++) st.addPlaylist();
    assert.strictEqual(st.undoStack.length, 10);
    for (let i = 0; i < 10; i++) st.undo();
    assert.strictEqual(st.playlists.length, 3);
    assert.strictEqual(st.canUndo, false);
  });

  await test('подтверждение удаления: запрос, отмена, подтверждение и отмена действия', () => {
    const st = new AppState();
    st.playlists = [{
      id: 'p1',
      name: 'Плейлист',
      tracks: [
        { id: 't1', title: 'Первый' },
        { id: 't2', title: 'Второй' },
        { id: 't3', title: 'Третий' },
      ],
    }];
    st.currentPlaylistID = 'p1';
    st.selection = new Set(['t1', 't2']);
    st.requestDeleteSelected();
    assert.ok(st.deleteTracksRequest);
    assert.deepStrictEqual([...st.deleteTracksRequest.trackIDs].sort(), ['t1', 't2']);
    assert.strictEqual(
      deleteConfirmationMessage(st.deleteTracksRequest),
      'Будет удалено треков из плейлиста: 2 — «Первый», «Второй».\nФайлы на диске останутся.'
    );
    st.cancelDeleteTracks();
    assert.strictEqual(st.deleteTracksRequest, null);
    assert.strictEqual(st.currentPlaylist.tracks.length, 3);
    st.requestDeleteSelected();
    st.confirmDeleteTracks();
    assert.strictEqual(st.deleteTracksRequest, null);
    assert.strictEqual(st.currentPlaylist.tracks.length, 1);
    assert.strictEqual(st.currentPlaylist.tracks[0].id, 't3');
    assert.strictEqual(st.selection.size, 0);
    assert.strictEqual(st.status, 'Удалено треков: 2');
    assert.strictEqual(st.canUndo, true);
    st.undo();
    assert.strictEqual(st.currentPlaylist.tracks.length, 3);
  });

  await test('deleteConfirmationMessage: один трек и много треков', () => {
    assert.strictEqual(
      deleteConfirmationMessage({ playlistID: 'p', trackIDs: new Set(['a']), titles: ['Увертюра'] }),
      'Трек «Увертюра» будет удалён из плейлиста. Файл на диске останется.'
    );
    const many = deleteConfirmationMessage({
      playlistID: 'p',
      trackIDs: new Set(['a', 'b', 'c', 'd']),
      titles: ['А', 'Б', 'В', 'Г'],
    });
    assert.strictEqual(many, 'Будет удалено треков из плейлиста: 4 — «А», «Б», «В» и ещё 1.\nФайлы на диске останутся.');
  });

  await test('сохранение комментария санитизирует эмодзи и отменяется через undo', async () => {
    const st = await stateFromSaved(savedState());
    const track = st.currentPlaylist.tracks[0];
    assert.strictEqual(track.comment, 'Привет ');
    st.saveComment('t1', 'Новый😀\nтекст');
    assert.strictEqual(st.currentPlaylist.tracks[0].comment, 'Новый\nтекст');
    assert.strictEqual(st.status, 'Комментарий сохранён');
    st.undo();
    assert.strictEqual(st.currentPlaylist.tracks[0].comment, 'Привет ');
  });

  await test('фейды, шумодав, отступы и индивидуальная громкость изменяются и отменяются', async () => {
    const st = await stateFromSaved(savedState());
    st.setTrackFades(true, false, 't1');
    assert.strictEqual(st.track('t1').fadeIn, true);
    assert.strictEqual(st.track('t1').fadeOut, false);
    st.setNoiseReduction(true, 't1');
    st.setNoiseReductionIntensity(0.75, 't1');
    assert.strictEqual(st.track('t1').noiseReduction, true);
    assert.strictEqual(st.track('t1').noiseReductionIntensity, 0.75);
    st.setIndividualOffsets(1.2345, 2.5, 't1');
    assert.strictEqual(st.track('t1').startOffset, 1.235);
    assert.strictEqual(st.track('t1').endOffset, 2.5);
    st.setIndividualVolume(250, 't1');
    assert.strictEqual(st.track('t1').gain, 2.5);
    assert.ok(st.canUndo);
  });

  await test('переключатели «Останов. после текущ» и «Выделять след»', async () => {
    const st = await stateFromSaved(savedState());
    assert.strictEqual(st.stopAfterCurrentEnabled, true);
    assert.strictEqual(st.selectNextOnPlayEnabled, false);
    st.toggleStopAfterCurrent();
    st.toggleSelectNextOnPlay();
    assert.strictEqual(st.stopAfterCurrentEnabled, false);
    assert.strictEqual(st.selectNextOnPlayEnabled, true);
  });

  await test('интенсивность затухания при стопе: загрузка, ограничение и сохранение', async () => {
    const st = await stateFromSaved(savedState({ stopFadeIntensity: 3.46 }));
    assert.strictEqual(st.stopFadeIntensity, 3.5);
    assert.strictEqual(st.player.stopFadeIntensity, 3.5);
    st.setStopFadeIntensity(7);
    assert.strictEqual(st.stopFadeIntensity, 5);
    assert.strictEqual(st.player.stopFadeIntensity, 5);
    st.setStopFadeIntensity(-2);
    assert.strictEqual(st.stopFadeIntensity, 0);
    assert.strictEqual(st.player.stopFadeIntensity, 0);
    assert.strictEqual(st.persistedState().stopFadeIntensity, 0);
  });

  await test('повтор трека до стопа перезапускает трек и отменяется через undo', async () => {
    const st = await stateFromSaved(savedState());
    st.setRepeatUntilStop(true, 't1');
    assert.strictEqual(st.track('t1').repeatUntilStop, true);
    assert.ok(st.canUndo);
    const calls = [];
    st.player = {
      hasTrack: true,
      isPlaying: true,
      currentTime: 2,
      seek(to) { this.currentTime = to; calls.push('seek'); },
      play() { calls.push('play'); this.isPlaying = true; },
      pause() { calls.push('pause'); this.isPlaying = false; },
      stop() { calls.push('stop'); this.hasTrack = false; this.isPlaying = false; },
    };
    st.currentTrackID = 't1';
    st.stopAfterCurrentEnabled = true;
    st.trackDidFinish();
    assert.deepStrictEqual(calls, ['seek', 'play']);
    assert.strictEqual(st.currentTrackID, 't1');
    // Остановка всё равно прекращает повтор.
    st.stopPlayback();
    assert.strictEqual(st.currentTrackID, null);
    assert.deepStrictEqual(calls, ['seek', 'play', 'stop']);
    st.undo();
    assert.strictEqual(st.track('t1').repeatUntilStop, false);
  });

  await test('стрелки вверх/вниз перемещают фокус (выделение) по видимым трекам', async () => {
    const st = await stateFromSaved(savedState({
      playlists: [{
        id: 'p1',
        name: 'Плейлист',
        tracks: [
          { id: 't1', title: 'Первый', path: 'C:\\Music\\1.mp3', fileName: '1.mp3' },
          { id: 't2', title: 'Второй', path: 'C:\\Music\\2.mp3', fileName: '2.mp3' },
          { id: 't3', title: 'Третий', path: 'C:\\Music\\3.mp3', fileName: '3.mp3' },
        ],
      }],
      currentPlaylistID: 'p1',
    }));
    let anchor = st.moveFocus(1, { anchorID: null });
    assert.deepStrictEqual([...st.selection], ['t1']);
    assert.strictEqual(anchor, 't1');
    anchor = st.moveFocus(1, { anchorID: anchor });
    assert.deepStrictEqual([...st.selection], ['t2']);
    assert.strictEqual(anchor, 't2');
    anchor = st.moveFocus(1, { anchorID: anchor });
    assert.deepStrictEqual([...st.selection], ['t3']);
    anchor = st.moveFocus(1, { anchorID: anchor });
    assert.deepStrictEqual([...st.selection], ['t3']);
    anchor = st.moveFocus(-1, { anchorID: anchor });
    assert.deepStrictEqual([...st.selection], ['t2']);
    anchor = st.moveFocus(-1, { anchorID: anchor });
    anchor = st.moveFocus(-1, { anchorID: anchor });
    assert.deepStrictEqual([...st.selection], ['t1']);
    // Shift+стрелка расширяет выделение от якоря.
    anchor = st.moveFocus(1, { extend: true, anchorID: anchor });
    assert.deepStrictEqual([...st.selection], ['t1', 't2']);
    assert.strictEqual(anchor, 't1');
    anchor = st.moveFocus(1, { extend: true, anchorID: anchor });
    assert.deepStrictEqual([...st.selection], ['t1', 't2', 't3']);
    // Без выделения вниз выбирает первый, вверх — последний.
    st.selection = new Set();
    anchor = st.moveFocus(1, { anchorID: null });
    assert.deepStrictEqual([...st.selection], ['t1']);
    st.selection = new Set();
    anchor = st.moveFocus(-1, { anchorID: null });
    assert.deepStrictEqual([...st.selection], ['t3']);
    // Скрытый поиском трек пропускается.
    st.search = 'Третий';
    st.selection = new Set(['t3']);
    st.moveFocus(-1, { anchorID: 't3' });
    assert.deepStrictEqual([...st.selection], ['t3']);
  });

  await test('клавиша S одиночным нажатием останавливает воспроизведение', async () => {
    const st = await stateFromSaved(savedState());
    st.currentTrackID = 't1';
    st.status = '';
    st.handleHotkey('stop');
    assert.strictEqual(st.currentTrackID, null);
    assert.strictEqual(st.status, 'Остановлено');
    assert.strictEqual(st.stopPressTracker, undefined);
  });

  await test('кнопка Стоп, меню и медиаклавиша используют то же действие, что и S', async () => {
    const st = await stateFromSaved(savedState());
    const calls = [];
    st.player = {
      hasTrack: true,
      isPlaying: true,
      stop() { calls.push('stop'); this.hasTrack = false; this.isPlaying = false; },
    };
    st.currentTrackID = 't1';
    st.status = '';
    st.stopFromUserAction();
    assert.deepStrictEqual(calls, ['stop']);
    assert.strictEqual(st.currentTrackID, null);
    assert.strictEqual(st.status, 'Остановлено');
    const appSource = fs.readFileSync(path.join(__dirname, '..', 'src', 'app.js'), 'utf8');
    assert.ok(appSource.includes("$('btn-stop').addEventListener('click', () => state.stopFromUserAction())"),
      'кнопка btn-stop должна вызывать stopFromUserAction');
    assert.ok(!/case 'stop': state\.stopPlayback\(\)/.test(appSource),
      'меню и медиаклавиша stop должны вызывать stopFromUserAction');
  });

  await test('Space всегда запускает выделенный трек, пауза/продолжение — для выделенного текущего', async () => {
    const st = await stateFromSaved(savedState());
    const calls = [];
    st.play = (track) => {
      calls.push(`start:${track.id}`);
      st.currentTrackID = track.id;
    };
    st.player = {
      hasTrack: true,
      isPlaying: true,
      pause() { calls.push('pause'); this.isPlaying = false; },
      play() { calls.push('resume'); this.isPlaying = true; },
      stop() { calls.push('stop'); this.hasTrack = false; this.isPlaying = false; },
    };
    // Играет t1, выделен t2 — Space запускает выделенный t2.
    st.currentTrackID = 't1';
    st.selection = new Set(['t2']);
    st.handleHotkey('playPause');
    assert.deepStrictEqual(calls, ['start:t2']);
    assert.strictEqual(st.currentTrackID, 't2');
    // Выделен текущий трек — Space ставит паузу, повторно продолжает.
    st.selection = new Set(['t2']);
    st.player.hasTrack = true;
    st.player.isPlaying = true;
    calls.length = 0;
    st.handleHotkey('playPause');
    assert.deepStrictEqual(calls, ['pause']);
    assert.strictEqual(st.currentTrackID, 't2');
    st.handleHotkey('playPause');
    assert.deepStrictEqual(calls, ['pause', 'resume']);
    assert.strictEqual(st.currentTrackID, 't2');
    // Другой трек на паузе, выделен t1 — Space запускает t1.
    st.player.isPlaying = false;
    st.selection = new Set(['t1']);
    calls.length = 0;
    st.handleHotkey('playPause');
    assert.deepStrictEqual(calls, ['start:t1']);
    assert.strictEqual(st.currentTrackID, 't1');
    // Без выделения Space переключает текущий трек.
    st.selection = new Set();
    st.player.hasTrack = true;
    st.player.isPlaying = true;
    calls.length = 0;
    st.handleHotkey('playPause');
    assert.deepStrictEqual(calls, ['pause']);
    // S всё ещё останавливает воспроизведение.
    calls.length = 0;
    st.handleHotkey('stop');
    assert.deepStrictEqual(calls, ['stop']);
    assert.strictEqual(st.currentTrackID, null);
    assert.strictEqual(st.status, 'Остановлено');
  });

  await test('toggleColumn возвращает скрытый столбец на место по умолчанию', async () => {
    const st = await stateFromSaved(savedState({ columnDefaultsVersion: 2 }));
    assert.deepStrictEqual(st.orderedVisibleColumns, ['comment', 'trackNumber', 'title', 'duration', 'fileName']);
    st.toggleColumn('artist');
    assert.deepStrictEqual(st.orderedVisibleColumns, ['comment', 'artist', 'trackNumber', 'title', 'duration', 'fileName']);
    st.toggleColumn('comment');
    assert.ok(!st.visibleColumns.has('comment'));
    st.toggleColumn('comment');
    assert.deepStrictEqual(st.orderedVisibleColumns, ['comment', 'artist', 'trackNumber', 'title', 'duration', 'fileName']);
  });

  await test('сортировка по имени файла: столбец/кнопка, числовые префиксы, asc/desc и сохранение', async () => {
    const fileNames = [
      '10 трек.mp3', '2 Будильник.mp3', '1.2 Снегурочка.mp3',
      '11 Волшебный.mp3', '1.1 Три коня.mp3', '3 Частушки.mp3',
    ];
    const tracks = fileNames.map((fileName, i) => ({
      id: `t${i}`,
      title: fileName,
      path: `C:\\Music\\${fileName}`,
      fileName,
    }));
    const st = await stateFromSaved(savedState({
      columnDefaultsVersion: 2,
      visibleColumns: ['fileName'],
      columnOrder: ['fileName'],
      playlists: [{ id: 'p1', name: 'Плейлист', tracks }],
    }));
    assert.deepStrictEqual(st.rows().map((r) => r.index), [0, 1, 2, 3, 4, 5]);
    st.toggleSort('fileName');
    assert.strictEqual(st.sortColumn, 'fileName');
    assert.strictEqual(st.sortAscending, true);
    assert.deepStrictEqual(st.rows().map((r) => r.index), [4, 2, 1, 5, 0, 3]);
    st.toggleSort('fileName');
    assert.strictEqual(st.sortAscending, false);
    assert.deepStrictEqual(st.rows().map((r) => r.index), [3, 0, 5, 1, 2, 4]);
    st.toggleSort('title');
    assert.strictEqual(st.sortColumn, 'title');
    assert.strictEqual(st.sortAscending, true);
    st.setSortAscending(false);
    assert.strictEqual(st.sortAscending, false);
    const persisted = st.persistedState();
    assert.strictEqual(persisted.sortColumn, 'title');
    assert.strictEqual(persisted.sortAscending, false);
    const restored = await stateFromSaved(persisted);
    assert.strictEqual(restored.sortColumn, 'title');
    assert.strictEqual(restored.sortAscending, false);
    restored.clearSort();
    assert.strictEqual(restored.sortColumn, null);
    assert.strictEqual(restored.sortAscending, true);
    assert.deepStrictEqual(restored.rows().map((r) => r.index), [0, 1, 2, 3, 4, 5]);
  });

  await test('следующий/предыдущий идут в порядке выбранной сортировки', async () => {
    const fileNames = ['10.mp3', '2.mp3', '1.mp3'];
    const tracks = fileNames.map((fileName, i) => ({
      id: `t${i}`,
      title: fileName,
      path: `C:\\Music\\${fileName}`,
      fileName,
    }));
    const st = await stateFromSaved(savedState({
      columnDefaultsVersion: 2,
      visibleColumns: ['fileName'],
      columnOrder: ['fileName'],
      playlists: [{ id: 'p1', name: 'Плейлист', tracks }],
    }));
    st.toggleSort('fileName');
    assert.deepStrictEqual(st.rows().map((r) => r.index), [2, 1, 0]);
    const played = [];
    st.play = (track) => {
      played.push(track.id);
      st.currentTrackID = track.id;
    };
    st.currentTrackID = 't2';
    st.next(true);
    assert.deepStrictEqual(played, ['t1']);
    st.previous(true);
    assert.deepStrictEqual(played, ['t1', 't2']);
  });

  await test('сортировка доступна по кнопке в панели и по клику на заголовок столбца', () => {
    const appSource = fs.readFileSync(path.join(__dirname, '..', 'src', 'app.js'), 'utf8');
    const htmlSource = fs.readFileSync(path.join(__dirname, '..', 'src', 'index.html'), 'utf8');
    assert.ok(htmlSource.includes('id="btn-sort-menu"'));
    assert.ok(appSource.includes("$('btn-sort-menu').addEventListener('click'"));
    assert.ok(appSource.includes("state.toggleSort(id)"));
    assert.ok(appSource.includes("state.toggleSort(spec.id)"));
  });

  console.log(`\n${passed} passed, ${failed} failed`);
  if (failed) process.exit(1);
})();
