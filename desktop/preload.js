const {contextBridge, ipcRenderer} = require('electron');

// The page talks to the Mac app this way, and to nothing else.
contextBridge.exposeInMainWorld('webkit', {messageHandlers:{tracker:{postMessage(message) { ipcRenderer.send('page', message); }}}});
