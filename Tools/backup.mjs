// Node.js 22+, standard library only. Never give this copier the recovery key.
import fs from 'node:fs';
import path from 'node:path';
import { createHash, createDecipheriv, hkdfSync, randomUUID } from 'node:crypto';
import { inflateSync } from 'node:zlib';
import { fileURLToPath } from 'node:url';
import { Writable } from 'node:stream';
import { createInterface } from 'node:readline/promises';

const filename = /^Afterthought-\d{9,12}-([0-9a-f]{64})\.atbk$/;
function requireTrue(ok) { if (!ok) throw new Error('Check failed'); }
function digest(file) {
  const hash = createHash('sha256');
  const fd = fs.openSync(file, 'r');
  try {
    const buf = Buffer.allocUnsafe(262144);
    for (let size; (size = fs.readSync(fd, buf));) hash.update(buf.subarray(0, size));
    return hash.digest('hex');
  } finally { fs.closeSync(fd); }
}

function outside(a, b) {
  const rel = path.relative(a, b);
  return path.isAbsolute(rel) || rel === '..' || rel.startsWith('..' + path.sep);
}

// Append-only, no deletion propagation. The digest checks transport without
// entrusting a cloud login or the recovery key to the scheduled task.
export function mirror(source, destination) {
  const from = fs.realpathSync(source);
  fs.mkdirSync(destination, {recursive: true, mode: 0o700});
  const to = fs.realpathSync(destination);
  requireTrue(outside(from, to) && outside(to, from));
  let copied = 0, failed = 0, found = 0;
  for (const name of fs.readdirSync(from)) {
    const match = filename.exec(name);
    if (!match) continue;
    found++;
    const file = path.join(from, name), final = path.join(to, name);
    const temp = path.join(to, randomUUID() + '.partial');
    try {
      requireTrue(fs.lstatSync(file).isFile());
      if (fs.existsSync(final)) {
        requireTrue(fs.lstatSync(final).isFile() && digest(final) === match[1]);
        continue;
      }
      fs.copyFileSync(file, temp, fs.constants.COPYFILE_EXCL);
      requireTrue(digest(temp) === match[1]);
      const fd = fs.openSync(temp, 'r+');
      try { fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
      // An atomic create on NTFS. Never replace an existing backup.
      fs.linkSync(temp, final);
      copied++;
    } catch { failed++; }
    finally { fs.rmSync(temp, {force:true}); }
  }
  return { found, copied, failed };
}

export function unpack(input, output, secret) {
  const hex = secret.replace(/[-\s]/g, '');
  requireTrue(/^[a-fA-F0-9]{64}$/.test(hex));
  const fd = fs.openSync(input, 'r');
  const temp = path.join(path.dirname(output), randomUUID() + '.partial');
  let out;
  function read(n) {
    const buf = Buffer.alloc(n);
    for (let offset = 0; offset < n;) {
      const count = fs.readSync(fd, buf, offset, n-offset, null);
      requireTrue(count > 0);
      offset += count;
    }
    return buf;
  }
  try {
    const header = read(24), magic = header.subarray(0,8);
    requireTrue(magic.equals(Buffer.from('ATBK0001')));
    const key = hkdfSync('sha256', Buffer.from(hex,'hex'), header.subarray(8), magic, 32);
    out = fs.openSync(temp, 'wx', 0o600);
    for (let i=0; ; i++) {
      const lengths = read(8), raw = lengths.readUInt32BE(0), packed = lengths.readUInt32BE(4);
      requireTrue(raw <= 8388608 && packed <= 8400000);
      const index = Buffer.alloc(4);
      index.writeUInt32BE(i);
      const cipher = createDecipheriv('aes-256-gcm', key, read(12));
      cipher.setAAD(Buffer.concat([header, index, lengths]));
      const data = cipher.update(read(packed));
      cipher.setAuthTag(read(16));
      const decrypted = Buffer.concat([data, cipher.final()]);
      if (!raw) {
        requireTrue(i > 0 && packed === 0 && fs.readSync(fd, Buffer.alloc(1)) === 0);
        break;
      }
      const frame = inflateSync(decrypted, {maxOutputLength:raw});
      requireTrue(frame.length === raw && frame.at(-1) === 10);
      if (!i) requireTrue(JSON.parse(frame.subarray(0,frame.indexOf(10))).manifest._0.version === 1);
      fs.writeFileSync(out, frame);
    }
    fs.fsyncSync(out);
    fs.closeSync(out);
    out = undefined;
    fs.linkSync(temp, output);
  } finally {
    if (out !== undefined) fs.closeSync(out);
    fs.closeSync(fd);
    fs.rmSync(temp, {force:true});
  }
}

async function main([mode, source, destination]) {
  requireTrue(source && destination);
  if (mode === 'unpack') {
    requireTrue(process.stdin.isTTY);
    const mute = new Writable({write(_data,_encoding,done) {done();}});
    const rl = createInterface({input:process.stdin,output:mute,terminal:true});
    process.stderr.write('Recovery key (hidden): ');
    try { unpack(source, destination, await rl.question('')); }
    finally { rl.close(); }
    console.log('\nRecovered private JSON Lines. Keep the file secure.');
    return;
  }
  requireTrue(mode === 'copy' || mode === 'watch');
  const run = () => {
    let status;
    try { status = mirror(source, destination); }
    catch { status = {found:0,copied:0,failed:1}; }
    const ok = status.failed === 0 && status.found > 0;
    const report = {checked:new Date().toISOString(),ok,...status};
    console.log(JSON.stringify(report));
    if (mode === 'watch') {
      try { fs.writeFileSync(path.join(destination,'Afterthought-status.json'),JSON.stringify(report)); }
      catch { process.exitCode = 1; }
    } else if (!ok) process.exitCode = 1;
  };
  run();
  if (mode === 'watch') setInterval(run, 3600000);
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).catch(() => {
    console.error('Could not finish. Check paths, format, key, storage and file integrity. Use a new output path.');
    process.exitCode = 1;
  });
}
