// Emscripten --js-library：浏览器 fetch() 桥。
//
// 浏览器负责 TLS / 重定向 / 连接复用 / 解压，Lua 侧只做并发、超时、取消与统计
// （src/net/webhttp.lua）。响应一次性返回整块 body，不做流式解析。
mergeInto(LibraryManager.library, {
  $solunaHttp: {
    next: 1,
    reqs: {},
  },

  $solunaHttpAlloc__deps: ['$lengthBytesUTF8', '$stringToUTF8'],
  $solunaHttpAlloc: function (s) {
    var len = lengthBytesUTF8(s) + 1;
    var ptr = _malloc(len);
    stringToUTF8(s, ptr, len);
    return ptr;
  },

  soluna_http_create__deps: ['$solunaHttp', '$UTF8ToString'],
  soluna_http_create__sig: 'iiiii',
  soluna_http_create: function (methodPtr, urlPtr, headersPtr, bodyPtr) {
    var id = solunaHttp.next++;
    var method = UTF8ToString(methodPtr);
    var url = UTF8ToString(urlPtr);
    var body = bodyPtr ? UTF8ToString(bodyPtr) : undefined;
    var headers = {};
    var rawHeaders = headersPtr ? UTF8ToString(headersPtr) : '';
    var entry = {
      state: 0, // 0 pending / 1 ok / 2 error
      status: 0,
      headers: '',
      body: '',
      error: '',
      controller: null,
      https: /^https:/i.test(url || ''),
    };
    solunaHttp.reqs[id] = entry;

    function fail(message) {
      entry.error = message;
      entry.state = 2;
    }

    if (rawHeaders) {
      try {
        var parsed = JSON.parse(rawHeaders);
        for (var k in parsed) {
          if (Object.prototype.hasOwnProperty.call(parsed, k)) {
            headers[k] = String(parsed[k]);
          }
        }
      } catch (e) {
        fail('bad headers: ' + String(e));
        return id;
      }
    }

    var controller = null;
    if (typeof AbortController !== 'undefined') {
      controller = new AbortController();
      entry.controller = controller;
    }

    var init = {
      method: method,
      headers: headers,
      redirect: 'follow',
      credentials: 'omit',
    };
    if (body !== undefined) {
      init.body = body;
    }
    if (controller) {
      init.signal = controller.signal;
    }

    try {
      fetch(url, init).then(function (res) {
        // cancel/free 已经进入终态：不再回写，避免已取消的请求被“复活”成 ok。
        if (entry.state !== 0) {
          if (res && res.body && res.body.cancel) {
            try { res.body.cancel(); } catch (e) {}
          }
          return;
        }
        // 浏览器 fetch 会自动跟随重定向；与 native 客户端保持一致，拒绝 https → http 降级
        if (entry.https && res.url && res.url.indexOf('http:') === 0) {
          if (res.body && res.body.cancel) {
            try { res.body.cancel(); } catch (e) {}
          }
          fail('https downgraded to http');
          return;
        }
        var flat = {};
        res.headers.forEach(function (value, key) {
          flat[key] = flat[key] ? flat[key] + ', ' + value : value;
        });
        entry.status = res.status;
        entry.headers = JSON.stringify(flat);
        return res.text().then(function (text) {
          if (entry.state !== 0) {
            return;
          }
          entry.body = text;
          entry.state = 1;
        });
      }).catch(function (err) {
        if (entry.state !== 0) {
          return;
        }
        fail(err && err.name === 'AbortError' ? 'aborted' : String(err));
      });
    } catch (e) {
      fail(String(e));
    }
    return id;
  },

  soluna_http_state__deps: ['$solunaHttp'],
  soluna_http_state__sig: 'ii',
  soluna_http_state: function (id) {
    var e = solunaHttp.reqs[id];
    return e ? e.state : 2;
  },

  soluna_http_status__deps: ['$solunaHttp'],
  soluna_http_status__sig: 'ii',
  soluna_http_status: function (id) {
    var e = solunaHttp.reqs[id];
    return e ? e.status : 0;
  },

  soluna_http_headers__deps: ['$solunaHttp', '$solunaHttpAlloc'],
  soluna_http_headers__sig: 'ii',
  soluna_http_headers: function (id) {
    var e = solunaHttp.reqs[id];
    if (!e || !e.headers) {
      return 0;
    }
    return solunaHttpAlloc(e.headers);
  },

  soluna_http_body__deps: ['$solunaHttp', '$solunaHttpAlloc'],
  soluna_http_body__sig: 'ii',
  soluna_http_body: function (id) {
    var e = solunaHttp.reqs[id];
    if (!e || e.state !== 1) {
      return 0;
    }
    return solunaHttpAlloc(e.body);
  },

  soluna_http_error__deps: ['$solunaHttp', '$solunaHttpAlloc'],
  soluna_http_error__sig: 'ii',
  soluna_http_error: function (id) {
    var e = solunaHttp.reqs[id];
    if (!e || !e.error) {
      return 0;
    }
    return solunaHttpAlloc(e.error);
  },

  soluna_http_cancel__deps: ['$solunaHttp'],
  soluna_http_cancel__sig: 'vi',
  soluna_http_cancel: function (id) {
    var e = solunaHttp.reqs[id];
    if (!e) {
      return;
    }
    if (e.controller) {
      try { e.controller.abort(); } catch (err) {}
    }
    if (e.state === 0) {
      e.error = 'aborted';
      e.state = 2;
    }
  },

  soluna_http_free__deps: ['$solunaHttp'],
  soluna_http_free__sig: 'vi',
  soluna_http_free: function (id) {
    var e = solunaHttp.reqs[id];
    if (e && e.state === 0 && e.controller) {
      // 未完成就释放：先 abort，否则 fetch 会在后台继续跑并把结果写进孤立对象。
      try { e.controller.abort(); } catch (err) {}
    }
    delete solunaHttp.reqs[id];
  },
});
