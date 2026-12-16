'use strict';

// Одноразовая миграция данных Electron-версии со старого имени megamp
// на theatramp. Блок активен в сборках 85–89 включительно; после сборки 89
// миграцию можно закомментировать/удалить вместе с её вызовом в main.js.

const LEGACY_MIGRATION_FIRST_BUILD = 85;
const LEGACY_MIGRATION_LAST_BUILD = 89;
const LEGACY_APP_NAME = 'megamp';
const MIGRATION_FILES = ['state.json', 'hotkeys.json'];

function isLegacyMigrationBuild(buildNumber) {
  const value = Number(buildNumber);
  return Number.isInteger(value)
    && value >= LEGACY_MIGRATION_FIRST_BUILD
    && value <= LEGACY_MIGRATION_LAST_BUILD;
}

function isAbsoluteTrackPath(p) {
  if (!p) return false;
  if (p.startsWith('/') || p.startsWith('\\\\')) return true;
  if (/^[A-Za-z]:[\\/]/.test(p)) return true;
  return require('path').isAbsolute(p);
}

// Относительные пути треков в state.json считаются от папки старого файла.
// После переноса в новую папку превращаем их в абсолютные, чтобы ссылки на
// музыку не потерялись (старая папка при этом не удаляется).
function absolutizeRelativeTrackPaths(data, oldDirectory) {
  const path = require('path');
  if (!data || typeof data !== 'object' || !Array.isArray(data.playlists)) return data;
  for (const playlist of data.playlists) {
    if (!playlist || !Array.isArray(playlist.tracks)) continue;
    for (const track of playlist.tracks) {
      if (!track || typeof track.path !== 'string' || !track.path) continue;
      if (isAbsoluteTrackPath(track.path)) continue;
      track.path = path.resolve(oldDirectory, track.path);
    }
  }
  return data;
}

let tempCounter = 0;

function writeFileAtomic(filePath, content) {
  const fs = require('fs');
  const path = require('path');
  const dir = path.dirname(filePath);
  fs.mkdirSync(dir, { recursive: true });
  const tmp = `${filePath}.migrating-${process.pid}-${Date.now()}-${++tempCounter}`;
  try {
    fs.writeFileSync(tmp, content);
    fs.renameSync(tmp, filePath);
  } catch (err) {
    try { fs.unlinkSync(tmp); } catch (_) { /* ignore */ }
    throw err;
  }
}

function migrateLegacyUserData(options = {}) {
  const fs = require('fs');
  const path = require('path');
  const { oldDir, newDir, buildNumber, logger } = options;
  const result = { migrated: [], skipped: [], errors: [] };
  if (!isLegacyMigrationBuild(buildNumber)) return result;
  if (!oldDir || !newDir) return result;

  const oldResolved = path.resolve(oldDir);
  const newResolved = path.resolve(newDir);
  if (oldResolved === newResolved) return result;

  let oldStat;
  try { oldStat = fs.statSync(oldResolved); } catch (_) { return result; }
  if (!oldStat.isDirectory()) return result;

  try {
    fs.mkdirSync(newResolved, { recursive: true });
  } catch (err) {
    result.errors.push(`mkdir: ${err && err.message ? err.message : err}`);
    if (logger && typeof logger.warn === 'function') {
      logger.warn('theatramp: не удалось создать папку для миграции', err);
    }
    return result;
  }

  for (const name of MIGRATION_FILES) {
    const src = path.join(oldResolved, name);
    const dst = path.join(newResolved, name);
    try {
      let srcStat;
      try { srcStat = fs.statSync(src); } catch (_) { result.skipped.push(name); continue; }
      if (!srcStat.isFile()) { result.skipped.push(name); continue; }
      if (fs.existsSync(dst)) { result.skipped.push(name); continue; }

      if (name === 'state.json') {
        let content;
        try {
          const raw = fs.readFileSync(src, 'utf8');
          const parsed = JSON.parse(raw);
          absolutizeRelativeTrackPaths(parsed, oldResolved);
          content = `${JSON.stringify(parsed, null, 2)}\n`;
        } catch (_) {
          // Повреждённый/нестандартный JSON всё равно сохраняем как есть.
          content = fs.readFileSync(src);
        }
        writeFileAtomic(dst, content);
      } else {
        writeFileAtomic(dst, fs.readFileSync(src));
      }
      result.migrated.push(name);
    } catch (err) {
      const message = `${name}: ${err && err.message ? err.message : err}`;
      result.errors.push(message);
      if (logger && typeof logger.warn === 'function') {
        logger.warn('theatramp: ошибка миграции данных', message);
      }
    }
  }
  return result;
}

module.exports = {
  LEGACY_MIGRATION_FIRST_BUILD,
  LEGACY_MIGRATION_LAST_BUILD,
  LEGACY_APP_NAME,
  MIGRATION_FILES,
  isLegacyMigrationBuild,
  absolutizeRelativeTrackPaths,
  migrateLegacyUserData,
};
