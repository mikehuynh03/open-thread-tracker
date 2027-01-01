// Each window listens on a socket of its own, in a folder only this user can open. It answers two requests and no others:
//   {"show": [process numbers], "app": path}          shows the terminal whose shell is one of them
//   {"resume": session id, "folder": path, "app": path}  resumes the matching CLI session in a new terminal, if this window has the folder open
// The answer is {"ok": bool, "open": the folder or workspace file of this window}. Nothing here uses the network.
// Windows has named pipes instead of sockets. A file in the folder holds the name of each, which nobody could guess.
const vscode = require('vscode');
const fs = require('fs'), net = require('net'), os = require('os'), path = require('path');
const {randomUUID} = require('crypto');

const {env, platform} = process, isWindows = platform === 'win32';
// The same folders as `Platform.data` in Platform.swift.
const data = {
  darwin: () => path.join(os.homedir(), 'Library/Application Support'),
  linux: () => path.isAbsolute(env.XDG_DATA_HOME ?? '') ? env.XDG_DATA_HOME : path.join(os.homedir(), '.local/share'),
  win32: () => env.LOCALAPPDATA ?? path.join(os.homedir(), 'AppData/Local'),
}[platform];
const folder = data && path.join(data(), 'open-thread-tracker/editors');
const file = folder && path.join(folder, process.pid + (isWindows ? '.pipe' : '.sock'));
const address = isWindows ? `\\\\.\\pipe\\open-thread-tracker-${process.pid}-${randomUUID()}` : file;
const isSession = id => typeof id === 'string' && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(id);

function isInside(child, parent) {
  const way = path.relative(parent, child);
  return way === '' || way !== '..' && !way.startsWith('..' + path.sep) && !path.isAbsolute(way);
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

// The shell ends with the agent, as a terminal does that he starts it in. Without a way to say so, the tracker copies the command instead.
function argumentsFor(shell, command) {
  const name = path.basename(shell).toLowerCase().replace(/\.exe$/, '');
  if (!isWindows || name === 'bash') return ['-ilc', command];
  if (name === 'cmd') return ['/c', command];
  if (name === 'powershell' || name === 'pwsh') return ['-Command', command];
}

// The app on the Mac, and elsewhere its program.
function isThis(app) {
  if (platform === 'darwin') return app === path.resolve(vscode.env.appRoot, '../../..');
  return typeof app === 'string' && (isWindows ? app.toLowerCase() === process.execPath.toLowerCase() : app === process.execPath);
}

function resume(id, cwd) {
  if (typeof id !== 'string') return false;
  const prefix = id.indexOf(':');
  const agent = prefix < 0 ? 'claude' : id.slice(0, prefix), native = id.slice(prefix + 1);
  let command;
  if (prefix < 0 && isSession(native)) command = 'claude --resume ';
  else if (agent === 'codex' && isSession(native)) command = 'codex resume ';
  else if (agent === 'gemini' && isSession(native)) command = 'gemini --resume ';
  else if (agent === 'opencode' && /^ses_[A-Za-z0-9]{1,64}$/.test(native)) command = 'opencode --session ';
  else return false;
  const folders = vscode.workspace.workspaceFolders ?? [];
  if (!vscode.workspace.isTrusted || typeof cwd !== 'string' || !path.isAbsolute(cwd)) return false;
  try {
    const real = fs.realpathSync(cwd);
    if (!fs.statSync(real).isDirectory() || !folders.some(one => one.uri.scheme === 'file' &&
      isInside(cwd, one.uri.fsPath) && isInside(real, fs.realpathSync(one.uri.fsPath)))) return false;
  } catch { return false; }
  const shellPath = vscode.env.shell, shellArgs = argumentsFor(shellPath, command + native);
  if (!shellArgs) return false;
  const terminal = vscode.window.createTerminal({name: agent, cwd, shellPath, shellArgs});
  terminal.show(false);
  return true;
}

async function answer(line) {
  // In a remote window the process numbers are those of another computer.
  if (vscode.env.remoteName) return {ok: false};
  const request = JSON.parse(line);
  if (!isThis(request.app)) return {ok: false};
  const ok = Array.isArray(request.show) ? await show(request.show) : resume(request.resume, request.folder);
  return {ok, open: ok ? opened() : undefined};
}

function prepare(dir, privateOnly) {
  fs.mkdirSync(dir, {recursive: true, mode: 0o700});
  const info = fs.lstatSync(dir);
  // Windows has no such numbers, and what is in this folder there belongs to him alone.
  if (!info.isDirectory() || !isWindows && (info.uid !== process.getuid() || (info.mode & (privateOnly ? 0o077 : 0o022)))) {
    throw new Error('Open Thread Tracker needs a private editor folder');
  }
}

function removeOld() {
  for (const name of fs.readdirSync(folder)) {
    const number = Number((isWindows ? /^(\d+)\.pipe$/ : /^(\d+)\.sock$/).exec(name)?.[1]);
    if (!number) continue;
    const old = path.join(folder, name);
    const info = fs.lstatSync(old, {throwIfNoEntry: false});
    if (isWindows ? !info?.isFile() : !info?.isSocket() || info.uid !== process.getuid()) continue;
    if (number !== process.pid) {
      try { process.kill(number, 0); continue; } catch (error) { if (error.code !== 'ESRCH') continue; }
    }
    fs.rmSync(old, {force: true});
  }
}

exports.activate = context => {
  if (!folder || vscode.env.remoteName) return;
  if (!isWindows && Buffer.byteLength(file) >= 104) throw new Error('Open Thread Tracker socket path is too long');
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
  server.listen(address, () => {
    try { if (isWindows) fs.writeFileSync(file, address); else fs.chmodSync(file, 0o600); } catch (error) {
      server.close();
      console.error('open-thread-tracker:', error.message);
    }
  });
  context.subscriptions.push({dispose() {
    server.close();
    if (isWindows) fs.rmSync(file, {force: true});
  }});
};
