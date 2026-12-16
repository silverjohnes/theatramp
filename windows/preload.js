'use strict';

const { contextBridge, ipcRenderer, webUtils } = require('electron');

contextBridge.exposeInMainWorld('theatramp', {
  stateLoad: () => ipcRenderer.invoke('state:load'),
  stateSave: (state) => ipcRenderer.send('state:save', state),
  stateSnapshot: (state) => ipcRenderer.send('state:snapshot', state),
  onRequestState: (callback) => {
    ipcRenderer.on('app:request-state', () => callback());
  },

  hotkeysLoad: () => ipcRenderer.invoke('hotkeys:load'),
  hotkeysSave: (hotkeys) => ipcRenderer.invoke('hotkeys:save', hotkeys),
  onHotkeysChanged: (callback) => {
    ipcRenderer.on('hotkeys:changed', (_e, hotkeys) => callback(hotkeys));
  },

  openFilesDialog: () => ipcRenderer.invoke('dialog:openFiles'),
  openFolderDialog: () => ipcRenderer.invoke('dialog:openFolder'),
  expandPaths: (paths) => ipcRenderer.invoke('fs:expand', paths),
  loadTrack: (filePath) => ipcRenderer.invoke('track:load', filePath),
  preparePlayback: (filePath) => ipcRenderer.invoke('playback:prepare', filePath),
  saveExport: (payload) => ipcRenderer.invoke('dialog:saveExport', payload),
  showError: (title, message) => ipcRenderer.invoke('dialog:error', { title, message }),

  getPathForFile: (file) => {
    try {
      return webUtils.getPathForFile(file);
    } catch (_) {
      return file && file.path ? file.path : '';
    }
  },

  openTagEditor: (track) => ipcRenderer.invoke('tag:open', track),
  getTagInitial: () => ipcRenderer.invoke('tag:getInitial'),
  closeTagWindow: () => ipcRenderer.invoke('tag:close'),
  saveTags: (payload) => ipcRenderer.invoke('tags:save', payload),
  onTagsSaved: (callback) => {
    ipcRenderer.on('tags:saved', (_e, update) => callback(update));
  },

  openSettings: (tab) => ipcRenderer.invoke('settings:open', tab || 'hotkeys'),
  closeSettingsWindow: () => ipcRenderer.invoke('settings:close'),
  onSettingsTab: (callback) => {
    ipcRenderer.on('settings:tab', (_e, tab) => callback(tab));
  },
  getVersion: () => ipcRenderer.invoke('app:version'),

  showInFolder: (filePath) => ipcRenderer.invoke('shell:showInFolder', filePath),
  copyText: (text) => ipcRenderer.invoke('clipboard:writeText', text),

  sysvolGet: () => ipcRenderer.invoke('sysvol:get'),
  sysvolSet: (value) => ipcRenderer.send('sysvol:set', value),
  onSysvolValue: (callback) => {
    ipcRenderer.on('sysvol:value', (_e, value) => callback(value));
  },
  onSysvolAvailability: (callback) => {
    ipcRenderer.on('sysvol:availability', (_e, available) => callback(available));
  },

  onMenuAction: (callback) => {
    ipcRenderer.on('menu:action', (_e, action) => callback(action));
  },
  onMediaKey: (callback) => {
    ipcRenderer.on('media-key', (_e, action) => callback(action));
  },
});
