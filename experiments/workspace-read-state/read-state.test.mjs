import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createReadState } from './read-state.mjs';

function harness() {
  const ops = [];
  const state = createReadState(request => new Promise((resolve, reject) => {
    ops.push({ request, resolve, reject });
  }));
  function complete(i, text) { ops[i].resolve({ text }); }
  return { state, ops, complete };
}

test('the last note selected wins even if an old response arrives last', async () => {
  const { state, ops, complete } = harness();
  state.selectVault('vault');
  const older = state.open('pane', 'Первая.md');
  const newer = state.open('pane', 'Вторая.md');
  assert.equal(ops[1].request.noteId, 'Вторая.md');
  assert.equal(state.view('pane').kind, 'loading');
  complete(1, 'Новая');
  assert.equal(await newer, 'applied');
  complete(0, 'Устаревшая');
  assert.equal(await older, 'stale');
  assert.deepEqual(state.view('pane'), { kind:'ready', noteId:'Вторая.md', text:'Новая' });
});

test('switching the vault clears old data even if the scope name later repeats', async () => {
  const { state, complete } = harness();
  state.selectVault('vault-A');
  const older = state.open('left', 'same.md');
  state.selectVault('vault-B');
  assert.equal(state.view('left'), null);
  const mid = state.open('left', 'same.md');
  state.selectVault('vault-A');
  const latest = state.open('left', 'same.md');
  complete(0, 'old A');
  complete(1, 'B');
  assert.equal(await older, 'stale');
  assert.equal(await mid, 'stale');
  assert.equal(state.view('left').kind, 'loading');
  complete(2, 'new A');
  assert.equal(await latest, 'applied');
  assert.equal(state.view('left').text, 'new A');
});

test('closing and reopening the same pane cannot resurrect its previous response', async () => {
  const { state, ops, complete } = harness();
  state.selectVault('vault');
  const old = state.open('left', 'a.md');
  state.close('left');
  assert.equal(state.view('left'), null);
  const current = state.open('left', 'a.md');
  ops[0].reject(new Error('old error'));
  assert.equal(await old, 'stale');
  complete(1, 'new text');
  assert.equal(await current, 'applied');
  assert.equal(state.view('left').text, 'new text');
});

test('simultaneous panes stay independent', async () => {
  const { state, complete } = harness();
  state.selectVault('vault');
  const a = state.open('left', 'a.md');
  const b = state.open('right', 'b.md');
  complete(1, 'B');
  complete(0, 'A');
  assert.deepEqual(await Promise.all([a, b]), ['applied', 'applied']);
  assert.equal(state.view('left').text, 'A');
  assert.equal(state.view('right').text, 'B');
});

test('an active read error is visible without leaking exception details or other panes', async () => {
  const { state, ops, complete } = harness();
  state.selectVault('vault');
  const ok = state.open('left', 'a.md');
  const bad = state.open('right', 'b.md');
  complete(0, 'retain');
  ops[1].reject(new Error('message from the filesystem'));
  assert.deepEqual(await Promise.all([ok, bad]), ['applied', 'failed']);
  assert.deepEqual(state.view('right'), { kind:'error', noteId:'b.md', code:'read_failed' });
  assert.equal(state.view('left').text, 'retain');
});

test('a malformed completion cannot create a ready view', async () => {
  const { state, ops } = harness();
  state.selectVault('vault');
  const pending = state.open('pane', 'a.md');
  ops[0].resolve({ text: 123 });
  assert.equal(await pending, 'failed');
  assert.equal(state.view('pane').code, 'invalid_result');
});

test('unbinding and disposal invalidate outstanding callbacks and block new reads', async () => {
  const { state, ops, complete } = harness();
  await assert.rejects(state.open('pane', 'a.md'), /no vault/);
  state.selectVault('vault');
  const pending = state.open('pane', 'a.md');
  state.selectVault(null);
  complete(0, 'old');
  assert.equal(await pending, 'stale');
  assert.equal(state.view('pane'), null);
  state.selectVault('vault');
  const after = state.open('pane', 'b.md');
  state.dispose();
  ops[1].reject(new Error('late'));
  assert.equal(await after, 'stale');
  assert.equal(state.view('pane'), null);
  assert.throws(() => state.selectVault('vault'), /disposed/);
  await assert.rejects(state.open('pane', 'a.md'), /disposed/);
});
