import { test } from 'node:test';
import assert from 'node:assert/strict';
import { indexMarkdown } from './markdown-anchors.mjs';
import { parseTarget } from './target.mjs';

const r = 'rev-1';
const locateFor = source => {
  const locate = indexMarkdown(source, r);
  return token => locate(parseTarget('wiki', token).anchor, r);
};
const slice = (source, o) => source.slice(...o.target.range);

test('AST identifies ATX and Setext titles and ignores YAML and fenced code', () => {
  const source = ['---', 'tags:', '  - one', '# не заголовок', '---', '',
    '# План 😀', '', '## Задачи **на декабрь**', '',
    'Сводка и `коды`', '-----------------', '',
    '```md', '# внутри блока кода', '```', '',
    '> ## внутри цитаты'].join('\r\n');
  const get = locateFor(source);
  assert.equal(get('#не заголовок').kind,'missing');
  assert.equal(get('#внутри блока кода').kind,'missing');
  assert.equal(get('#внутри цитаты').kind,'missing');
  assert.equal(slice(source, get('#План 😀#Задачи на декабрь')), '## Задачи **на декабрь**');
  assert.equal(slice(source, get('#План 😀#Сводка и коды')), 'Сводка и `коды`\r\n-----------------');
});

test('with BOM and CRLF the returned range still selects the original UTF-16 text', () => {
  const source = '\ufeff---\r\ntitle: a note\r\n---\r\n\r\n# 😀 Заголовок\r\n\r\nКонтент ^b7\r\n';
  const get = locateFor(source);
  assert.equal(slice(source, get('#😀 Заголовок')), '# 😀 Заголовок');
  assert.equal(slice(source, get('#^b7')), 'Контент ^b7');
  assert.equal(indexMarkdown(source,r)({kind:'block',id:'b7'},'rev-2').kind, 'stale');
});

test('plain-text markers attach to paragraphs and list items, not code, links or escapes', () => {
  const source = ['Текст абзаца ^plain', '', '- **Текст** пункта ^list', '',
    'Ссылка [^link](https://example.test)', '',
    'Внутри кода `^code`', '',
    String.raw`Не ссылка \^escaped`, '',
    '    Text ^indented', '', '```md', 'Текст ^fenced','```'].join('\n');
  const get = locateFor(source);
  assert.equal(slice(source, get('#^plain')), 'Текст абзаца ^plain');
  assert.equal(slice(source, get('#^list')), '- **Текст** пункта ^list');
  for (const id of ['link','code','escaped','indented','fenced']) assert.equal(get('#^'+id).kind,'missing', id);
});

test('separated marker links to the preceding root block, not to the marker text', () => {
  const source = ['# Заголовок', '', '> Цитата', '>', '> Продолжение', '',
    '^quote', '', 'Новый абзац', '', '- A','- B','','^whole-list','','Дальше'].join('\n');
  const get = locateFor(source);
  assert.equal(slice(source, get('#^quote')), '> Цитата\n>\n> Продолжение');
  assert.equal(slice(source, get('#^whole-list')), '- A\n- B');
  assert.equal(locateFor('^first\n\nТекст')('#^first').kind,'missing');
});

test('repeated headings and block IDs remain ambiguous on parsed documents', () => {
  const source = '# Январь\n\n## Итог\n\nA ^same\n\n# Февраль\n\n## Итог\n\nB ^same\n';
  const get = locateFor(source);
  assert.equal(get('#Итог').candidates.length, 2);
  assert.equal(get('#^same').candidates.length, 2);
  assert.equal(slice(source, get('#Февраль#Итог')), '## Итог');
});

test('one CRLF pair is not a blank line before a standalone marker', () => {
  const block = ['```','code','```'].join('\r\n');
  assert.equal(locateFor(block + '\r\n^packed')('#^packed').kind,'missing');
  assert.equal(slice(block + '\r\n\r\n^valid', locateFor(block + '\r\n\r\n^valid')('#^valid')), block);
});
