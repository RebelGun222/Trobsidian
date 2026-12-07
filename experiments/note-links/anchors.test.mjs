import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createAnchorIndex } from './anchors.mjs';
import { createResolver } from './resolver.mjs';

const source = '# План 😀\r\n## Задачи\r\n### Итог\r\nТекст блока. ^ref-7\r\n# Архив\r\n## Итог\r\nСтарое. ^ref-8\r\n';
const revision = 'r26';
const node = (kind, literal, props) => {
  const start = source.indexOf(literal);
  return { kind, range: [start, start + literal.length], ...props };
};
const plan = node('heading','# План 😀',{level:1,text:'План 😀'});
const tasks = node('heading','## Задачи',{level:2,text:'Задачи'});
const first = node('heading','### Итог',{level:3,text:'Итог'});
const second = node('heading','## Итог\r\nСтарое',{level:2,text:'Итог'});
second.range[1] = second.range[0] + '## Итог'.length;
const archive = node('heading','# Архив',{level:1,text:'Архив'});
const block = node('block','Текст блока. ^ref-7',{id:'ref-7'});
const oldBlock = node('block','Старое. ^ref-8',{id:'ref-8'});
const nodes = [second, oldBlock, plan, first, block, archive, tasks];
const find = () => createAnchorIndex({source, revision}, nodes);
const h = (...parts) => ({ kind:'headings',parts });
const b = id => ({kind:'block',id});

test('same headline in different sections is ambiguous until its ancestors are named', () => {
  const locate = find();
  const dup = locate(h('Итог'), revision);
  assert.equal(dup.kind,'ambiguous');
  assert.deepEqual(dup.candidates.map(c => c.titlePath), [['План 😀','Задачи','Итог'],['Архив','Итог']]);
  assert.deepEqual(locate(h('План 😀','Задачи','Итог'), revision).target.range, first.range);
  assert.deepEqual(locate(h('Архив','Итог'), revision).target.range, second.range);
  assert.equal(locate(h('План 😀','Итог'), revision).kind,'missing');
});

test('valid suffix chain works; heading levels reset ancestors in source order', () => {
  const locate = find();
  assert.deepEqual(locate(h('Задачи','Итог'),revision).target.range, first.range);
  assert.equal(locate(h('Задачи','Архив'),revision).kind,'missing');
  assert.equal(locate(h('архив','Итог'),revision).kind,'missing');
});

test('block IDs are separate from heading labels; repeated block IDs are ambiguous', () => {
  const locate = find();
  assert.equal(locate(h('ref-7'),revision).kind,'missing');
  assert.deepEqual(locate(b('ref-7'),revision).target.range, block.range);
  assert.equal(locate(b('Ref-7'),revision).kind,'missing');
  const extra = {...oldBlock,id:'ref-7'};
  const dup = createAnchorIndex({source,revision}, [...nodes,extra])(b('ref-7'),revision);
  assert.deepEqual(dup.candidates.map(c => c.range), [block.range,oldBlock.range]);
});

test('source range is UTF-16, tied to the indexed revision, and never divides an emoji', () => {
  const locate = find();
  const [a,z] = locate(b('ref-7'),revision).target.range;
  assert.equal(source.slice(a,z),'Текст блока. ^ref-7');
  assert.deepEqual(locate(b('ref-7'),'r27'), {kind:'stale'});
  const mid = source.indexOf('😀') + 1;
  for (const range of [[mid,mid+1],[-1,1],[0,source.length+1],[4,4]]) {
    assert.throws(() => createAnchorIndex({source,revision}, [{...block,range}]), /invalid anchor node/);
  }
  assert.throws(() => createAnchorIndex({source,revision}, [plan,{...plan,text:'дубль позиции'}]), /duplicate heading/);
});

test('destination lookup and anchor lookup compose without opening a different note', () => {
  const resolve = createResolver([{id:'P',path:'План.md'},{id:'A',path:'Архив/План.md'}]);
  assert.equal(resolve('wiki','План#Итог','План.md').kind,'ambiguous');
  const target = resolve('wiki','#План 😀#Задачи#Итог','План.md');
  assert.equal(target.target.id,'P');
  assert.equal(find()(target.anchor,revision).kind,'resolved');
  assert.equal(find()({kind:'headings',parts:[]},revision).kind,'invalid');
});

test('returned records cannot mutate the index and a blank heading stays structural', () => {
  const empty = { ...tasks, text: '' };
  const local = createAnchorIndex({source,revision}, [plan, empty, first]);
  assert.equal(local(h('План 😀','Итог'),revision).kind,'missing');
  const x = local(h('Итог'),revision).target;
  assert.equal(x.titlePath[1],'');
  assert.throws(() => { x.range[0] = 0; },TypeError);
  assert.deepEqual(local(h('Итог'),revision).target.range,first.range);
});
