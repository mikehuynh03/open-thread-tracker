// The windows of VS Code and its relatives that run the extension in `editors/vscode`, as in EditorWindows.swift.
const fs = require('node:fs'), net = require('node:net'), path = require('node:path');
const {data, isWindows} = require('./places');

const folder = path.join(data, 'editors');

function isPrivate(file, kind) {
  const info = fs.lstatSync(file, {throwIfNoEntry:false});
  // On Windows the whole folder belongs to him alone, and there are no such numbers.
  return !!info?.[kind]() && (isWindows || info.uid === process.getuid() && !(info.mode & 0o077));
}

function windows() {
  if (!isPrivate(folder, 'isDirectory')) return [];
  return fs.readdirSync(folder).sort().flatMap(name => {
    const file = path.join(folder, name);
    if (!isWindows) return /^\d+\.sock$/.test(name) && isPrivate(file, 'isSocket') ? [file] : [];
    if (!/^\d+\.pipe$/.test(name)) return [];
    try {
      const pipe = fs.readFileSync(file, 'utf8');
      return /^\\\\\.\\pipe\\open-thread-tracker-[0-9a-f-]+$/.test(pipe) ? [pipe] : [];
    } catch { return []; }
  });
}

// Undefined means the request never made it to the window.
function exchange(line, address) {
  return new Promise(resolve => {
    let reply;
    const socket = net.connect(address), timer = setTimeout(() => socket.destroy(), 2000);
    socket.setEncoding('utf8');
    socket.on('connect', () => { reply = ''; socket.write(line); });
    socket.on('data', text => {
      reply += text;
      if (reply.endsWith('\n') || reply.length > 65536) socket.destroy();
    });
    socket.on('error', () => {});
    socket.on('close', () => { clearTimeout(timer); resolve(reply); });
  });
}

// The window that did it says what it has open. A window that hangs takes 2 seconds to give up on.
exports.ask = async (request, mayRetry = false) => {
  const line = JSON.stringify(request)+'\n';
  for (const address of windows()) {
    const reply = await exchange(line, address);
    if (reply === undefined) continue;
    let window;
    try { window = JSON.parse(reply); } catch {
      if (mayRetry) continue;
      // Only an explicit refusal makes it safe to try another window.
      return {ok:false, message:'unsure'};
    }
    if (window.ok === true) return {ok:true, path:typeof window.open === 'string' ? window.open : undefined};
  }
  return {ok:false};
};
