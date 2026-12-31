// Where Lavish serves a page's file, as in LavishPages.swift. A missing package must never trigger a registry lookup or install.
const {spawn} = require('node:child_process');
const {createHash} = require('node:crypto');
const net = require('node:net'), path = require('node:path');

function isServing(port) {
  return new Promise(resolve => {
    const socket = net.connect({port, host:'127.0.0.1', timeout:2000});
    const end = answer => { socket.destroy(); resolve(answer); };
    socket.once('connect', () => end(true)).once('error', () => end(false)).once('timeout', () => end(false));
  });
}

function start(file) {
  const words = ['--offline', '--no', 'lavish-axi', file, '--no-open'];
  // Windows only runs npx through its shell, which would read more into a name like `a & b.html`.
  if (process.platform === 'win32' && /["%&|<>^!\r\n]/.test(file)) throw new Error('Not a name for the shell');
  const [program, all] = process.platform === 'win32' ? ['npx.cmd', words.map(word => `"${word}"`)] : ['npx', words];
  return new Promise((resolve, reject) => {
    const child = spawn(program, all, {stdio:'ignore', shell:process.platform === 'win32', windowsHide:true, timeout:30000});
    child.once('error', reject).once('exit', code => code === 0 ? resolve() : reject(new Error('Lavish did not start')));
  });
}

exports.address = async (page, port = 4387) => {
  // Lavish counts with the path as the system itself writes it.
  const file = path.resolve(page);
  if (!await isServing(port)) await start(file);
  return `http://127.0.0.1:${port}/session/${createHash('sha256').update(file).digest('hex').slice(0, 16)}`;
};
