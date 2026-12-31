// Puts the extension from editors/vscode into VS Code or an editor built on it, so the tracker can show the exact terminal.
// usage: node scripts/connect-editor.mjs cursor   (the editor's command, or the path to it)
// Everything after the name goes to that command, such as --extensions-dir. This is for Linux and Windows, scripts/connect-editor.sh for the Mac.
import {execFileSync} from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..'), isWindows = process.platform === 'win32';
const [name, ...rest] = process.argv.slice(2);
const stop = text => { console.error(text); process.exit(1); };
if (process.platform === 'darwin') stop('On the Mac use scripts/connect-editor.sh.');
if (!name) stop('usage: node scripts/connect-editor.mjs <the editor\'s command, such as code or cursor>');

function find() {
  if (/[\\/]/.test(name)) return fs.existsSync(name) ? path.resolve(name) : undefined;
  // On Windows the command is a script beside one for Linux that has the same name.
  const names = isWindows && !/\.cmd$/i.test(name) ? [name+'.cmd'] : [name];
  return (process.env.PATH ?? '').split(path.delimiter).filter(Boolean).flatMap(folder => names.map(one => path.join(folder, one))).find(file => fs.existsSync(file));
}
const command = find();
if (!command) stop(`Can't find ${name}. Give the path to the editor's command, the one that takes --install-extension.`);

const read = file => fs.readFileSync(path.join(root, file));
const {version, description, engines} = JSON.parse(read('editors/vscode/package.json'));
const xml = text => text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
const files = {
  '[Content_Types].xml':`<?xml version="1.0" encoding="utf-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="json" ContentType="application/json"/><Default Extension="js" ContentType="application/javascript"/><Default Extension="vsixmanifest" ContentType="text/xml"/><Override PartName="/extension/LICENSE" ContentType="text/plain"/></Types>
`,
  'extension.vsixmanifest':`<?xml version="1.0" encoding="utf-8"?>
<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011">
  <Metadata>
    <Identity Language="en-US" Id="open-thread-tracker" Version="${version}" Publisher="open-thread-tracker"/>
    <DisplayName>Open Thread Tracker</DisplayName>
    <Description xml:space="preserve">${xml(description)}</Description>
    <Properties>
      <Property Id="Microsoft.VisualStudio.Code.Engine" Value="${xml(engines.vscode)}"/>
      <Property Id="Microsoft.VisualStudio.Code.ExtensionKind" Value="ui"/>
    </Properties>
  </Metadata>
  <Installation><InstallationTarget Id="Microsoft.VisualStudio.Code"/></Installation>
  <Dependencies/>
  <Assets><Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true"/></Assets>
</PackageManifest>
`,
  'extension/package.json':read('editors/vscode/package.json'),
  'extension/extension.js':read('editors/vscode/extension.js'),
  'extension/LICENSE':read('LICENSE'),
};

const work = fs.mkdtempSync(path.join(os.tmpdir(), 'tracker-'));
try {
  const file = path.join(work, 'tracker.vsix');
  fs.writeFileSync(file, zip(files));
  const words = [...rest, '--install-extension', file, '--force'];
  // Only a shell starts a `.cmd`, and it would read more into these.
  if (isWindows && [command, ...words].some(word => /["%&|<>^!\r\n]/.test(word))) throw new Error('One of these names means something else to the shell');
  if (isWindows) execFileSync(`"${command}"`, words.map(word => `"${word}"`), {stdio:'inherit', shell:true});
  else execFileSync(command, words, {stdio:'inherit'});
  console.log("Reload the editor's open windows once: Developer: Reload Window.");
} catch (error) {
  console.error(`The editor did not take it: ${error.message}`);
  process.exitCode = 1;
} finally {
  fs.rmSync(work, {recursive:true, force:true});
}

// Neither system surely has a program for this. The files go in as they are, without being made smaller.
function zip(files) {
  const parts = [], list = [];
  let at = 0;
  for (const [name, content] of Object.entries(files)) {
    const body = Buffer.from(content), title = Buffer.from(name), same = Buffer.alloc(26);
    // Version 2.0, names in UTF-8, stored, the first day a zip can hold.
    same.writeUInt16LE(20, 0);
    same.writeUInt16LE(0x800, 2);
    same.writeUInt16LE(0x21, 8);
    same.writeUInt32LE(crc(body), 10);
    same.writeUInt32LE(body.length, 14);
    same.writeUInt32LE(body.length, 18);
    same.writeUInt16LE(title.length, 22);
    parts.push(Buffer.from('PK\x03\x04', 'latin1'), same, title, body);
    const entry = Buffer.alloc(14);
    entry.writeUInt32LE(at, 10);
    list.push(Buffer.from('PK\x01\x02\x14\x00', 'latin1'), same, entry, title);
    at += 30+title.length+body.length;
  }
  const index = Buffer.concat(list), end = Buffer.alloc(22), count = Object.keys(files).length;
  end.write('PK\x05\x06', 'latin1');
  end.writeUInt16LE(count, 8);
  end.writeUInt16LE(count, 10);
  end.writeUInt32LE(index.length, 12);
  end.writeUInt32LE(at, 16);
  return Buffer.concat([...parts, index, end]);
}

function crc(bytes) {
  let sum = ~0;
  for (const byte of bytes) {
    sum ^= byte;
    for (let i = 0; i < 8; i++) sum = sum >>> 1 ^ (sum & 1 ? 0xEDB88320 : 0);
  }
  return ~sum >>> 0;
}
