// Each window listens on a socket of its own, in a folder only this user can open. It answers two requests and no others:
//   {"show": [process numbers], "app": path}          shows the terminal whose shell is one of them
//   {"resume": session id, "folder": path, "app": path}  runs `claude --resume` in a new terminal, if this window has the folder open
// The answer is {"ok": bool, "open": the folder or workspace file of this window}. Nothing here uses the network.
const vscode = require('vscode');
const fs = require('fs'), net = require('net'), os = require('os'), path = require('path');

const folder = path.join(os.homedir(), 'Library/Application Support/open-thread-tracker/editors');
const socket = path.join(folder, `${process.pid}.sock`);
const isSession = id => typeof id === 'string' && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(id);

function isInside(child, parent) {
  const way = path.relative(parent, child);
  return way === '' || way !== '..' && !way.startsWith('../') && !path.isAbsolute(way);
}

function opened() {
  const {workspaceFile, workspaceFolders} = vscode.workspace;
  const place = workspaceFile?.scheme === 'file' ? workspaceFile : workspaceFolders?.[0]?.uri;
  return place?.scheme === 'file' ? place.fsPath : undefined;
}

async function show(numbers) {
  if (!numbers.every(n => Number.isSafeInteger(n) && n > 1)) return false;
  const terminals = [...vscode.window.terminals], ids = [];
  let timer;
  await Promise.race([
    Promise.allSettled(terminals.map(async (t, i) => { ids[i] = await t.processId; })),
    new Promise(resolve => { timer = setTimeout(resolve, 1200); }),
  ]);
  clearTimeout(timer);
  const pid = numbers.find(n => ids.includes(n));
  const terminal = pid && terminals[ids.indexOf(pid)];
  if (!terminal || !vscode.window.terminals.includes(terminal)) return false;
  terminal.show(false);
  return true;
}

function resume(id, cwd) {
  const folders = vscode.workspace.workspaceFolders ?? [];
  if (!vscode.workspace.isTrusted || !isSession(id) || typeof cwd !== 'string' || !path.isAbsolute(cwd)) return false;
  try {
    const real = fs.realpathSync(cwd);
    if (!fs.statSync(real).isDirectory() || !folders.some(one => one.uri.scheme === 'file' &&
      isInside(cwd, one.uri.fsPath) && isInside(real, fs.realpathSync(one.uri.fsPath)))) return false;
  } catch { return false; }
  const terminal = vscode.window.createTerminal({name: 'claude', cwd, shellPath: vscode.env.shell, shellArgs: ['-ilc', 'claude --resume ' + id]});
  terminal.show(false);
  return true;
}

async function answer(line) {
  // In a remote window the process numbers are those of another computer.
  if (vscode.env.remoteName) return {ok: false};
  const request = JSON.parse(line);
  if (request.app !== path.resolve(vscode.env.appRoot, '../../..')) return {ok: false};
  const ok = Array.isArray(request.show) ? await show(request.show) : resume(request.resume, request.folder);
  return {ok, open: ok ? opened() : undefined};
}

function prepare(dir, privateOnly) {
  fs.mkdirSync(dir, {recursive: true, mode: 0o700});
  const info = fs.lstatSync(dir);
  if (!info.isDirectory() || info.uid !== process.getuid() || (info.mode & (privateOnly ? 0o077 : 0o022))) {
    throw new Error('Open Thread Tracker needs a private editor folder');
  }
}

function removeOld() {
  for (const name of fs.readdirSync(folder)) {
    const number = Number(/^(\d+)\.sock$/.exec(name)?.[1]);
    if (!number) continue;
    const file = path.join(folder, name);
    const info = fs.lstatSync(file, {throwIfNoEntry: false});
    if (!info?.isSocket() || info.uid !== process.getuid()) continue;
    if (number !== process.pid) {
      try { process.kill(number, 0); continue; } catch (error) { if (error.code !== 'ESRCH') continue; }
    }
    fs.rmSync(file, {force: true});
  }
}

exports.activate = context => {
  if (process.platform !== 'darwin' || vscode.env.remoteName) return;
  if (Buffer.byteLength(socket) >= 104) throw new Error('Open Thread Tracker socket path is too long');
  prepare(path.dirname(folder), false);
  prepare(folder, true);
  removeOld();
  const server = net.createServer(client => {
    let text = '';
    client.setEncoding('utf8');
    client.setTimeout(5000, () => client.destroy());
    client.on('error', () => {});
    client.on('data', data => {
      text += data;
      if (text.length > 10000) return client.destroy();
      const end = text.indexOf('\n');
      if (end < 0) return;
      client.removeAllListeners('data');
      answer(text.slice(0, end)).then(reply => client.end(JSON.stringify(reply) + '\n'), () => client.destroy());
    });
  });
  server.on('error', error => console.error('open-thread-tracker:', error.message));
  server.listen(socket, () => {
    try { fs.chmodSync(socket, 0o600); } catch (error) {
      server.close();
      console.error('open-thread-tracker:', error.message);
    }
  });
  context.subscriptions.push({dispose() { server.close(); }});
};
