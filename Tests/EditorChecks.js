const assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const test = require('node:test');
const net = require('node:net'), {once} = require('node:events');

const source = fs.readFileSync(path.join(__dirname, '../editors/vscode/extension.js'), 'utf8');
const app = '/Applications/Code.app', resume = '11111111-aaaa-4bbb-8ccc-000000000001';
fs.mkdirSync('.build', {recursive:true});

test('only the right local window can show or resume a session', async t => {
  const folder = fs.mkdtempSync(path.resolve('.build/garden-'));
  t.after(() => fs.rmSync(folder, {recursive:true, force:true}));
  const created = [], shown = [];
  const vscode = {
    env: {appRoot:app + '/Contents/Resources/app', shell:'/bin/zsh'},
    workspace: {isTrusted:true, workspaceFolders:[{uri:{scheme:'file', fsPath:folder}}]},
    window: {
      terminals:[{processId:new Promise(() => {})}, {processId:Promise.resolve(9), show() { shown.push(9); }}],
      createTerminal(options) { created.push(options); return {show() {}}; },
    },
  };
  const answer = vm.runInNewContext(source + '\nanswer', {
    require: name => name === 'vscode' ? vscode : require(name), process, exports:{}, setTimeout, clearTimeout,
  });
  const ask = async request => (await answer(JSON.stringify(request))).ok;
  assert.equal(await ask({show:[9], app:'/Applications/Other.app'}), false);
  assert.equal(await ask({show:[9], app}), true);
  assert.deepEqual(shown, [9]);
  const request = {app, folder, resume};
  for (const change of [{app:'/Applications'}, {folder:folder + '-other'}, {resume:'bad'}, {folder:'.'}]) {
    assert.equal(await ask({...request, ...change}), false);
  }
  vscode.env.remoteName = 'remote';
  assert.equal(await ask(request), false);
  vscode.env.remoteName = undefined;
  vscode.workspace.isTrusted = false;
  assert.equal(await ask(request), false);
  vscode.workspace.isTrusted = true;
  const link = path.join(folder, 'outside');
  fs.symlinkSync(path.dirname(folder), link);
  assert.equal(await ask({...request, folder:link}), false);
  assert.equal(created.length, 0);
  assert.equal(await ask(request), true);
  assert.equal(created.length, 1);
  assert.equal(created[0].cwd, folder);
  assert.equal(created[0].shellArgs.at(-1), 'claude --resume ' + resume);
});

test('the editor socket stays private and leaves other files alone', async t => {
  const home = fs.mkdtempSync('.build/e-');
  t.after(() => fs.rmSync(home, {recursive:true, force:true}));
  const extension = {};
  const {folder, socket} = vm.runInNewContext(source + '\n({folder, socket})', {
    require: name => name === 'vscode' ? {env:{appRoot:app + '/Contents/Resources/app'}} :
      name === 'os' ? {homedir:() => home} : require(name),
    process, exports:extension, Buffer, console,
  });
  const context = {subscriptions:[]};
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
  assert.equal(fs.statSync(socket).mode & 0o777, 0o600);
  const client = net.connect(socket);
  client.write('{"app":"other","show":[9]}\n');
  const [reply] = await once(client, 'data');
  assert.equal(JSON.parse(reply).ok, false);
  client.destroy();
});
