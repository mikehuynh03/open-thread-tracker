// Temporary: how often does the app end when asked, and what is on the screen when it doesn't?
import {execFileSync, spawn} from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
const windows = pid => execFileSync('powershell', ['-NoProfile', '-Command', `Add-Type -Name U -Namespace W -MemberDefinition 'public delegate bool P(System.IntPtr w, System.IntPtr l); [DllImport("user32.dll")] public static extern bool EnumWindows(P p, System.IntPtr l); [DllImport("user32.dll")] public static extern bool IsWindowVisible(System.IntPtr w); [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(System.IntPtr w, out int p); [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(System.IntPtr w, System.Text.StringBuilder t, int n); [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(System.IntPtr w, System.Text.StringBuilder t, int n);'
[W.U]::EnumWindows({ param($w, $l) $p = 0; [W.U]::GetWindowThreadProcessId($w, [ref]$p) | Out-Null; if ($p -eq ${pid}) { $t = New-Object Text.StringBuilder 300; $c = New-Object Text.StringBuilder 300; [W.U]::GetWindowText($w, $t, 300) | Out-Null; [W.U]::GetClassName($w, $c, 300) | Out-Null; [Console]::WriteLine("   $c | $t | visible " + [W.U]::IsWindowVisible($w)) }; $true }, 0) | Out-Null`], {encoding:'utf8'});
const main = path.resolve('app/resources/app/main.js'), old = fs.readFileSync(main, 'utf8').replaceAll('\r\n', '\n'), log = path.resolve('stderr.txt');
for (const [name, text] of [['as it is', old], ['with the guard', old.replace('if (!window || isPressed) return;\n  const {x, y} = screen', 'if (!window || isPressed || ending) return;\n  const {x, y} = screen')]]) {
  console.log(name, name === 'as it is' || text !== old);
  fs.writeFileSync(main, text);
  let stuck = 0;
  for (let i = 0; i < 16; i++) {
    const work = fs.mkdtempSync(path.join(os.tmpdir(), 'tracker-')), out = fs.openSync(log, 'w');
    const app = spawn(path.resolve('app/open-thread-tracker.exe'), ['--enable-logging=stderr'], {env:{...process.env, LOCALAPPDATA:work}, stdio:['ignore', out, out]});
    await pause(1500+i*7);
    let said = '';
    try { said = execFileSync('taskkill', ['/PID', String(app.pid)], {encoding:'utf8', stdio:'pipe'}); } catch (error) { said = 'taskkill failed: '+error.stderr; }
    for (let t = 0; t < 30 && app.exitCode === null; t++) await pause(100);
    if (app.exitCode === null) {
      if (!stuck++) console.log(said.trim(), '\n'+windows(app.pid), fs.readFileSync(log, 'utf8').slice(-1500));
      app.kill('SIGKILL');
      await pause(300);
    }
    fs.closeSync(out);
  }
  console.log(`${name}: ${stuck} of 16 didn't end`);
}
process.exit();
