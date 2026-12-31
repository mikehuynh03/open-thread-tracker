// Start at login. It is asked for each time, because he can also change it in the settings of his desktop.
const {app} = require('electron');
const fs = require('node:fs'), path = require('node:path');
const {applications, autostart, installed, isWindows} = require('./places');

const real = file => { try { return fs.realpathSync(file); } catch { return file; } };

module.exports = {
  // Any other copy may be gone at the next login.
  isInstalled:real(path.dirname(process.execPath)) === real(installed),
  isOn:() => isWindows ? app.getLoginItemSettings().openAtLogin : fs.existsSync(autostart),
  set(on) {
    if (isWindows) return app.setLoginItemSettings({openAtLogin:on});
    if (!on) return fs.rmSync(autostart, {force:true});
    fs.mkdirSync(path.dirname(autostart), {recursive:true});
    fs.copyFileSync(applications, autostart);
  },
};
