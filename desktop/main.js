// The window of the tracker on Linux and Windows, as RowPanel.swift and Page.swift are on the Mac. What it shows and what a click does
// comes from `tracker-host`, which holds the same code as the Mac app.
const {app, BrowserWindow, Menu, Tray, clipboard, ipcMain, nativeImage, protocol, screen, shell} = require('electron');
const {spawn} = require('node:child_process');
const fs = require('node:fs'), path = require('node:path'), readline = require('node:readline');
const {data, isLinux, isWindows} = require('./places');
const editors = require('./editors'), lavish = require('./lavish'), login = require('./login');

// Under Wayland no window can choose its place or stay in front, so the row is one of X11 there too. Electron reads this before it reads this file.
const x11 = '--ozone-platform=x11';
if (isLinux && process.env.WAYLAND_DISPLAY && !process.argv.includes(x11)) {
  // Not `app.relaunch`: its new copy may no longer use the sandbox's file that belongs to root, and ends at once.
  spawn(process.execPath, [x11, ...process.argv.slice(1)], {detached:true, stdio:'inherit'}).unref();
  return app.exit();
}
app.setPath('userData', path.join(data, 'desktop'));
if (!app.requestSingleInstanceLock()) return app.exit();

protocol.registerSchemesAsPrivileged([{scheme:'tracker', privileges:{standard:true, secure:true}}]);
Menu.setApplicationMenu(null);

const page = 'tracker://app/row.html', web = path.join(__dirname, 'Web');
const pictures = path.join(process.env.TRACKER_FIXTURE ? path.dirname(process.env.TRACKER_FIXTURE) : data, 'pictures');
const types = {html:'text/html', css:'text/css', js:'text/javascript', jpg:'image/jpeg', svg:'image/svg+xml', png:'image/png', ico:'image/x-icon', gif:'image/gif', webp:'image/webp'};
// A maximized window has its buttons up there.
const titleBar = 40;

let window, host, tray, menu, ending = false;
let isLoaded = false, isClear = true, isPressed = false, isTyping = false, isGivingBack = false, isIgnoring;
let state, tucked = false, held = false, place = null, orca, room = {}, hot = [], pulled;

// What the host was asked to do and hasn't answered yet, with the sessions of a delete.
const waiting = new Map();

const tell = message => { if (host?.stdin.writable) host.stdin.write(JSON.stringify(message)+'\n'); };
const run = code => { if (isLoaded && !ending) window.webContents.executeJavaScript(code).catch(() => {}); };
const call = (name, ...values) => run(`tracker.${name}(${values.map(v => JSON.stringify(v ?? null)).join()})`);

function draw() {
  call('tuck', tucked);
  call('hold', held);
  call('place', place);
  if (state) call('update', state);
}

// The display that Orca is on, or else the main one.
function display() {
  if (!orca) return screen.getPrimaryDisplay();
  return screen.getDisplayNearestPoint(screen.screenToDipPoint({x:Math.round(orca.x+orca.width/2), y:Math.round(orca.y+orca.height/2)}));
}

// In mid-pull the page keeps its size and its place.
function follow() {
  if (!window || isPressed) return;
  const {x, y, width, height} = display().workArea, now = window.getBounds();
  const next = {x, y:y+titleBar, width, height:height-titleBar};
  if (Object.keys(next).every(key => next[key] === now[key])) return;
  window.setBounds(next);
  cut();
}

const whole = ({x, y, width, height}) => ({x:Math.floor(x), y:Math.floor(y), width:Math.ceil(x+width)-Math.floor(x), height:Math.ceil(y+height)-Math.floor(y)});

// Linux takes the shape of the window and the part of it that takes clicks. On Windows `watch` looks where the pointer is.
function cut() {
  if (!isLinux || !window) return;
  const {scaleFactor} = display(), {width, height} = window.getBounds(), all = {x:0, y:0, width, height};
  // What he pulls is no longer where it was, and the pointer would seem to leave it.
  tell({type:'hot', rects:(isPressed ? [all] : hot).map(r => whole({x:r.x*scaleFactor, y:r.y*scaleFactor, width:r.width*scaleFactor, height:r.height*scaleFactor}))});
  // Electron takes no rectangles at all for a window without any part to show.
  const shown = isClear ? [room.width === undefined ? all : room] : pulled ? [pulled] : hot;
  window.setShape(shown.map(whole));
}

function watch() {
  if (!window || isPressed || ending) return;
  const {x, y} = screen.getCursorScreenPoint(), at = window.getBounds();
  const ignore = !hot.some(r => x-at.x >= r.x && x-at.x < r.x+r.width && y-at.y >= r.y && y-at.y < r.y+r.height);
  if (ignore === isIgnoring) return;
  isIgnoring = ignore;
  window.setIgnoreMouseEvents(ignore);
  if (tucked) return;
  // A pointer that rests by now sends the page no move of its own.
  if (ignore) call('leave'); else call('pointer', x-at.x, y-at.y);
}

function type(on) {
  isTyping = on;
  if (isLinux) return tell({type:'typing', on});
  isGivingBack = !on && window.isFocused();
  // A window that can't have the keyboard isn't told that it lost it, and its page would go on as if it had it. So it loses it first.
  if (isGivingBack) return window.blur();
  window.setFocusable(on);
  if (on) window.focus();
}

function showMenu(name) {
  let isChosen = false;
  // Its keys would go to the window in front otherwise, and Escape there stops a Claude.
  if (isLinux) tell({type:'typing', on:true});
  menu = Menu.buildFromTemplate([{label:`Remove “${name.replaceAll('&', '&&')}”`, click() { isChosen = true; }}]);
  // The click can come after this.
  menu.popup({window, callback() { menu = null; if (isLinux) tell({type:'typing', on:isTyping}); setImmediate(() => call('menuEnded', isChosen)); }});
}

function receive(message) {
  switch (message.type) {
    case 'room': room = message; return cut();
    case 'hot': hot = message.rects; return cut();
    case 'press': isPressed = message.on; pulled = null; follow(); return cut();
    // Only what is on show can be seen of it, where nothing can be clear.
    case 'pulled': if (isClear) return; pulled = message.rect; return cut();
    case 'typing': return type(message.on);
    case 'menu': return message.name === null ? menu?.closePopup(window) : showMenu(message.name);
    case 'tuck': tucked = message.on; showTucked(); return tell(message);
    case 'place':
      // Kept here too, or the next `draw` would send the one before it.
      place = message.corner ? {corner:message.corner, x:message.x, y:message.y} : null;
      return tell({type:'place', place});
    case 'open': case 'answer': case 'delete':
      waiting.set(message.action, message.ids);
      return host ? tell(message) : lose();
    case 'undo': return tell(message);
  }
}

// What the host can't do itself.
const chores = {
  copy({text}) { clipboard.writeText(text); return {ok:true}; },
  async browse({path}) { await shell.openExternal(path); return {ok:true}; },
  launch({app, path}) {
    return new Promise(resolve => {
      const child = spawn(app, path ? [path] : [], {detached:true, stdio:'ignore'});
      child.once('error', () => resolve({ok:false}));
      child.once('spawn', () => { child.unref(); resolve({ok:true}); });
    });
  },
  showInEditor: ({parents, app}) => editors.ask({show:parents, app}, true),
  resumeInEditor: ({id, path, app}) => editors.ask({resume:id, folder:path, app}),
  lavish: async ({path}) => ({path:await lavish.address(path)}),
};

// The host ended with these, and nobody knows how far it came. The next one knows nothing of them.
function lose() {
  const unsure = 'Not sure it worked. Check the terminal.';
  for (const [action, ids] of waiting) {
    if (ids) call('deleteEnded', action, Object.fromEntries(ids.map(id => [id, unsure])));
    else call('actionEnded', action, unsure);
  }
  waiting.clear();
  held = false;
  call('hold', held);
}

async function hear(message, from) {
  // The window may be gone by now.
  if (ending) return;
  switch (message.type) {
    case 'state': state = message.state; return call('update', state);
    case 'hold': held = message.on; return call('hold', held);
    case 'tuck': tucked = message.on; showTucked(); return call('tuck', tucked);
    case 'place': place = message.place ?? null; return call('place', place);
    case 'orca': orca = message.rects[0]; return follow();
    case 'actionEnded': waiting.delete(message.action); return call('actionEnded', message.action, message.message);
    case 'deleteEnded': waiting.delete(message.action); return call('deleteEnded', message.action, message.notes);
    case 'stopTyping': return isTyping && call('stopTyping');
    case 'prepared': isClear = message.on; cut(); return window.showInactive();
  }
  if (!Object.hasOwn(chores, message.type)) return;
  const answer = await Promise.resolve(message).then(chores[message.type]).catch(() => ({ok:false}));
  // Another one counts its questions from the start again.
  if (from === host) tell({type:'answered', action:message.action, ...answer});
}

function startHost() {
  const log = fs.openSync(path.join(data, 'tracker.log'), 'a');
  const own = host = spawn(path.join(__dirname, 'bin', isWindows ? 'tracker-host.exe' : 'tracker-host'), {stdio:['pipe', 'pipe', log], windowsHide:true});
  fs.closeSync(log);
  host.stdin.on('error', () => {});
  readline.createInterface({input:host.stdout}).on('line', line => hear(JSON.parse(line), own));
  let isOver = false;
  const again = () => { if (!isOver && !ending) { isOver = true; host = null; lose(); setTimeout(startHost, 1000); } };
  host.on('error', again);
  host.on('exit', again);
  if (isLinux) tell({type:'window', window:window.getNativeWindowHandle().readUInt32LE()});
  cut();
}

function showTucked() {
  if (!tray) return;
  tray.setContextMenu(trayMenu());
}

function trayMenu() {
  return Menu.buildFromTemplate([
    {label:tucked ? 'Bring back' : 'Tuck away', click() { tucked = !tucked; call('tuck', tucked); tell({type:'tuck', on:tucked}); showTucked(); }},
    {type:'separator'},
    ...login.isInstalled ? [{label:'Start at login', type:'checkbox', checked:login.isOn(), click(item) { login.set(item.checked); }}] : [],
    {label:'Quit Open Thread Tracker', click() { app.quit(); }},
  ]);
}

function open() {
  const {x, y, width, height} = display().workArea;
  window = new BrowserWindow({
    x, y:y+titleBar, width, height:height-titleBar, title:'Open Thread Tracker', show:false, frame:false, transparent:true, hasShadow:false,
    resizable:false, movable:false, minimizable:false, maximizable:false, fullscreenable:false, skipTaskbar:true, focusable:isLinux,
    webPreferences:{preload:path.join(__dirname, 'preload.js'), backgroundThrottling:false},
  });
  const {webContents} = window;
  webContents.on('will-navigate', event => event.preventDefault());
  webContents.setWindowOpenHandler(() => ({action:'deny'}));
  webContents.session.setPermissionRequestHandler((_, __, answer) => answer(false));
  webContents.on('did-finish-load', () => {
    isLoaded = true;
    // The fonts here are taller than the Mac's. They would be cut off, or could be scrolled by a hair.
    webContents.insertCSS('.cover{line-height:1.3!important}.item .q{line-height:1.4!important;max-height:7em!important}', {cssOrigin:'user'});
    run(fs.readFileSync(path.join(__dirname, 'pointer.js'), 'utf8'));
    draw();
  });
  webContents.on('render-process-gone', () => {
    // The next page knows nothing of this press.
    isLoaded = isPressed = false;
    if (isTyping) type(false);
    room = {x:0, y:0, width:1, height:1};
    hot = [];
    cut();
    if (!ending) window.loadURL(page);
  });
  window.on('focus', () => webContents.focus());
  // He clicked into another window, so the keyboard is no longer the row's.
  window.on('blur', () => {
    if (isTyping) { isTyping = false; call('stopTyping'); }
    if (!isGivingBack) return;
    isGivingBack = false;
    window.setFocusable(false);
    // Electron gave it to any window that happened to come next, even one that nobody sees.
    tell({type:'typing', on:false});
  });
  window.on('close', () => { ending = true; });
  if (isWindows) {
    window.setAlwaysOnTop(true, 'screen-saver');
    window.setIgnoreMouseEvents(isIgnoring = true);
    window.showInactive();
    setInterval(watch, 30);
  }
  window.loadURL(page);
}

app.on('second-instance', () => {
  // Some desktops show no tray icons. There, starting it once more is the way to its menu.
  if (!window) return;
  // Under the row. Under Wayland nothing here knows where the pointer is while it is over another program's window.
  const [row] = hot;
  trayMenu().popup({window, ...row && {x:Math.round(row.x), y:Math.round(row.y+row.height)}});
});
app.on('window-all-closed', () => app.quit());
app.on('before-quit', () => { ending = true; host?.stdin.end(); });

app.whenReady().then(() => {
  fs.mkdirSync(data, {recursive:true, mode:0o700});
  fs.rmSync(path.join(data, 'tracker.log'), {force:true});
  protocol.handle('tracker', async request => {
    // Only a plain file name is taken, still encoded, so nothing can lead out of the two folders.
    const url = new URL(request.url), folder = {app:web, p:pictures}[url.host], [, name, type] = /^\/([A-Za-z0-9-]+\.([a-z]+))$/.exec(url.pathname) ?? [];
    if (!folder || !Object.hasOwn(types, type ?? '')) return new Response(null, {status:404});
    try {
      return new Response(await fs.promises.readFile(path.join(folder, name)), {headers:{'content-type':types[type]+'; charset=utf-8'}});
    } catch { return new Response(null, {status:404}); }
  });
  ipcMain.on('page', (event, message) => { if (event.senderFrame?.url === page) receive(message); });
  open();
  tray = new Tray(nativeImage.createFromPath(path.join(__dirname, 'icon.png')).resize({width:isWindows ? 16 : 22}));
  tray.setToolTip('Open Thread Tracker');
  if (isWindows) tray.on('click', () => tray.popUpContextMenu());
  showTucked();
  startHost();
  for (const event of ['display-added', 'display-removed', 'display-metrics-changed']) screen.on(event, follow);
});
