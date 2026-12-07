import { organize } from './model.mjs';
import { readFile, writeFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
const fixtures = [
  ['План.md', [
    ['p', 'Это демонстрационная база. Выберите заметку в дереве: вводить путь не нужно.'],
    ['h2', 'Сегодня'],
    ['p', 'Открыть план, сверить список дел и перейти к материалам проекта.'],
    ['h2', 'О чтении'],
    ['p', 'Текст открывается внутри той же вкладки. Исходные файлы в этом макете не используются.'],
  ]],
  ['Проекты/Документация/README.MD', [['p', 'Вложенные папки раскрываются независимо друг от друга.']]],
  ['Проекты/Заметка.md', [['p', 'Заметка из папки «Проекты».']]],
  ['Идеи/Заметка.md', [['p', 'Заметка из папки «Идеи».']]],
  ['Идеи/Запись 2.markdown', [['p', 'Запись № 2.']]],
  ['Идеи/Запись 10.md', [['p', 'Запись № 10.']]],
  ['Проекты/Пример разметки.md', [['p', '<img src="https://invalid.example/photo" onerror="alert(1)">']]],
  ['index.php', []],
  ['.obsidian/internal.md', []],
];
const data = JSON.stringify(organize(fixtures)).replaceAll('<', '\\u003c');
const source = await readFile(new URL('./view.js', import.meta.url), 'utf8');
const script = 'const notes = ' + data + ';\n' + source;
const hash = createHash('sha256').update(script).digest('base64');
const template = await readFile(new URL('./layout.html', import.meta.url), 'utf8');
const html = template.replace('@@SCRIPT_HASH@@', () => hash).replace('@@SCRIPT@@', () => script);
const name = process.argv[2] ?? 'tree-preview.html';
await writeFile(name, html);
