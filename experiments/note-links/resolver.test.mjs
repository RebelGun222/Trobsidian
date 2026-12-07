import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createResolver } from './resolver.mjs';

const fixture = [
  { id: 'B', path: 'Архив/Итоги.md', aliases: ['Финал', 'Дубликат'] },
  { id: 'A', path: 'Проект/Итоги.md', aliases: ['Дубликат'] },
  { id: 'O', path: 'Проект/Обзор.md', aliases: ['Старт', 'Итоги'] },
  { id: 'P', path: 'Проект/Фото/план.png', aliases: [] },
  { id: 'M', path: 'Два слова.md', aliases: ['Пара слов'] },
];
const resolve = createResolver(fixture);
const src = 'Проект/Обзор.md';

test('same pretty filename never silently chooses one of two folders', () => {
  for (const token of ['Итоги', 'Итоги.md']) {
    const x = resolve('wiki', token, src);
    assert.equal(x.kind, 'ambiguous');
    assert.equal(x.via, 'name');
    assert.deepEqual(x.candidates.map(item => item.id), ['B', 'A']);
  }
  assert.equal(resolve('wiki', 'Проект/Итоги', src).target.id, 'A');
  assert.equal(resolve('wiki', 'Архив/Итоги.md', src).target.id, 'B');
});

test('aliases are only the fallback for a bare wiki name; collisions are visible', () => {
  assert.equal(resolve('wiki', 'Финал', src).via, 'alias');
  assert.equal(resolve('wiki', 'Финал', src).target.id, 'B');
  assert.deepEqual(resolve('wiki', 'Дубликат', src).candidates.map(item => item.id), ['B','A']);
  assert.equal(resolve('wiki', 'Проект/Финал', src).kind, 'missing');
  assert.equal(resolve('markdown', 'Финал', src).kind, 'missing');
});

test('Markdown paths are rooted unless they explicitly begin with a relative marker', () => {
  assert.equal(resolve('markdown', 'Два%20слова.md', src).target.id, 'M');
  assert.equal(resolve('markdown', 'Итоги.md', src).kind, 'missing');
  assert.equal(resolve('markdown', './Итоги.md', src).target.id, 'A');
  assert.equal(resolve('markdown', '../Архив/Итоги', src).target.id, 'B');
  assert.equal(resolve('markdown', './Фото/план.png', src).target.id, 'P');
  assert.equal(resolve('markdown', '../Архив/Итоги', 'Два слова.md').kind, 'invalid');
});

test('anchor and display label survive lookup; missing notes are not created', () => {
  assert.deepEqual(resolve('wiki', 'Проект/Итоги#Июнь#Июль|Планы', src), {
    kind: 'resolved', via: 'path', target: { id: 'A', path:'Проект/Итоги.md' },
    anchor: { kind: 'headings', parts: ['Июнь', 'Июль'] }, label: 'Планы',
  });
  assert.equal(resolve('wiki', '#^quote-19', src).target.id, 'O');
  assert.deepEqual(resolve('wiki', 'Новая папка/Заметка#Вступление', src), {
    kind:'missing', via:'path', path:'Новая папка/Заметка',
    anchor:{kind:'headings',parts:['Вступление']}, label:null,
  });
});

test('malformed targets and unbound source paths do not become candidates', () => {
  assert.equal(resolve('markdown', 'javascript:noop', src).kind, 'invalid');
  assert.equal(resolve('markdown', 'https://example.test/a', src).kind, 'external');
  assert.equal(resolve('markdown', 'x/%2e%2e/y', src).kind, 'invalid');
  assert.deepEqual(resolve('markdown', './Итоги.md', 'Несуществующая.md'), {kind:'invalid', reason:'source-unavailable'});
  assert.deepEqual(resolve('wiki', '#Якорь', null), {kind:'invalid', reason:'source-unavailable'});
});

test('index is a snapshot, rejects conflicting IDs/paths and keeps explicit relative syntax', () => {
  const local = [{id:'F', path:'Файл.md', aliases:['Имя']}];
  const r = createResolver(local);
  local[0].aliases[0] = 'Подмена'; local[0].path = 'Подменили.md';
  assert.equal(r('wiki','Имя',null).target.path, 'Файл.md');
  assert.equal(r('wiki','Подмена',null).kind, 'missing');
  assert.throws(() => createResolver([{id:'a',path:'x.md'}, {id:'a',path:'y.md'}]), /duplicate/);
  assert.throws(() => createResolver([{id:'a',path:'x.md'}, {id:'b',path:'x.md'}]), /duplicate/);
  assert.throws(() => createResolver([{id:'a',path:'folder/../x.md'}]), /invalid/);
});

test('candidate order is independent of index input order and repeated aliases', () => {
  const one = createResolver([...fixture, {id:'Q', path:'Заметка.md', aliases:['Дубликат','Дубликат']}]);
  const two = createResolver([...fixture, {id:'Q', path:'Заметка.md', aliases:['Дубликат','Дубликат']}].reverse());
  assert.deepEqual(one('wiki','Дубликат',src), two('wiki','Дубликат',src));
  assert.equal(one('wiki','Дубликат',src).candidates.length, 3);
});


test('extensionless path with two Markdown file extensions is explicitly ambiguous', () => {
  const local = createResolver([
    { id: 'm', path: 'Folder/Plan.md' },
    { id: 'long', path: 'Folder/Plan.markdown' },
  ]);
  assert.equal(local('wiki', 'Folder/Plan', null).kind, 'ambiguous');
  assert.equal(local('wiki', 'Folder/Plan.md', null).target.id, 'm');
  assert.equal(local('wiki', 'folder/Plan.md', null).kind, 'missing');
});
