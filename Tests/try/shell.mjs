// Temporary: does PowerShell search all of GitHub's modules when a program with a bare environment starts it?
import {spawnSync} from 'node:child_process';
const keep = ['SYSTEMROOT', 'PATH', 'USERPROFILE', 'APPDATA', 'LOCALAPPDATA', 'TEMP'];
const bare = Object.fromEntries(Object.entries(process.env).filter(([name]) => keep.includes(name.toUpperCase())));
const look = (name, command, env) => {
  const start = Date.now(), {stdout, stderr, status} = spawnSync('C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe', ['-NoProfile', '-Command', command], {env, timeout:90000, encoding:'utf8', input:''});
  console.log(`${name}: ${Date.now()-start} ms, status ${status}, ${JSON.stringify(stdout.slice(0, 600))} ${JSON.stringify(stderr.slice(0, 200))}`);
};
const cmdlet = '(Get-Process -Id $PID).Id';
look('no cmdlet, bare', '[Diagnostics.Process]::GetProcessById($PID).Id', bare);
look('own modules only, bare', '$env:PSModulePath = "$PSHOME\\Modules"; '+cmdlet, bare);
look('cmdlet, bare', cmdlet, bare);
look('cmdlet, bare, again', cmdlet, bare);
look('cmdlet, all of the environment', cmdlet, process.env);
look('the folders', '$env:PSModulePath', bare);
