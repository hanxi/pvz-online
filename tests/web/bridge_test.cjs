// Web 桥 JS 库单测（Node）：用假 WebSocket / fetch / 线性堆验证队列与状态机。
// 用法：node tests/web/bridge_test.cjs
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const assert = require('assert');

// ---- 最小 emscripten 运行时替身 ----
const heap = {};
let nextPtr = 1024;
function _malloc(n) {
  const ptr = nextPtr;
  nextPtr += n + 8;
  heap[ptr] = Buffer.alloc(n);
  return ptr;
}
function _free(ptr) { delete heap[ptr]; }
function lengthBytesUTF8(s) { return Buffer.byteLength(s, 'utf8'); }
function stringToUTF8(s, ptr, max) {
  const b = Buffer.from(s, 'utf8');
  const n = Math.min(b.length, max - 1);
  b.copy(heap[ptr], 0, 0, n);
  heap[ptr][n] = 0;
}
function UTF8ToString(ptr) {
  const b = heap[ptr];
  if (!b) return '';
  const end = b.indexOf(0);
  return b.slice(0, end < 0 ? b.length : end).toString('utf8');
}
global._malloc = _malloc;
global._free = _free;
global.lengthBytesUTF8 = lengthBytesUTF8;
global.stringToUTF8 = stringToUTF8;
global.UTF8ToString = UTF8ToString;
global.LibraryManager = { library: {} };
global.mergeInto = function (target, src) { Object.assign(target, src); };

// ---- 假 WebSocket ----
class FakeSocket {
  constructor(url) {
    this.url = url;
    this.readyState = 0;
    this.sent = [];
    this.closed = null;
    FakeSocket.last = this;
  }
  send(text) { this.sent.push(text); }
  close(code) { this.closed = code; this.readyState = 3; }
  open() { this.readyState = 1; if (this.onopen) this.onopen(); }
  message(data) { if (this.onmessage) this.onmessage({ data }); }
  fail() { if (this.onerror) this.onerror(); }
  serverClose(code) { this.readyState = 3; if (this.onclose) this.onclose({ code }); }
}
global.WebSocket = FakeSocket;

// ---- 假 fetch ----
let fetchCalls = [];
let fetchImpl = null;
global.fetch = function (url, init) {
  fetchCalls.push({ url, init });
  return fetchImpl(url, init);
};
global.AbortController = global.AbortController || class {
  constructor() { this.signal = {}; this.aborted = false; }
  abort() { this.aborted = true; if (this.signal.onabort) this.signal.onabort(); }
};

function loadLibrary(name) {
  const file = path.join(__dirname, '..', '..', 'clibs', 'netjs', name);
  vm.runInThisContext(fs.readFileSync(file, 'utf8'), { filename: file });
  return LibraryManager.library;
}
const wsLib = loadLibrary('soluna_ws.js');
const httpLib = loadLibrary('soluna_http.js');
// emscripten 会把 $xxx 库符号编译成同作用域变量；这里手动绑定。
global.solunaWs = wsLib.$solunaWs;
global.solunaWsAlloc = wsLib.$solunaWsAlloc;
global.solunaWsDecode = wsLib.$solunaWsDecode;
global.solunaHttp = httpLib.$solunaHttp;
global.solunaHttpAlloc = httpLib.$solunaHttpAlloc;

function cstr(s) {
  const len = lengthBytesUTF8(s) + 1;
  const ptr = _malloc(len);
  stringToUTF8(s, ptr, len);
  return ptr;
}
function readAndFree(ptr) {
  if (!ptr) return null;
  const s = UTF8ToString(ptr);
  _free(ptr);
  return s;
}
const tick = () => new Promise((resolve) => setImmediate(resolve));

let failures = 0;
function check(name, fn) {
  try {
    fn();
    console.log('  ok    ' + name);
  } catch (e) {
    failures++;
    console.log('  FAIL  ' + name + '  ' + (e && e.message));
  }
}
async function checkAsync(name, fn) {
  try {
    await fn();
    console.log('  ok    ' + name);
  } catch (e) {
    failures++;
    console.log('  FAIL  ' + name + '  ' + (e && e.message));
  }
}

(async function main() {
  console.log('WS bridge');
  let wsId = 0;
  check('ws create', () => {
    wsId = wsLib.soluna_ws_create(cstr('ws://hub:9527'));
    assert.ok(wsId > 0);
    assert.strictEqual(wsLib.soluna_ws_state(wsId), 0);
    assert.strictEqual(FakeSocket.last.url, 'ws://hub:9527');
  });
  check('ws open + send', () => {
    FakeSocket.last.open();
    assert.strictEqual(wsLib.soluna_ws_state(wsId), 1);
    assert.strictEqual(wsLib.soluna_ws_send(wsId, cstr('hello')), 1);
    assert.deepStrictEqual(FakeSocket.last.sent, ['hello']);
  });
  check('ws text + binary inbox', () => {
    FakeSocket.last.message('{"t":"cmd"}');
    assert.strictEqual(readAndFree(wsLib.soluna_ws_poll(wsId)), '{"t":"cmd"}');
    const bytes = Buffer.from('{"t":"binary"}', 'utf8');
    FakeSocket.last.message(new Uint8Array(bytes).buffer);
    assert.strictEqual(readAndFree(wsLib.soluna_ws_poll(wsId)), '{"t":"binary"}');
    assert.strictEqual(wsLib.soluna_ws_poll(wsId), 0);
  });
  check('ws close with code', () => {
    FakeSocket.last.serverClose(1006);
    assert.strictEqual(wsLib.soluna_ws_state(wsId), 2);
    assert.strictEqual(readAndFree(wsLib.soluna_ws_error(wsId)), 'closed 1006');
  });
  check('ws close + handle gone', () => {
    wsLib.soluna_ws_close(wsId);
    assert.strictEqual(wsLib.soluna_ws_state(wsId), 2);
  });
  check('ws create without browser WebSocket', () => {
    const saved = global.WebSocket;
    delete global.WebSocket;
    assert.strictEqual(wsLib.soluna_ws_create(cstr('ws://x')), 0);
    global.WebSocket = saved;
  });
  check('ws constructor failure', () => {
    const saved = global.WebSocket;
    global.WebSocket = function () { throw new Error('bad url'); };
    const id = wsLib.soluna_ws_create(cstr('ws://bad'));
    global.WebSocket = saved;
    assert.ok(id > 0);
    assert.strictEqual(wsLib.soluna_ws_state(id), 3);
    assert.ok(readAndFree(wsLib.soluna_ws_error(id)).includes('bad url'));
    wsLib.soluna_ws_close(id);
  });
  check('ws error survives close', () => {
    const id = wsLib.soluna_ws_create(cstr('ws://e'));
    const sock = FakeSocket.last;
    sock.fail();
    assert.strictEqual(wsLib.soluna_ws_state(id), 3);
    sock.serverClose(1006);
    assert.strictEqual(wsLib.soluna_ws_state(id), 3);
    assert.strictEqual(readAndFree(wsLib.soluna_ws_error(id)), 'websocket error');
    wsLib.soluna_ws_close(id);
  });
  check('ws send before open rejected', () => {
    const id = wsLib.soluna_ws_create(cstr('ws://wait'));
    assert.strictEqual(wsLib.soluna_ws_send(id, cstr('early')), 0);
    assert.deepStrictEqual(FakeSocket.last.sent, []);
    wsLib.soluna_ws_close(id);
  });
  check('ws inbox overflow', () => {
    const id = wsLib.soluna_ws_create(cstr('ws://flood'));
    const sock = FakeSocket.last;
    sock.open();
    sock.message('x'.repeat(257 * 1024));
    assert.strictEqual(wsLib.soluna_ws_state(id), 3);
    assert.ok(readAndFree(wsLib.soluna_ws_error(id)).includes('inbox overflow'));
    assert.strictEqual(sock.closed, 1009);
    wsLib.soluna_ws_close(id);
  });

  console.log('HTTP bridge');
  let httpId = 0;
  await checkAsync('http ok', async () => {
    fetchCalls = [];
    fetchImpl = async () => ({
      status: 201,
      headers: { forEach(cb) { cb('application/json', 'content-type'); cb('a', 'x'); cb('b', 'x'); } },
      text: async () => '{"ok":true}',
    });
    httpId = httpLib.soluna_http_create(cstr('POST'), cstr('https://h/v1'), cstr('{"X-Test":"1"}'), cstr('body'));
    assert.ok(httpId > 0);
    assert.strictEqual(httpLib.soluna_http_state(httpId), 0);
    await tick();
    assert.strictEqual(httpLib.soluna_http_state(httpId), 1);
    assert.strictEqual(httpLib.soluna_http_status(httpId), 201);
    assert.deepStrictEqual(JSON.parse(readAndFree(httpLib.soluna_http_headers(httpId))), {
      'content-type': 'application/json', x: 'a, b',
    });
    assert.strictEqual(readAndFree(httpLib.soluna_http_body(httpId)), '{"ok":true}');
    assert.strictEqual(fetchCalls[0].init.method, 'POST');
    assert.strictEqual(fetchCalls[0].init.body, 'body');
    assert.strictEqual(fetchCalls[0].init.headers['X-Test'], '1');
    httpLib.soluna_http_free(httpId);
    assert.strictEqual(httpLib.soluna_http_state(httpId), 2);
  });

  await checkAsync('http network error', async () => {
    fetchImpl = async () => { throw new Error('boom'); };
    const id = httpLib.soluna_http_create(cstr('GET'), cstr('https://h/x'), cstr('{}'), 0);
    await tick();
    assert.strictEqual(httpLib.soluna_http_state(id), 2);
    assert.ok(readAndFree(httpLib.soluna_http_error(id)).includes('boom'));
    httpLib.soluna_http_free(id);
  });

  await checkAsync('http cancel', async () => {
    fetchImpl = (url, init) => new Promise((resolve, reject) => {
      if (init.signal && init.signal.onabort !== undefined) {
        init.signal.onabort = () => reject({ name: 'AbortError' });
      }
    });
    const id = httpLib.soluna_http_create(cstr('GET'), cstr('https://h/slow'), cstr('{}'), 0);
    await tick();
    assert.strictEqual(httpLib.soluna_http_state(id), 0);
    httpLib.soluna_http_cancel(id);
    assert.strictEqual(httpLib.soluna_http_state(id), 2);
    assert.strictEqual(readAndFree(httpLib.soluna_http_error(id)), 'aborted');
    httpLib.soluna_http_free(id);
  });

  check('http bad headers json', () => {
    const id = httpLib.soluna_http_create(cstr('GET'), cstr('https://h/x'), cstr('{bad'), 0);
    assert.strictEqual(httpLib.soluna_http_state(id), 2);
    assert.ok(readAndFree(httpLib.soluna_http_error(id)).startsWith('bad headers'));
    httpLib.soluna_http_free(id);
  });

  await checkAsync('http cancel during body read stays aborted', async () => {
    let releaseText = null;
    fetchImpl = async () => ({
      status: 200,
      headers: { forEach() {} },
      text: () => new Promise((resolve) => { releaseText = resolve; }),
    });
    const id = httpLib.soluna_http_create(cstr('GET'), cstr('https://h/slowbody'), cstr('{}'), 0);
    await tick();
    assert.strictEqual(httpLib.soluna_http_state(id), 0);
    httpLib.soluna_http_cancel(id);
    assert.strictEqual(httpLib.soluna_http_state(id), 2);
    releaseText('late body');
    await tick();
    assert.strictEqual(httpLib.soluna_http_state(id), 2);
    assert.strictEqual(readAndFree(httpLib.soluna_http_error(id)), 'aborted');
    httpLib.soluna_http_free(id);
  });

  await checkAsync('http free aborts pending fetch', async () => {
    let aborted = false;
    fetchImpl = (url, init) => new Promise(() => {
      if (init.signal) init.signal.onabort = () => { aborted = true; };
    });
    const id = httpLib.soluna_http_create(cstr('GET'), cstr('https://h/hang'), cstr('{}'), 0);
    await tick();
    httpLib.soluna_http_free(id);
    await tick();
    assert.strictEqual(aborted, true);
    assert.strictEqual(httpLib.soluna_http_state(id), 2);
  });

  await checkAsync('http blocks https downgrade', async () => {
    fetchImpl = async () => ({
      status: 200,
      url: 'http://h/plain',
      headers: { forEach() {} },
      text: async () => 'plain',
    });
    const id = httpLib.soluna_http_create(cstr('GET'), cstr('https://h/redir'), cstr('{}'), 0);
    await tick();
    assert.strictEqual(httpLib.soluna_http_state(id), 2);
    assert.ok(readAndFree(httpLib.soluna_http_error(id)).includes('downgraded'));
    httpLib.soluna_http_free(id);
  });

  await checkAsync('http allows https redirect', async () => {
    fetchImpl = async () => ({
      status: 200,
      url: 'https://h/final',
      headers: { forEach() {} },
      text: async () => 'ok',
    });
    const id = httpLib.soluna_http_create(cstr('GET'), cstr('https://h/redir'), cstr('{}'), 0);
    await tick();
    assert.strictEqual(httpLib.soluna_http_state(id), 1);
    assert.strictEqual(readAndFree(httpLib.soluna_http_body(id)), 'ok');
    httpLib.soluna_http_free(id);
  });

  console.log('');
  if (failures > 0) {
    console.log('FAILED: ' + failures);
    process.exit(1);
  }
  console.log('WEB BRIDGE OK');
})();
