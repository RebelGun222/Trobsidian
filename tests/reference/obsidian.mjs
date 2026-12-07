import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { spawn } from 'node:child_process';
import assert from 'node:assert/strict';
import { makeFixture, verifyFixture, plan } from './fixture.mjs';

const [exe, output] = process.argv.slice(2);
assert.ok(exe && output, 'Usage: node obsidian.mjs executable output-directory');
await fs.mkdir(output, { recursive: true });
const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'trobsidian-obsidian-'));
const vault = path.join(dir, 'База с пробелами');
const profile = path.join(dir, 'obsidian');
await makeFixture(vault);
await fs.mkdir(profile);
await fs.writeFile(path.join(profile, 'obsidian.json'), JSON.stringify({
  vaults: { '0a1b2c3d4e5f6789': { path: vault, ts: Date.now(), open: true } }
}));
const port = await new Promise((resolve, reject) => {
  const s = net.createServer().listen(0, '127.0.0.1', () => {
    const port = s.address().port;
    s.close(err => err ? reject(err) : resolve(port));
  });
  s.on('error', reject);
});

const app = spawn(exe, [
  '--remote-debugging-address=127.0.0.1', '--remote-debugging-port=' + port,
  '--user-data-dir=' + profile, '--disable-gpu'
], {
  env: { ...process.env, APPDATA: dir, XDG_CONFIG_HOME: dir },
  stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true
});
let appLog = '', appError;
for (const stream of [app.stdout, app.stderr]) stream.on('data', x => { appLog = (appLog + x).slice(-20000); });
app.on('error', error => { appError = error; });
const sleep = n => new Promise(resolve => setTimeout(resolve, n));
async function until(description, fn, ms = 25000) {
  const deadline = Date.now() + ms;
  let last;
  while (Date.now() < deadline) {
    if (appError) throw appError;
    if (app.exitCode !== null || app.signalCode !== null) throw Error(
      "Obsidian exited early: " + (app.exitCode ?? app.signalCode) + "\n" + appLog.slice(-2000)
    );
    try { const r = await fn(); if (r) return r; } catch (e) { last = e; }
    await sleep(250);
  }
  throw Error('Timed out: ' + description + (last ? ' (' + last.message + ')' : ''));
}
let socket;
try {
  const target = await until('Obsidian app window', async () => {
    const pages = await (await fetch('http://127.0.0.1:' + port + '/json/list')).json();
    return pages.find(x => x.type === 'page' && /^app:\/\//.test(x.url) && !/installer|updater/.test(x.url));
  }, 45000);
  socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => {
    socket.addEventListener('open', resolve, { once: true });
    socket.addEventListener('error', reject, { once: true });
  });
  let id = 0;
  const waiting = new Map();
  socket.addEventListener('message', e => {
    const json = JSON.parse(e.data);
    const got = waiting.get(json.id);
    if (!got) return;
    clearTimeout(got.timer);
    waiting.delete(json.id);
    if (json.error) got.reject(Error(JSON.stringify(json.error)));
    else got.resolve(json.result);
  });
  const call = (method, params = {}) => new Promise((resolve, reject) => {
    const serial = ++id;
    const timer = setTimeout(() => { waiting.delete(serial); reject(Error(method + ' timeout')); }, 20000);
    waiting.set(serial, { timer, resolve, reject });
    socket.send(JSON.stringify({ id: serial, method, params }));
  });
  const eval_ = async expression => {
    const r = await call('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
    if (r.exceptionDetails) throw Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
    return r.result.value;
  };
  const screen = async name => {
    const r = await call('Page.captureScreenshot', { format: 'png' });
    await fs.writeFile(path.join(output, name + '.png'), Buffer.from(r.data, 'base64'));
  };
  await until('fixture indexed', () => eval_(`Boolean(window.app?.metadataCache?.getCache(${JSON.stringify(plan)}))`), 45000);
  const state = await eval_(`({ vault: app.vault.getName(), noteCount: app.vault.getMarkdownFiles().length,
    activeCore: Object.entries(app.internalPlugins.plugins).filter(([, p]) => p.enabled).map(([id]) => id).sort(),
    viewport: [innerWidth, innerHeight, devicePixelRatio] })`);
  assert.equal(state.vault, 'База с пробелами');
  assert.ok(state.noteCount >= 3);
  const file = JSON.stringify(plan);
  await eval_(`app.workspace.getLeaf(false).openFile(app.vault.getAbstractFileByPath(${file}), {state:{mode:"preview"}})`);
  await until('reading displays actual formatted note', () => eval_(`
    [...document.querySelectorAll('.workspace-leaf.mod-active .markdown-preview-view strong')].some(x => x.textContent === 'жирный') &&
    !!document.querySelector('.workspace-leaf.mod-active .markdown-preview-view em')
  `));
  await screen('01-reading');
  await eval_(`(async () => {
    const leaf = app.workspace.getLeaf(false);
    const state = leaf.getViewState();
    await leaf.setViewState({...state, state:{...state.state, file:${file}, mode:"source", source:true}});
  })()`);
  await until('source exposes asterisks', () => eval_(`
    [...document.querySelectorAll('.workspace-leaf.mod-active .cm-line')].some(x => x.textContent.includes('**жирный**'))
  `));
  await screen('02-source');
  await eval_(`(async () => {
    const leaf = app.workspace.getLeaf(false);
    const state = leaf.getViewState();
    await leaf.setViewState({...state, state:{...state.state, file:${file}, mode:"source", source:false}});
  })()`);
  await until('live preview renders emphasis', () => eval_(`
    !!document.querySelector('.workspace-leaf.mod-active .is-live-preview .cm-strong')
  `));
  await screen('03-live-preview');
  await eval_(`(async () => {
    const leaf = app.workspace.getLeaf(false), state = leaf.getViewState();
    await leaf.setViewState({...state, state:{...state.state, mode:"preview"}});
  })()`);
  await until('reading link visible', () => eval_(`Boolean([...document.querySelectorAll('.workspace-leaf.mod-active a.internal-link')].find(x => x.textContent === 'Перейти к заметке А'))`));
  await eval_(`[...document.querySelectorAll('.workspace-leaf.mod-active a.internal-link')].find(x => x.textContent === 'Перейти к заметке А').click()`);
  await until('link reaches exactly folder A', () => eval_(`app.workspace.getActiveFile()?.path === 'Папка А/Заметка.md'`));
  await screen('04-link-target');
  const sums = await verifyFixture(vault, { extras: true });
  await fs.writeFile(path.join(output, 'obsidian-reference.json'), JSON.stringify({
    obsidian: '1.15.1', platform: process.platform, state, originalFilesUnchanged: sums
  }, null, 2));
  console.log('PASS: Obsidian opens the synthetic vault, displays Reading/Source/Live Preview, follows the qualified wiki link, leaves fixture bytes unchanged.');
} finally {
  socket?.close();
  app.kill();
  await fs.writeFile(path.join(output, 'obsidian-process.log'), appLog);
  // On Windows a dying Electron child may hold profile files a little longer.
  await fs.rm(dir, { recursive: true, force: true, maxRetries: 3 }).catch(() => {});
}
