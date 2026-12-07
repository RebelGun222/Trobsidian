import { test } from 'node:test';
import assert from 'node:assert/strict';
import { noteParts, organize } from './model.mjs';

test('nested notes keep their exact identity even when their labels match', () => {
  const tree = organize([['Б/Заметка.md', 'B'], ['А/Заметка.md', 'A'], ['План.MD', 'home']]);
  assert.deepEqual(tree.map(x => x.name ?? x.title), ['А', 'Б', 'План']);
  assert.deepEqual(tree.slice(0, 2).map(x => x.children[0].path), ['А/Заметка.md', 'Б/Заметка.md']);
  assert.deepEqual(tree.slice(0, 2).map(x => x.children[0].content), ['A', 'B']);
});
test('only Markdown notes in visible relative folders are listed', () => {
  for (const path of ['a.php', '.md', '../x.md', 'a//x.md', '/x.md', '.obsidian/a.md', 'a/.GIT/b.md',
    'C:/x.md', 'a\\x.md', ' x.md', 'a. /x.md', 'a/\n.md']) assert.equal(noteParts(path), null, path);
  assert.deepEqual(noteParts('Папка А/a.MARKDOWN'), ['Папка А', 'a.MARKDOWN']);
});
test('sorts numerically and deterministically independent of incoming order', () => {
  const input = [['B2.md', 2], ['B10.md', 10], ['b2.md', 22], ['А.md', -1]];
  assert.deepEqual(organize(input), organize([...input].reverse()));
  assert.ok(organize(input).findIndex(x => x.path === 'B2.md') < organize(input).findIndex(x => x.path === 'B10.md'));
});
test('exact duplicate paths are rejected rather than silently replaced', () => {
  assert.throws(() => organize([['x.md', 1], ['x.md', 2]]), /Duplicate full path/);
});
test('distinct Unicode names are not folded or normalized', () => {
  const names = ['ё.md', 'е\u0308.md'];
  assert.deepEqual(organize(names.map(x => [x, x])).map(x => x.path).sort(), names.sort());
});
