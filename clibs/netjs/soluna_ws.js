// Emscripten --js-library：浏览器原生 WebSocket 桥。
//
// Lua 侧经 clibs/netjs/soluna_netjs.c 调用这些 C 符号；浏览器只提供消息语义（没有帧头），
// 所以 Web 端走 src/net/webws.lua，复用 client.lua / debug_client.lua，
// 但不走 src/net/websocket.lua 的 RFC6455 编解码。
//
// 句柄生命周期：soluna_ws_create 返回 >0；soluna_ws_close 释放并删除；
// 状态查询在句柄消失后返回 closed。
mergeInto(LibraryManager.library, {
  $solunaWs: {
    next: 1,
    conns: {},
    limit: 256 * 1024,
  },

  $solunaWsAlloc__deps: ['$lengthBytesUTF8', '$stringToUTF8'],
  $solunaWsAlloc: function (s) {
    var len = lengthBytesUTF8(s) + 1;
    var ptr = _malloc(len);
    stringToUTF8(s, ptr, len);
    return ptr;
  },

  $solunaWsDecode: function (buf) {
    var bytes = new Uint8Array(buf);
    if (typeof TextDecoder !== 'undefined') {
      return new TextDecoder('utf-8').decode(bytes);
    }
    var s = '';
    for (var i = 0; i < bytes.length;) {
      var c = bytes[i++];
      if (c < 0x80) {
        s += String.fromCharCode(c);
      } else if (c < 0xE0) {
        s += String.fromCharCode(((c & 0x1F) << 6) | (bytes[i++] & 0x3F));
      } else if (c < 0xF0) {
        s += String.fromCharCode(((c & 0x0F) << 12) | ((bytes[i++] & 0x3F) << 6) | (bytes[i++] & 0x3F));
      } else {
        var cp = ((c & 0x07) << 18) | ((bytes[i++] & 0x3F) << 12) | ((bytes[i++] & 0x3F) << 6) | (bytes[i++] & 0x3F);
        cp -= 0x10000;
        s += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
      }
    }
    return s;
  },

  soluna_ws_create__deps: ['$solunaWs', '$solunaWsDecode', '$UTF8ToString'],
  soluna_ws_create__sig: 'ii',
  soluna_ws_create: function (urlPtr) {
    var url = UTF8ToString(urlPtr);
    if (!url || typeof WebSocket === 'undefined') {
      return 0;
    }
    var id = solunaWs.next++;
    var entry = { ws: null, state: 0, error: '', queue: [], bytes: 0 };
    solunaWs.conns[id] = entry;

    function fail(message) {
      entry.error = message;
      entry.state = 3;
    }

    try {
      var ws = new WebSocket(url);
      entry.ws = ws;
      ws.binaryType = 'arraybuffer';
      ws.onopen = function () {
        entry.state = 1;
      };
      ws.onerror = function () {
        if (entry.state !== 2) {
          fail('websocket error');
        }
      };
      ws.onclose = function (ev) {
        // onerror 已经进入 error 终态时不要降级成 closed，否则 Lua 侧会把
        // 连接失败当成正常关闭，丢掉错误状态。
        if (entry.state !== 3) {
          entry.state = 2;
        }
        if (!entry.error && ev && ev.code && ev.code !== 1000) {
          entry.error = 'closed ' + ev.code;
        }
      };
      ws.onmessage = function (ev) {
        var d = ev.data;
        var text;
        if (typeof d === 'string') {
          text = d;
        } else if (d && d.byteLength !== undefined) {
          text = solunaWsDecode(d);
        } else {
          return;
        }
        entry.bytes += text.length;
        if (entry.bytes > solunaWs.limit || entry.queue.length >= 1024) {
          entry.queue.length = 0;
          entry.bytes = 0;
          fail('inbox overflow');
          try { ws.close(1009); } catch (e) {}
          return;
        }
        entry.queue.push(text);
      };
    } catch (e) {
      fail(String(e));
    }
    return id;
  },

  soluna_ws_state__deps: ['$solunaWs'],
  soluna_ws_state__sig: 'ii',
  soluna_ws_state: function (id) {
    var e = solunaWs.conns[id];
    return e ? e.state : 2;
  },

  soluna_ws_error__deps: ['$solunaWs', '$solunaWsAlloc'],
  soluna_ws_error__sig: 'ii',
  soluna_ws_error: function (id) {
    var e = solunaWs.conns[id];
    if (!e || !e.error) {
      return 0;
    }
    return solunaWsAlloc(e.error);
  },

  soluna_ws_send__deps: ['$solunaWs', '$UTF8ToString'],
  soluna_ws_send__sig: 'iii',
  soluna_ws_send: function (id, textPtr) {
    var e = solunaWs.conns[id];
    if (!e || !e.ws || e.state !== 1) {
      return 0;
    }
    try {
      e.ws.send(UTF8ToString(textPtr));
      return 1;
    } catch (err) {
      e.error = String(err);
      e.state = 3;
      return 0;
    }
  },

  soluna_ws_poll__deps: ['$solunaWs', '$solunaWsAlloc'],
  soluna_ws_poll__sig: 'ii',
  soluna_ws_poll: function (id) {
    var e = solunaWs.conns[id];
    if (!e || e.queue.length === 0) {
      return 0;
    }
    var text = e.queue.shift();
    e.bytes -= text.length;
    return solunaWsAlloc(text);
  },

  soluna_ws_close__deps: ['$solunaWs'],
  soluna_ws_close__sig: 'vi',
  soluna_ws_close: function (id) {
    var e = solunaWs.conns[id];
    if (!e) {
      return;
    }
    if (e.state !== 3) {
      e.state = 2;
    }
    if (e.ws) {
      try { e.ws.close(1000); } catch (err) {}
      e.ws = null;
    }
    delete solunaWs.conns[id];
  },
});
