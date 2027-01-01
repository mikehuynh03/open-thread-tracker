const assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const test = require('node:test');
const net = require('node:net'), os = require('node:os');

const source = fs.readFileSync(path.join(__dirname, '../editors/vscode/extension.js'), 'utf8');
const resume = '11111111-aaaa-4bbb-8ccc-000000000001', isWindows = process.platform === 'win32';
fs.mkdirSync('.build', {recursive:true});

// What the extension sees of the system it runs on. Each check runs for all three wherever that is possible.
const on = (platform, more) => ({pid:process.pid, kill:process.kill, getuid:process.getuid, env:{}, platform, ...more});
const systems = {
  darwin:{app:'/Applications/Code.app', other:'/Applications/Other.app', shell:'/bin/zsh', args:'-ilc'},
  linux:{app:'/usr/share/code/code', other:'/usr/share/codium/codium', shell:'/usr/bin/fish', args:'-ilc'},
  win32:{app:'C:\\Programs\\Code.exe', other:'C:\\Programs\\Cursor.exe', shell:'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe', args:'-Command'},
};

// Windows would put a drive before the Mac's paths.
for (const [platform, {app, other, shell, args}] of Object.entries(systems)) if (!isWindows || platform !== 'darwin') test('only the right local window can show or resume a session: '+platform, async t => {
  const folder = fs.mkdtempSync(path.resolve('.build/garden-'));
  t.after(() => fs.rmSync(folder, {recursive:true, force:true}));
  const created = [], shown = [];
  const vscode = {
    env: {appRoot:app + '/Contents/Resources/app', shell},
    workspace: {isTrusted:true, workspaceFolders:[{uri:{scheme:'file', fsPath:folder}}]},
    window: {
      terminals:[{processId:new Promise(() => {})}, {processId:Promise.resolve(9), show() { shown.push(9); }}],
      createTerminal(options) { created.push(options); return {show() {}}; },
    },
  };
  const answer = vm.runInNewContext(source + '\nanswer', {
    require: name => name === 'vscode' ? vscode : name === 'path' && platform === 'win32' ? path.win32 : require(name),
    process:on(platform, {execPath:app}), exports:{}, setTimeout, clearTimeout,
  });
  const ask = async request => (await answer(JSON.stringify(request))).ok;
  assert.equal(await ask({show:[9], app:other}), false);
  assert.equal(await ask({show:[9], app}), true);
  // Windows doesn't care, and what it says of one program differs from place to place.
  assert.equal(await ask({show:[9], app:app.toUpperCase()}), platform === 'win32');
  assert.equal(shown.length, platform === 'win32' ? 2 : 1);
  const request = {app, folder, resume};
  for (const change of [{app:path.dirname(app)}, {app:undefined}, {folder:folder + '-other'}, {resume:'bad'}, {folder:'.'}]) {
    assert.equal(await ask({...request, ...change}), false);
  }
  vscode.env.remoteName = 'remote';
  assert.equal(await ask(request), false);
  vscode.env.remoteName = undefined;
  vscode.workspace.isTrusted = false;
  assert.equal(await ask(request), false);
  vscode.workspace.isTrusted = true;
  const link = path.join(folder, 'outside');
  fs.symlinkSync(path.dirname(folder), link, 'junction');
  assert.equal(await ask({...request, folder:link}), false);
  assert.equal(created.length, 0);
  assert.equal(await ask(request), true);
  assert.equal(created.length, 1);
  assert.equal(created[0].cwd, folder);
  assert.deepEqual([...created[0].shellArgs], [args, 'claude --resume ' + resume]);
  const codex = {...request, resume:'codex:'+resume};
  assert.equal(await ask({...codex, resume:'codex:t3:'+resume}), false);
  assert.equal(await ask({...codex, resume:'codex:'+resume+'; echo'}), false);
  assert.equal(await ask({...codex, folder:link}), false);
  assert.equal(await ask(codex), true);
  assert.equal(created[1].name, 'codex');
  assert.deepEqual([...created[1].shellArgs], [args, 'codex resume '+resume]);
  for (const [agent, native, command] of [
    ['gemini', resume, 'gemini --resume '],
    ['opencode', 'ses_1234567890abcdefghijklmnop', 'opencode --session '],
  ]) {
    const req = {...request, resume:agent+':'+native};
    vscode.workspace.isTrusted = false;
    assert.equal(await ask(req), false);
    vscode.workspace.isTrusted = true;
    assert.equal(await ask({...req, folder:link}), false);
    assert.equal(await ask({...req, resume:req.resume+'; echo bad'}), false);
    assert.equal(await ask({...req, resume:'other:'+native}), false);
    assert.equal(await ask(req), true);
    assert.equal(created.at(-1).name, agent);
    assert.deepEqual([...created.at(-1).shellArgs], [args, command+native]);
  }
  for (const bad of ['ses_', 'ses_'+'a'.repeat(65), 'ses_123;bad', 'ses_1\n']) {
    assert.equal(await ask({...request, resume:'opencode:'+bad}), false);
  }
  assert.equal(created.length, 4);
  if (platform !== 'win32') return;
  // In WSL it would be another computer with other sessions.
  vscode.env.shell = 'C:\\Windows\\System32\\wsl.exe';
  assert.equal(await ask(request), false);
  vscode.env.shell = 'C:\\Windows\\System32\\cmd.exe';
  assert.equal(await ask(request), true);
  assert.deepEqual([...created.at(-1).shellArgs], ['/c', 'claude --resume ' + resume]);
});

function start(platform, home, env = {}) {
  const extension = {}, said = [];
  const found = vm.runInNewContext(source + '\n({folder, file, address})', {
    require: name => name === 'vscode' ? {env:{appRoot:systems[platform].app + '/Contents/Resources/app'}, window:{terminals:[{processId:Promise.resolve(9), show() { said.push('shown'); }}]}, workspace:{workspaceFolders:[{uri:{scheme:'file', fsPath:'/garden'}}]}} :
      name === 'os' ? {homedir:() => home} : require(name),
    process:on(platform, {execPath:systems[platform].app, env}), exports:extension, Buffer, console, setTimeout, clearTimeout,
  });
  return {...found, extension, said, context:{subscriptions:[]}};
}

for (const platform of isWindows ? [] : ['darwin', 'linux']) test('the editor socket stays private and leaves other files alone: '+platform, async t => {
  const home = fs.mkdtempSync('.build/e-');
  t.after(() => fs.rmSync(home, {recursive:true, force:true}));
  const {folder, file, extension, context} = start(platform, home);
  const outside = path.join(home, 'other');
  fs.mkdirSync(outside, {mode:0o755});
  fs.chmodSync(outside, 0o755);
  fs.mkdirSync(path.dirname(folder), {recursive:true, mode:0o700});
  fs.symlinkSync(path.resolve(outside), folder);
  assert.throws(() => extension.activate(context), /private/);
  assert.equal(fs.statSync(outside).mode & 0o777, 0o755);
  fs.unlinkSync(folder);
  fs.mkdirSync(folder, {mode:0o700});
  const other = path.join(folder, '999999.sock');
  fs.writeFileSync(other, 'keep');
  extension.activate(context);
  t.after(() => context.subscriptions[0].dispose());
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(fs.readFileSync(other, 'utf8'), 'keep');
  assert.equal(fs.statSync(folder).mode & 0o777, 0o700);
  assert.equal(fs.statSync(file).mode & 0o777, 0o600);
  const client = net.connect(file);
  client.write('{"app":"other","show":[9]}\n');
  let reply = '';
  for await (const part of client) reply += part;
  assert.equal(JSON.parse(reply).ok, false);
});

// On the Mac the app asks in Swift, but the desktop app's way works there too.
test('the desktop app finds the window and hears what it has open', async t => {
  const home = fs.mkdtempSync(path.join(isWindows ? os.tmpdir() : '/tmp', 'ott-')), platform = isWindows ? 'win32' : 'linux';
  t.after(() => fs.rmSync(home, {recursive:true, force:true}));
  const {folder, file, extension, said, context} = start(platform, '/nowhere', {XDG_DATA_HOME:home, LOCALAPPDATA:home});
  if (isWindows) {
    // One is left from a window that crashed, and one isn't ours to follow.
    fs.mkdirSync(folder, {recursive:true});
    fs.writeFileSync(path.join(folder, '2000000000.pipe'), '\\\\.\\pipe\\open-thread-tracker-0');
    fs.writeFileSync(path.join(folder, '1.pipe'), '\\\\elsewhere\\pipe\\open-thread-tracker-0');
  }
  Object.assign(process.env, {XDG_DATA_HOME:home, LOCALAPPDATA:home});
  const editors = require('../desktop/editors.js'), {app, other} = systems[platform];
  assert.equal((await editors.ask({show:[9], app}, true)).ok, false);
  extension.activate(context);
  // Or a failure leaves it open, and the checks never end.
  t.after(() => context.subscriptions[0].dispose());
  // It listens a moment before anyone may ask.
  let reply;
  for (let i = 0; i < 200 && !reply?.ok; i++) {
    reply = await editors.ask({show:[8, 9], app}, true);
    await new Promise(resolve => setTimeout(resolve, 10));
  }
  if (isWindows) assert.ok(!fs.existsSync(path.join(folder, '2000000000.pipe')));
  assert.deepEqual(reply, {ok:true, path:'/garden'});
  assert.deepEqual(said, ['shown']);
  assert.equal((await editors.ask({show:[9], app:other}, true)).ok, false);
  context.subscriptions[0].dispose();
  await new Promise(resolve => setTimeout(resolve, 50));
  assert.ok(!fs.existsSync(file));
  assert.equal((await editors.ask({show:[9], app}, true)).ok, false);
});
