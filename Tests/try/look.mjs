// Checks the built app on Linux or Windows with invented sessions, and with the real pointer and keyboard of the desktop it runs on.
// The host does nothing to invented sessions, so this is about the window and the page. The Swift tests are about what an action does.
// Build it first with scripts/bundle.mjs. Linux needs xdotool and a window manager, Windows nothing more.
// With TRACKER_PICTURES=<folder> it leaves a picture of the screen there after each check. On Linux that needs ImageMagick.
import assert from 'node:assert/strict';
import {execFileSync, spawn} from 'node:child_process';
import {once} from 'node:events';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..'), isWindows = process.platform === 'win32';
const built = path.join(root, 'build/open-thread-tracker'), program = path.join(built, isWindows ? 'open-thread-tracker.exe' : 'open-thread-tracker');
const work = fs.mkdtempSync(path.join(os.tmpdir(), 'tracker-')), port = 9300+process.pid%500;
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

const fixture = path.join(work, 'state.json');
const sample = JSON.parse(fs.readFileSync(path.join(root, 'Tests/PageChecks/row.json'), 'utf8'));
for (const thread of sample.threads) {
  thread.title = thread.sessions.at(-1).title;
  thread.state = thread.sessions.at(-1).state;
  for (const session of thread.sessions) Object.assign(session, {canReopen:true, atMenu:false, day:'today', working:session.working ?? false, canUsePane:true});
}
fs.writeFileSync(fixture, JSON.stringify(sample));

// Windows has no tool for this, but PowerShell reaches its functions.
const shell = isWindows && spawn('powershell', ['-NoProfile', '-Command', '-'], {stdio:['pipe', 'pipe', 'inherit']});
if (shell) shell.stdin.write(`Add-Type -AssemblyName System.Windows.Forms
Add-Type -Name U -Namespace W -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y); [DllImport("user32.dll")] public static extern void mouse_event(int f, int x, int y, int d, int e); [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(long p); [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr w, out int p); [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr w, int f);'
[W.U]::SetProcessDPIAware() | Out-Null
`);
async function ps(command) {
  shell.stdin.write(command+'; "done"\n');
  let text = '';
  while (!/^done\r?$/m.test(text)) text += (await once(shell.stdout, 'data'))[0];
  return text.replace(/^done\r?\n?/m, '').trim();
}
const x = (...args) => execFileSync('xdotool', args.map(String), {encoding:'utf8'}).trim();

const pointer = {
  at:{x:200, y:500},
  async jump(x1, y1) {
    this.at = {x:Math.round(x1), y:Math.round(y1)};
    if (isWindows) {
      // A set place alone isn't always told to the windows.
      await ps(`[W.U]::SetCursorPos(${this.at.x}, ${this.at.y}) | Out-Null; [W.U]::mouse_event(1, 0, 0, 0, 0)`);
    } else x('mousemove', this.at.x, this.at.y);
  },
  async to(x1, y1) {
    const from = this.at;
    for (let i = 1; i <= 8; i++) { await this.jump(from.x+(x1-from.x)*i/8, from.y+(y1-from.y)*i/8); await pause(20); }
    await pause(80);
  },
  async button(name, on) {
    if (isWindows) await ps(`[W.U]::mouse_event(${{left:[4, 2], right:[16, 8]}[name][+on]}, 0, 0, 0, 0)`);
    else x(on ? 'mousedown' : 'mouseup', name === 'left' ? 1 : 3);
  },
  async click(name = 'left') { await this.button(name, true); await pause(40); await this.button(name, false); await pause(100); },
};
async function type(text) {
  if (isWindows) await ps(`[System.Windows.Forms.SendKeys]::SendWait('${{Down:'{DOWN}', Return:'{ENTER}', Escape:'{ESC}'}[text] ?? text}')`);
  else if (/^[A-Z]/.test(text)) x('key', text);
  else x('type', '--delay', 40, text);
  await pause(150);
}
// Which program gets a click here?
async function ownerAt(x1, y1) {
  if (isWindows) return +(await ps(`$p = 0; [W.U]::GetWindowThreadProcessId([W.U]::GetAncestor([W.U]::WindowFromPoint(${Math.round(y1)}L * 4294967296L + ${Math.round(x1)}L), 2), [ref]$p) | Out-Null; $p`));
  await pointer.jump(x1, y1);
  const window = x('getmouselocation', '--shell').match(/WINDOW=(\d+)/)[1];
  try { return +execFileSync('xdotool', ['getwindowpid', window], {encoding:'utf8', stdio:['ignore', 'pipe', 'ignore']}); } catch { return 0; }
}

const env = {...process.env, TRACKER_FIXTURE:fixture, XDG_DATA_HOME:work, LOCALAPPDATA:work};
const args = ['--remote-debugging-port='+port, '--remote-allow-origins=*', '--inspect='+(port+1000), ...isWindows ? [] : ['--ozone-platform=x11']];
// Chromium's own box needs a file that belongs to root, which only an installed copy has.
if (!isWindows && !(fs.statSync(path.join(built, 'chrome-sandbox')).mode & 0o4000)) args.push('--no-sandbox');
const app = spawn(program, args, {env, stdio:'ignore'});
let socket, number = 0;
const answers = new Map();

async function page(code) {
  const id = ++number;
  socket.send(JSON.stringify({id, method:'Runtime.evaluate', params:{expression:code, returnByValue:true, awaitPromise:true}}));
  const {result} = await new Promise((resolve, reject) => {
    answers.set(id, resolve);
    // The first one can take a while on a slow computer.
    setTimeout(() => reject(new Error('The page gave no answer')), 20000).unref();
  });
  if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description ?? 'failed: '+code);
  return result.result.value;
}
async function until(what, code, ms = 5000) {
  const end = Date.now()+ms;
  let last;
  do { last = await page(code); if (last) return last; await pause(50); } while (Date.now() < end);
  assert.fail(`${what}: not within ${ms} ms`);
}
// The middle of a part of the page, in pixels of the screen.
async function place(selector) {
  const [x1, y1] = await until(selector+' is there', `(() => { const node = document.querySelector(${JSON.stringify(selector)}); if (!node) return; const r = node.getBoundingClientRect();
    return r.width && [(screenX+r.x+r.width/2)*devicePixelRatio, (screenY+r.y+r.height/2)*devicePixelRatio]; })()`);
  return [x1, y1];
}
const away = () => pointer.to(200, 500);


let inner, count = 0;
const replies = new Map();
async function main(code) {
  if (!inner) {
    const [target] = await (await fetch(`http://127.0.0.1:${port+1000}/json`)).json();
    inner = new WebSocket(target.webSocketDebuggerUrl);
    inner.onmessage = ({data}) => { const m = JSON.parse(data); replies.get(m.id)?.(m.result); };
    await new Promise(resolve => { inner.onopen = resolve; });
  }
  const id = ++count;
  inner.send(JSON.stringify({id, method:'Runtime.evaluate', params:{expression:`(() => { const {BrowserWindow} = require('electron'), w = BrowserWindow.getAllWindows()[0]; ${code} })()`, includeCommandLineAPI:true, returnByValue:true}}));
  const got = await new Promise(resolve => replies.set(id, resolve));
  return got.exceptionDetails ? 'threw '+got.exceptionDetails.exception?.description : got.result.value;
}
const t0 = Date.now();
async function st(label) {
  const front = await ps(`$w = [W.U]::GetForegroundWindow(); $p = 0; [W.U]::GetWindowThreadProcessId($w, [ref]$p) | Out-Null; "$w " + (Get-Process -Id $p -ErrorAction SilentlyContinue).ProcessName + ' | ' + (Get-Process -Id $p -ErrorAction SilentlyContinue).MainWindowTitle`);
  console.log(`[${Date.now()-t0}] ${label}\n   front: ${front}\n   main: ${JSON.stringify(await main('return {focused:w.isFocused(), focusable:w.isFocusable(), page:w.webContents.isFocused(), log:(globalThis.seen ?? []).splice(0)}'))}\n   page: ${JSON.stringify(await page(`({has:document.hasFocus(), active:document.activeElement?.tagName, fan:!!document.querySelector('.fan'), finder:!!document.querySelector('.finder:not([inert])'), shape:document.querySelector('.shape').className, moves:(window.moves ?? []).splice(0).slice(-6)})`))}`);
}
const checks = {
  async 'look'() {
    await pause(2000);
    await main(`globalThis.seen = []; const at = Date.now(); for (const name of ['setIgnoreMouseEvents', 'setFocusable', 'focus', 'blur']) { const old = w[name].bind(w); w[name] = (...a) => { seen.push([Date.now()-at, name, ...a.filter(x => typeof x !== 'object')].join(' ')); return old(...a); }; }
      for (const name of ['focus', 'blur']) w.on(name, () => seen.push((Date.now()-at)+' event '+name));`);
    await page(`window.moves = []; for (const n of ['mousemove', 'mouseleave', 'mousedown', 'mouseup']) document.documentElement.addEventListener(n, e => moves.push(n+' '+e.clientX+','+e.clientY), true)`);
    await st('start');
    await pointer.to(...await place('.p[data-pj=pond]')); await st('on pond');
    await pointer.to(...await place('.tool.find')); await pointer.click(); await pause(500); await st('find open');
    await type('fish'); await st('typed');
    await type('Escape'); await pause(150); await st('Escape'); await pause(1500); await st('Escape, later');
    await main('w.blur()'); await pause(300); await st('after blur()');
    await away(); await pause(700); await st('away');
    await pointer.to(...await place('.p[data-pj=garden]')); await pause(500); await st('on garden before any menu');
    await away(); await pause(700);
    await pointer.to(...await place('.p[data-pj=pond]')); await pointer.to(...await place('.fan .photo')); await st('on the photo');
    await pointer.click('right'); await pause(500); await st('menu open'); await picture('menu');
    await pointer.to(pointer.at.x+30, pointer.at.y+12); await pointer.click(); await pause(600); await st('chosen');
    await away(); await pause(700); await st('away again');
    await pointer.to(...await place('.p[data-pj=garden]')); await pause(500); await st('on garden after the menu'); await picture('garden after the menu');
    await pointer.jump(pointer.at.x+3, pointer.at.y+2); await pause(500); await st('and 3 px on');
    await away(); await pause(9000); await pointer.to(...await place('.p[data-pj=garden]')); await pause(500); await st('on garden 9 s later');
  },
};

// It has to be a window of X11 there. Electron only takes that at its start, so the app starts a second copy of itself and ends.
async function startsUnderWayland() {
  const other = String(port+500), mine = args.filter(one => one !== '--ozone-platform=x11').map(one => one.replace(String(port), other));
  const first = spawn(program, mine, {env:{...env, WAYLAND_DISPLAY:'none'}, stdio:'ignore'});
  try {
    for (const end = Date.now()+15000; ; await pause(200)) {
      try { if ((await (await fetch(`http://127.0.0.1:${other}/json`)).json()).some(t => t.url === 'tracker://app/row.html')) break; } catch {}
      assert.ok(Date.now() < end, 'no window came');
    }
    assert.equal(first.exitCode, 0, 'the first copy has ended');
  } finally { try { execFileSync('pkill', ['-f', '--', '--remote-debugging-port='+other]); } catch {} }
}

const pictures = process.env.TRACKER_PICTURES;
async function picture(name) {
  if (!pictures) return;
  const file = path.resolve(pictures, name.replaceAll(/[^a-z]+/gi, '-')+'.png');
  fs.mkdirSync(pictures, {recursive:true});
  if (isWindows) await ps(`Add-Type -AssemblyName System.Drawing; $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $i = New-Object Drawing.Bitmap $b.Width, $b.Height; [Drawing.Graphics]::FromImage($i).CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size); $i.Save('${file}')`);
  else execFileSync('import', ['-window', 'root', file]);
}

let failed = 0, terminal;
try {
  let target;
  for (const end = Date.now()+20000; !target;) {
    await pause(200);
    try { target = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find(t => t.url === 'tracker://app/row.html'); } catch {}
    if (Date.now() > end) throw new Error('The app did not start');
  }
  socket = new WebSocket(target.webSocketDebuggerUrl);
  socket.onmessage = ({data}) => { const message = JSON.parse(data); answers.get(message.id)?.(message); };
  await new Promise((resolve, reject) => {
    socket.onopen = resolve;
    socket.onerror = () => reject(new Error('The page can not be reached'));
  });
  // He works in a terminal, and that has the keyboard.
  if (isWindows) terminal = await ps(`(Start-Process cmd '/c title garden & ping -n 300 127.0.0.1' -PassThru).Id; Start-Sleep 2`);
  for (const [name, check] of Object.entries(checks)) {
    try { await check(); console.log('ok   '+name); } catch (error) { failed++; console.log('FAIL '+name+'\n     '+error.message); await picture('FAIL '+name); await away(); }
    await picture(name);
  }
  const ended = once(app, 'exit');
  if (isWindows) execFileSync('taskkill', ['/PID', String(app.pid)], {stdio:'ignore'}); else app.kill();
  if (await Promise.race([ended.then(() => false), pause(5000).then(() => true)])) { failed++; console.log('FAIL it ends when asked to'); }
  else console.log('ok   it ends when asked to');
  if (!isWindows) try { await startsUnderWayland(); console.log('ok   it starts itself again under Wayland'); }
  catch (error) { failed++; console.log('FAIL it starts itself again under Wayland\n     '+error.message); }
} catch (error) {
  failed++;
  console.log('FAIL '+error.message);
} finally {
  app.kill('SIGKILL');
  if (terminal) try { execFileSync('taskkill', ['/F', '/T', '/PID', terminal], {stdio:'ignore'}); } catch {}
  if (shell) shell.kill();
  socket?.close();
  await pause(300);
  const log = path.join(work, 'open-thread-tracker/tracker.log');
  if (failed && fs.existsSync(log)) console.log(fs.readFileSync(log, 'utf8'));
  fs.rmSync(work, {recursive:true, force:true, maxRetries:5});
}
process.exit(failed ? 1 : 0);
