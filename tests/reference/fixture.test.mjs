import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { makeFixture, verifyFixture, plan } from './fixture.mjs';

test('pristine fixture generation is byte-exact and repeatable', async t => {
  const tmp = await fs.mkdtemp(path.join(os.tmpdir(), 'trobsidian-reference-'));
  t.after(() => fs.rm(tmp, { recursive: true, force: true }));
  const a = path.join(tmp, 'База A'), b = path.join(tmp, 'База Б');
  await makeFixture(a);
  await makeFixture(b);
  assert.deepEqual(await verifyFixture(a), await verifyFixture(b));
  await assert.rejects(makeFixture(a), { code: 'EEXIST' });
  const md = await fs.readFile(path.join(a, 'Строки CRLF.MD'));
  assert.ok(md.subarray(0, 3).equals(Buffer.from('efbbbf', 'hex')));
  assert.ok(md.includes(Buffer.from('\r\n')));
  assert.throws(() => new TextDecoder('utf-8', { fatal: true }).decode(Buffer.from([0xc0, 0xff])));
  await fs.appendFile(path.join(b, plan), 'unexpected alteration');
  await assert.rejects(verifyFixture(b), /bytes changed/);
  await verifyFixture(a);
});
