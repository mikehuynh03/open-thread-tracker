// The same folders as `Platform.data` in Platform.swift.
const os = require('node:os'), path = require('node:path');

const {env, platform} = process;
const isWindows = platform === 'win32', isLinux = platform === 'linux';
const xdg = (value, usual) => value && path.isAbsolute(value) ? value : path.join(os.homedir(), usual);
const local = env.LOCALAPPDATA ?? path.join(os.homedir(), 'AppData/Local');

module.exports = {
  isWindows, isLinux,
  data:path.join(isWindows ? local : xdg(env.XDG_DATA_HOME, '.local/share'), 'open-thread-tracker'),
  // Where `scripts/bundle.mjs --install` puts the app.
  installed:isWindows ? path.join(local, 'Programs/Open Thread Tracker') : path.join(os.homedir(), '.local/opt/open-thread-tracker'),
  autostart:path.join(xdg(env.XDG_CONFIG_HOME, '.config'), 'autostart/open-thread-tracker.desktop'),
  applications:path.join(xdg(env.XDG_DATA_HOME, '.local/share'), 'applications/open-thread-tracker.desktop'),
};
