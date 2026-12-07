import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseTarget } from './target.mjs';
const wiki = target => parseTarget('wiki', target);
const md = target => parseTarget('markdown', target);
const head = (...parts) => ({ kind:'headings', parts });
const expected = (kind, path, anchor = null, label = null) => ({ kind, path, anchor, label });

test('documented root-qualified wiki and URL-encoded Markdown destinations agree', () => {
  const x = 'Проекты/Итоги года.md';
  assert.deepEqual(wiki(x), expected('vault-path', x));
  assert.deepEqual(md('Проекты/Итоги%20года.md'), expected('vault-path', x));
});

test('same-note, heading chains, and first-class block anchors stay distinct', () => {
  assert.deepEqual(wiki('#Планы#Декабрь'), expected('same-note', null, head('Планы','Декабрь')));
  assert.deepEqual(wiki('Итоги#^block-17|Вывод'), expected('wiki-name', 'Итоги', {kind:'block', id:'block-17'}, 'Вывод'));
  assert.deepEqual(md('Итоги.md#%D0%98%D1%82%D0%BE%D0%B3%20%D0%B4%D0%BD%D1%8F'), expected('vault-path', 'Итоги.md', head('Итог дня')));
});

test('wiki percent spelling is literal while Markdown escapes are decoded exactly once', () => {
  assert.deepEqual(wiki('100%20'), expected('wiki-name', '100%20'));
  assert.deepEqual(md('Заметка%2520.md'), expected('vault-path', 'Заметка%20.md'));
  assert.equal(md('Заметка%zz.md').kind, 'invalid');
});

test('relative Markdown is a separate intent, never an implicit vault-root fallback', () => {
  assert.deepEqual(md('../Черновики/План.md'), expected('source-relative', '../Черновики/План.md'));
  assert.deepEqual(md('./План.md'), expected('source-relative', './План.md'));
  assert.deepEqual(md('План.md'), expected('vault-path', 'План.md'));
  assert.equal(wiki('../План.md').kind, 'invalid');
});

test('unsafe separator, drive and ambiguous path input are rejected, not normalized', () => {
  for (const x of ['/etc/a','//host/a','C:/a.md','folder\\a.md','folder/%2e%2e/a.md','f/a%2Fb.md','f/a%5Cb.md','f/%00.md','folder//a.md','folder/./a.md']) {
    assert.equal(md(x).kind, 'invalid', x);
  }
  for(const x of ['x|a|b','folder/../a']) assert.equal(wiki(x).kind, 'invalid', x);
});

test('URLs are classified but never navigated; unsupported search syntax is explicit', () => {
  assert.deepEqual(md('https://example.test/a?b=c'), {kind:'external'});
  assert.equal(md('javascript:alert(1)').kind, 'invalid');
  assert.equal(md('https:invalid').kind, 'invalid');
  assert.equal(wiki('##Секция').kind, 'unsupported');
  assert.equal(wiki('^^блок').kind, 'unsupported');
  assert.equal(wiki('Файл#^невалидный-id').kind, 'invalid');
  assert.equal(wiki('').kind, 'invalid');
});
