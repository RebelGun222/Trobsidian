import test from 'node:test';
import assert from 'node:assert/strict';
import { AnchorRequests } from './anchor-requests.mjs';

const activate = (reader, changes = {}) => reader.activate({
  vault: 'vault_a', document: 'note_a', revision: 'r1',
  anchors: ['heading:1', 'heading:6'], ...changes,
});

test('same labels use distinct renderer IDs; the chosen target is consumed once', () => {
  const reader = new AnchorRequests();
  const view = activate(reader);
  assert.equal(reader.request(view, 'heading:6'), true);
  assert.equal(reader.consume(view, new Set(['heading:1'])), null);
  const laidOut = new Set(['heading:1', 'heading:6']);
  assert.equal(reader.consume(view, laidOut), 'heading:6');
  assert.equal(reader.consume(view, laidOut), null);
});

test('latest valid click wins and an invalid click cannot erase it', () => {
  const reader = new AnchorRequests();
  const view = activate(reader);
  assert.equal(reader.request(view, 'heading:6'), true);
  assert.equal(reader.request(view, 'heading:1'), true);
  assert.equal(reader.request(view, 'heading:3'), false);
  assert.equal(reader.consume(view, new Set(['heading:1', 'heading:6'])), 'heading:1');
});

test('a repaint with the same revision does not lose a pending anchor', () => {
  const reader = new AnchorRequests();
  const view = activate(reader);
  reader.request(view, 'heading:6');
  assert.equal(activate(reader), view);
  assert.equal(reader.consume(view, new Set(['heading:6'])), 'heading:6');
  assert.throws(() => activate(reader, { anchors: ['heading:1'] }), /revision/);
  assert.equal(reader.request(view, 'heading:6'), true);
});

test('changing vault or revision drops pending and stale clicks even with identical ID', () => {
  for (const change of [{ vault:'vault_b' }, { revision:'r2' }, { document:'note_b' }]) {
    const reader = new AnchorRequests();
    const old = activate(reader);
    reader.request(old, 'heading:1');
    const fresh = activate(reader, change);
    assert.notEqual(fresh, old);
    assert.equal(reader.request(old, 'heading:1'), false);
    assert.equal(reader.consume(fresh, new Set(['heading:1'])), null);
    assert.equal(reader.request(fresh, 'heading:1'), true);
    assert.equal(reader.consume(old, new Set(['heading:1'])), null);
    assert.equal(reader.consume(fresh, new Set(['heading:1'])), 'heading:1');
  }
});

test('returning to the same document after switching or closing invalidates old clicks', () => {
  const reader = new AnchorRequests();
  const first = activate(reader);
  activate(reader, { document:'note_b' });
  const returned = activate(reader);
  assert.equal(reader.request(first, 'heading:1'), false);
  assert.equal(reader.close(first), false);
  assert.equal(reader.request(returned, 'heading:1'), true);
  assert.equal(reader.close(returned), true);
  const reopened = activate(reader);
  assert.equal(reader.request(returned, 'heading:1'), false);
  assert.equal(reader.consume(reopened, new Set(['heading:1'])), null);
});

test('reject malformed or excessive anchors without mutating the usable current view', () => {
  const reader = new AnchorRequests();
  const view = activate(reader);
  assert.equal(reader.request(view, 'heading:6'), true);
  for (const anchors of [['heading:1','heading:1'], [''], ['../a'],
    ['# invalid'], ['heading:1\n'], Array(1), Array.from({length:513}, (_, i)=>'heading:'+i)]) {
    assert.throws(() => activate(reader, { revision:'r2', anchors }), /anchor/);
  }
  assert.equal(reader.consume({ ...view }, new Set(['heading:6'])), null);
  assert.equal(reader.consume(view, new Set(['heading:6'])), 'heading:6');
});

test('two reader panes cannot consume one another’s scroll requests', () => {
  const left = new AnchorRequests();
  const right = new AnchorRequests();
  const l = activate(left);
  const r = activate(right);
  left.request(l, 'heading:1');
  right.request(r, 'heading:6');
  assert.equal(left.consume(r, new Set(['heading:1'])), null);
  assert.equal(right.consume(l, new Set(['heading:6'])), null);
  assert.equal(left.consume(l, new Set(['heading:1'])), 'heading:1');
  assert.equal(right.consume(r, new Set(['heading:6'])), 'heading:6');
});
