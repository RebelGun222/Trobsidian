import fs from 'node:fs';
import assert from 'node:assert/strict';
import posix from 'node:path/posix';
let panelShows=[], autoRead=false, statusText;
let instance, response, doc='# Заголовок 😀\n\n- [ ] Задача\n**Жирный** и ==важно==\n[[Друг|Другой файл]]\n```js\n<script>\n```\n', path='/vault/Первый.md', storage={}, panels={}, selection, opened, notices=[], prompts=[], effects=[], syntax='Markdown';
let folders=0, diskReads=0;let shellCommands=[], scanOverride=null;let directories=new Set(['/vault/sub','/vault/empty']);let root='/vault';const files={'/vault/Друг.md':'# Друг\n[[Первый]]','/vault/Первый.md':doc};
const enc=new TextEncoder(),dec=new TextDecoder();
function memory(){return new Uint8Array(instance.exports.memory.buffer)}
function resolve(p){let f=posix.resolve(root,p);if(!f.startsWith(root+'/'))throw Error('outside project');return f;}
function host(method,p){switch(method){case 'info':return {path,root,syntax};case 'setting':assert.equal(p.key,'auto_read_on_open');return autoRead;case 'text':return doc;case 'storage_get':return storage[p.key]??null;case 'storage_set':storage[p.key]=p.value;return null;case 'panel':panels[p.id]=p.ui;return null;case 'show_panel':panelShows.push(p.id);return null;case 'status':statusText=p.text;return null;case 'notify':notices.push(p.text);return null;case 'select':selection=p;return null;case 'replace':effects.push(p);return null;case 'open_tab':throw Error('old anonymous TXT tab must never be used');case 'pick':case 'prompt':prompts.push(p);return null;case 'read_file':{diskReads++;let f=resolve(p.path);if(f.endsWith('/locked.md'))throw Error('Permission denied (os error 13)');if(!(f in files))throw Error('No such file or directory (os error 2)');return files[f];}case 'write_file':{files[resolve(p.path)]=p.text;return null;}case 'open_file':opened=/^[A-Z]:/i.test(root)?p.path:resolve(p.path);return null;case 'exec':{shellCommands.push(p);if(p.reason.includes('прочитать')){if(scanOverride)return scanOverride;let lines=[...directories].filter(x=>x.startsWith(root+'/')).map(x=>'D\t./'+x.slice(root.length+1));for(const x of Object.keys(files))if(x.startsWith(root+'/')&&/\.m(?:d|arkdown)$/i.test(x)&&!x.includes('/.obsidian/'))lines.push('F\t./'+x.slice(root.length+1));return {code:0,stdout:lines.join('\n')+'\n__TROBSIDIAN_END__\n',stderr:''};}return {code:0,stdout:'',stderr:''};}case 'open_folder':assert.equal(p.path,'');folders++;return null;default:throw Error(method);}}
const result=await WebAssembly.instantiate(fs.readFileSync('plugin.wasm'),{trorpad:{call(p,n){let m=JSON.parse(dec.decode(memory().subarray(p,p+n)));try{response=enc.encode(JSON.stringify({ok:host(m.method,m.params)}));}catch(e){response=enc.encode(JSON.stringify({error:e.message}));}return response.length;},take(p){memory().set(response,p);}}});instance=result.instance;
function send(method,params){let b=enc.encode(JSON.stringify({method,params}));let p=instance.exports.trorpad_alloc(b.length);memory().set(b,p);assert.equal(instance.exports.trorpad_handle(p,b.length),0n);instance.exports.trorpad_free(p,b.length);}
function command(id){send('command',{id});}function event(name,extra={}){send('event',{name,...extra});}function click(id,value=null,panel='notes'){
  if (value !== null && (id==='note_menu'||id==='vault_menu')) {
    event('panel',{panel,id,value:null});
    assert.ok(prompts.at(-1).id.startsWith(id+':'));
    assert.ok(prompts.at(-1).items.includes(value),value);
    answer(value);
  } else event('panel',{panel,id,value});
}function all(n){return [n,...(n.children??[]).flatMap(all)];}function get(panel,pred){let v=all(panels[panel]).find(pred);assert.ok(v,'UI node missing');return v;}
function apply(){for(const p of effects){let a=Array.from(doc);a.splice(p.start,p.end-p.start,...Array.from(p.text));doc=a.join('');}effects=[];event('changed');}function save(){files[path]=doc;event('saved');}function open(f){path=f;doc=files[f];syntax=f.endsWith('.html')?'HTML':f.endsWith('.md')?'Markdown':'Plain Text';event('opened');event('activeChanged');}function answer(v){event('answer',{id:prompts.at(-1).id,value:v});}
function input(prefix){return get('notes',n=>n.type==='input'&&n.id.startsWith(prefix));}
send('initialize',{api:8,app:'0.54.0'});event('opened');event('activeChanged');event('changed');event('saved');assert.equal(diskReads,0,'knowledge index must not read saved files before explicit activation');assert.deepEqual(panelShows,[],'passive file events must not activate Trobsidian');command('notes');assert.deepEqual(panelShows,['notes'],'explicit command opens panel');command('vault');assert.equal(get('notes',n=>n.type==='heading'&&n.text.includes('Заголовок')).text,'Заголовок 😀');assert.deepEqual(storage.vaults[root],[path]);
assert.ok(!all(panels.notes).some(n=>n.id?.startsWith('edit:')),'reading must not show edit buttons');
click('note_menu');assert.ok(!prompts.at(-1).items.includes('Правка блоков'));answer(null);
assert.deepEqual(all(panels.notes).filter(n=>n.type==='button').map(n=>n.id),['notes','write','vault','note_menu']);
assert.equal(all(panels.notes).filter(n=>n.type==='checkbox').length,0,'reading never mutates task markers');
let field;
click('note_menu','Ссылки заметки');assert.deepEqual(prompts.at(-1).items,['1. Другой файл → Друг']);
answer(prompts.at(-1).items[0]);assert.equal(opened,'/vault/Друг.md');
click('outline',null,'vault');let jump=get('vault',n=>n.id?.startsWith('jump:'));
click(jump.id,null,'vault');assert.equal(selection.head,0);assert.equal(opened,path);
let code=get('notes',n=>n.type==='code'&&n.text.includes('<script>'));assert.equal(code.text,'<script>');
click('write');assert.equal(opened,path,'MD opens the ordinary TrorPad tab for a note in the vault');
// Exercise the full-text source fallback used by notes outside the vault below.
// Native editable MD source. Simulate host order: top mode button before input blur;
// document edit is deferred to the host, as in TrorPad.
command('md');field=input('source-md:');assert.equal(field.value,doc);let changed=doc+'\n## Раздел\n';click('notes');click(field.id,changed);apply();assert.equal(doc,changed);assert.ok(get('notes',n=>n.type==='heading'&&n.text==='Раздел'));
command('md');field=input('source-md:');let oldpanel=panels.notes;event('saved');assert.equal(panels.notes,oldpanel,'identical passive events must not reset editor');click(field.id,doc+'\nТекст\n');apply();save();assert.ok(files[path].endsWith('Текст\n'));command('native');assert.equal(opened,path);
// Export creates real named HTML file and leaves original unchanged.
command('html');let h=get('notes',n=>n.type==='code').text;assert.ok(h.includes('<strong>Жирный</strong>'));assert.ok(h.includes('&lt;script&gt;'));assert.ok(h.includes('<mark>важно</mark>'));command('export_html');assert.equal(prompts.at(-1).value,'Первый.html');answer('Первый');assert.equal(opened,'/vault/Первый.html');assert.equal(files[opened],h);let original=doc;open(opened);assert.equal(syntax,'HTML');field=input('source-html:');click(field.id,doc.replace('<title>Trobsidian</title>','<title>Тест</title>'));apply();save();assert.ok(files[path].includes('<title>Тест</title>'));assert.equal(files['/vault/Первый.md'],original);
// HTML conversion to real Markdown, not anonymous TXT.
command('md');let m=get('notes',n=>n.type==='code').text;assert.ok(m.includes('**Жирный**'));command('export_md');answer('Импорт');assert.ok(files['/vault/Импорт.md'].includes('**Жирный**'));open(opened);command('md');assert.ok(input('source-md:').value.includes('**Жирный**'));
// New note writes real file even when there is no active document (root-only snapshot).
path=null;doc='';syntax='';event('activeChanged');command('new_note');assert.equal(prompts.at(-1).value,'Новая заметка.md');answer('Планы');assert.equal(opened,'/vault/Планы.md');assert.equal(files[opened],'# Новая заметка\n\n');open(opened);assert.equal(syntax,'Markdown');command('write');assert.equal(opened,path);command('md');field=input('source-md:');click(field.id,doc+'## Заголовок\n- [ ] Новая задача\n');apply();save();let saved=doc;open('/vault/Друг.md');open('/vault/Планы.md');assert.equal(doc,saved);
// Protect existing and unreadable files, reject traversal and root change.
command('new_note');answer('Планы.md');assert.equal(files[path],saved);command('new_note');answer('locked.md');assert.ok(!('/vault/locked.md' in files));command('new_note');answer('../Escape');assert.ok(!('/Escape.md' in files));command('new_note');root='/else';answer('wrong');assert.ok(!('/else/wrong.md' in files));root='/vault';
// Migrate the old .txt to actual Markdown without modifying .txt.
files['/vault/old.txt']='# Старый TXT\n';open('/vault/old.txt');command('export_md');answer('old');assert.equal(files['/vault/old.md'],files['/vault/old.txt']);open('/vault/old.md');assert.equal(syntax,'Markdown');command('md');field=input('source-md:');click(field.id,'# Настоящий Markdown\n');apply();save();assert.equal(files['/vault/old.md'],'# Настоящий Markdown\n');assert.equal(files['/vault/old.txt'],'# Старый TXT\n');
// stale field from another file should not change active document.
field=input('source-md:');open('/vault/Друг.md');click(field.id,'overwrite');assert.equal(effects.length,0);click('backlinks',null,'vault');assert.ok(get('vault',n=>n.text==='Первый.md'));
console.log('PASS: real .md creation, root-only project, native editing handoff, Unicode, deferred blur and mode switches, source MD/HTML, file persistence, TXT migration, existing-file and path protection, stale events, wiki links, backlinks, HTML export');

// Open existing Markdown, without creating or changing files.
files['/vault/Готовый.MD']='# Готовая заметка 😀\n- [ ] Проверка\n';
files['/vault/sub/Ready.Markdown']='## Imported\n';
let before=JSON.stringify(files);
command("vault");assert.equal(get('notes',n=>n.id==='note_menu').text,'Ещё…');assert.equal(get('vault',n=>n.id==='vault_menu').text,'Ещё…');
click('vault_menu','Открыть MD…','vault');assert.ok(prompts.at(-1).id.startsWith('open_md_path:'));answer('Готовый.MD');assert.equal(opened,'/vault/Готовый.MD');assert.equal(JSON.stringify(files),before);open(opened);assert.ok(get('notes',n=>n.type==='heading'&&n.text==='Готовая заметка 😀'));
command('md');field=input('source-md:');click(field.id,doc+'Новый текст\n');apply();save();assert.ok(files[path].endsWith('Новый текст\n'));
click('vault_menu','Открыть MD…','vault');answer('"/vault/sub/Ready.Markdown"');assert.equal(opened,'/vault/sub/Ready.Markdown');open(opened);assert.ok(get('notes',n=>n.type==='heading'&&n.text==='Imported'));
let last=opened;for(const invalid of ['missing.md','locked.md','../escape.md','old.txt','']){command('open_md');answer(invalid);assert.equal(opened,last);}
command('open_md');root='/else';answer('wrong.md');assert.equal(opened,last);root='/vault';
// Without a project the button opens the folder chooser, then prompts for the file.
root=null;command('open_md');assert.equal(folders,1);root='/vault';event('folder',{path:root});command('open_md');assert.ok(prompts.at(-1).id.startsWith('open_md_path:'));answer('Друг.md');assert.equal(opened,'/vault/Друг.md');
// Native file open also displays a ready Markdown note outside any project.
root=null;path='/external/existing.md';doc='# Внешний файл\n';syntax='Markdown';let showsBefore=panelShows.length;event('opened');assert.equal(panelShows.length,showsBefore,'opening Markdown must not steal focus after the plugin has been used');assert.ok(get('notes',n=>n.type==='heading'&&n.text==='Внешний файл'));click('write');assert.equal(input('source-md:').value,doc);
console.log('PASS: existing Markdown open, Unicode, case-insensitive extensions, quoted absolute and nested paths, no writes, invalid paths, root change, folder chooser and native open outside project');

root='/vault';files['/vault/Reading.md']='# Чтение\n\n- пункт\n> цитата\n\n```js\nlet x = 1;\n```\n';
open('/vault/Reading.md');assert.ok(get('notes',n=>n.type==='heading'&&n.text==='Чтение'));assert.ok(!all(panels.notes).some(n=>n.id?.startsWith('edit:')));
assert.equal(get('notes',n=>n.type==='code').text,'let x = 1;');
assert.ok(get('notes',n=>n.text==='• пункт'));assert.ok(get('notes',n=>n.text==='› цитата'));
click('note_menu','Быстрый переход');assert.ok(prompts.at(-1).id.startsWith('quick_note:'));assert.ok(prompts.at(-1).items.includes('Reading.md'));answer('Друг.md');assert.equal(opened,'/vault/Друг.md');
command('write');assert.equal(opened,path);command('notes');assert.ok(!all(panels.notes).some(n=>n.id?.startsWith('edit:')));
console.log('PASS: clean central reading workspace, code without fences, list/quote formatting, quick note picker and reading/edit switch');

files['/vault/sub/Unopened.md']='# Не открывалась\n';
files['/vault/.obsidian/hidden.md']='# Настройки';
command('vault');click('scan_vault',null,'vault');
let tree=get('vault',n=>n.type==='tree');function items(nodes){return nodes.flatMap(n=>[n,...items(n.children??[])]);}
assert.ok(items(tree.items).some(n=>n.label==='Unopened.md'));
assert.ok(items(tree.items).some(n=>n.label==='empty'));
assert.ok(!items(tree.items).some(n=>n.label==='hidden.md'));
let unopened=items(tree.items).find(n=>n.label==='Unopened.md');
let beforeFocus=panelShows.length;
click('vault_tree',{id:unopened.id,open:false},'vault');assert.equal(opened,'/vault/sub/Unopened.md');
assert.equal(panelShows.length,beforeFocus,'do not race the native OpenFile focus');
let folderId=items(tree.items).find(n=>n.label==='sub').id;
open(opened);
assert.equal(panelShows.length,beforeFocus+1,'focus reading only after the matched open event');
assert.equal(panelShows.at(-1),'notes');
tree=get('vault',n=>n.type==='tree');let sub=items(tree.items).find(n=>n.label==='sub');assert.equal(sub.id,folderId,'collapse state survives a note change');click('vault_tree',{id:sub.id,open:true},'vault');
command('new_note');assert.equal(prompts.at(-1).value,'sub/Новая заметка.md');answer('sub/Новая');assert.equal(opened,'/vault/sub/Новая.md');
command('new_folder');assert.equal(prompts.at(-1).value,'sub/Новая папка');answer('sub/Another folder');assert.ok(shellCommands.at(-1).command.includes('mkdir'));
assert.ok(items(get('vault',n=>n.type==='tree').items).some(n=>n.label==='Another folder'));
let numCommands=shellCommands.length;command('new_folder');answer('../escape');assert.equal(shellCommands.length,numCommands);
scanOverride={code:0,stdout:'F\t./missing.md\n',stderr:''};command('scan_vault');assert.ok(items(get('vault',n=>n.type==='tree').items).some(n=>n.label==='Unopened.md'));scanOverride=null;
root='/new-vault';path=null;doc='';syntax='';let pBefore=prompts.length;command('new_vault');event('folder');assert.equal(prompts.length,pBefore,'folder chooser must not prompt to write after a passive folder event');command('new_note');answer('Главная.md');assert.ok(files['/new-vault/Главная.md'].startsWith('# Новая заметка'));
console.log('PASS: full vault scan, unopened notes, nested/empty folders, tree navigation, folder-specific note creation, folder command, traversal rejection, failed scan safety, create vault');

root='/vault';path='/outside/Foreign.md';doc='# External\n';syntax='Markdown';event('activeChanged');assert.ok(!storage.vaults[root].includes(path),'outside document must not join vault');
command('vault');assert.ok(items(get('vault',n=>n.type==='tree').items).some(n=>n.label==='empty'),'empty folders survive vault switch');
command('new_folder');answer('New/Deep/Leaf');tree=get('vault',n=>n.type==='tree');assert.ok(items(tree.items).some(n=>n.label==='Leaf'),'all intermediate folders are shown');
console.log('PASS: external files excluded, empty directory cache, new folder ancestors');

let commandsBefore=shellCommands.length;
command('choose_vault');event('folder');event('folder');event('opened');event('activeChanged');event('saved');event('changed');assert.equal(shellCommands.length,commandsBefore,'opening and passive events must never execute commands');
command('scan_vault');assert.equal(shellCommands.length,commandsBefore+1,'explicit scan sends exactly one command');
root='C:\\Vault';path=null;doc='';syntax='';event('folder');scanOverride={code:0,stdout:'__TROBSIDIAN_END__\r\n',stderr:''};command('scan_vault');assert.ok(shellCommands.at(-1).command.includes('-Command "'));assert.ok(!shellCommands.at(-1).command.includes('-EncodedCommand'));scanOverride=null;
console.log('PASS: no automatic shell, explicit scan only, readable Windows command');

root='/vault';files['/vault/Visual.md']='# Заголовок\n\n## Раздел\n\n**Жирный** и *курсив*.\n\n- пункт\n  - вложенный\n- [x] готово\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\n> первая\n> вторая\n\n<script>alert(1)</script>\n\n[bad](javascript:alert(1))\n';
open('/vault/Visual.md');command('notes');
let noteUI=all(panels.notes);
assert.deepEqual(noteUI.filter(n=>n.type==='heading').map(n=>n.text),['Заголовок','Раздел']);
assert.ok(noteUI.some(n=>n.text==='Жирный и курсив.'));
assert.ok(noteUI.some(n=>n.text==='  ◦ вложенный'));
assert.ok(noteUI.some(n=>n.text==='[x] готово'));
assert.deepEqual(get('notes',n=>n.type==='table').columns,['A','B']);
assert.deepEqual(get('notes',n=>n.type==='table').rows,[['1','2']]);
assert.deepEqual(all(panels.vault).filter(n=>n.type==='button'&&!n.id.startsWith('jump:')).map(n=>n.id),['new_note','vault_menu','outline']);
let control=all(panels.notes).filter(n=>n.type==='button'||n.type==='select');assert.ok(control.length<=5,'no buttons inside reading document');assert.ok(!control.some(n=>n.id?.startsWith('edit:')));
let shellBefore=shellCommands.length, originalVisual=files[path];command('web_preview');assert.equal(prompts.at(-1).value,'Visual-preview.html');answer('Visual-preview.html');assert.equal(opened,'/vault/Visual-preview.html');
let preview=files[opened];assert.equal(files[path],originalVisual);assert.equal(shellCommands.length,shellBefore);
for(const expected of ['<main class="markdown-reading-view">','prefers-color-scheme:dark','<h1>Заголовок</h1>','<h2>Раздел</h2>','<strong>Жирный</strong>','<em>курсив</em>','<li>пункт<ul>','<li>вложенный</li>','<li class="task-list-item">','<thead>','<th>A</th>','<td>2</td>','<p>первая\nвторая</p>','&lt;script&gt;'])assert.ok(preview.includes(expected),expected);
assert.ok(!preview.includes('<script>'));assert.ok(!preview.includes('href="javascript:'));assert.ok(notices.at(-1).includes('Предпросмотр в браузере'));
command('web_preview');answer('Visual-preview.html');assert.equal(files['/vault/Visual-preview.html'],preview);
fs.writeFileSync('visual-demo.html',preview);
console.log('PASS: compact native reading, styled offline HTML snapshot, nested lists, tables, safe escaped content, no shell, no source changes, no overwrite');

// The same parser drives the native surface and HTML, with a stricter offline renderer.
files['/vault/Rich.md'] = [
  'Заголовок Setext', '===============', '', '### Меньший уровень', '',
  'Склеиваем **выделение** и &amp; ссылку [пример][ref]', 'в один абзац.', '',
  '[ref]: https://example.com/', '', '3. Внешний', '   - Вложенный', '',
  '~~~md', '[[Ложная]]', '~~~', '', '[[Друг|Алиас]]', '',
  '![описание](https://example.com/image.jpg)', '', '\<не HTML>', '',
].join('\n');
open('/vault/Rich.md');command('notes');
assert.ok(get('notes',n=>n.type==='heading'&&n.text==='Заголовок Setext'));
assert.ok(get('notes',n=>n.strong&&n.text==='Меньший уровень'));
assert.ok(get('notes',n=>n.text==='Склеиваем выделение и & ссылку пример в один абзац.'));
assert.ok(get('notes',n=>n.text==='3. Внешний'));
assert.ok(get('notes',n=>n.text?.includes('◦ Вложенный')));
click('note_menu','Ссылки заметки');assert.deepEqual(prompts.at(-1).items,['1. Алиас → Друг']);
open('/vault/Visual.md');let destination=opened;answer('1. Алиас → Друг');assert.equal(opened,destination,'stale link dialog cannot navigate');
open('/vault/Rich.md');command('html');
let richHtml=get('notes',n=>n.type==='code').text;
assert.ok(richHtml.includes('<ol start="3">'));
assert.ok(richHtml.includes('<a href="https://example.com/">пример</a>'));
assert.ok(richHtml.includes('<span class="wikilink">Алиас</span>'));
assert.ok(richHtml.includes('<span class="image-alt">описание</span>'));
assert.ok(!richHtml.includes('image.jpg'));
assert.ok(richHtml.includes('Content-Security-Policy'));
console.log('PASS: shared parser, setext headings, logical paragraphs, entities, nested lists, wiki picker, offline HTML and native editor handoff');

// Every answer is bound to the exact invocation. Cancelling by superseding
// must reject a delayed answer even when its command and vault both match.
root='/vault';open('/vault/Visual.md');
command('new_note');const staleCreate=prompts.at(-1).id;
command('new_note');const validCreate=prompts.at(-1).id;
assert.notEqual(staleCreate,validCreate);
event('answer',{id:staleCreate,value:'Не создавать'});
assert.ok(!files['/vault/Не создавать.md']);
event('answer',{id:validCreate,value:'Создать'});
assert.ok(files['/vault/Создать.md']);
command('notes');click('note_menu');const staleMenu=prompts.at(-1).id;
open('/vault/Rich.md');
event('answer',{id:staleMenu,value:'HTML-предпросмотр…'});
assert.equal(prompts.at(-1).id,staleMenu,'stale note context cannot produce an export prompt');

open('/vault/Visual.md');command('vault');
let a=get('vault',n=>n.type==='tree');
function navFile(name){return items(get('vault',n=>n.type==='tree').items).find(n=>n.label===name);}
let b=navFile('Друг.md'), c=navFile('Rich.md');
assert.ok(b&&c);let countShows=panelShows.length;
click('vault_tree',{id:b.id,open:false},'vault');
click('vault_tree',{id:c.id,open:false},'vault');
open('/vault/Друг.md');
assert.equal(panelShows.length,countShows,'superseded event must not steal focus');
open('/vault/Rich.md');
assert.equal(panelShows.length,countShows+1,'latest requested note retains reading focus');

root='C:\\Vault';path='C:\\Vault\\Plan.md';doc='# Windows\n';syntax='Markdown';
event('folder');command('notes');opened=null;
command('write');assert.equal(opened,null,'ordinary Windows path must not clone the already open tab');
assert.equal(input('source-md:').value,doc,'legacy Windows tab opens an editable view of the same snapshot');
path='\\\\?\\C:\\Vault\\Plan.md';event('activeChanged');
command('write');assert.equal(opened,path,'verbatim native tab accepts normal reopen');
console.log('PASS: nonce is one-shot, stale menu, superseded navigation, and Windows duplicate-tab guard');


// Reading data is a cached native tree. Source whitespace and markup remain authoritative.
root='/vault';
files['/vault/Model.md']='# Раздел\n\nСтрока один\nстрока два.  \nСтрока три.\n\nОбычная | черта\n';
open('/vault/Model.md');command('notes');
assert.ok(get('notes',n=>n.text==='Строка один строка два.\nСтрока три.'));
assert.ok(get('notes',n=>n.text==='Обычная | черта'));
assert.ok(!all(panels.notes).some(n=>n.type==='table'));
const noteNative=JSON.stringify(panels.notes);
command('md');assert.equal(input('source-md:').value,doc);
command('notes');assert.equal(JSON.stringify(panels.notes),noteNative);
files['/vault/Oversize.md']='# Oversize\n\n'+'я'.repeat(262145);
open('/vault/Oversize.md');command('notes');
assert.ok(get('notes',n=>n.text?.includes('512 КБ')));
assert.ok(!all(panels.notes).some(n=>n.type==='heading'));
command('write');assert.equal(opened,'/vault/Oversize.md');
console.log('PASS: shared reading projection, hard and soft line breaks, preservation and oversize fallback');

// The outline and links derive from the same semantic Markdown pass.
files['/vault/A/Same.md']='# A\n\nФрагмент\n--------\n';
files['/vault/B/Same.markdown']='# B\n';
files['/vault/Locator.md']='Пролог 😀\r\n\r\nИмя Setext\r\n----------\r\n\r\n```md\r\n# Ложный\r\n[[Мимо]]\r\n```\r\n\r\n[[Same|Дубль]] · [[A/Same#фрагмент|Цель]] · [якорь](#Имя%20Setext)\r\n';
open('/vault/A/Same.md');open('/vault/B/Same.markdown');open('/vault/Locator.md');
command('vault');
if(get('vault',n=>n.id==='outline').text!=='Скрыть оглавление')click('outline',null,'vault');
const outline=all(panels.vault).filter(n=>n.id?.startsWith('jump:'));
assert.deepEqual(outline.map(x=>x.text.trim()),['Имя Setext']);
click(outline[0].id,null,'vault');
assert.equal(selection.head,Array.from('Пролог 😀\r\n\r\n').length);
click('note_menu','Ссылки заметки');
assert.equal(prompts.at(-1).items.length,3,'no wiki links inside code');
answer(prompts.at(-1).items[0]);
assert.deepEqual(prompts.at(-1).items,['A/Same.md','B/Same.markdown']);
answer('B/Same.markdown');assert.equal(opened,'/vault/B/Same.markdown');
open('/vault/B/Same.markdown');open('/vault/Locator.md');
click('note_menu','Ссылки заметки');answer(prompts.at(-1).items[1]);
assert.equal(opened,'/vault/A/Same.md');
open('/vault/A/Same.md');
assert.equal(selection.head,Array.from('# A\n\n').length,'fragment selects source after target becomes active');
open('/vault/Locator.md');
click('note_menu','Ссылки заметки');answer(prompts.at(-1).items[2]);
assert.equal(selection.head,Array.from('Пролог 😀\r\n\r\n').length,'percent-encoded local link jumps within current source');
console.log('PASS: parse-shared outline, Setext CRLF Unicode, aliases, duplicate choice, and cross-note heading jump');

// Saved-state index, conservative properties, and per-vault bookmarks.
files['/vault/Meta.md']='---\r\ntags: [проект, тест]\r\nstatus: draft\r\n---\r\n\r\n# Название\r\n\r\n[Статья](Target.md)\r\n```md\r\n[[Phantom]]\r\n```';
files['/vault/Target.md']='# Цель\n';
files['/vault/Phantom.md']='# Ложная\n';
open('/vault/Meta.md');command('notes');
assert.ok(get('notes',n=>n.type==='heading'&&n.text==='Название'));
assert.ok(!all(panels.notes).some(n=>n.text?.includes('status:')));
command('vault');let openedPanelsBefore=panelShows.length;
click('note_context','Свойства','vault');assert.equal(panelShows.length,openedPanelsBefore,'sidebar context is not modal and does not change central focus');
assert.ok(get('vault',n=>n.text==='[проект, тест]'));
assert.ok(get('vault',n=>n.text==='draft'));
assert.ok(files['/vault/Meta.md'].startsWith('---\r\n'));
click('vault_return',null,'vault');
click('note_context','Закладки','vault');
click('bookmark_toggle',null,'vault');
assert.ok(get('vault',n=>n.text==='Meta.md'&&n.id.startsWith('bookmark:')));
open('/vault/Target.md');let readsBefore=diskReads;
click('backlinks',null,'vault');
assert.equal(diskReads,readsBefore,'backlinks query must not read notes from disk');
assert.ok(get('vault',n=>n.text==='Meta.md'));
open('/vault/Phantom.md');click('backlinks',null,'vault');
assert.ok(!all(panels.vault).some(n=>n.text==='Meta.md'));
open('/vault/Meta.md');doc='# Теперь без ссылки\n';event('changed');
open('/vault/Target.md');click('backlinks',null,'vault');
assert.ok(get('vault',n=>n.text==='Meta.md'),'unsaved changes may not replace persisted references');
open('/vault/Meta.md');doc='# Теперь без ссылки\n';save();
open('/vault/Target.md');click('backlinks',null,'vault');
assert.ok(!all(panels.vault).some(n=>n.text==='Meta.md'),'saved changes remove old references');
root='/another';path='/another/Outside.md';doc='# Other';files[path]=doc;event('folder');
command('vault');click('note_context','Закладки','vault');
assert.ok(!all(panels.vault).some(n=>n.text==='Meta.md'),'bookmarks do not leak across vaults');
root='/vault';open('/vault/Meta.md');
command('vault');click('note_context','Закладки','vault');
assert.ok(get('vault',n=>n.text==='Meta.md'&&n.id.startsWith('bookmark:')));
console.log('PASS: document properties, saved backlink index without query-time disk reads, and isolated bookmarks');

// With the default reading preference, only new local Markdown opens
// reselect the reader. Ordinary tab switches may still visit the source.
autoRead=true;root='/vault';files['/vault/index.php']='<?php echo 1;';
files['/vault/Fresh.MARKDOWN']='# Открыто штатно\n\n- Видим список.';
files['/vault/Fresh2.md']='# Вторая заметка\n';
send('initialize',{api:8,app:'0.54.0'});panelShows=[];
open('/vault/index.php');assert.deepEqual(panelShows,[],'PHP must never auto-open reader');assert.equal(statusText,'','no Trobsidian status on non-Markdown');
path='/vault/Fresh.MARKDOWN';doc=files[path];syntax='Plain Text';
event('opened');assert.deepEqual(panelShows,[],'wait for native activeChanged');
event('activeChanged');assert.deepEqual(panelShows,['notes']);
assert.ok(get('notes',n=>n.text==='Открыто штатно'));
command('write');assert.equal(opened,path);event('opened');event('activeChanged');
assert.deepEqual(panelShows,['notes'],'explicit MD does not bounce to reading');
path='/vault/index.php';doc=files[path];event('activeChanged');
path='/vault/Fresh.MARKDOWN';doc=files[path];event('activeChanged');
assert.deepEqual(panelShows,['notes'],'already opened source tab stays source on click');
path='/vault/Fresh2.md';doc=files[path];event('opened');
path='/vault/index.php';doc=files[path];event('opened');event('activeChanged');
assert.deepEqual(panelShows,['notes'],'later non-Markdown open wins');
open('/vault/Fresh2.md');assert.deepEqual(panelShows,['notes','notes']);
root=null;path='/outside/Standalone.md';doc='# Без проекта';event('opened');event('activeChanged');
assert.deepEqual(panelShows,['notes','notes','notes']);
assert.ok(get('notes',n=>n.text==='Без проекта'));
path='sftp://server/Private.md';doc='# Remote';event('opened');event('activeChanged');
assert.deepEqual(panelShows,['notes','notes','notes']);
send('initialize',{api:8,app:'0.54.0'});panelShows=[];
root=null;path='/outside/Startup.md';doc='# Старт';event('activeChanged');
assert.deepEqual(panelShows,['notes'],'startup Markdown without a project also opens for reading');
console.log('PASS: auto-reading local Markdown, source action, ordinary tabs, batch open, startup and outside-root notes');

// Windows canonical path may differ by both DOS prefix and Cyrillic case.
autoRead=false;root=String.raw`C:\БАЗА С ПРОБЕЛОМ`;
path=String.raw`\\?\c:\база с пробелом\План.MD`;
doc='# Windows Cyrillic base';syntax='Markdown';
event('folder');event('activeChanged');command('notes');command('vault');
assert.ok(get('vault',n=>n.type==='tree').items.some(n=>n.label==='План.MD'),
  'canonical Windows path with Cyrillic casing must still belong to the vault');

const BS=String.fromCharCode(92);
root=BS+BS+['СЕРВЕР','ОБЩАЯ','БАЗА'].join(BS);
path=BS+BS+['?','UNC','сервер','общая','база','Этаж','Отчёт.md'].join(BS);
doc='# UNC';event('folder');event('activeChanged');command('notes');command('vault');
assert.ok(items(get('vault',n=>n.type==='tree').items).some(n=>n.label==='Отчёт.md'));
let noNative=opened;path=BS+BS+['сервер','общая','база','Этаж','Отчёт.md'].join(BS);event('activeChanged');
command('write');assert.equal(opened,noNative);
const winField=input('source-md:');click(winField.id,doc+String.fromCharCode(10)+'Текст');
assert.equal(effects.length,1);apply();
assert.equal(doc,'# UNC'+String.fromCharCode(10)+'Текст');
command('new_note');answer('NUL.md');
assert.match(notices.at(-1),/Недопустимый путь/);
console.log('PASS: Cyrillic DOS and UNC paths, reserved Windows names and source buffer editing');
