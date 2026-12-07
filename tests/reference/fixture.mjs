import fs from 'node:fs/promises';
import path from 'node:path';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { pathToFileURL } from 'node:url';

// Canonical fixture. Always create a pristine throwaway copy for each app/run.
export const plan = 'План.md';
const fixture = {
  [plan]: [
    '---', '# preserve this comment', 'title: План испытаний', 'aliases: [Эталон]',
    'tags: [проект/тест]', 'score: 3', 'done: false', 'due: 2026-12-07',
    'refs: ["[[Папка А/Заметка]]", "[[Папка Б/Заметка]]"]', '---', '',
    '# План испытаний', '', 'Начало **жирный** и *курсив* с [[Папка А/Заметка|Перейти к заметке А]].',
    '', '## Повтор', '', 'Первая секция.', '', '## Повтор', '', 'Строка для блока. ^block-one',
    '', '- [ ] Проверка Windows', '', '> [!NOTE] Замечание', '> Текст выноски.',
    '', '![Локальное вложение](Вложения/точка.png)', '', '| A | B |', '| - | - |', '| 1 | 2 |', '',
  ].join('\n'),
  'Папка А/Заметка.md': '# Заметка А\n\n[[План#^block-one|Обратно к блоку]]\n',
  'Папка Б/Заметка.md': '# Заметка Б\n\n[[План|Обратная ссылка]]\n',
  'Строки CRLF.MD': '\ufeff# UTF-8 BOM\r\n\r\nСтрока с CRLF 😄\r\n',
  'Не UTF-8.md': Buffer.from([35, 32, 0xC0, 0xFF, 10]),
  'Вложения/точка.png': Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGPIDLoFAAK9AZZmp1pfAAAAAElFTkSuQmCC', 'base64'),
  'Карта.canvas': JSON.stringify({ nodes: [
    { id: '0123456789abcdef', type: 'file', file: plan, x: 0, y: 0, width: 400, height: 300 },
    { id: 'fedcba9876543210', type: 'text', text: 'Тест узла', x: 540, y: 0, width: 240, height: 120 },
  ], edges: [{ id: '1111111111111111', fromNode: '0123456789abcdef', fromSide: 'right', toNode: 'fedcba9876543210', toSide: 'left' }] }, null, 2) + '\n',
  'Таблица.base': 'filters:\n  and:\n    - file.ext == "md"\nviews:\n  - type: table\n    name: Тестовая таблица\n    order:\n      - file.name\n      - note.score\n',
};
const bytes = x => Buffer.isBuffer(x) ? x : Buffer.from(x);
const digest = x => createHash('sha256').update(x).digest('hex');
export async function makeFixture(dir) {
  // Refuse to reuse a directory: no accidental overwrites of real notes.
  await fs.mkdir(dir);
  for (const [file, value] of Object.entries(fixture)) {
    const target = path.join(dir, file);
    await fs.mkdir(path.dirname(target), { recursive: true });
    await fs.writeFile(target, bytes(value), { flag: 'wx' });
  }
}
export async function verifyFixture(dir, { extras = false } = {}) {
  const sums = {};
  for (const [file, expected] of Object.entries(fixture)) {
    const actual = await fs.readFile(path.join(dir, file));
    assert.deepEqual(actual, bytes(expected), file + ': bytes changed');
    sums[file] = digest(actual);
  }
  if (!extras) {
    const actual = (await fs.readdir(dir, { recursive: true, withFileTypes: true }))
      .filter(x => x.isFile()).map(x => path.relative(dir, path.join(x.parentPath, x.name)).replaceAll(path.sep, '/'));
    assert.deepEqual(actual.sort(), Object.keys(fixture).sort());
  }
  return sums;
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [mode, dir] = process.argv.slice(2);
  assert.ok(dir && ['create', 'verify'].includes(mode), 'Usage: node fixture.mjs create|verify PATH');
  if (mode === 'create') await makeFixture(dir);
  console.log(JSON.stringify(await verifyFixture(dir, { extras: mode === 'verify' }), null, 2));
}
