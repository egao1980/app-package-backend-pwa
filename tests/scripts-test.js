// The two halves of a start, pwa.js and worker.js, under Node.js with stand-ins for the
// browser: what the page hands to the worker, and what a worker script sends to the page.
//   node tests/scripts-test.js
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const script = (name) => fs.readFileSync(path.join(__dirname, '../web', name), 'utf8');
const turn = () => new Promise((resolve) => setImmediate(resolve));
const plain = (value) => JSON.parse(JSON.stringify(value)); // values of another context

// worker.js with the application's own worker script, a function of the worker's globals.
function makeWorker(own) {
  const said = [];
  const steps = [];
  const miser = {
    boot: () => steps.push('boot'),
    call: (name) => { steps.push(name); return ''; },
    FS: {}, HEAPU8: new Uint8Array(65536),
  };
  const scope = {
    console, TextDecoder, TextEncoder, URL, location: { href: 'https://host/app/' }, navigator: {},
    onmessage: null,
    postMessage: (message) => said.push(message),
    importScripts: () => own?.(scope, steps),
    jsBridge: { register() {}, attach: (given) => given, connect() {}, hostFunctions: {} },
    webWorkerHost: {},
    createMiser: async () => miser,
    fetch: async () => ({ ok: true, arrayBuffer: async () => new ArrayBuffer(4) }),
  };
  scope.globalThis = scope;
  vm.createContext(scope);
  const app = { scripts: ['own.js'], world: 'app.mir', configuration: [], start: 'start', entry: 'entry', save: null };
  vm.runInContext(`const APP = ${JSON.stringify(app)};${script('worker.js')}`, scope);
  return { said, steps, tell: async (data) => { await scope.onmessage({ data }); } };
}

// pwa.js in a page. LOCKS, when given, stands for navigator.locks.
function makePage({ locks, saves = false } = {}) {
  const workers = [];
  const problems = [];
  class Worker {
    constructor() { this.sent = []; workers.push(this); }
    postMessage(message, moved) { this.sent.push({ message, moved }); }
    terminate() { this.ended = true; }
    say(data) { this.onmessage({ data, target: this }); }
  }
  const scope = {
    Worker, URL, AbortSignal, Event, isSecureContext: true, dispatchEvent() {},
    console: { error: (...parts) => problems.push(parts.join(' ')), warn() {} },
    location: { protocol: 'https:', href: 'https://host/app/' }, navigator: { locks },
    document: { createElement: () => ({ setAttribute() {}, append() {} }), body: { prepend() {} } },
  };
  scope.globalThis = scope;
  vm.createContext(scope);
  vm.runInContext(`const PWA = ${JSON.stringify({ updateNotice: null, threads: false, saves })};${script('pwa.js')}`, scope);
  return { pwa: scope.pwa, workers, problems };
}

const tests = {
  async 'a worker script gets what the page moved, before the world starts'() {
    const worker = makeWorker((scope, steps) => {
      scope.pwaWorker.ontransfer = ({ canvas }) => steps.push(`canvas ${canvas}`);
    });
    await worker.tell({ start: {}, moved: { canvas: 'c' } });
    assert.deepEqual(worker.steps, ['canvas c', 'boot', 'start']);
    assert.ok(worker.said.at(-1).ready);
  },
  async 'something moved that no worker script takes is an error'() {
    const worker = makeWorker();
    await worker.tell({ start: {}, moved: { canvas: 'c' } });
    assert.match(worker.said.at(-1).failed, /ontransfer/);
  },
  async 'nothing moved, nothing asked'() {
    const worker = makeWorker((scope) => { scope.pwaWorker.ontransfer = () => assert.fail('nothing was moved'); });
    await worker.tell({ start: {}, moved: null });
    assert.ok(worker.said.at(-1).ready);
  },
  async 'a worker script posts to the page'() {
    const worker = makeWorker((scope) => scope.pwaWorker.post({ note: 1 }));
    assert.deepEqual(plain(worker.said), [{ post: { note: 1 } }]);
  },
  async 'the page moves each value with the first message'() {
    const { pwa, workers } = makePage();
    const canvas = { name: 'canvas' };
    pwa.start({ a: 1 }, { transfer: () => ({ canvas }) });
    await turn();
    const [{ message, moved }] = workers[0].sent;
    assert.deepEqual(plain(message.start), { a: 1 });
    assert.equal(message.moved.canvas, canvas);
    assert.equal(moved.length, 1);
    assert.equal(moved[0], canvas);
  },
  async 'without transfer nothing is moved'() {
    const { pwa, workers } = makePage();
    pwa.start();
    await turn();
    assert.equal(workers[0].sent[0].message.moved, null);
    assert.equal(workers[0].sent[0].moved.length, 0);
  },
  async 'a second worker asks for new values'() {
    const { pwa, workers } = makePage({ saves: true });
    let made = 0;
    pwa.start({}, { transfer: () => ({ canvas: ++made }) });
    await turn();
    workers[0].say({ broken: 'damaged' });
    await turn();
    assert.ok(workers[0].ended);
    assert.deepEqual(workers.map(({ sent }) => sent[0].message.moved.canvas), [1, 2]);
  },
  async 'a transfer that fails is the failure of the start'() {
    const { pwa, workers, problems } = makePage();
    const lisp = pwa.start({}, { transfer: () => { throw new Error('moved already'); } });
    await assert.rejects(lisp.ready, /moved already/);
    await assert.rejects(lisp.call('greet'), /moved already/);
    assert.equal(workers.length, 0);
    assert.equal(problems.length, 1);
  },
  async 'only an application that saves its world waits for the lock'() {
    for (const saves of [false, true]) {
      let asked = 0;
      const { pwa, workers } = makePage({ saves, locks: { request: () => { asked++; return new Promise(() => {}); } } });
      pwa.start();
      await turn();
      assert.equal(asked, saves ? 1 : 0);
      assert.equal(workers[0]?.sent.length ?? 0, saves ? 0 : 1);
    }
  },
};

(async () => {
  let failed = 0;
  for (const [name, test] of Object.entries(tests)) {
    try { await test(); console.log(`ok   ${name}`); } catch (error) { failed++; console.log(`FAIL ${name}: ${error.message}`); }
  }
  process.exit(failed ? 1 : 0);
})();
