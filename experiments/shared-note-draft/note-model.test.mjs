import test from 'node:test';
import assert from 'node:assert/strict';
import { SharedNote } from './note-model.mjs';

const opened = () => new SharedNote({ revision: 'r1', text: 'Исходник\r\n' });
const edit = (note, text) => note.edit(note.snapshot().generation, text);
const disk = (note, revision, text) => note.acceptRead(note.beginRead(), { revision, text });

test('both panes share edits; a stale pane cannot overwrite a newer draft', () => {
  const note = opened();
  const left = note.snapshot();
  const right = note.snapshot();
  assert.equal(note.edit(left.generation, 'новый черновик'), true);
  assert.equal(note.edit(right.generation, 'устаревшая панель'), false);
  assert.equal(note.snapshot().text, 'новый черновик');
  assert.equal(note.snapshot().dirty, true);
});

test('clean note follows disk; duplicate and out-of-order reads do not rewind it', () => {
  const note = opened();
  const old = note.beginRead();
  const latest = note.beginRead();
  assert.equal(note.acceptRead(latest, { revision: 'r2', text: 'Внешняя версия' }), 'reloaded');
  const current = note.snapshot();
  assert.equal(note.acceptRead(old, { revision: 'r1', text: 'старое содержимое' }), 'stale');
  assert.equal(note.acceptRead(latest, { revision: 'r3', text: 'повтор ответа' }), 'stale');
  assert.equal(disk(note, 'r2', 'Внешняя версия'), 'unchanged');
  assert.deepEqual(note.snapshot(), current);
  assert.equal(current.dirty, false);
});

test('external write conflicts with a dirty note without changing the draft', () => {
  const note = opened();
  edit(note, 'мой текст');
  assert.equal(disk(note, 'r2', 'другой текст'), 'conflict');
  assert.equal(note.snapshot().text, 'мой текст');
  assert.deepEqual(note.snapshot().conflict, { revision: 'r2', text: 'другой текст' });
  assert.equal(note.beginSave(), null);
  const oldReview = note.snapshot();
  assert.equal(disk(note, 'r3', 'свежий внешний текст'), 'conflict');
  assert.equal(note.keepDraft(oldReview.generation, 'r2'), false);
  assert.equal(note.keepDraft(note.snapshot().generation, 'r3'), true);
  assert.equal(note.snapshot().text, 'мой текст');
  assert.equal(note.beginSave().expectedRevision, 'r3');
});

test('a save targets the original revision; later typing remains unsaved after success', () => {
  const note = opened();
  edit(note, 'черновик один\r\n');
  const save = note.beginSave();
  assert.equal(save.expectedRevision, 'r1');
  assert.equal(save.text, 'черновик один\r\n');
  assert.equal(note.beginSave(), null);
  edit(note, 'черновик два\r\n');
  assert.equal(note.finishSave(save.ticket, { status: 'saved', revision: 'r2' }), true);
  assert.equal(note.snapshot().text, 'черновик два\r\n');
  assert.equal(note.snapshot().dirty, true);
  assert.equal(note.snapshot().baseRevision, 'r2');
  const second = note.beginSave();
  assert.equal(note.finishSave(save.ticket, { status: 'saved', revision: 'wrong' }), false);
  assert.equal(note.finishSave(second.ticket, { status: 'saved', revision: 'r3' }), true);
  assert.equal(note.snapshot().dirty, false);
});

test('a failed save and an on-disk conflict never drop a draft', () => {
  const note = opened();
  edit(note, 'черновик');
  const save = note.beginSave();
  assert.equal(note.finishSave(save.ticket, { status: 'failed' }), true);
  assert.equal(note.snapshot().text, 'черновик');
  assert.equal(note.snapshot().baseRevision, 'r1');
  const retry = note.beginSave();
  assert.equal(note.finishSave(retry.ticket, { status: 'conflict', current: { revision: 'r2', text: 'внешний' } }), true);
  assert.deepEqual(note.snapshot().conflict, { revision: 'r2', text: 'внешний' });
  assert.equal(note.snapshot().text, 'черновик');
  assert.equal(note.beginSave(), null);
});

test('reads cannot race saves; the caller must read again after completion', () => {
  const note = opened();
  edit(note, 'запись');
  const old = note.beginRead();
  const save = note.beginSave();
  assert.equal(note.beginRead(), null);
  assert.equal(note.acceptRead(null, { revision: 'r0', text: 'ошибка вызова' }), 'stale');
  assert.equal(note.finishSave(save.ticket, { status: 'saved', revision: 'r2' }), true);
  assert.equal(note.acceptRead(old, { revision: 'r1', text: 'старое чтение' }), 'stale');
  assert.equal(disk(note, 'r3', 'запись извне после сохранения'), 'reloaded');
  assert.equal(note.snapshot().text, 'запись извне после сохранения');
});

test('tickets are local to the model, not just counters coinciding across notes', () => {
  const a = opened();
  const b = opened();
  const readingA = a.beginRead();
  const readingB = b.beginRead();
  assert.equal(b.acceptRead(readingA, { revision: 'r9', text: 'чужая заметка' }), 'stale');
  assert.equal(b.acceptRead(readingB, { revision: 'r2', text: 'проверено' }), 'reloaded');
  edit(a, 'A'); edit(b, 'B');
  const savingA = a.beginSave(); const savingB = b.beginSave();
  assert.equal(b.finishSave(savingA.ticket, { status: 'saved', revision: 'r3' }), false);
  assert.equal(b.finishSave(savingB.ticket, { status: 'saved', revision: 'r3' }), true);
  assert.equal(a.snapshot().dirty, true);
});

test('undo while a save is pending is not lost when the save discovers a conflict', () => {
  const note = opened();
  edit(note, 'будет отклонено');
  const save = note.beginSave();
  edit(note, 'Исходник\r\n');
  assert.equal(note.finishSave(save.ticket, {
    status: 'conflict', current: { revision: 'r2', text: 'диск' },
  }), true);
  assert.equal(note.snapshot().text, 'Исходник\r\n');
  assert.equal(disk(note, 'r2', 'диск'), 'unchanged');
  assert.equal(disk(note, 'r3', 'свежий диск'), 'conflict');
  assert.equal(note.snapshot().text, 'Исходник\r\n');
  assert.equal(note.keepDraft(note.snapshot().generation, 'r3'), true);
  assert.equal(note.beginSave().text, 'Исходник\r\n');
});

test('same revision with different content is rejected without touching the model', () => {
  const note = opened();
  const original = note.snapshot();
  assert.throws(() => disk(note, 'r1', 'не та версия'), /Revision reused/);
  assert.deepEqual(note.snapshot(), original);
  edit(note, 'draft');
  const save = note.beginSave();
  assert.throws(() => note.finishSave(save.ticket, { status: 'saved', revision: 'r1' }), /new revision/);
  assert.equal(note.finishSave(save.ticket, { status: 'failed' }), true);
  assert.equal(note.snapshot().text, 'draft');
});
