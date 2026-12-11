package dev.omniarchive.omni_archive

/**
 * Pure ES2020 bootstrap shims evaluated inside Android QuickJS (`quickjs-kt`).
 *
 * Bridges all three JS-based source ecosystems onto Kotlin's OkHttp + Jsoup + JCA primitives:
 * 1. Venera / Venera-Next `ComicSource` `.js`
 * 2. HGhub HPP 1.0 `.js` video/anime plugins
 * 3. Legado `@js:` / `<js>...</js>` script snippets
 *
 * Note: Intentionally avoids Kotlin `$` interpolation inside raw strings by using
 * standard JS `+` concatenation.
 */
object JsBootstrapScripts {

    const val COMMON_POLYFILLS: String = """
(function(g) {
  if (!g.console) {
    g.console = {
      log: function() {},
      info: function() {},
      warn: function() {},
      error: function() {},
      debug: function() {}
    };
  }

  g.setTimeout = function(fn, ms) {
    if (typeof fn === 'function') {
      var delayMs = Number(ms) || 0;
      if (delayMs > 15 && typeof __nativeSleep === 'function') {
        __nativeSleep(Math.min(delayMs, 3500)).then(function() { fn(); }, function() { fn(); });
      } else {
        Promise.resolve().then(fn);
      }
    }
    return 1;
  };
  g.clearTimeout = function() {};

  function __toBytes(input) {
    if (input == null) return new Uint8Array(0);
    if (input instanceof Uint8Array) return input;
    if (input instanceof ArrayBuffer) return new Uint8Array(input);
    if (ArrayBuffer.isView(input)) {
      return new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
    }
    var str = String(input);
    var out = [];
    for (var i = 0; i < str.length; i++) {
      var code = str.charCodeAt(i);
      if (code < 0x80) {
        out.push(code);
      } else if (code < 0x800) {
        out.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
      } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < str.length) {
        var low = str.charCodeAt(++i);
        var cp = 0x10000 + (((code - 0xd800) << 10) | (low - 0xdc00));
        out.push(
          0xf0 | (cp >> 18),
          0x80 | ((cp >> 12) & 0x3f),
          0x80 | ((cp >> 6) & 0x3f),
          0x80 | (cp & 0x3f)
        );
      } else {
        out.push(
          0xe0 | (code >> 12),
          0x80 | ((code >> 6) & 0x3f),
          0x80 | (code & 0x3f)
        );
      }
    }
    return new Uint8Array(out);
  }

  function __bytesToUtf8(input) {
    if (typeof input === 'string') return input;
    var bytes = __toBytes(input);
    var out = '';
    var i = 0;
    while (i < bytes.length) {
      var c = bytes[i++];
      if (c < 0x80) {
        out += String.fromCharCode(c);
      } else if ((c & 0xe0) === 0xc0 && i < bytes.length) {
        out += String.fromCharCode(((c & 0x1f) << 6) | (bytes[i++] & 0x3f));
      } else if ((c & 0xf0) === 0xe0 && i + 1 < bytes.length) {
        out += String.fromCharCode(
          ((c & 0x0f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f)
        );
      } else if ((c & 0xf8) === 0xf0 && i + 2 < bytes.length) {
        var cp =
          ((c & 0x07) << 18) |
          ((bytes[i++] & 0x3f) << 12) |
          ((bytes[i++] & 0x3f) << 6) |
          (bytes[i++] & 0x3f);
        cp -= 0x10000;
        out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
      } else {
        out += '\ufffd';
      }
    }
    return out;
  }

  var B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function __bytesToBase64(input) {
    var bytes = __toBytes(input);
    var out = '';
    for (var i = 0; i < bytes.length; i += 3) {
      var a = bytes[i];
      var b = i + 1 < bytes.length ? bytes[i + 1] : 0;
      var c = i + 2 < bytes.length ? bytes[i + 2] : 0;
      var triple = (a << 16) | (b << 8) | c;
      out += B64[(triple >> 18) & 63];
      out += B64[(triple >> 12) & 63];
      out += i + 1 < bytes.length ? B64[(triple >> 6) & 63] : '=';
      out += i + 2 < bytes.length ? B64[triple & 63] : '=';
    }
    return out;
  }

  function __base64ToBytes(str) {
    var clean = String(str || '').replace(/[^A-Za-z0-9+/=_-]/g, '')
      .replace(/-/g, '+').replace(/_/g, '/');
    while (clean.length % 4 !== 0) clean += '=';
    var out = [];
    for (var i = 0; i < clean.length; i += 4) {
      var c1 = B64.indexOf(clean[i]);
      var c2 = B64.indexOf(clean[i + 1]);
      var c3 = clean[i + 2] === '=' ? -1 : B64.indexOf(clean[i + 2]);
      var c4 = clean[i + 3] === '=' ? -1 : B64.indexOf(clean[i + 3]);
      if (c1 < 0 || c2 < 0) continue;
      out.push((c1 << 2) | (c2 >> 4));
      if (c3 >= 0) out.push(((c2 & 15) << 4) | (c3 >> 2));
      if (c4 >= 0) out.push(((c3 & 3) << 6) | c4);
    }
    return new Uint8Array(out);
  }

  function __bytesToHex(input) {
    var bytes = __toBytes(input);
    var hex = '';
    for (var i = 0; i < bytes.length; i++) {
      var h = bytes[i].toString(16);
      hex += h.length === 1 ? '0' + h : h;
    }
    return hex;
  }

  function __hexToBytes(hex) {
    var clean = String(hex || '').replace(/[^0-9a-fA-F]/g, '');
    var out = new Uint8Array(Math.floor(clean.length / 2));
    for (var i = 0; i < out.length; i++) {
      out[i] = parseInt(clean.substr(i * 2, 2), 16);
    }
    return out;
  }

  function __toArrayBuffer(u8) {
    var b = __toBytes(u8);
    return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength);
  }

  g.__toBytes = __toBytes;
  g.__bytesToUtf8 = __bytesToUtf8;
  g.__bytesToBase64 = __bytesToBase64;
  g.__base64ToBytes = __base64ToBytes;
  g.__bytesToHex = __bytesToHex;
  g.__hexToBytes = __hexToBytes;
  g.__toArrayBuffer = __toArrayBuffer;

  g.btoa = function(bin) {
    var s = String(bin || '');
    var u8 = new Uint8Array(s.length);
    for (var i = 0; i < s.length; i++) u8[i] = s.charCodeAt(i) & 0xff;
    return __bytesToBase64(u8);
  };
  g.atob = function(b64) {
    var u8 = __base64ToBytes(b64);
    var out = '';
    for (var i = 0; i < u8.length; i++) out += String.fromCharCode(u8[i]);
    return out;
  };

  g.TextEncoder = function TextEncoder() {};
  g.TextEncoder.prototype.encode = function(str) { return __toBytes(str); };
  g.TextDecoder = function TextDecoder(encoding) {
    this.encoding = String(encoding || 'utf-8').toLowerCase();
  };
  g.TextDecoder.prototype.decode = function(buf) {
    if (this.encoding.indexOf('gb') >= 0) {
      return __nativeCrypto(JSON.stringify({ op: 'gbkDecode', dataBase64: __bytesToBase64(buf) }));
    }
    return __bytesToUtf8(buf);
  };

  // Minimal RFC-3986 URL & URLSearchParams polyfills for QuickJS
  function URLSearchParams(init) {
    this._entries = [];
    if (typeof init === 'string') {
      var q = init.charAt(0) === '?' ? init.slice(1) : init;
      if (q) {
        var parts = q.split('&');
        for (var i = 0; i < parts.length; i++) {
          if (!parts[i]) continue;
          var eq = parts[i].indexOf('=');
          var k = eq >= 0 ? parts[i].slice(0, eq) : parts[i];
          var v = eq >= 0 ? parts[i].slice(eq + 1) : '';
          this._entries.push([
            decodeURIComponent(k.replace(/\+/g, ' ')),
            decodeURIComponent(v.replace(/\+/g, ' '))
          ]);
        }
      }
    } else if (init && typeof init === 'object') {
      var keys = Object.keys(init);
      for (var j = 0; j < keys.length; j++) {
        this._entries.push([keys[j], String(init[keys[j]])]);
      }
    }
  }
  URLSearchParams.prototype.append = function(k, v) { this._entries.push([String(k), String(v)]); };
  URLSearchParams.prototype.set = function(k, v) {
    var ks = String(k);
    var found = false;
    var next = [];
    for (var i = 0; i < this._entries.length; i++) {
      if (this._entries[i][0] === ks) {
        if (!found) { next.push([ks, String(v)]); found = true; }
      } else {
        next.push(this._entries[i]);
      }
    }
    if (!found) next.push([ks, String(v)]);
    this._entries = next;
  };
  URLSearchParams.prototype.get = function(k) {
    for (var i = 0; i < this._entries.length; i++) {
      if (this._entries[i][0] === String(k)) return this._entries[i][1];
    }
    return null;
  };
  URLSearchParams.prototype.has = function(k) { return this.get(k) !== null; };
  URLSearchParams.prototype.delete = function(k) {
    this._entries = this._entries.filter(function(e) { return e[0] !== String(k); });
  };
  URLSearchParams.prototype.toString = function() {
    return this._entries.map(function(e) {
      return encodeURIComponent(e[0]) + '=' + encodeURIComponent(e[1]);
    }).join('&');
  };
  g.URLSearchParams = URLSearchParams;

  function URL(raw, base) {
    var input = String(raw || '').trim();
    if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(input)) {
      var b = new URL(String(base));
      if (input.indexOf('//') === 0) {
        input = b.protocol + input;
      } else if (input.charAt(0) === '/') {
        input = b.origin + input;
      } else {
        var dir = b.pathname.replace(/[^/]*$/, '');
        input = b.origin + dir + input;
      }
    }
    var m = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(input);
    if (!m) {
      this.href = input;
      this.protocol = 'https:';
      this.host = '';
      this.hostname = '';
      this.port = '';
      this.origin = '';
      this.pathname = input;
      this.search = '';
      this.hash = '';
      this.searchParams = new URLSearchParams('');
      return;
    }
    this.protocol = m[1].toLowerCase();
    this.host = m[2] || '';
    var colon = this.host.lastIndexOf(':');
    if (colon >= 0 && this.host.indexOf(']') < colon) {
      this.hostname = this.host.slice(0, colon);
      this.port = this.host.slice(colon + 1);
    } else {
      this.hostname = this.host;
      this.port = '';
    }
    this.origin = this.protocol + '//' + this.host;
    this.pathname = m[3] || '/';
    this.search = m[4] || '';
    this.hash = m[5] || '';
    this.searchParams = new URLSearchParams(this.search);
    this.href = this.toString();
  }
  URL.prototype.toString = function() {
    var qs = this.searchParams.toString();
    var s = qs ? '?' + qs : '';
    return this.origin + this.pathname + s + this.hash;
  };
  g.URL = URL;

  // Jsoup-backed DOM wrapper (shared by Venera HtmlDocument and HGhub hg.html.parse)
  function __domCall(id, op, arg) {
    var res = __domOp(JSON.stringify({ id: id, op: op, arg: arg == null ? '' : String(arg) }));
    return JSON.parse(res);
  }

  function __wrapVeneraEl(id) {
    if (id == null || id < 0) return null;
    return {
      get text() { return __domCall(id, 'text'); },
      get attributes() { return __domCall(id, 'attrs') || {}; },
      get innerHTML() { return __domCall(id, 'html'); },
      get outerHTML() { return __domCall(id, 'outerHtml'); },
      get localName() { return __domCall(id, 'tag'); },
      get id() {
        var a = __domCall(id, 'attr', 'id');
        return a === '' ? null : a;
      },
      get classNames() {
        var cls = __domCall(id, 'attr', 'class') || '';
        return cls.trim() ? cls.trim().split(/\s+/) : [];
      },
      get parent() { return __wrapVeneraEl(__domCall(id, 'parent')); },
      get children() {
        var ids = __domCall(id, 'children') || [];
        return ids.map(__wrapVeneraEl);
      },
      get nodes() {
        var list = __domCall(id, 'nodes') || [];
        return list.map(function(n) {
          return {
            get text() { return n.text || ''; },
            get type() { return n.type || 'text'; },
            toElement: function() { return n.id != null ? __wrapVeneraEl(n.id) : null; }
          };
        });
      },
      get previousElementSibling() { return __wrapVeneraEl(__domCall(id, 'prev')); },
      get nextElementSibling() { return __wrapVeneraEl(__domCall(id, 'next')); },
      querySelector: function(sel) { return __wrapVeneraEl(__domCall(id, 'selectFirst', sel)); },
      querySelectorAll: function(sel) {
        var ids = __domCall(id, 'select', sel) || [];
        return ids.map(__wrapVeneraEl);
      },
      getElementById: function(eid) { return __wrapVeneraEl(__domCall(id, 'selectFirst', '#' + eid)); },
      getElementsByClassName: function(cls) {
        var ids = __domCall(id, 'select', '.' + cls) || [];
        return ids.map(__wrapVeneraEl);
      },
      getElementsByTagName: function(tag) {
        var ids = __domCall(id, 'select', tag) || [];
        return ids.map(__wrapVeneraEl);
      }
    };
  }

  class HtmlDocument {
    constructor(html) {
      this._id = Number(__domParse(String(html || '')));
    }
    querySelector(sel) { return __wrapVeneraEl(__domCall(this._id, 'selectFirst', sel)); }
    querySelectorAll(sel) {
      var ids = __domCall(this._id, 'select', sel) || [];
      return ids.map(__wrapVeneraEl);
    }
    getElementById(eid) { return __wrapVeneraEl(__domCall(this._id, 'selectFirst', '#' + eid)); }
    getElementsByClassName(cls) {
      var ids = __domCall(this._id, 'select', '.' + cls) || [];
      return ids.map(__wrapVeneraEl);
    }
    getElementsByTagName(tag) {
      var ids = __domCall(this._id, 'select', tag) || [];
      return ids.map(__wrapVeneraEl);
    }
    dispose() {}
  }
  g.HtmlDocument = HtmlDocument;

  function __wrapHgEl(id) {
    if (id == null || id < 0) return null;
    return {
      select: function(sel) {
        var ids = __domCall(id, 'select', sel) || [];
        return ids.map(__wrapHgEl);
      },
      first: function(sel) { return __wrapHgEl(__domCall(id, 'selectFirst', sel)); },
      text: function() { return __domCall(id, 'text') || ''; },
      html: function() { return __domCall(id, 'html') || ''; },
      attr: function(name) {
        var v = __domCall(id, 'attr', name);
        return v === null || v === undefined ? null : v;
      }
    };
  }
  g.__wrapHgEl = __wrapHgEl;

  g.Convert = {
    encodeUtf8: function(str) { return __toArrayBuffer(__toBytes(str)); },
    decodeUtf8: function(val) { return __bytesToUtf8(val); },
    encodeGbk: function(str) {
      var b64 = __nativeCrypto(JSON.stringify({ op: 'gbkEncode', data: String(str || '') }));
      return __toArrayBuffer(__base64ToBytes(b64));
    },
    decodeGbk: function(val) {
      return __nativeCrypto(JSON.stringify({ op: 'gbkDecode', dataBase64: __bytesToBase64(val) }));
    },
    encodeBase64: function(val) { return __bytesToBase64(val); },
    decodeBase64: function(str) { return __toArrayBuffer(__base64ToBytes(str)); },
    hexEncode: function(val) { return __bytesToHex(val); },
    encodeHex: function(val) { return __bytesToHex(val); },
    decodeHex: function(str) { return __toArrayBuffer(__hexToBytes(str)); },
    md5: function(val) {
      var b64 = __nativeCrypto(JSON.stringify({ op: 'digest', alg: 'MD5', dataBase64: __bytesToBase64(val) }));
      return __toArrayBuffer(__base64ToBytes(b64));
    },
    sha1: function(val) {
      var b64 = __nativeCrypto(JSON.stringify({ op: 'digest', alg: 'SHA-1', dataBase64: __bytesToBase64(val) }));
      return __toArrayBuffer(__base64ToBytes(b64));
    },
    sha256: function(val) {
      var b64 = __nativeCrypto(JSON.stringify({ op: 'digest', alg: 'SHA-256', dataBase64: __bytesToBase64(val) }));
      return __toArrayBuffer(__base64ToBytes(b64));
    },
    sha512: function(val) {
      var b64 = __nativeCrypto(JSON.stringify({ op: 'digest', alg: 'SHA-512', dataBase64: __bytesToBase64(val) }));
      return __toArrayBuffer(__base64ToBytes(b64));
    },
    hmac: function(key, val, hash) {
      var b64 = __nativeCrypto(JSON.stringify({
        op: 'hmac',
        alg: String(hash || 'sha256'),
        keyBase64: __bytesToBase64(key),
        dataBase64: __bytesToBase64(val)
      }));
      return __toArrayBuffer(__base64ToBytes(b64));
    },
    hmacString: function(key, val, hash) {
      var b64 = __nativeCrypto(JSON.stringify({
        op: 'hmac',
        alg: String(hash || 'sha256'),
        keyBase64: __bytesToBase64(key),
        dataBase64: __bytesToBase64(val)
      }));
      return __bytesToHex(__base64ToBytes(b64));
    },
    decryptAesEcb: function(val, key) {
      var b64 = __nativeCrypto(JSON.stringify({
        op: 'aesDecrypt', mode: 'ecb', padding: 'nopadding',
        dataBase64: __bytesToBase64(val), keyBase64: __bytesToBase64(key)
      }));
      return __toArrayBuffer(__base64ToBytes(b64));
    },
    decryptAesCbc: function(val, key, iv) {
      var b64 = __nativeCrypto(JSON.stringify({
        op: 'aesDecrypt', mode: 'cbc', padding: 'nopadding',
        dataBase64: __bytesToBase64(val), keyBase64: __bytesToBase64(key), ivBase64: __bytesToBase64(iv)
      }));
      return __toArrayBuffer(__base64ToBytes(b64));
    },
    encryptAesEcb: function(val, key) {
      var b64 = __nativeCrypto(JSON.stringify({
        op: 'aesEncrypt', mode: 'ecb', padding: 'pkcs7',
        dataBase64: __bytesToBase64(val), keyBase64: __bytesToBase64(key)
      }));
      return __toArrayBuffer(__base64ToBytes(b64));
    },
    encryptAesCbc: function(val, key, iv) {
      var b64 = __nativeCrypto(JSON.stringify({
        op: 'aesEncrypt', mode: 'cbc', padding: 'pkcs7',
        dataBase64: __bytesToBase64(val), keyBase64: __bytesToBase64(key), ivBase64: __bytesToBase64(iv)
      }));
      return __toArrayBuffer(__base64ToBytes(b64));
    }
  };

  g.createUuid = function() {
    return __nativeCrypto(JSON.stringify({ op: 'uuid' }));
  };
  g.randomInt = function(min, max) {
    return Math.floor(Math.random() * (max - min + 1)) + min;
  };
  g.randomDouble = function(min, max) {
    return Math.random() * (max - min) + min;
  };
  if (!g.localStorage) {
    g.localStorage = {
      getItem: function(k) {
        var v = __storageOp(JSON.stringify({ op: 'get', ns: 'localStorage', key: String(k) }));
        return v === '' ? null : v;
      },
      setItem: function(k, v) {
        __storageOp(JSON.stringify({ op: 'set', ns: 'localStorage', key: String(k), value: String(v) }));
      },
      removeItem: function(k) {
        __storageOp(JSON.stringify({ op: 'delete', ns: 'localStorage', key: String(k) }));
      },
      clear: function() {}
    };
  }
})(globalThis);
"""

    const val VENERA_PRELUDE: String = """
(function(g) {
  function Cookie(opts) {
    opts = opts || {};
    this.name = opts.name;
    this.value = opts.value;
    this.domain = opts.domain;
  }
  class Comic {
    constructor(opts) {
      opts = opts || {};
      Object.assign(this, opts);
      if (opts.subTitle && !opts.subtitle) this.subtitle = opts.subTitle;
    }
  }
  class ComicDetails {
    constructor(opts) {
      opts = opts || {};
      Object.assign(this, opts);
      if (opts.subTitle && !opts.subtitle) this.subtitle = opts.subTitle;
    }
  }
  class Comment {
    constructor(opts) { Object.assign(this, opts || {}); }
  }
  class ImageLoadingConfig {
    constructor(opts) { Object.assign(this, opts || {}); }
  }
  class ComicSource {
    constructor() {
      this.name = '';
      this.key = '';
      this.version = '1.0.0';
      this.minAppVersion = '1.0.0';
      this.url = '';
      this.isLogged = false;
    }
    loadSetting(k) {
      var raw = __storageOp(JSON.stringify({ op: 'get', ns: 'vn_' + this.key, key: 'setting:' + k }));
      if (raw !== null && raw !== '') {
        try { return JSON.parse(raw); } catch (e) { return raw; }
      }
      return this.settings && this.settings[k] ? this.settings[k].default : undefined;
    }
    saveSetting(k, v) {
      __storageOp(JSON.stringify({ op: 'set', ns: 'vn_' + this.key, key: 'setting:' + k, value: JSON.stringify(v) }));
    }
    loadData(k) {
      var raw = __storageOp(JSON.stringify({ op: 'get', ns: 'vn_' + this.key, key: 'data:' + k }));
      if (raw === null || raw === '') return null;
      try { return JSON.parse(raw); } catch (e) { return raw; }
    }
    saveData(k, v) {
      __storageOp(JSON.stringify({ op: 'set', ns: 'vn_' + this.key, key: 'data:' + k, value: JSON.stringify(v) }));
    }
    deleteData(k) {
      __storageOp(JSON.stringify({ op: 'delete', ns: 'vn_' + this.key, key: 'data:' + k }));
    }
    translate(s) { return s; }
  }

  var Network = {
    sendRequest: async function(method, url, headers, data) {
      var reqHeaders = Object.assign({
        'User-Agent': 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36'
      }, headers || {});
      delete reqHeaders['cache-time'];
      delete reqHeaders['prevent-parallel'];
      var bodyB64 = null;
      if (data !== undefined && data !== null && method !== 'GET' && method !== 'HEAD') {
        if (typeof data === 'string') {
          bodyB64 = __bytesToBase64(data);
        } else if (data instanceof Uint8Array || data instanceof ArrayBuffer) {
          bodyB64 = __bytesToBase64(data);
        } else {
          bodyB64 = __bytesToBase64(JSON.stringify(data));
          if (!reqHeaders['Content-Type'] && !reqHeaders['content-type']) {
            reqHeaders['Content-Type'] = 'application/json';
          }
        }
      }
      var rawRes = await __nativeHttp(JSON.stringify({
        method: String(method || 'GET').toUpperCase(),
        url: String(url || ''),
        headers: reqHeaders,
        bodyBase64: bodyB64,
        binary: false,
        timeoutMs: 20000
      }));
      var parsed = JSON.parse(rawRes);
      if (parsed.error) throw new Error(parsed.error);
      return { status: parsed.status, headers: parsed.headers || {}, body: parsed.body || '' };
    },
    fetchBytes: async function(method, url, headers, data) {
      var reqHeaders = Object.assign({
        'User-Agent': 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36'
      }, headers || {});
      var bodyB64 = (data !== undefined && data !== null) ? __bytesToBase64(data) : null;
      var rawRes = await __nativeHttp(JSON.stringify({
        method: String(method || 'GET').toUpperCase(),
        url: String(url || ''),
        headers: reqHeaders,
        bodyBase64: bodyB64,
        binary: true,
        timeoutMs: 20000
      }));
      var parsed = JSON.parse(rawRes);
      if (parsed.error) throw new Error(parsed.error);
      return {
        status: parsed.status,
        headers: parsed.headers || {},
        body: __toArrayBuffer(__base64ToBytes(parsed.bodyBase64 || ''))
      };
    },
    get: function(url, headers) { return this.sendRequest('GET', url, headers, null); },
    post: function(url, headers, data) { return this.sendRequest('POST', url, headers, data); },
    put: function(url, headers, data) { return this.sendRequest('PUT', url, headers, data); },
    patch: function(url, headers, data) { return this.sendRequest('PATCH', url, headers, data); },
    delete: function(url, headers) { return this.sendRequest('DELETE', url, headers, null); },
    setCookies: function(url, cookies) {
      __cookieOp(JSON.stringify({ op: 'set', url: String(url || ''), cookies: cookies || [] }));
    },
    getCookies: function(url) {
      var raw = __cookieOp(JSON.stringify({ op: 'get', url: String(url || '') }));
      var arr = JSON.parse(raw || '[]');
      return arr.map(function(c) { return new Cookie(c); });
    },
    deleteCookies: function(url) {
      __cookieOp(JSON.stringify({ op: 'delete', url: String(url || '') }));
    }
  };

  g.Cookie = Cookie;
  g.Comic = Comic;
  g.ComicDetails = ComicDetails;
  g.Comment = Comment;
  g.ImageLoadingConfig = ImageLoadingConfig;
  g.ComicSource = ComicSource;
  g.Network = Network;
  g.APP = { version: '1.19.0', locale: 'zh_CN', platform: 'android' };
  g.UI = {
    showMessage: function() {},
    showLoading: function() {},
    cancelLoading: function() {},
    showDialog: function() {},
    showInputDialog: async function() { return null; },
    showSelectDialog: async function() { return null; },
    launchUrl: function() {}
  };
  g.compute = async function(script) {
    var args = Array.prototype.slice.call(arguments, 1);
    var fn = typeof script === 'function' ? script : eval('(' + String(script) + ')');
    if (typeof fn !== 'function') {
      throw new Error('compute() did not evaluate to a function');
    }
    return await fn.apply(null, args);
  };
  g.fetch = async function(url, options) {
    options = options || {};
    var res = await Network.fetchBytes(options.method || 'GET', url, options.headers || {}, options.body || null);
    return {
      ok: res.status >= 200 && res.status < 300,
      status: res.status,
      statusText: '',
      headers: res.headers,
      arrayBuffer: async function() { return res.body; },
      text: async function() { return __bytesToUtf8(res.body); },
      json: async function() { return JSON.parse(__bytesToUtf8(res.body)); }
    };
  };

  g.__runVeneraAction = async function(source, action, params) {
    params = params || {};
    if (typeof source.init === 'function') {
      try { await source.init(); } catch (e) {}
    }

    function toEntries(obj) {
      if (!obj) return [];
      if (obj instanceof Map) return Array.from(obj.entries());
      if (typeof obj === 'object') return Object.entries(obj);
      return [];
    }

    function sniffImageMime(bytes) {
      if (!bytes || bytes.length < 4) return 'image/jpeg';
      if (bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4E && bytes[3] === 0x47) return 'image/png';
      if (bytes[0] === 0x47 && bytes[1] === 0x49 && bytes[2] === 0x46) return 'image/gif';
      if (bytes.length >= 12 && bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 &&
          bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50) return 'image/webp';
      return 'image/jpeg';
    }

    function defaultSourceHeaders() {
      var h = {};
      if (source.userAgent) h['User-Agent'] = String(source.userAgent);
      if (source.baseUrl) h['Referer'] = String(source.baseUrl).replace(/\/?$/, '/');
      if (source.headers && typeof source.headers === 'object') {
        var keys = Object.keys(source.headers);
        for (var i = 0; i < keys.length; i++) {
          var k = keys[i];
          if (source.headers[k] != null) h[k] = String(source.headers[k]);
        }
      }
      return h;
    }

    var coverHeaders = {};
    function normComic(raw) {
      if (!raw) return null;
      var coverRaw = raw.cover ? String(raw.cover) : '';
      if (coverRaw.indexOf('//') === 0) coverRaw = 'https:' + coverRaw;
      var h = defaultSourceHeaders();
      if (coverRaw && Object.keys(h).length > 0) {
        coverHeaders[coverRaw] = h;
      }
      return {
        id: String(raw.id == null ? '' : raw.id),
        title: String(raw.title == null ? '' : raw.title).trim(),
        subtitle: String(raw.subtitle != null ? raw.subtitle : (raw.subTitle || '')).trim(),
        description: String(raw.description == null ? '' : raw.description).trim(),
        tags: Array.isArray(raw.tags) ? raw.tags.map(String) : [],
        cover: coverRaw,
        rawCover: coverRaw
      };
    }

    if (action === 'explore') {
      var exploreList = Array.isArray(source.explore) ? source.explore : [];
      var tabs = exploreList.map(function(e, idx) {
        return { id: String(idx), label: String(e.title || ('探索 ' + (idx + 1))), type: e.type || 'multiPageComicList' };
      });
      var tabIdx = Math.max(0, Math.min(exploreList.length - 1, Number(params.tabIndex || 0)));
      var tab = exploreList[tabIdx];
      var items = [];
      var maxPage = 1;
      if (tab && (typeof tab.load === 'function' || typeof tab.loadNext === 'function')) {
        var page = Number(params.page || 1);
        var res = typeof tab.load === 'function'
          ? await tab.load(page)
          : await tab.loadNext(null);
        if (Array.isArray(res)) {
          for (var i = 0; i < res.length; i++) {
            var part = res[i];
            if (part && Array.isArray(part.comics)) {
              for (var j = 0; j < part.comics.length; j++) {
                var nc = normComic(part.comics[j]);
                if (nc && nc.id) items.push(nc);
              }
            }
          }
        } else if (res && typeof res === 'object') {
          if (Array.isArray(res.comics)) {
            for (var k = 0; k < res.comics.length; k++) {
              var nc2 = normComic(res.comics[k]);
              if (nc2 && nc2.id) items.push(nc2);
            }
            maxPage = Number(res.maxPage || 1);
          } else {
            var partEntries = toEntries(res);
            for (var v = 0; v < partEntries.length; v++) {
              var list = partEntries[v][1];
              if (Array.isArray(list)) {
                for (var m = 0; m < list.length; m++) {
                  var nc3 = normComic(list[m]);
                  if (nc3 && nc3.id) items.push(nc3);
                }
              }
            }
          }
        }
      }
      return {
        name: source.name || '',
        tabs: tabs,
        sectionTitle: (tab && tab.title) ? tab.title : (source.name || '漫画探索'),
        items: items,
        coverHeaders: coverHeaders,
        maxPage: maxPage
      };
    }

    if (action === 'search') {
      if (!source.search || (typeof source.search.load !== 'function' && typeof source.search.loadNext !== 'function')) {
        return { items: [], maxPage: 1, unsupported: true };
      }
      var sPage = Number(params.page || 1);
      var opts = Array.isArray(params.options)
        ? params.options
        : (source.search.optionList || []).map(function(opt) {
            if (opt && opt.default != null) return String(opt.default);
            var first = (opt && opt.options && opt.options[0]) ? opt.options[0] : '';
            return String(first).split('-')[0];
          });
      async function runOneSearch(q) {
        var r = typeof source.search.load === 'function'
          ? await source.search.load(q, opts.slice(), sPage)
          : await source.search.loadNext(q, opts.slice(), null);
        var rawList = Array.isArray(r) ? r : (r && Array.isArray(r.comics) ? r.comics : []);
        return {
          items: rawList.map(normComic).filter(function(c) { return c && c.id; }),
          maxPage: Number((r && r.maxPage) || 1)
        };
      }
      var primaryQ = String(params.query || '').trim();
      var altQ = String(params.altQuery || '').trim();
      var outSearch = await runOneSearch(primaryQ);
      if (outSearch.items.length === 0 && altQ && altQ !== primaryQ) {
        try {
          var altOut = await runOneSearch(altQ);
          if (altOut.items.length > 0) outSearch = altOut;
        } catch (e) {}
      }
      return { items: outSearch.items, coverHeaders: coverHeaders, maxPage: outSearch.maxPage };
    }

    if (action === 'detail') {
      if (!source.comic || typeof source.comic.loadInfo !== 'function') {
        throw new Error('该漫画源未实现 comic.loadInfo');
      }
      var detail = await source.comic.loadInfo(String(params.id || ''));
      var flatTags = [];
      if (detail && detail.tags) {
        if (Array.isArray(detail.tags)) {
          flatTags = detail.tags.map(String);
        } else if (typeof detail.tags === 'object') {
          var tEntries = toEntries(detail.tags);
          for (var ti = 0; ti < tEntries.length; ti++) {
            var tv = tEntries[ti][1];
            if (Array.isArray(tv)) flatTags = flatTags.concat(tv.map(String));
          }
        }
      }
      var groups = [];
      var ch = detail ? detail.chapters : null;
      if (ch == null) {
        groups.push({ id: 'oneshot', label: '全一册', chapters: [{ id: '', title: '开始阅读' }] });
      } else if (typeof ch === 'object') {
        var entries = toEntries(ch);
        var isGrouped = entries.length > 0 && entries[0][1] !== null && typeof entries[0][1] === 'object';
        if (isGrouped) {
          for (var gi = 0; gi < entries.length; gi++) {
            var gName = String(entries[gi][0]);
            var gMap = entries[gi][1];
            if (!gMap || typeof gMap !== 'object') continue;
            var gEntries = toEntries(gMap);
            groups.push({
              id: gName,
              label: gName,
              chapters: gEntries.map(function(pair) {
                return { id: String(pair[0]), title: String(pair[1]) };
              })
            });
          }
        } else {
          groups.push({
            id: 'default',
            label: '章节目录',
            chapters: entries.map(function(pair) {
              return { id: String(pair[0]), title: String(pair[1]) };
            })
          });
        }
      }
      var dCover = (detail && detail.cover) ? String(detail.cover) : '';
      if (dCover.indexOf('//') === 0) dCover = 'https:' + dCover;
      var dHeaders = defaultSourceHeaders();
      if (dCover && Object.keys(dHeaders).length > 0) {
        coverHeaders[dCover] = dHeaders;
      }
      return {
        title: String((detail && detail.title) || ''),
        subtitle: String((detail && (detail.subtitle != null ? detail.subtitle : detail.subTitle)) || ''),
        description: String((detail && detail.description) || ''),
        updateTime: String((detail && detail.updateTime) || ''),
        cover: dCover,
        coverHeaders: coverHeaders,
        tags: flatTags,
        groups: groups
      };
    }

    if (action === 'chapter') {
      if (!source.comic || typeof source.comic.loadEp !== 'function') {
        throw new Error('该漫画源未实现 comic.loadEp');
      }
      var comicId = String(params.comicId || '');
      var epId = (params.epId === '' || params.epId === undefined) ? null : String(params.epId);
      var epRes = await source.comic.loadEp(comicId, epId);
      var rawImages = (epRes && Array.isArray(epRes.images)) ? epRes.images : [];
      var fallbackHeaders = defaultSourceHeaders();
      var hasOnImageLoad = typeof source.comic.onImageLoad === 'function';
      if (hasOnImageLoad) {
        // Defer per-page onImageLoad / onResponse (DRM decryption & header rotation)
        // to lazy viewport-driven `image` calls so chapters open immediately.
        var tokens = [];
        for (var ii = 0; ii < rawImages.length; ii++) {
          var rawImg = String(rawImages[ii] || '');
          if (rawImg) tokens.push(rawImg);
        }
        return { images: tokens, lazyOnImageLoad: true };
      }
      var images = [];
      var imageHeaders = {};
      for (var ri = 0; ri < rawImages.length; ri++) {
        var u = String(rawImages[ri] || '');
        if (!u) continue;
        if (u.indexOf('//') === 0) u = 'https:' + u;
        images.push(u);
        if (Object.keys(fallbackHeaders).length > 0) {
          imageHeaders[u] = fallbackHeaders;
        }
      }
      return { images: images, imageHeaders: imageHeaders, lazyOnImageLoad: false };
    }

    if (action === 'image') {
      var rawPage = String(params.rawUrl || '');
      var imgComicId = String(params.comicId || '');
      var imgEpId = (params.epId === '' || params.epId === undefined) ? null : String(params.epId);
      if (!rawPage) throw new Error('图片地址为空');

      var fallbackHdrs = defaultSourceHeaders();
      function mergeHdrs(h) {
        var out = Object.assign({}, fallbackHdrs);
        if (h && typeof h === 'object') {
          var ks = Object.keys(h);
          for (var i = 0; i < ks.length; i++) {
            var k = ks[i];
            if (h[k] != null) out[k] = String(h[k]);
          }
        }
        return out;
      }

      var cfg = (source.comic && typeof source.comic.onImageLoad === 'function')
        ? await source.comic.onImageLoad(rawPage, imgComicId, imgEpId)
        : { url: rawPage };
      if (!cfg || typeof cfg !== 'object') cfg = { url: rawPage };

      var needsJsFetch = typeof cfg.onResponse === 'function' || typeof cfg.onLoadFailed === 'function';
      if (!needsJsFetch) {
        var directUrl = String(cfg.url || rawPage);
        if (directUrl.indexOf('//') === 0) directUrl = 'https:' + directUrl;
        return { url: directUrl, headers: mergeHdrs(cfg.headers) };
      }

      var currentCfg = cfg;
      var lastErr = null;
      for (var attempt = 0; attempt < 4 && currentCfg; attempt++) {
        var targetUrl = String(currentCfg.url || rawPage);
        if (targetUrl.indexOf('//') === 0) targetUrl = 'https:' + targetUrl;
        var reqHdrs = mergeHdrs(currentCfg.headers);
        try {
          var binRes = await Network.fetchBytes(currentCfg.method || 'GET', targetUrl, reqHdrs);
          if (binRes.status < 200 || binRes.status >= 300 || !binRes.body) {
            throw new Error('HTTP ' + binRes.status);
          }
          var outBuf = typeof currentCfg.onResponse === 'function'
            ? await currentCfg.onResponse(binRes.body)
            : binRes.body;
          var outBytes = __toBytes(outBuf || binRes.body);
          if (outBytes.length < 32) {
            throw new Error('图片内容为空');
          }
          var mime = sniffImageMime(outBytes);
          return { dataUri: 'data:' + mime + ';base64,' + __bytesToBase64(outBytes) };
        } catch (err) {
          lastErr = err;
          if (typeof currentCfg.onLoadFailed === 'function') {
            try {
              currentCfg = await currentCfg.onLoadFailed();
            } catch (e2) {
              currentCfg = null;
            }
          } else {
            currentCfg = null;
          }
        }
      }
      throw new Error((lastErr && lastErr.message) ? String(lastErr.message) : '漫画图页解析失败');
    }

    throw new Error('未知 Venera 动作: ' + action);
  };
})(globalThis);
"""

    const val HPP_PRELUDE: String = """
(function(g) {
  class PluginError extends Error {
    constructor(code, message, extra) {
      super(message || code);
      this.name = 'PluginError';
      this.code = code || 'PLUGIN_ERROR';
      this.extra = extra;
    }
  }
  g.PluginError = PluginError;

  g.__createHgHost = function(pluginId, defaultHeaders) {
    defaultHeaders = defaultHeaders || {};
    var ns = 'hpp_' + String(pluginId || 'default');
    return {
      PluginError: PluginError,
      endpoint: { current: null },
      settings: { get: function() { return undefined; } },
      storage: {
        get: async function(key) {
          var raw = __storageOp(JSON.stringify({ op: 'get', ns: ns, key: String(key) }));
          if (raw === null || raw === '') return null;
          try {
            var entry = JSON.parse(raw);
            if (entry && entry.expiresAt && Date.now() > entry.expiresAt) {
              __storageOp(JSON.stringify({ op: 'delete', ns: ns, key: String(key) }));
              return null;
            }
            return entry ? entry.value : null;
          } catch (e) { return raw; }
        },
        set: async function(key, value, opts) {
          opts = opts || {};
          var ttlSec = Number(opts.ttlSec);
          var expiresAt = (isFinite(ttlSec) && ttlSec > 0) ? (Date.now() + ttlSec * 1000) : 0;
          __storageOp(JSON.stringify({
            op: 'set', ns: ns, key: String(key),
            value: JSON.stringify({ value: value, expiresAt: expiresAt })
          }));
        },
        delete: async function(key) {
          __storageOp(JSON.stringify({ op: 'delete', ns: ns, key: String(key) }));
        }
      },
      cookies: {
        set: async function(arg) {
          if (!arg || !arg.url || !arg.cookie || !arg.cookie.name) return;
          __cookieOp(JSON.stringify({ op: 'set', url: String(arg.url), cookies: [arg.cookie] }));
        },
        get: async function(arg) {
          if (!arg || !arg.url) return [];
          var raw = __cookieOp(JSON.stringify({ op: 'get', url: String(arg.url) }));
          return JSON.parse(raw || '[]');
        }
      },
      codec: {
        base64Decode: function(str) { return __base64ToBytes(str); },
        base64Encode: function(bytes) { return __bytesToBase64(bytes); },
        utf8Decode: function(bytes) { return __bytesToUtf8(bytes); },
        utf8Encode: function(str) { return __toBytes(str); },
        hexEncode: function(bytes) { return __bytesToHex(bytes); },
        hexDecode: function(hex) { return __hexToBytes(hex); }
      },
      crypto: {
        digest: function(alg, data) {
          var b64 = __nativeCrypto(JSON.stringify({
            op: 'digest', alg: String(alg || 'SHA-256'), dataBase64: __bytesToBase64(data)
          }));
          return __base64ToBytes(b64);
        },
        randomUUID: function() { return __nativeCrypto(JSON.stringify({ op: 'uuid' })); },
        aesDecrypt: function(opts, ciphertext) {
          opts = opts || {};
          var b64 = __nativeCrypto(JSON.stringify({
            op: 'aesDecrypt',
            mode: String(opts.mode || 'cbc'),
            padding: String(opts.padding || 'pkcs7'),
            dataBase64: __bytesToBase64(ciphertext),
            keyBase64: __bytesToBase64(opts.key),
            ivBase64: opts.iv ? __bytesToBase64(opts.iv) : ''
          }));
          return __base64ToBytes(b64);
        }
      },
      html: {
        parse: function(html) {
          var id = Number(__domParse(String(html || '')));
          return __wrapHgEl(id);
        }
      },
      http: {
        fetch: async function(req) {
          req = req || {};
          var url = String(req.url || '');
          var method = String(req.method || 'GET').toUpperCase();
          var timeoutMs = Number(req.timeoutMs || 18000);
          var headers = Object.assign({
            'User-Agent': 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36'
          }, defaultHeaders, req.headers || {});
          var bodyB64 = null;
          if (req.body !== undefined && req.body !== null && method !== 'GET' && method !== 'HEAD') {
            if (typeof req.body === 'string' || req.body instanceof Uint8Array) {
              bodyB64 = __bytesToBase64(req.body);
            } else if (req.bodyType === 'form' || String(headers['Content-Type'] || headers['content-type'] || '').indexOf('x-www-form-urlencoded') >= 0) {
              bodyB64 = __bytesToBase64(new URLSearchParams(req.body).toString());
              if (!headers['Content-Type'] && !headers['content-type']) {
                headers['Content-Type'] = 'application/x-www-form-urlencoded';
              }
            } else {
              bodyB64 = __bytesToBase64(JSON.stringify(req.body));
              if (!headers['Content-Type'] && !headers['content-type']) {
                headers['Content-Type'] = 'application/json';
              }
            }
          }
          var rt = String(req.responseType || 'text').toLowerCase();
          var isBin = (rt === 'bytes' || rt === 'arraybuffer');
          var rawRes = await __nativeHttp(JSON.stringify({
            method: method,
            url: url,
            headers: headers,
            bodyBase64: bodyB64,
            binary: isBin,
            timeoutMs: timeoutMs
          }));
          var parsed = JSON.parse(rawRes);
          if (parsed.error) throw new PluginError('NETWORK_ERROR', '上游网络请求失败: ' + parsed.error);
          var outData;
          if (rt === 'json') {
            try { outData = JSON.parse(parsed.body || ''); } catch (e) { outData = parsed.body || ''; }
          } else if (isBin) {
            outData = __base64ToBytes(parsed.bodyBase64 || '');
          } else {
            outData = parsed.body || '';
          }
          return {
            ok: parsed.status >= 200 && parsed.status < 300,
            status: parsed.status,
            url: parsed.url || url,
            headers: parsed.headers || {},
            data: outData
          };
        }
      }
    };
  };

  g.__runHppAction = async function(loaded, pluginId, extraHeaders, action, params) {
    params = params || {};
    var meta = (loaded && loaded.meta) ? loaded.meta : {};
    var mergedHeaders = Object.assign({}, meta.defaultHeaders || {}, extraHeaders || {});
    var hg = g.__createHgHost(meta.id || pluginId || 'hpp', mergedHeaders);
    var instance = loaded.factory(hg);
    var ctx = { signal: { aborted: false } };

    function decorate(items) {
      if (!Array.isArray(items)) return [];
      return items.map(function(it) {
        var c = it && it.cover ? String(it.cover) : '';
        return Object.assign({}, it, { rawCover: c, cover: c });
      });
    }

    if (action === 'home') {
      var categories = [];
      if (instance.catalog && typeof instance.catalog.getCategories === 'function') {
        try { categories = (await instance.catalog.getCategories(ctx)) || []; } catch (e) { categories = []; }
      }
      var items = [];
      var sectionTitle = '最新发布';
      var next = null;

      if (params.categoryId && instance.catalog && typeof instance.catalog.list === 'function') {
        var cat = await instance.catalog.list({ categoryId: params.categoryId, cursor: params.cursor || null }, ctx);
        items = (cat && cat.items) || [];
        next = (cat && cat.next != null) ? cat.next : null;
        for (var ci = 0; ci < categories.length; ci++) {
          if (String(categories[ci].id) === String(params.categoryId) && categories[ci].label) {
            sectionTitle = categories[ci].label;
            break;
          }
        }
      } else if (instance.home && typeof instance.home.getSections === 'function') {
        var homeRes = await instance.home.getSections(params, ctx);
        var sections = (homeRes && homeRes.items) || [];
        for (var si = 0; si < sections.length; si++) {
          var sec = sections[si];
          if (sec && Array.isArray(sec.items) && sec.items.length) {
            if (!items.length && sec.title) sectionTitle = sec.title;
            items = items.concat(sec.items);
          }
        }
        next = (homeRes && homeRes.next != null) ? homeRes.next : null;
      }

      if (!items.length && instance.catalog && typeof instance.catalog.list === 'function') {
        var firstCatId = params.categoryId || (categories[0] ? categories[0].id : '0');
        var cat2 = await instance.catalog.list({ categoryId: firstCatId, cursor: params.cursor || null }, ctx);
        items = (cat2 && cat2.items) || [];
        next = (cat2 && cat2.next != null) ? cat2.next : null;
        if (categories[0] && categories[0].label) sectionTitle = categories[0].label;
      }

      return { meta: meta, categories: categories, sectionTitle: sectionTitle, items: decorate(items), next: next };
    }

    if (action === 'search') {
      if (!instance.search || typeof instance.search.search !== 'function') {
        return { items: [], next: null, unsupported: true };
      }
      var sRes = await instance.search.search({ query: params.query || '', cursor: params.cursor || null }, ctx);
      return { items: decorate((sRes && sRes.items) || []), next: (sRes && sRes.next != null) ? sRes.next : null };
    }

    if (action === 'detail') {
      if (!instance.media || typeof instance.media.getDetail !== 'function') {
        throw new PluginError('UNSUPPORTED', '该插件未实现详情接口');
      }
      var detail = await instance.media.getDetail({ id: params.id }, ctx);
      var cov = (detail && detail.cover) ? String(detail.cover) : '';
      return Object.assign({}, detail, { rawCover: cov, cover: cov });
    }

    if (action === 'playback') {
      if (!instance.media || typeof instance.media.resolvePlayback !== 'function') {
        throw new PluginError('UNSUPPORTED', '该插件未实现播放解析接口');
      }
      var pb = await instance.media.resolvePlayback({ episodeId: params.episodeId, mediaId: params.mediaId }, ctx);
      var streams = ((pb && pb.streams) || []).map(function(s) {
        var sh = Object.assign({}, mergedHeaders, (s && s.headers) || {});
        var u = String((s && s.url) || '');
        return Object.assign({}, s, { headers: sh, rawUrl: u, playUrl: u });
      });
      return Object.assign({}, pb, { streams: streams });
    }

    throw new PluginError('INVALID_ACTION', '未知动作: ' + action);
  };
})(globalThis);
"""

    const val LEGADO_PRELUDE: String = """
(function(g) {
  g.java = {
    ajax: function(url) {
      var raw = __nativeHttpSync(JSON.stringify({ method: 'GET', url: String(url || ''), headers: {}, timeoutMs: 15000 }));
      var parsed = JSON.parse(raw);
      return parsed.body || '';
    },
    get: function(url, headers) {
      var raw = __nativeHttpSync(JSON.stringify({ method: 'GET', url: String(url || ''), headers: headers || {}, timeoutMs: 15000 }));
      var parsed = JSON.parse(raw);
      return { body: function() { return parsed.body || ''; }, statusCode: parsed.status || 0 };
    },
    post: function(url, body, headers) {
      var raw = __nativeHttpSync(JSON.stringify({
        method: 'POST', url: String(url || ''), headers: headers || {},
        bodyBase64: __bytesToBase64(body == null ? '' : String(body)), timeoutMs: 15000
      }));
      var parsed = JSON.parse(raw);
      return { body: function() { return parsed.body || ''; }, statusCode: parsed.status || 0 };
    },
    base64Encode: function(s) { return __bytesToBase64(String(s || '')); },
    base64Decode: function(s) { return __bytesToUtf8(__base64ToBytes(String(s || ''))); },
    md5Encode: function(s) {
      var b64 = __nativeCrypto(JSON.stringify({ op: 'digest', alg: 'MD5', dataBase64: __bytesToBase64(String(s || '')) }));
      return __bytesToHex(__base64ToBytes(b64));
    },
    md5Encode16: function(s) { return this.md5Encode(s).slice(8, 24); },
    encodeURI: function(s) { return encodeURIComponent(String(s || '')); },
    hexDecodeToString: function(hex) { return __bytesToUtf8(__hexToBytes(String(hex || ''))); }
  };
})(globalThis);
"""
}
