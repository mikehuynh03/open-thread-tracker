// Temporary: does an install on Windows end the installed copy, and only that?
import {execFileSync, spawn} from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
const other = path.resolve('build/other copy');
fs.cpSync('build/open-thread-tracker', other, {recursive:true});
const copy = spawn(path.join(other, 'open-thread-tracker.exe'), [], {env:{...process.env, LOCALAPPDATA:path.resolve('build/data')}, stdio:'ignore'});
const list = () => execFileSync('powershell', ['-NoProfile', '-Command', 'Get-Process open-thread-tracker, tracker-host | Sort-Object Path, Id | ForEach-Object { "$($_.Id) $($_.Path)" }'], {encoding:'utf8'});
const install = () => { const start = Date.now(); execFileSync(process.execPath, ['scripts/bundle.mjs', '--install'], {stdio:'inherit'}); console.log(`installed in ${Date.now()-start} ms`); };
install();
console.log('AFTER THE FIRST\n'+list());
install();
console.log('AFTER THE SECOND\n'+list());
console.log('the other copy still runs:', copy.exitCode === null);
process.exit();
