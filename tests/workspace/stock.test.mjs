import fs from 'node:fs/promises';
import { test } from 'node:test';
import assert from 'node:assert/strict';

const manifest = JSON.parse(await fs.readFile(new URL('../../plugin.json', import.meta.url), 'utf8'));
const wasm = await fs.readFile(new URL('../../plugin.wasm', import.meta.url));
const enc = new TextEncoder(), dec = new TextDecoder();
const eventsOfEditor = ['opened', 'changed', 'saved', 'activeChanged', 'status', 'folder'];
const heading = (tree, title) => nodes(tree).find(n => n.type === 'heading' && n.text === title);
const nodes = n => !n ? [] : [n, ...(n.children ?? []).flatMap(nodes)];
async function harness() {
  const calls = [];
  let activeRoot = '/vault', activeNative = '/vault/index.php', pending, ui;
  const files = new Map([
    ['/vault/Папка А/Заметка.MD', '# Заметка А\n\nНачало **жирный**.\n'],
    ['/vault/Папка Б/Заметка.md', '# Заметка Б\n\n- [ ] Проверка\n'],
  ]);
  let instance;
  const mem = () => new Uint8Array(instance.exports.memory.buffer);
  const unsupported = [];
  const host = ({ method, params }) => {
    calls.push({ method, params });
    switch (method) {
      case 'panel':
        assert.equal(params.id, 'notes');
        ui = params.ui;
        return null;
      case 'info': return { root: activeRoot, path: activeNative, syntax: 'PHP' };
      case 'read_file': {
        const name = activeRoot + '/' + params.path;
        if (!files.has(name)) throw new Error('not found');
        return files.get(name);
      }
      case 'notify': return null;
      default:
        unsupported.push(method);
        throw new Error('forbidden in isolated stage: ' + method);
    }
  };
  ({ instance } = await WebAssembly.instantiate(wasm, { trorpad: {
    call(p, n) {
      const request = JSON.parse(dec.decode(mem().subarray(p, p + n)));
      try { pending = enc.encode(JSON.stringify({ ok: host(request) })); }
      catch (e) { pending = enc.encode(JSON.stringify({ error: e.message })); }
      return pending.length;
    },
    take(p) { mem().set(pending, p); },
  }}));
  function send(method, params) {
    const b = enc.encode(JSON.stringify({ method, params }));
    const p = instance.exports.trorpad_alloc(b.length);
    mem().set(b, p);
    assert.equal(instance.exports.trorpad_handle(p, b.length), 0n);
    instance.exports.trorpad_free(p, b.length);
  }
  send('initialize', { api: 8 });
  return {
    calls, files, unsupported, get view() { return ui; },
    setRoot(x) { activeRoot = x; }, setNative(x) { activeNative = x; },
    event(name, params = {}) { send('event', { name, ...params }); },
    click(id, value = null, panel = 'notes') { send('event', { name: 'panel', panel, id, value }); },
    typePath(name) { send('event', { name: 'panel', panel: 'notes', id: 'note_path', value: name }); },
  };
}

test('stock package manifest yields only one direct Plugins menu item and one center pane', () => {
  assert.deepEqual(manifest.panels, [{ id: 'notes', title: 'Trobsidian', dock: 'center' }]);
  assert.equal((manifest.commands ?? []).length, 0);
  assert.equal((manifest.settings ?? []).length, 0);
  assert.equal((manifest.events ?? []).length, 0);
  assert.deepEqual(manifest.permissions, ['fs']);
  assert.deepEqual(manifest.retired_panels, ['vault']);
  assert.ok(!manifest.panels.some(panel => manifest.retired_panels.includes(panel.id)));
});

test('the worker stays dormant, then reads into its own pane without altering native documents', async () => {
  const h = await harness();
  for (const name of eventsOfEditor) h.event(name);
  h.event('panel_open', { panel: 'vault' });
  assert.equal(h.calls.length, 0);
  h.event('panel_open', { panel: 'notes' });
  assert.ok(heading(h.view, 'Trobsidian'));
  assert.ok(!h.calls.some(x => x.method === 'read_file'));
  h.click('use_project');
  h.typePath('Папка А/Заметка.MD');
  h.click('open_note');
  assert.ok(heading(h.view, 'Заметка А'));
  assert.ok(!heading(h.view, 'Заметка Б'));
  const view = h.view, count = h.calls.length;
  h.setNative('/vault/Папка Б/Заметка.md');
  for (const name of eventsOfEditor) h.event(name);
  assert.equal(h.view, view);
  assert.equal(h.calls.length, count);
  h.event('panel_open', { panel: 'notes' });
  assert.ok(heading(h.view, 'Заметка А'));
  assert.deepEqual(h.unsupported, []);
});

test('project vault is opt-in and mismatched or unsafe paths never reach file API', async () => {
  const h = await harness();
  h.event('panel_open', { panel: 'notes' });
  h.typePath('Папка А/Заметка.MD');
  h.click('open_note');
  const reads = () => h.calls.filter(x => x.method === 'read_file').length;
  assert.equal(reads(), 0);
  h.click('use_project');
  for (const name of ['../Соседняя.md', '/tmp/План.md', 'C:\\folder\\README.md', '.obsidian/test.md', 'foo.js', 'COM1.md']) {
    h.typePath(name);
    h.click('open_note');
    assert.equal(reads(), 0, name);
  }
  h.typePath('Папка А/Заметка.MD');
  h.click('open_note');
  assert.equal(reads(), 1);
  h.setRoot('/elsewhere');
  h.typePath('Папка Б/Заметка.md');
  h.click('open_note');
  assert.equal(reads(), 1);
  assert.ok(!heading(h.view, 'Заметка Б'));
  h.setRoot('/vault');
  h.typePath('Папка Б/Заметка.md');
  h.click('open_note', null, 'vault');
  assert.equal(reads(), 1);
  h.click('open_note');
  assert.ok(heading(h.view, 'Заметка Б'));
  assert.equal(reads(), 2);
  assert.deepEqual(h.unsupported, []);
});

test('first-use instructions distinguish the project, a relative path, and read-only mode', async () => {
  const h = await harness();
  const copy = () => nodes(h.view).map(n => n.text ?? '').join('\n');
  h.setRoot('');
  h.event('panel_open', { panel: 'notes' });
  assert.match(copy(), /Только чтение/);
  assert.match(copy(), /откройте папку в TrorPad/i);
  assert.ok(!nodes(h.view).some(n => n.id === 'note_path'));
  h.click('use_project');
  assert.match(copy(), /сначала откройте папку в TrorPad/i);
  h.setRoot('/vault');
  h.click('use_project');
  assert.match(copy(), /Папка заметок: \/vault/);
  h.click('open_note');
  assert.match(copy(), /Введите имя файла или путь внутри папки заметок/);
  assert.ok(!h.calls.some(x => x.method === 'read_file'));
  h.typePath('Папка А/Заметка.MD');
  h.click('open_note');
  h.typePath('Не найдена.md');
  h.click('open_note');
  assert.match(copy(), /Не удалось открыть «Не найдена\.md»/);
  assert.ok(heading(h.view, 'Заметка А'), 'failed open must not displace the current note');
  h.typePath('Папка Б/Заметка.md');
  h.click('open_note');
  assert.doesNotMatch(copy(), /Не удалось открыть/);
  assert.ok(heading(h.view, 'Заметка Б'));
});

test('recently read notes can be reopened by click without input or editor interception', async () => {
  const h = await harness();
  const a = 'Папка А/Заметка.MD', b = 'Папка Б/Заметка.md';
  const recent = () => nodes(h.view).filter(n => n.id?.startsWith('recent_'));
  h.event('panel_open', { panel: 'notes' });
  h.click('use_project');
  for (const name of [a,b]) { h.typePath(name); h.click('open_note'); }
  assert.equal(recent().length, 0, 'collapsed by default');
  h.click('toggle_recents');
  assert.deepEqual(recent().map(n => n.text), [b,a]);
  const aId = recent()[1].id;
  h.click(aId);
  assert.ok(heading(h.view, 'Заметка А'));
  assert.deepEqual(recent().map(n => n.text), [a,b]);
  assert.equal(recent()[0].id, aId);
  h.files.delete('/vault/' + b);
  h.click(recent()[1].id);
  assert.ok(heading(h.view, 'Заметка А'));
  assert.deepEqual(recent().map(n => n.text), [a,b], 'failed reads cannot reorder history');
  h.click('toggle_recents');
  assert.equal(recent().length, 0);
  assert.deepEqual(h.unsupported, []);
});

test('recent paths are limited to the bound project, capped, and never rebound by stale clicks', async () => {
  const h = await harness();
  const recents = () => nodes(h.view).filter(n => n.id?.startsWith('recent_'));
  const reads = () => h.calls.filter(x => x.method === 'read_file').length;
  h.event('panel_open', { panel: 'notes' });
  h.click('use_project');
  for (let i=1; i<=9; i++) {
    h.files.set('/vault/Test-' + i + '.md', '# Note ' + i);
    h.typePath('Test-' + i + '.md');
    h.click('open_note');
  }
  h.click('toggle_recents');
  assert.deepEqual(recents().map(n=>n.text), [9,8,7,6,5,4].map(i=>'Test-'+i+'.md'));
  const stale = recents()[0].id;
  h.setRoot('/elsewhere');
  h.click(stale);
  assert.equal(reads(), 9);
  assert.ok(heading(h.view, 'Note 9'));
  h.click('use_project');
  h.files.set('/elsewhere/Test-9.md', '# New project');
  h.typePath('Test-9.md'); h.click('open_note'); h.click('toggle_recents');
  assert.deepEqual(recents().map(n=>n.text), ['Test-9.md']);
  assert.notEqual(recents()[0].id, stale);
  h.click(stale);
  assert.equal(reads(), 10);
  assert.ok(heading(h.view, 'New project'));
  assert.deepEqual(h.unsupported, []);
});

test('the current reader renders BOM and empty notes and keeps history on stock API 8', async () => {
  const h = await harness();
  h.files.set('/vault/BOM.md', '\uFEFF# Тест BOM\r\n\r\nПроверка');
  h.files.set('/vault/Пустая.md', '');
  h.event('panel_open', {panel:'notes'});
  h.click('use_project');
  h.typePath('BOM.md'); h.click('open_note');
  assert.ok(heading(h.view,'Тест BOM'));
  h.typePath('Пустая.md'); h.click('open_note');
  assert.ok(nodes(h.view).some(n=>n.text==='Пустая заметка.'));
  h.click('note_back');
  assert.ok(heading(h.view,'Тест BOM'));
  h.click('note_forward');
  assert.ok(nodes(h.view).some(n=>n.text==='Пустая заметка.'));
  assert.deepEqual(h.unsupported, []);
});
