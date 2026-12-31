// Temporary: a real Claude Code in a real console on GitHub's Windows, with a made-up API, and the built tracker beside it. Leaves frames in build/frames.
import {execFileSync, execSync, spawn} from 'node:child_process';
import {once} from 'node:events';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';

const pause = ms => new Promise(resolve => setTimeout(resolve, ms)), home = os.homedir(), port = 9222;
const frames = path.resolve('build/frames');
fs.rmSync(frames, {recursive:true, force:true});
fs.mkdirSync(frames, {recursive:true});

http.createServer((q, r) => {
  let text = '';
  q.on('data', part => { text += part; }).on('end', () => {
    if (!q.url.startsWith('/v1/messages') || q.url.includes('count_tokens')) { r.writeHead(q.url.includes('count_tokens') ? 200 : 404, {'content-type':'application/json'}); return r.end('{"input_tokens":10}'); }
    const body = JSON.parse(text), usage = {input_tokens:10, output_tokens:10};
    const isPond = text.includes('count the fish');
    const answer = !body.tools?.length ? `{"title":"${isPond ? 'Count the fish' : 'Plan the bean garden'}"}` : isPond ? 'There are 14 fish in the pond.\n\nFor you: nothing' : 'The seed list is ready.\n\nFor you: Plant the beans now? (Plant / Wait)';
    const message = {id:'msg_'+Date.now(), type:'message', role:'assistant', model:body.model, content:[], stop_reason:null, usage};
    if (!body.stream) { r.writeHead(200, {'content-type':'application/json'}); return r.end(JSON.stringify({...message, content:[{type:'text', text:answer}], stop_reason:'end_turn'})); }
    r.writeHead(200, {'content-type':'text/event-stream'});
    const send = (type, more) => r.write(`event: ${type}\ndata: ${JSON.stringify({type, ...more})}\n\n`);
    send('message_start', {message});
    send('content_block_start', {index:0, content_block:{type:'text', text:''}});
    send('content_block_delta', {index:0, delta:{type:'text_delta', text:answer}});
    send('content_block_stop', {index:0});
    send('message_delta', {delta:{stop_reason:'end_turn'}, usage});
    send('message_stop', {});
    r.end();
  });
}).listen(9999, '127.0.0.1');

const shell = spawn('powershell', ['-NoProfile', '-Command', '-'], {stdio:['pipe', 'pipe', 'inherit']});
shell.stdin.write(`Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Name U -Namespace W -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y); [DllImport("user32.dll")] public static extern void mouse_event(int f, int x, int y, int d, int e); [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr w, System.Text.StringBuilder t, int n); [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr w, out int p);'
[W.U]::SetProcessDPIAware() | Out-Null
`);
async function ps(command) {
  shell.stdin.write(command+'; "done"\n');
  let text = '';
  while (!/^done\r?$/m.test(text)) text += (await once(shell.stdout, 'data'))[0];
  return text.replace(/^done\r?\n?/m, '').trim();
}
const front = () => ps(`$t = New-Object Text.StringBuilder 300; $w = [W.U]::GetForegroundWindow(); [W.U]::GetWindowText($w, $t, 300) | Out-Null; $p = 0; [W.U]::GetWindowThreadProcessId($w, [ref]$p) | Out-Null; $t.ToString() + ' | ' + (Get-Process -Id $p).ProcessName`);
let at = {x:300, y:300};
async function to(x, y) {
  const from = at;
  for (let i = 1; i <= 12; i++) {
    at = {x:Math.round(from.x+(x-from.x)*i/12), y:Math.round(from.y+(y-from.y)*i/12)};
    await ps(`[W.U]::SetCursorPos(${at.x}, ${at.y}) | Out-Null; [W.U]::mouse_event(1, 0, 0, 0, 0)`);
    await pause(15);
  }
}
const click = () => ps('[W.U]::mouse_event(2, 0, 0, 0, 0); Start-Sleep -Milliseconds 50; [W.U]::mouse_event(4, 0, 0, 0, 0)');

let recorder, tracker;
try {
  execSync('npm install -g @anthropic-ai/claude-code@2.1.358', {stdio:'inherit'});
  const root = execSync('npm root -g', {encoding:'utf8'}).trim(), work = path.join(home, 'work');
  const claude = fs.readdirSync(root, {recursive:true}).map(String).filter(name => /claude\.exe$/i.test(name));
  console.log('claude:', claude);
  const env = {...process.env, ANTHROPIC_API_KEY:'made-up-key-for-tests', ANTHROPIC_BASE_URL:'http://127.0.0.1:9999', DISABLE_AUTOUPDATER:'1', CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC:'1'};
  const projects = {};
  for (const name of ['garden', 'pond']) {
    const folder = path.join(work, name);
    fs.mkdirSync(folder, {recursive:true});
    execFileSync('git', ['init', '-q', folder]);
    for (const key of [folder, folder.replaceAll('\\', '/')]) projects[key] = {hasTrustDialogAccepted:true, hasCompletedProjectOnboarding:true};
  }
  fs.writeFileSync(path.join(home, '.claude.json'), JSON.stringify({hasCompletedOnboarding:true, theme:'dark', customApiKeyResponses:{approved:['made-up-key-for-tests'.slice(-20)], rejected:[]}, projects}));

  await ps('(New-Object -ComObject Shell.Application).MinimizeAll(); Start-Sleep 1');
  for (const [name, words] of [['garden', 'a question about the beans'], ['pond', 'count the fish']]) {
    spawn('cmd', ['/c', 'start', `"${name}"`, 'cmd', '/k', `claude "${words}"`], {cwd:path.join(work, name), env, shell:false, windowsVerbatimArguments:true, stdio:'ignore'});
    await pause(12000);
  }
  const sessions = path.join(home, '.claude/sessions');
  for (const name of fs.existsSync(sessions) ? fs.readdirSync(sessions) : []) if (name.endsWith('.json')) console.log(name, fs.readFileSync(path.join(sessions, name), 'utf8'));
  console.log(await ps(`Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'claude|cmd|conhost|terminal' } | ForEach-Object { "$($_.ProcessId) $($_.ParentProcessId) $($_.Name) $($_.ExecutablePath)" }`));

  // A picture ten times a second, by a program of its own.
  recorder = spawn('powershell', ['-NoProfile', '-Command', `Add-Type -AssemblyName System.Windows.Forms, System.Drawing; $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $n = 0
while ($true) { $s = Get-Date; $i = New-Object Drawing.Bitmap $b.Width, $b.Height; $g = [Drawing.Graphics]::FromImage($i); $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size); [System.Windows.Forms.Cursors]::Default.Draw($g, (New-Object Drawing.Rectangle ([System.Windows.Forms.Cursor]::Position), (New-Object Drawing.Size 32, 32))); $i.Save('${frames}\\' + $n.ToString('0000') + '.jpg', [Drawing.Imaging.ImageFormat]::Jpeg); $g.Dispose(); $i.Dispose(); $n++; $r = 100 - ((Get-Date) - $s).TotalMilliseconds; if ($r -gt 0) { Start-Sleep -Milliseconds $r } }`], {stdio:'ignore'});
  await pause(1500);
  tracker = spawn(path.resolve('build/open-thread-tracker/open-thread-tracker.exe'), ['--remote-debugging-port='+port, '--remote-allow-origins=*'], {stdio:'ignore'});
  let target;
  for (let i = 0; i < 100 && !target; i++) {
    await pause(200);
    try { target = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find(one => one.url === 'tracker://app/row.html'); } catch {}
  }
  const socket = new WebSocket(target.webSocketDebuggerUrl), answers = new Map();
  socket.onmessage = ({data}) => { const message = JSON.parse(data); answers.get(message.id)?.(message.result.result?.value); };
  await new Promise(resolve => { socket.onopen = resolve; });
  let number = 0;
  const page = code => new Promise(resolve => { answers.set(++number, resolve); socket.send(JSON.stringify({id:number, method:'Runtime.evaluate', params:{expression:code, returnByValue:true}})); });
  const place = async selector => {
    for (let i = 0; i < 100; i++) {
      const found = await page(`(() => { const r = document.querySelector(${JSON.stringify(selector)})?.getBoundingClientRect(); return r?.width ? [(screenX+r.x+r.width/2)*devicePixelRatio, (screenY+r.y+r.height/2)*devicePixelRatio] : null; })()`);
      if (found) return found;
      await pause(100);
    }
    throw new Error(selector+' is not there');
  };
  await place('.icons .p');
  await pause(3000);
  console.log('icons:', await page(`[...document.querySelectorAll('.icons .p')].map(p => p.dataset.pj).join()`));
  for (const name of ['garden', 'pond', 'garden']) {
    await to(300, 300);
    await pause(900);
    console.log(`${name}: before`, await front());
    await to(...await place(`.p[data-pj=${name}]`));
    await pause(1500);
    console.log(' the card says:', JSON.stringify(await page(`document.querySelector('.fan')?.innerText`)));
    await to(...await place('.fan .photo'));
    await pause(700);
    await click();
    await pause(2000);
    console.log(' after the click:', await front(), '| note:', JSON.stringify(await page(`document.querySelector('.note')?.innerText ?? ''`)));
  }
  await to(300, 300);
  await pause(1000);
} catch (error) {
  console.log(error);
} finally {
  recorder?.kill();
  tracker?.kill();
  const log = path.join(process.env.LOCALAPPDATA, 'open-thread-tracker/tracker.log');
  if (fs.existsSync(log)) console.log('tracker.log:', fs.readFileSync(log, 'utf8'));
  console.log('frames:', fs.readdirSync(frames).length);
}
process.exit();
