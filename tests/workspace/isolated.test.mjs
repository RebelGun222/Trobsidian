import fs from 'node:fs/promises';
import { test } from 'node:test';
import assert from 'node:assert/strict';

const manifest = JSON.parse(await fs.readFile(new URL('../../plugin.json', import.meta.url), 'utf8'));
const wasm = await fs.readFile(new URL('../../plugin.wasm', import.meta.url));
const enc = new TextEncoder(), dec = new TextDecoder();
const eventsOfEditor = ['opened', 'changed', 'saved', 'activeChanged', 'status', 'folder'];
const heading = (tree, title) => nodes(tree).find(n => n.type === 'heading' && n.text === title);
const nodes = n => !n ? [] : [n, ...(n.children ?? []).flatMap(nodes)];
async function harness({ listing = null, vaultCap = false } = {}) {
  let vault = null;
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
      case 'vault_status':
        if (!vaultCap) throw new Error('unsupported API');
        return {available:true, grant:vault?.grant ?? null, label:vault?.label ?? null};
      case 'list_vault_notes':
        if (!vault || params.grant !== vault.grant) throw new Error('stale grant');
        return vault.listing;
      case 'read_vault_note': {
        if (!vault || params.grant !== vault.grant) throw new Error('stale/missing');
        const text = vault.files ? vault.files[params.path] : params.path === 'same.md' ? vault.content : undefined;
        if (typeof text !== 'string') throw new Error('missing');
        return text;
      }
      case 'info': return { root: activeRoot, path: activeNative, syntax: 'PHP' };
      case 'list_notes':
        if (!listing) throw new Error('unsupported API');
        return listing;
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
    setVault(x) { vault = x; },
    setRoot(x) { activeRoot = x; }, setNative(x) { activeNative = x; },
    event(name, params = {}) { send('event', { name, ...params }); },
    click(id, value = null, panel = 'notes', grant = undefined) { send('event', { name: 'panel', panel, id, value, grant }); },
    typePath(name) { send('event', { name: 'panel', panel: 'notes', id: 'note_path', value: name }); },
  };
}

test('the manifest yields only one direct Plugins menu item and one center pane', () => {
  assert.deepEqual(manifest.panels, [{ id: 'notes', title: 'Trobsidian', dock: 'center' }]);
  assert.equal((manifest.commands ?? []).length, 0);
  assert.equal((manifest.settings ?? []).length, 0);
  assert.equal((manifest.events ?? []).length, 0);
  assert.deepEqual(manifest.permissions, ['fs', 'independent_vault']);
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

test('nested vault tree opens the exact Markdown on one click with no path field', async () => {
  const listing = {items:[
    {id:'d:Папка А',label:'Папка А',children:[{id:'n:Папка А/Заметка.MD',label:'Заметка'}]},
    {id:'d:Папка Б',label:'Папка Б',children:[{id:'n:Папка Б/Заметка.md',label:'Заметка'}]},
  ], partial:false};
  const h = await harness({ listing });
  h.event('panel_open', {panel:'notes'});
  assert.equal(h.calls.filter(x => x.method === 'list_notes').length, 0);
  h.click('use_project');
  const tree = nodes(h.view).find(n => n.type === 'tree');
  assert.deepEqual(tree?.items, listing.items);
  assert.ok(!nodes(h.view).some(n => n.id === 'note_path'));
  h.click('note_tree', {id:'d:Папка А',open:false});
  assert.equal(h.calls.filter(x => x.method === 'read_file').length, 0);
  h.click('note_tree', {id:'n:Папка А/Заметка.MD',open:false});
  assert.ok(heading(h.view, 'Заметка А'));
  assert.equal(nodes(h.view).find(n => n.type === 'tree').selected, 'n:Папка А/Заметка.MD');
  h.click('note_tree', {id:'n:Папка Б/Заметка.md',open:false});
  assert.ok(heading(h.view, 'Заметка Б'));
  assert.ok(!heading(h.view, 'Заметка А'));
  h.setRoot('/elsewhere');
  h.click('note_tree', {id:'n:Папка А/Заметка.MD',open:false});
  assert.equal(h.calls.filter(x => x.method === 'read_file').length, 2);
});

test('the stock fallback accepts Windows relative separators but not absolute or escaping input', async () => {
  const h = await harness();
  h.event('panel_open', {panel:'notes'});
  h.click('use_project');
  h.typePath(String.raw`Папка А\Заметка.MD`);
  h.click('open_note');
  assert.ok(heading(h.view, 'Заметка А'));
  assert.equal(h.calls.filter(x => x.method === 'read_file').at(-1).params.path,'Папка А/Заметка.MD');
  for (const path of [String.raw`..\Папка А\Заметка.MD`,String.raw`C:ault\Папка А\Заметка.MD`,String.raw`\vault\Папка А\Заметка.MD`]) {
    h.typePath(path);
    h.click('open_note');
  }
  assert.equal(h.calls.filter(x => x.method === 'read_file').length, 1);
});

test('UTF-8 BOM and CRLF do not hide the first Markdown heading', async () => {
  const h = await harness({ listing: {items:[
    { id:'n:Строки CRLF.MD', label:'Строки CRLF.MD' },
  ],partial:false} });
  h.files.set('/vault/Строки CRLF.MD','\ufeff# UTF-8 BOM\r\n\r\nСтрока с CRLF 😄\r\n');
  h.event('panel_open', {panel:'notes'});
  h.click('use_project');
  h.click('note_tree', {id:'n:Строки CRLF.MD',open:false});
  assert.ok(heading(h.view,'UTF-8 BOM'));
  assert.ok(nodes(h.view).some(n => n.text?.includes('Строка с CRLF 😄')));
});

test('a sidebar-capable host places note controls and reading in separate parts of one tab', async () => {
  const h = await harness({ listing: {
    workspace_split: true, partial: false, items: [
      { id:'d:Папка А', label:'Папка А', children:[
        { id:'n:Папка А/Заметка.MD', label:'Заметка' },
      ]},
    ],
  } });
  h.event('panel_open', {panel:'notes'});
  h.click('use_project');
  assert.equal(h.view.type, 'workspace_split');
  assert.equal(h.view.children.length, 2);
  h.click('note_tree', {id:'n:Папка А/Заметка.MD'});
  const [sidebar, reader] = h.view.children;
  assert.equal(nodes(sidebar).find(n => n.id === 'note_tree').selected, 'n:Папка А/Заметка.MD');
  assert.ok(!heading(sidebar, 'Заметка А'));
  assert.ok(heading(reader, 'Заметка А'));
  assert.ok(!nodes(reader).some(n => n.id === 'note_tree' || n.id === 'note_path'));
});

test('independent vault reads without a TrorPad project and discards old-generation clicks', async () => {
  const h = await harness({vaultCap:true});
  const mk = (grant, label, content) => ({
    grant, label, content,
    listing:{partial:false, workspace_split:true, items:[{id:'n:same.md',label:'same.md'}]},
  });
  const clickNote = grant => h.click('note_tree', {id:'n:same.md',open:false}, 'notes', grant);
  const calls = name => h.calls.filter(x => x.method===name);
  h.setRoot('');
  h.event('panel_open', {panel:'notes'});
  assert.ok(!nodes(h.view).some(n => n.id==='use_project' || n.id==='note_path'));
  assert.equal(h.view.workspace_generation, '');
  assert.equal(calls('list_vault_notes').length, 0);
  h.click('use_project');
  assert.equal(calls('info').length, 0);

  h.setVault(mk('generation-one', 'Хранилище А', '# Первая'));
  h.event('vault_changed', {panel:'notes'});
  assert.deepEqual(calls('list_vault_notes').at(-1).params, {grant:'generation-one'});
  assert.match(JSON.stringify(h.view), /Хранилище А/);
  assert.equal(h.view.workspace_generation, 'generation-one');
  clickNote('generation-one');
  assert.deepEqual(calls('read_vault_note').at(-1).params, {grant:'generation-one',path:'same.md'});
  assert.ok(heading(h.view, 'Первая'));

  // Cancel does not change the grant or displace the current note.
  h.event('vault_changed', {panel:'notes'});
  assert.ok(heading(h.view, 'Первая'));
  assert.equal(calls('list_vault_notes').length, 1);

  h.setVault(mk('generation-two', 'Хранилище Б', '# Вторая'));
  h.event('vault_changed', {panel:'notes'});
  assert.ok(!heading(h.view, 'Первая'));
  assert.match(JSON.stringify(h.view), /Хранилище Б/);
  h.click('refresh_tree', null, 'notes', 'generation-one');
  assert.equal(calls('list_vault_notes').length, 2);
  h.click('refresh_tree', null, 'notes', 'generation-two');
  assert.equal(calls('list_vault_notes').length, 3);
  assert.equal(h.view.workspace_generation, 'generation-two');
  clickNote('generation-one');
  assert.equal(calls('read_vault_note').length, 1);
  clickNote('generation-two');
  assert.ok(heading(h.view, 'Вторая'));

  h.setVault(null);
  h.event('vault_changed', {panel:'notes'});
  assert.ok(!heading(h.view, 'Вторая'));
  assert.equal(h.view.workspace_generation, '');
  clickNote('generation-two');
  assert.equal(calls('read_vault_note').length, 2);
  for (const method of ['info','list_notes','read_file']) assert.equal(calls(method).length, 0);
});

test('in-pane note history skips duplicate visits, survives read failures, and replaces the forward branch', async()=>{
  const listing={partial:false, workspace_split:true, items:[
    {id:'n:Папка А/Заметка.MD',label:'А'},
    {id:'n:Папка Б/Заметка.md',label:'Б'},
    {id:'n:Третья.md',label:'В'},
  ]};
  const h=await harness({listing});
  const go=id=>h.click('note_tree',{id:'n:'+id,open:false});
  const has=id=>nodes(h.view).some(n=>n.id===id);
  h.files.set('/vault/Третья.md','# Заметка В');
  h.event('panel_open',{panel:'notes'});
  h.click('use_project');
  go('Папка А/Заметка.MD');
  go('Папка А/Заметка.MD');
  assert.equal(has('note_back'),false);
  go('Папка Б/Заметка.md');
  assert.ok(has('note_back'));
  h.files.delete('/vault/Папка А/Заметка.MD');
  h.click('note_back');
  assert.ok(heading(h.view,'Заметка Б'));
  assert.ok(has('note_back'));
  h.files.set('/vault/Папка А/Заметка.MD','# Заметка А');
  h.click('note_back');
  assert.ok(heading(h.view,'Заметка А'));
  assert.ok(has('note_forward'));
  h.click('note_forward');
  assert.ok(heading(h.view,'Заметка Б'));
  h.click('note_back');
  go('Третья.md');
  assert.ok(heading(h.view,'Заметка В'));
  assert.equal(has('note_forward'),false);
  h.setRoot('/elsewhere');
  h.click('use_project');
  assert.equal(has('note_back'),false);
  assert.ok(!heading(h.view,'Заметка В'));
});

test('the in-pane history caps retained paths to 32 successful visits', async()=>{
  const files=Array.from({length:36},(_,i)=>'History '+i+'.md');
  const h=await harness({listing:{partial:false,items:files.map(label=>({id:'n:'+label,label}))}});
  h.event('panel_open',{panel:'notes'});
  h.click('use_project');
  for(const [i,name] of files.entries()){
    h.files.set('/vault/'+name,'# History '+i);
    h.click('note_tree',{id:'n:'+name,open:false});
  }
  for(let i=0;i<35;i++) h.click('note_back');
  assert.ok(heading(h.view,'History 4'));
  assert.ok(!nodes(h.view).some(n=>n.id==='note_back'));
});

test('in-pane history from another vault grant cannot reopen a note', async()=>{
  const listing={partial:false,workspace_split:true,items:['same.md','other.md'].map(label=>({id:'n:'+label,label}))};
  const h=await harness({vaultCap:true});
  const mk=(grant,label)=>({grant,label,listing,files:{'same.md':'# A '+label,'other.md':'# B '+label}});
  const readCount=()=>h.calls.filter(x=>x.method==='read_vault_note').length;
  const open=(grant,file)=>h.click('note_tree',{id:'n:'+file,open:false},'notes',grant);
  h.event('panel_open',{panel:'notes'});
  h.setVault(mk('old','Старая'));
  h.event('vault_changed',{panel:'notes'});
  open('old','same.md');
  open('old','other.md');
  h.setVault(mk('new','Новая'));
  h.event('vault_changed',{panel:'notes'});
  open('new','same.md');
  open('new','other.md');
  const before=readCount();
  h.click('note_back',null,'notes','old');
  assert.equal(readCount(),before);
  assert.ok(heading(h.view,'B Новая'));
  h.click('note_back',null,'notes','new');
  assert.equal(readCount(),before+1);
  assert.ok(heading(h.view,'A Новая'));
});

test('split reader provides a stable page scroll key, changing scope when the folder changes', async()=>{
  const listing={partial:false,workspace_split:true,items:[
    {id:'n:Папка А/Заметка.MD',label:'А'},
    {id:'n:Папка Б/Заметка.md',label:'Б'},
    {id:'n:missing.md',label:'Missing'},
  ]};
  const h=await harness({listing});
  const go=id=>h.click('note_tree',{id:'n:'+id,open:false});
  h.event('panel_open',{panel:'notes'});
  h.click('use_project');
  go('Папка А/Заметка.MD');
  const first=h.view.workspace_reader;
  assert.equal(first.page,'Папка А/Заметка.MD');
  assert.equal(typeof first.scope,'string');
  go('Папка Б/Заметка.md');
  assert.equal(h.view.workspace_reader.scope,first.scope);
  assert.notEqual(h.view.workspace_reader.page,first.page);
  go('missing.md');
  assert.equal(h.view.workspace_reader.page,'Папка Б/Заметка.md');
  h.click('note_back');
  assert.deepEqual(h.view.workspace_reader,first);
  h.setRoot('/elsewhere');
  h.files.set('/elsewhere/Папка А/Заметка.MD','# Совсем другая');
  h.click('use_project');
  go('Папка А/Заметка.MD');
  assert.equal(h.view.workspace_reader.page,first.page);
  assert.notEqual(h.view.workspace_reader.scope,first.scope);
});

test('a toolbar-capable host receives in-pane history controls separately from the scrollable note', async()=>{
  const listing={partial:false, workspace_split:true,workspace_native_history:true,items:[
    {id:'n:Папка А/Заметка.MD',label:'А'},{id:'n:Папка Б/Заметка.md',label:'Б'},
  ]};
  const h=await harness({listing});
  h.event('panel_open',{panel:'notes'});
  h.click('use_project');
  h.click('note_tree',{id:'n:Папка А/Заметка.MD',open:false});
  assert.equal(h.view.workspace_navigation,undefined);
  h.click('note_tree',{id:'n:Папка Б/Заметка.md',open:false});
  assert.equal(h.view.workspace_navigation.type,'row');
  assert.deepEqual(h.view.workspace_navigation.children.map(n=>n.id),['note_back']);
  assert.ok(!nodes(h.view).some(n=>n.id==='note_back'));
  h.click('note_back');
  assert.deepEqual(h.view.workspace_navigation.children.map(n=>n.id),['note_forward']);
  assert.ok(heading(h.view,'Заметка А'));
});

test('native vault opens exactly 512 KiB without losing the final Markdown block', async () => {
  const h = await harness({vaultCap:true});
  const folder = 'test-grant';
  const limit = 512 * 1024;
  const start = '# Начало\n\n', end = '\n\n## Последний блок\n';
  const bytes = text => enc.encode(text).length;
  const textAt = size => start + 'a'.repeat(size - bytes(start) - bytes(end)) + end;
  const makeItem = name => ({id:'n:'+name,label:name});
  const exact = 'Ровно.MARKDOWN', over = 'Лишний байт.md', normal = 'Начальная.md';
  const open = name => h.click('note_tree', {id:'n:'+name,open:false}, 'notes', folder);
  h.event('panel_open', {panel:'notes'});
  h.setVault({grant:folder,label:'Boundary fixture',
    files:{[normal]:'# Начальная заметка',[exact]:textAt(limit),[over]:textAt(limit+1)},
    listing:{partial:false,workspace_split:true,items:[normal,exact,over].map(makeItem)}});
  h.event('vault_changed', {panel:'notes'});
  assert.equal(bytes(textAt(limit)),limit);
  open(normal);
  assert.ok(heading(h.view,'Начальная заметка'));
  open(exact);
  assert.ok(heading(h.view,'Последний блок'),'the valid boundary note must render through its final heading');
  open(over);
  assert.ok(heading(h.view,'Последний блок'),'an over-limit reply must not replace the current note');
  assert.match(JSON.stringify(h.view),/Не удалось открыть «Лишний байт\.md»/);
});

test('empty root lines preserve fenced code, list boundaries, and quoted text', async () => {
  const h = await harness({vaultCap:true});
  const fixture = [
    '# Before "quotes" \\',
    '', '', '', '',
    '```text', 'first', '', '', 'last', '```',
    '', '', '',
    '- one', '', '  second paragraph', '',
    '> quote', '>', '> quoted paragraph',
    '', '', '', '', '# After 😀',
  ].join('\r\n');
  h.event('panel_open', {panel:'notes'});
  h.setVault({grant:'lines', label:'Line fixture',content:fixture,
    listing:{partial:false, workspace_split:true,items:[{id:'n:same.md',label:'same.md'}]}});
  h.event('vault_changed', {panel:'notes'});
  h.click('note_tree', {id:'n:same.md',open:false},'notes','lines');
  assert.ok(heading(h.view,'Before "quotes" \\'));
  assert.ok(heading(h.view,'After 😀'));
  assert.ok(nodes(h.view).some(n=>n.type==='code' && n.text==='first\n\n\nlast'));
  const all=nodes(h.view).map(n=>n.text??'').join('\n');
  assert.match(all,/one/);
  assert.match(all,/second paragraph/);
  assert.match(all,/quoted paragraph/);
});

test('512 KiB with repeated escaped LF or CRLF retains the final heading', async () => {
  const h = await harness({vaultCap:true});
  const fixtures = new Map([
    ['LF.md', ['\n', 'Конец LF']],
    ['CRLF.MARKDOWN', ['\r\n', 'Конец CRLF']],
  ]);
  const files = Object.fromEntries([...fixtures].map(([name,[eol, heading]])=>{
    const before = '# Начало' + eol + eol;
    const after = '## ' + heading + eol;
    const rest = 512*1024 - enc.encode(before + after).length;
    const text = before + eol.repeat(Math.floor(rest/eol.length)) + '\n'.repeat(rest%eol.length) + after;
    assert.equal(enc.encode(text).length,512*1024);
    return [name,text];
  }));
  h.event('panel_open', {panel:'notes'});
  h.setVault({grant:'eols',label:'EOL fixture',files,
    listing:{partial:false,workspace_split:true,items:[...fixtures.keys()].map(name=>({id:'n:'+name,label:name}))}});
  h.event('vault_changed', {panel:'notes'});
  for (const [name,[,title]] of fixtures) {
    h.click('note_tree', {id:'n:'+name,open:false},'notes','eols');
    assert.ok(heading(h.view,title));
  }
});

test('reading exposes distinct local anchors for duplicate and nested Markdown headings', async () => {
  const h = await harness({vaultCap:true});
  const fixture = [
    '\uFEFF---', 'tags: [fixture]', '---', '',
    '# Повтор 😀', '', 'Повтор 😀', '---------', '',
    '> ### Вложенный заголовок', '', '~~~md', '# Не заголовок', '~~~', '',
    '##### Последний уровень',
  ].join('\r\n');
  h.event('panel_open', {panel:'notes'});
  h.setVault({grant:'anchors',label:'Anchor fixture',content:fixture,
    listing:{partial:false,workspace_split:true,items:[{id:'n:same.md',label:'same.md'}]}});
  h.event('vault_changed', {panel:'notes'});
  h.click('note_tree', {id:'n:same.md',open:false},'notes','anchors');
  const actual = nodes(h.view).filter(n=>n.workspace_anchor!==undefined)
    .map(n=>[n.text,n.workspace_anchor,n.workspace_anchor_level,n.type,n.strong??false]);
  assert.deepEqual(actual,[
    ['Повтор 😀',1,1,'heading',false],['Повтор 😀',2,2,'heading',false],
    ['Вложенный заголовок',3,3,'text',true],['Последний уровень',4,5,'text',true],
  ]);
  h.event('panel_open',{panel:'notes'});
  assert.deepEqual(nodes(h.view).filter(n=>n.workspace_anchor!==undefined).map(n=>n.workspace_anchor),[1,2,3,4]);
});

test('the 512-anchor cap does not hide subsequent Markdown headings', async () => {
  const h = await harness({vaultCap:true});
  const fixture=Array.from({length:514},(_,i)=>`# Heading ${i+1}\n\n`).join('');
  h.event('panel_open',{panel:'notes'});
  h.setVault({grant:'capped',label:'Anchor cap fixture',content:fixture,
    listing:{partial:false,workspace_split:true,items:[{id:'n:same.md',label:'same.md'}]}});
  h.event('vault_changed',{panel:'notes'});
  h.click('note_tree',{id:'n:same.md',open:false},'notes','capped');
  const ids=nodes(h.view).filter(n=>n.workspace_anchor!==undefined).map(n=>n.workspace_anchor);
  assert.equal(ids.length,512);
  assert.deepEqual(ids,Array.from({length:512},(_,i)=>i+1));
  assert.equal(heading(h.view,'Heading 513').workspace_anchor,undefined);
  assert.ok(heading(h.view,'Heading 514'));
});

test('outline view identity stays through repaint but changes on reopening any note or pane', async () => {
  const name='Папка А/Заметка.MD';
  const h=await harness({listing:{partial:false,workspace_split:true,items:[{id:'n:'+name,label:'А'}]}});
  const go=path=>h.click('note_tree',{id:'n:'+path,open:false});
  h.event('panel_open',{panel:'notes'});
  h.click('use_project');
  assert.equal(h.view.workspace_outline_visit,undefined);
  go(name);
  const old=h.view.workspace_outline_visit;
  assert.ok(Number.isInteger(old)&&old>0);
  h.click('refresh_tree');
  assert.equal(h.view.workspace_outline_visit,old);
  go('missing.md');
  assert.equal(h.view.workspace_outline_visit,old);
  go(name);
  const reopened=h.view.workspace_outline_visit;
  assert.ok(reopened>old);
  h.event('panel_open',{panel:'notes'});
  assert.ok(h.view.workspace_outline_visit>reopened);
});
