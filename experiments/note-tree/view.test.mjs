import { test, after, before } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { execFileSync } from 'node:child_process';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
const { chromium } = createRequire(import.meta.url)('playwright');
let browser, dir, url;
before(async () => {
  dir = await mkdtemp(join(tmpdir(), 'trob-tree-test-'));
  const demo = join(dir, 'tree-preview.html');
  execFileSync(process.execPath, [fileURLToPath(new URL('./demo.mjs', import.meta.url)), demo]);
  url = pathToFileURL(demo).href;
  browser = await chromium.launch({ executablePath: process.env.CHROMIUM_EXECUTABLE || undefined });
});
after(async () => {
  await browser?.close();
  if (dir) await rm(dir, { recursive: true, force: true });
});

test('one click reads the note; same titles in two folders never collide', async () => {
  const page = await browser.newPage({ viewport: { width: 1000, height: 700 } });
  try {
    await page.goto(url);
    await page.getByRole('button', { name: 'План', exact: true }).click();
    assert.equal(await page.locator('article h1').textContent(), 'План');
    await page.getByText('Идеи', { exact: true }).click();
    await page.locator('button[title="Идеи/Заметка.md"]').click();
    assert.match(await page.locator('article').textContent(), /Заметка из папки «Идеи»/);
    await page.getByText('Проекты', { exact: true }).click();
    await page.locator('button[title="Проекты/Заметка.md"]').click();
    assert.match(await page.locator('article').textContent(), /Заметка из папки «Проекты»/);
    assert.equal(await page.locator('[aria-current="page"]').count(), 1);
    assert.equal(page.url(), url);
    assert.equal(page.context().pages().length, 1);
  } finally { await page.close(); }
});

test('keyboard is enough at 390px; reading takes the full width and retains selection', async () => {
  const page = await browser.newPage({ viewport: { width: 390, height: 650 }, colorScheme: 'light' });
  try {
    await page.goto(url);
    await page.keyboard.press('Tab');
    assert.equal(await page.locator(':focus').textContent(), 'Файлы');
    await page.keyboard.press('Tab');
    assert.equal(await page.locator(':focus').textContent(), 'Идеи');
    await page.keyboard.press('Enter');
    await page.keyboard.press('Tab');
    assert.equal(await page.locator(':focus').textContent(), 'Заметка');
    await page.keyboard.press('Enter');
    assert.equal(await page.locator(':focus').textContent(), 'Заметка');
    assert.equal(await page.locator('#files').isVisible(), false);
    assert.equal(await page.locator('article').isVisible(), true);
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await page.getByRole('button', { name: 'Файлы' }).click();
    assert.equal(await page.locator(':focus').getAttribute('aria-current'), 'page');
    assert.equal(await page.locator('#files').isVisible(), true);
    assert.equal(await page.locator('article').isVisible(), false);
  } finally { await page.close(); }
});

test('a late resize keeps reading and note content never loads as HTML or requests a URL', async () => {
  const page = await browser.newPage({ viewport: { width: 1000, height: 650 } });
  try {
    const outbound = [];
    page.on('request', request => { if (/^https?:/.test(request.url())) outbound.push(request.url()); });
    await page.goto(url);
    await page.getByText('Проекты', { exact: true }).click();
    await page.getByRole('button', { name: 'Пример разметки' }).click();
    assert.equal(await page.locator('article img').count(), 0);
    assert.match(await page.locator('article').textContent(), /<img src=/);
    await page.setViewportSize({ width: 390, height: 650 });
    await page.waitForFunction(() => document.getElementById('browse').getAttribute('aria-expanded') === 'false');
    assert.equal(await page.locator('article').isVisible(), true);
    assert.equal(await page.locator('#files').isVisible(), false);
    assert.deepEqual(outbound, []);
  } finally { await page.close(); }
});

test('back and forward distinguish same-named notes and truncate a superseded branch', async () => {
  const page = await browser.newPage({ viewport: { width: 850, height: 610 } });
  try {
    await page.goto(url);
    const back = page.getByRole('button', { name: 'Назад', exact: true });
    const forward = page.getByRole('button', { name: 'Вперёд', exact: true });
    const crumb = page.locator('.breadcrumbs');
    assert.equal(await back.isEnabled(), false);
    assert.equal(await forward.isEnabled(), false);
    await page.getByRole('button', { name: 'План', exact: true }).click();
    await page.getByText('Идеи', { exact: true }).click();
    await page.locator('button[title="Идеи/Заметка.md"]').click();
    await page.getByText('Проекты', { exact: true }).click();
    await page.locator('button[title="Проекты/Заметка.md"]').click();
    await back.click();
    assert.equal(await crumb.textContent(), 'Идеи/Заметка.md');
    assert.equal(await page.locator(':focus').textContent(), 'Заметка');
    await forward.click();
    assert.equal(await crumb.textContent(), 'Проекты/Заметка.md');
    await back.click();
    await page.getByRole('button', { name: 'Запись 2', exact: true }).click();
    assert.equal(await forward.isEnabled(), false);
    await back.click();
    assert.equal(await crumb.textContent(), 'Идеи/Заметка.md');
    assert.equal(page.url(), url);
    assert.equal(page.context().pages().length, 1);
  } finally { await page.close(); }
});

test('returning from another note restores the scroll position', async () => {
  const page = await browser.newPage({ viewport: { width: 850, height: 300 } });
  try {
    await page.goto(url);
    await page.getByRole('button', { name: 'План', exact: true }).click();
    const article = page.getByRole('article');
    const before = await article.evaluate(el => { el.scrollTop = 110; return el.scrollTop; });
    assert.ok(before > 25);
    await page.getByText('Идеи', { exact: true }).click();
    await page.getByRole('button', { name: 'Запись 2', exact: true }).click();
    assert.equal(await article.evaluate(el => el.scrollTop), 0);
    await page.getByRole('button', { name: 'Назад', exact: true }).click();
    assert.equal(await article.evaluate(el => el.scrollTop), before);
  } finally { await page.close(); }
});
