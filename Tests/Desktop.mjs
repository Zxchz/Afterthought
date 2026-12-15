import { mirror, unpack } from '../Tools/backup.mjs';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import assert from 'node:assert/strict';

const dir = fs.mkdtempSync(path.join(os.tmpdir(),'afterthought-'));
try {
  const src = path.join(dir,'source'), dst = path.join(dir,'copies');
  fs.mkdirSync(src);
  const fixture = process.argv[2];
  const key = fs.readFileSync(path.join(fixture,'synthetic-key'),'utf8');
  const name = fs.readdirSync(fixture).find(file=>file.endsWith('.atbk'));
  const origin = path.join(src, name), copy = path.join(dst,name);
  const data = fs.readFileSync(path.join(fixture,name));
  fs.writeFileSync(origin,data.subarray(0,40));
  assert.equal(mirror(src,dst).failed,1);
  assert(!fs.existsSync(copy));
  fs.writeFileSync(origin,data);
  assert.equal(mirror(src,dst).copied,1);
  assert.equal(mirror(src,dst).copied,0);
  fs.unlinkSync(origin);
  mirror(src,dst);
  assert(fs.existsSync(copy));
  const output = path.join(dir,'library.jsonl');
  assert.throws(()=>unpack(copy,output,'0'.repeat(64)));
  fs.writeFileSync(origin,data.subarray(0,-36));
  assert.throws(()=>unpack(origin,output,key));
  assert(!fs.existsSync(output));
  unpack(copy,output,key);
  const rows = fs.readFileSync(output,'utf8').trim().split('\n').map(line=>JSON.parse(line));
  assert.equal(rows.filter(r=>r.item?._0?.kind==='span').length,1801);
  assert.equal(rows.find(r=>r.memory).memory._0.history.length,1);
  assert.throws(()=>unpack(copy,output,key));
  console.log('Independent desktop copy, deletion isolation, authentication and JSONL recovery passed');
} finally { fs.rmSync(dir,{recursive:true,force:true}); }
