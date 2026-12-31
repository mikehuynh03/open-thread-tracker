// Builds the app for Linux or Windows into build/open-thread-tracker. scripts/bundle.sh does it on the Mac.
// With --install it also goes to its place, and is started there instead of the copy that runs.
import {execFileSync, spawn} from 'node:child_process';
import fs from 'node:fs';
import {createRequire} from 'node:module';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..'), require = createRequire(import.meta.url);
const {applications, autostart, installed, isLinux, isWindows} = require('../desktop/places.js');
const [flag, ...rest] = process.argv.slice(2);
if (rest.length || flag && flag !== '--install') { console.error('usage: node scripts/bundle.mjs [--install]'); process.exit(2); }
if (!isLinux && !isWindows) { console.error('On the Mac use scripts/bundle.sh.'); process.exit(2); }

const exe = name => isWindows ? name+'.exe' : name;
const run = (program, args, options) => execFileSync(program, args, {cwd:root, stdio:'inherit', ...options});
const ask = (program, args) => execFileSync(program, args, {cwd:root, encoding:'utf8'}).trim();

const desktop = path.join(root, 'desktop'), built = path.join(root, 'build/open-thread-tracker');
// npm is a script on Windows, and only a shell starts those.
run('npm', ['ci', '--no-audit', '--no-fund'], {cwd:desktop, shell:isWindows});
// It only gets its program at the first use.
run(process.execPath, [path.join(desktop, 'node_modules/electron/install.js')]);

const swift = ['build', '-c', 'release', '--product', 'tracker-host', ...isLinux ? ['--static-swift-stdlib'] : []];
run('swift', swift);
const products = ask('swift', [...swift, '--show-bin-path']);

fs.rmSync(built, {recursive:true, force:true});
fs.cpSync(path.join(desktop, 'node_modules/electron/dist'), built, {recursive:true, verbatimSymlinks:true});
fs.renameSync(path.join(built, exe('electron')), path.join(built, exe('open-thread-tracker')));
fs.rmSync(path.join(built, 'resources/default_app.asar'), {force:true});
const app = path.join(built, 'resources/app');
fs.mkdirSync(path.join(app, 'bin'), {recursive:true});
for (const name of fs.readdirSync(desktop)) if (/\.(js|png|ico)$|^package\.json$/.test(name)) fs.copyFileSync(path.join(desktop, name), path.join(app, name));
fs.cpSync(path.join(root, 'Sources/TrackerApp/Web'), path.join(app, 'Web'), {recursive:true});
fs.copyFileSync(path.join(root, 'LICENSE'), path.join(app, 'LICENSE'));
fs.copyFileSync(path.join(products, exe('tracker-host')), path.join(app, 'bin', exe('tracker-host')));
if (isWindows) {
  // Swift's own libraries, so the app doesn't need the toolchain that built it.
  const runtime = path.dirname(ask('where', ['swiftCore.dll']).split(/\r?\n/)[0]);
  for (const name of fs.readdirSync(runtime)) if (/\.dll$/i.test(name)) fs.copyFileSync(path.join(runtime, name), path.join(app, 'bin', name));
}
console.log('Built '+built);
if (!flag) process.exit();

const program = path.join(installed, exe('open-thread-tracker')), fresh = installed+'.new', old = installed+'.old';
fs.rmSync(fresh, {recursive:true, force:true});
fs.cpSync(built, fresh, {recursive:true, verbatimSymlinks:true});

if (isLinux) {
  // Without one of the two Chromium can't lock its pages in. Ubuntu forbids the first to programs it doesn't know.
  const isFree = () => { try { execFileSync('unshare', ['--user', '--map-root-user', 'true'], {stdio:'ignore'}); return true; } catch { return false; } };
  if (!isFree()) {
    const sandbox = path.join(fresh, 'chrome-sandbox');
    console.log('This system needs one file of the app to belong to root, for the sandbox around its page. sudo may ask for your password.');
    run('sudo', ['chown', 'root:root', sandbox]);
    run('sudo', ['chmod', '4755', sandbox]);
  }
}

end();
fs.rmSync(old, {recursive:true, force:true});
if (fs.existsSync(installed)) fs.renameSync(installed, old);
try { fs.renameSync(fresh, installed); } catch (error) {
  if (fs.existsSync(old)) fs.renameSync(old, installed);
  throw error;
}
fs.rmSync(old, {recursive:true, force:true});

if (isLinux) {
  const quoted = '"'+program.replace(/["`$\\]/g, '\\$&').replaceAll('%', '%%')+'"';
  const entry = `[Desktop Entry]
Type=Application
Name=Open Thread Tracker
Comment=Every local Claude Code session in a floating row
Exec=${quoted} --ozone-platform=x11
Icon=${path.join(installed, 'resources/app/icon.png')}
Terminal=false
Categories=Development;
`;
  fs.mkdirSync(path.dirname(applications), {recursive:true});
  fs.writeFileSync(applications, entry);
  if (fs.existsSync(autostart)) fs.writeFileSync(autostart, entry);
} else {
  const link = path.join(process.env.APPDATA, 'Microsoft/Windows/Start Menu/Programs/Open Thread Tracker.lnk');
  // The names go in as variables, so nothing in them is read as a command.
  run('powershell', ['-NoProfile', '-Command', '$s = (New-Object -ComObject WScript.Shell).CreateShortcut($env:LINK); $s.TargetPath = $env:PROGRAM; $s.IconLocation = $env:ICON; $s.Save()'],
    {env:{...process.env, LINK:link, PROGRAM:program, ICON:path.join(installed, 'resources/app/icon.ico')}});
}

const child = spawn(program, isLinux ? ['--ozone-platform=x11'] : [], {detached:true, stdio:'ignore'});
const isOver = await new Promise(resolve => { child.once('exit', () => resolve(true)); child.once('error', () => resolve(true)); setTimeout(resolve, 4000, false); });
if (isOver) {
  console.error('It is installed, but did not keep running. Start it in a terminal to see why: '+program);
  process.exit(1);
}
child.unref();
console.log('Installed and started '+program);
if (process.stdin.isTTY) {
  if (isLinux) run('bash', ['scripts/setup.sh']);
  else {
    const {createInterface} = await import('node:readline/promises');
    const menu = createInterface({input:process.stdin, output:process.stdout});
    try {
      for (const editor of ['code','code-insiders','cursor','kiro','antigravity-ide','windsurf','codium']) {
        const installed = process.env.PATH.split(path.delimiter).some(dir => fs.existsSync(path.join(dir, editor+'.cmd')));
        if (!installed || !/^y(es)?$/i.test(await menu.question('Connect '+editor+' for terminal selection and resume? [y/N] '))) continue;
        try { run(process.execPath, ['scripts/connect-editor.mjs', editor]); }
        catch { console.error('Retry with node scripts/connect-editor.mjs '+editor); }
      }
    } finally { menu.close(); }
  }
}

function end() {
  // Only what runs from there. A copy under test goes on, and so do the editors that the app has started.
  if (isWindows) {
    const running = () => execFileSync('powershell', ['-NoProfile', '-Command', '(Get-Process open-thread-tracker, tracker-host -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)".StartsWith($env:FOLDER, "OrdinalIgnoreCase") }).Id'],
      {env:{...process.env, FOLDER:installed+path.sep}, encoding:'utf8'}).split(/\s+/).filter(Boolean);
    for (const force of [[], ['/F']]) {
      for (const pid of running()) try { execFileSync('taskkill', [...force, '/PID', pid], {stdio:'ignore'}); } catch {}
      for (let i = 0; i < 6 && running().length; i++) pause(500);
    }
    return;
  }
  const running = () => fs.readdirSync('/proc').filter(name => {
    if (!/^\d+$/.test(name)) return false;
    try { return fs.readlinkSync(`/proc/${name}/exe`).replace(/ \(deleted\)$/, '') === program; } catch { return false; }
  });
  for (const signal of ['SIGTERM', 'SIGKILL']) {
    for (const pid of running()) try { process.kill(+pid, signal); } catch {}
    for (let i = 0; i < 30 && running().length; i++) pause(100);
  }
}

function pause(ms) { Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms); }
