/**
 * Unified Node.js execution runtimes for Web Preview:
 * 1. Venera / Venera-Next JS ComicSource runtime (`/api/venera/run`)
 * 2. Legado JSON BookSource rule + JS runtime (`/api/legado/run`)
 * 3. Wenku8 XML relay proxy runtime (`/api/wenku8/run`)
 *
 * Zero external npm dependencies (uses Node.js built-ins + shared HTML5 DOM engine).
 */

import crypto from 'node:crypto';
import vm from 'node:vm';

const veneraScriptCache = new Map();
const veneraDataStore = new Map(); // sourceKey -> Map

function toBuffer(input) {
  if (Buffer.isBuffer(input)) return input;
  if (input instanceof Uint8Array) return Buffer.from(input.buffer, input.byteOffset, input.byteLength);
  if (input instanceof ArrayBuffer) return Buffer.from(input);
  return Buffer.from(String(input ?? ''), 'utf8');
}

function toArrayBuffer(buf) {
  const b = toBuffer(buf);
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength);
}

function decodeTextWithCharset(buffer, charsetHint = '') {
  const hint = String(charsetHint || '').toLowerCase();
  if (hint.includes('gbk') || hint.includes('gb2312') || hint.includes('gb18030')) {
    try {
      return new TextDecoder('gb18030').decode(buffer);
    } catch {
      return buffer.toString('utf8');
    }
  }
  const utf8 = buffer.toString('utf8');
  // Auto-detect GBK HTML pages if charset meta specifies gb2312/gbk or high replacement chars
  const head = utf8.slice(0, 1200).toLowerCase();
  if (
    head.includes('charset=gbk') ||
    head.includes('charset="gbk"') ||
    head.includes('charset=gb2312') ||
    head.includes('charset="gb2312"') ||
    head.includes('charset=gb18030')
  ) {
    try {
      return new TextDecoder('gb18030').decode(buffer);
    } catch {
      return utf8;
    }
  }
  return utf8;
}

// ============================================================================
// 1. VENERA / VENERA-NEXT JS COMICSOURCE RUNTIME
// ============================================================================

async function resolveVeneraScript({ script, remoteScriptUrl }) {
  if (script && String(script).trim().length > 20) return String(script);
  if (!remoteScriptUrl) throw new Error('漫画源缺少本地脚本或远程脚本 URL');
  const cached = veneraScriptCache.get(remoteScriptUrl);
  if (cached && Date.now() - cached.at < 10 * 60 * 1000) return cached.script;
  const res = await fetch(remoteScriptUrl, {
    headers: { 'User-Agent': 'OmniArchive-Venera/0.1' },
  });
  if (!res.ok) throw new Error(`拉取漫画源脚本失败（HTTP ${res.status}）`);
  const text = await res.text();
  veneraScriptCache.set(remoteScriptUrl, { script: text, at: Date.now() });
  return text;
}

function createVeneraHtmlClasses(parseHtmlTree, queryAll) {
  function wrapVeneraEl(node) {
    if (!node) return null;
    return {
      get text() {
        return node.innerText();
      },
      get attributes() {
        return { ...node.attrs };
      },
      get innerHTML() {
        return node.innerHtml();
      },
      get outerHTML() {
        return node.innerHtml();
      },
      get localName() {
        return node.tag;
      },
      get id() {
        return node.attrs.id ?? null;
      },
      get classNames() {
        return node.classList;
      },
      get parent() {
        return node.parent && node.parent.tag !== '#root' ? wrapVeneraEl(node.parent) : null;
      },
      get children() {
        return node.children.filter((c) => c.tag !== '#text').map(wrapVeneraEl);
      },
      get nodes() {
        return node.children.map((c) => ({
          get text() {
            return c.innerText();
          },
          get type() {
            return c.tag === '#text' ? 'text' : 'element';
          },
          toElement() {
            return c.tag === '#text' ? null : wrapVeneraEl(c);
          },
        }));
      },
      get previousElementSibling() {
        const siblings = (node.parent?.children || []).filter((c) => c.tag !== '#text');
        const idx = siblings.indexOf(node);
        return idx > 0 ? wrapVeneraEl(siblings[idx - 1]) : null;
      },
      get nextElementSibling() {
        const siblings = (node.parent?.children || []).filter((c) => c.tag !== '#text');
        const idx = siblings.indexOf(node);
        return idx >= 0 && idx < siblings.length - 1 ? wrapVeneraEl(siblings[idx + 1]) : null;
      },
      querySelector(sel) {
        const list = queryAll(node, sel);
        return list.length ? wrapVeneraEl(list[0]) : null;
      },
      querySelectorAll(sel) {
        return queryAll(node, sel).map(wrapVeneraEl);
      },
      getElementById(id) {
        const list = queryAll(node, `#${id}`);
        return list.length ? wrapVeneraEl(list[0]) : null;
      },
      getElementsByClassName(cls) {
        return queryAll(node, `.${cls}`).map(wrapVeneraEl);
      },
      getElementsByTagName(tag) {
        return queryAll(node, tag).map(wrapVeneraEl);
      },
    };
  }

  class HtmlDocument {
    constructor(html) {
      this._root = parseHtmlTree(String(html || ''));
    }
    querySelector(sel) {
      const list = queryAll(this._root, sel);
      return list.length ? wrapVeneraEl(list[0]) : null;
    }
    querySelectorAll(sel) {
      return queryAll(this._root, sel).map(wrapVeneraEl);
    }
    getElementById(id) {
      const list = queryAll(this._root, `#${id}`);
      return list.length ? wrapVeneraEl(list[0]) : null;
    }
    getElementsByClassName(cls) {
      return queryAll(this._root, `.${cls}`).map(wrapVeneraEl);
    }
    getElementsByTagName(tag) {
      return queryAll(this._root, tag).map(wrapVeneraEl);
    }
    dispose() {}
  }

  return { HtmlDocument };
}

function compileVeneraPlugin(scriptText, helpers) {
  const { parseHtmlTree, queryAll, getCookieHeader, saveSetCookies, cookieJar } = helpers;
  const { HtmlDocument } = createVeneraHtmlClasses(parseHtmlTree, queryAll);

  const Convert = {
    encodeUtf8: (str) => toArrayBuffer(Buffer.from(String(str ?? ''), 'utf8')),
    decodeUtf8: (val) => toBuffer(val).toString('utf8'),
    encodeGbk: (str) => toArrayBuffer(Buffer.from(String(str ?? ''), 'utf8')),
    decodeGbk: (val) => decodeTextWithCharset(toBuffer(val), 'gb18030'),
    encodeBase64: (val) => toBuffer(val).toString('base64'),
    decodeBase64: (str) => toArrayBuffer(Buffer.from(String(str || ''), 'base64')),
    hexEncode: (val) => toBuffer(val).toString('hex'),
    encodeHex: (val) => toBuffer(val).toString('hex'),
    decodeHex: (str) => toArrayBuffer(Buffer.from(String(str || ''), 'hex')),
    md5: (val) => toArrayBuffer(crypto.createHash('md5').update(toBuffer(val)).digest()),
    sha1: (val) => toArrayBuffer(crypto.createHash('sha1').update(toBuffer(val)).digest()),
    sha256: (val) => toArrayBuffer(crypto.createHash('sha256').update(toBuffer(val)).digest()),
    sha512: (val) => toArrayBuffer(crypto.createHash('sha512').update(toBuffer(val)).digest()),
    hmac: (key, val, hash = 'sha256') =>
      toArrayBuffer(crypto.createHmac(String(hash).toLowerCase(), toBuffer(key)).update(toBuffer(val)).digest()),
    hmacString: (key, val, hash = 'sha256') =>
      crypto.createHmac(String(hash).toLowerCase(), toBuffer(key)).update(toBuffer(val)).digest('hex'),
    decryptAesEcb: (val, key) => {
      const k = toBuffer(key);
      const d = crypto.createDecipheriv(`aes-${k.length * 8}-ecb`, k, null);
      return toArrayBuffer(Buffer.concat([d.update(toBuffer(val)), d.final()]));
    },
    decryptAesCbc: (val, key, iv) => {
      const k = toBuffer(key);
      const d = crypto.createDecipheriv(`aes-${k.length * 8}-cbc`, k, toBuffer(iv));
      return toArrayBuffer(Buffer.concat([d.update(toBuffer(val)), d.final()]));
    },
    encryptAesEcb: (val, key) => {
      const k = toBuffer(key);
      const c = crypto.createCipheriv(`aes-${k.length * 8}-ecb`, k, null);
      return toArrayBuffer(Buffer.concat([c.update(toBuffer(val)), c.final()]));
    },
    encryptAesCbc: (val, key, iv) => {
      const k = toBuffer(key);
      const c = crypto.createCipheriv(`aes-${k.length * 8}-cbc`, k, toBuffer(iv));
      return toArrayBuffer(Buffer.concat([c.update(toBuffer(val)), c.final()]));
    },
  };

  function Cookie({ name, value, domain } = {}) {
    this.name = name;
    this.value = value;
    this.domain = domain;
  }

  class Comic {
    constructor(opts = {}) {
      Object.assign(this, opts);
      if (opts.subTitle && !opts.subtitle) this.subtitle = opts.subTitle;
    }
  }

  class ComicDetails {
    constructor(opts = {}) {
      Object.assign(this, opts);
      if (opts.subTitle && !opts.subtitle) this.subtitle = opts.subTitle;
    }
  }

  class Comment {
    constructor(opts = {}) {
      Object.assign(this, opts);
    }
  }

  class ImageLoadingConfig {
    constructor(opts = {}) {
      Object.assign(this, opts);
    }
  }

  class ComicSource {
    name = '';
    key = '';
    version = '1.0.0';
    minAppVersion = '1.0.0';
    url = '';
    isLogged = false;
    loadSetting(k) {
      const def = this.settings?.[k]?.default;
      return veneraDataStore.get(this.key)?.get(`setting:${k}`) ?? def;
    }
    saveSetting(k, v) {
      if (!veneraDataStore.has(this.key)) veneraDataStore.set(this.key, new Map());
      veneraDataStore.get(this.key).set(`setting:${k}`, v);
    }
    loadData(k) {
      return veneraDataStore.get(this.key)?.get(`data:${k}`) ?? null;
    }
    saveData(k, v) {
      if (!veneraDataStore.has(this.key)) veneraDataStore.set(this.key, new Map());
      veneraDataStore.get(this.key).set(`data:${k}`, v);
    }
    deleteData(k) {
      veneraDataStore.get(this.key)?.delete(`data:${k}`);
    }
    translate(s) {
      return s;
    }
  }

  const Network = {
    async sendRequest(method, url, headers = {}, data = null) {
      const reqHeaders = {
        'User-Agent':
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36',
        ...(headers || {}),
      };
      delete reqHeaders['cache-time'];
      delete reqHeaders['prevent-parallel'];
      const ck = getCookieHeader(url);
      if (ck && !reqHeaders.Cookie && !reqHeaders.cookie) reqHeaders.Cookie = ck;

      let body;
      if (data !== undefined && data !== null && method !== 'GET' && method !== 'HEAD') {
        if (typeof data === 'string' || data instanceof Uint8Array || data instanceof ArrayBuffer) {
          body = data instanceof ArrayBuffer ? Buffer.from(data) : data;
        } else {
          body = JSON.stringify(data);
        }
      }
      const ctrl = new AbortController();
      const timer = setTimeout(() => ctrl.abort(), 20000);
      try {
        const res = await fetch(url, { method, headers: reqHeaders, body, signal: ctrl.signal });
        clearTimeout(timer);
        saveSetCookies(url, res.headers);
        const resHeaders = {};
        res.headers.forEach((v, k) => {
          resHeaders[k.toLowerCase()] = v;
        });
        const buf = Buffer.from(await res.arrayBuffer());
        return {
          status: res.status,
          headers: resHeaders,
          body: decodeTextWithCharset(buf, res.headers.get('content-type') || ''),
        };
      } catch (err) {
        clearTimeout(timer);
        throw err;
      }
    },
    async fetchBytes(method, url, headers = {}, data = null) {
      const reqHeaders = {
        'User-Agent':
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36',
        ...(headers || {}),
      };
      const ck = getCookieHeader(url);
      if (ck && !reqHeaders.Cookie && !reqHeaders.cookie) reqHeaders.Cookie = ck;
      const res = await fetch(url, { method, headers: reqHeaders, body: data || undefined });
      saveSetCookies(url, res.headers);
      const resHeaders = {};
      res.headers.forEach((v, k) => {
        resHeaders[k.toLowerCase()] = v;
      });
      return {
        status: res.status,
        headers: resHeaders,
        body: await res.arrayBuffer(),
      };
    },
    get(url, headers, extra) {
      return this.sendRequest('GET', url, headers, null, extra);
    },
    post(url, headers, data, extra) {
      return this.sendRequest('POST', url, headers, data, extra);
    },
    put(url, headers, data, extra) {
      return this.sendRequest('PUT', url, headers, data, extra);
    },
    patch(url, headers, data, extra) {
      return this.sendRequest('PATCH', url, headers, data, extra);
    },
    delete(url, headers, extra) {
      return this.sendRequest('DELETE', url, headers, null, extra);
    },
    setCookies(url, cookies) {
      try {
        const host = new URL(url).hostname;
        if (!cookieJar.has(host)) cookieJar.set(host, new Map());
        const bag = cookieJar.get(host);
        for (const c of cookies || []) {
          if (c?.name) bag.set(String(c.name), String(c.value ?? ''));
        }
      } catch {}
    },
    getCookies(url) {
      try {
        const host = new URL(url).hostname;
        const bag = cookieJar.get(host);
        if (!bag) return [];
        return Array.from(bag.entries()).map(([name, value]) => new Cookie({ name, value, domain: host }));
      } catch {
        return [];
      }
    },
    deleteCookies(url) {
      try {
        cookieJar.delete(new URL(url).hostname);
      } catch {}
    },
  };

  async function veneraFetch(url, options = {}) {
    const res = await Network.fetchBytes(options.method || 'GET', url, options.headers || {}, options.body || null);
    return {
      ok: res.status >= 200 && res.status < 300,
      status: res.status,
      statusText: '',
      headers: res.headers,
      arrayBuffer: async () => res.body,
      text: async () => Convert.decodeUtf8(res.body),
      json: async () => JSON.parse(Convert.decodeUtf8(res.body)),
    };
  }

  // Find the exported class name extending ComicSource
  const clsMatch = String(scriptText).match(/class\s+([A-Za-z0-9_$]+)\s+extends\s+ComicSource/);
  if (!clsMatch) {
    throw new Error('漫画源脚本未声明 `class ... extends ComicSource`');
  }
  const className = clsMatch[1];

  const sandbox = {
    console,
    URL,
    URLSearchParams,
    TextEncoder,
    TextDecoder,
    Uint8Array,
    ArrayBuffer,
    DataView,
    atob: (s) => Buffer.from(String(s), 'base64').toString('binary'),
    btoa: (s) => Buffer.from(String(s), 'binary').toString('base64'),
    setTimeout,
    clearTimeout,
    Math,
    Date,
    JSON,
    RegExp,
    Number,
    String,
    Boolean,
    Array,
    Object,
    Map,
    Set,
    Promise,
    Error,
    parseInt,
    parseFloat,
    isNaN,
    isFinite,
    encodeURIComponent,
    decodeURIComponent,
    encodeURI,
    decodeURI,
    APP: { version: '1.19.0', locale: 'zh_CN', platform: 'web' },
    UI: { showMessage() {}, showLoading() {}, cancelLoading() {} },
    createUuid: () => crypto.randomUUID(),
    randomInt: (min, max) => Math.floor(Math.random() * (max - min + 1)) + min,
    randomDouble: (min, max) => Math.random() * (max - min) + min,
    Convert,
    Cookie,
    Comic,
    ComicDetails,
    Comment,
    ImageLoadingConfig,
    ComicSource,
    HtmlDocument,
    Network,
    fetch: veneraFetch,
  };

  const ctx = vm.createContext(sandbox);
  const instance = vm.runInContext(`${scriptText}\n;new ${className}();`, ctx, { timeout: 5000 });
  if (typeof instance.init === 'function') {
    try {
      instance.init();
    } catch {}
  }
  return instance;
}

function normalizeVeneraComic(raw, proxyImage) {
  if (!raw) return null;
  const coverRaw = raw.cover ? String(raw.cover) : '';
  return {
    id: String(raw.id ?? ''),
    title: String(raw.title ?? '').trim(),
    subtitle: String(raw.subtitle ?? raw.subTitle ?? '').trim(),
    description: String(raw.description ?? '').trim(),
    tags: Array.isArray(raw.tags) ? raw.tags.map(String) : [],
    cover: coverRaw ? proxyImage(coverRaw, {}) : '',
    rawCover: coverRaw,
  };
}

export async function executeVeneraAction(body, helpers) {
  const script = await resolveVeneraScript(body);
  const source = compileVeneraPlugin(script, helpers);
  const action = String(body.action || 'explore');
  const params = body.params || {};
  const proxyImg = (url, hdrs) => helpers.makeProxiedImageUrl(url, hdrs);

  if (action === 'explore') {
    const exploreList = Array.isArray(source.explore) ? source.explore : [];
    const tabs = exploreList.map((e, idx) => ({
      id: String(idx),
      label: String(e.title || `探索 ${idx + 1}`),
      type: e.type || 'multiPageComicList',
    }));

    const tabIdx = Math.max(0, Math.min(exploreList.length - 1, Number(params.tabIndex || 0)));
    const tab = exploreList[tabIdx];
    const items = [];
    let maxPage = 1;

    if (tab && typeof tab.load === 'function') {
      const page = Number(params.page || 1);
      const res = await tab.load(page);
      if (Array.isArray(res)) {
        // multiPartPage -> [{ title, comics }]
        for (const part of res) {
          if (Array.isArray(part?.comics)) {
            for (const c of part.comics) {
              const norm = normalizeVeneraComic(c, proxyImg);
              if (norm?.id) items.push(norm);
            }
          }
        }
      } else if (res && typeof res === 'object') {
        if (Array.isArray(res.comics)) {
          for (const c of res.comics) {
            const norm = normalizeVeneraComic(c, proxyImg);
            if (norm?.id) items.push(norm);
          }
          maxPage = Number(res.maxPage || 1);
        } else {
          // singlePageWithMultiPart -> { "Section": Comic[] }
          for (const list of Object.values(res)) {
            if (Array.isArray(list)) {
              for (const c of list) {
                const norm = normalizeVeneraComic(c, proxyImg);
                if (norm?.id) items.push(norm);
              }
            }
          }
        }
      }
    }

    return {
      name: source.name,
      tabs,
      sectionTitle: tab?.title || source.name || '漫画探索',
      items,
      maxPage,
    };
  }

  if (action === 'search') {
    if (!source.search || (typeof source.search.load !== 'function' && typeof source.search.loadNext !== 'function')) {
      return { items: [], maxPage: 1, unsupported: true };
    }
    const page = Number(params.page || 1);
    const options = Array.isArray(params.options)
      ? params.options
      : (source.search.optionList || []).map((opt) => {
          if (opt && opt.default != null) return String(opt.default);
          const first = opt?.options?.[0] || '';
          return String(first).split('-')[0];
        });
    const runOne = async (q) => {
      const res = typeof source.search.load === 'function'
        ? await source.search.load(q, options.slice(), page)
        : await source.search.loadNext(q, options.slice(), null);
      const rawList = Array.isArray(res) ? res : (Array.isArray(res?.comics) ? res.comics : []);
      return {
        items: rawList.map((c) => normalizeVeneraComic(c, proxyImg)).filter((c) => c && c.id),
        maxPage: Number(res?.maxPage || 1),
      };
    };
    const primaryQ = String(params.query || '').trim();
    const altQ = String(params.altQuery || '').trim();
    let out = await runOne(primaryQ);
    if (out.items.length === 0 && altQ && altQ !== primaryQ) {
      try {
        const altOut = await runOne(altQ);
        if (altOut.items.length > 0) out = altOut;
      } catch {}
    }
    return out;
  }

  if (action === 'detail') {
    if (!source.comic || typeof source.comic.loadInfo !== 'function') {
      throw new Error('该漫画源未实现 comic.loadInfo');
    }
    const toEntries = (obj) => {
      if (!obj) return [];
      if (obj instanceof Map) return Array.from(obj.entries());
      if (typeof obj === 'object') return Object.entries(obj);
      return [];
    };
    const detail = await source.comic.loadInfo(String(params.id || ''));
    const coverRaw = detail?.cover ? String(detail.cover) : '';
    const flatTags = [];
    if (detail?.tags) {
      if (Array.isArray(detail.tags)) {
        flatTags.push(...detail.tags.map(String));
      } else if (typeof detail.tags === 'object') {
        for (const [, vals] of toEntries(detail.tags)) {
          if (Array.isArray(vals)) flatTags.push(...vals.map(String));
        }
      }
    }

    // Normalize chapters: supports null (one-shot), Map or Object, flat or grouped
    const groups = [];
    const ch = detail?.chapters;
    if (ch == null) {
      groups.push({ id: 'oneshot', label: '全一册', chapters: [{ id: '', title: '开始阅读' }] });
    } else if (typeof ch === 'object') {
      const entries = toEntries(ch);
      const isGrouped = entries.length > 0 && entries[0][1] !== null && typeof entries[0][1] === 'object';
      if (isGrouped) {
        for (const [gName, gMap] of entries) {
          if (!gMap || typeof gMap !== 'object') continue;
          groups.push({
            id: String(gName),
            label: String(gName),
            chapters: toEntries(gMap).map(([epId, title]) => ({
              id: String(epId),
              title: String(title),
            })),
          });
        }
      } else {
        groups.push({
          id: 'default',
          label: '章节目录',
          chapters: entries.map(([epId, title]) => ({
            id: String(epId),
            title: String(title),
          })),
        });
      }
    }

    return {
      title: String(detail?.title || ''),
      subtitle: String(detail?.subtitle ?? detail?.subTitle ?? ''),
      description: String(detail?.description || ''),
      updateTime: String(detail?.updateTime || ''),
      cover: coverRaw ? proxyImg(coverRaw, {}) : '',
      tags: flatTags,
      groups,
    };
  }

  if (action === 'chapter') {
    if (!source.comic || typeof source.comic.loadEp !== 'function') {
      throw new Error('该漫画源未实现 comic.loadEp');
    }
    const comicId = String(params.comicId || '');
    const epId = params.epId === '' || params.epId === undefined ? null : String(params.epId);
    const res = await source.comic.loadEp(comicId, epId);
    const rawImages = Array.isArray(res?.images) ? res.images : [];
    const proxied = [];
    for (const imgUrl of rawImages) {
      let finalUrl = String(imgUrl || '');
      let headers = {};
      if (typeof source.comic.onImageLoad === 'function') {
        try {
          const cfg = await source.comic.onImageLoad(finalUrl, comicId, epId);
          if (cfg?.url) finalUrl = String(cfg.url);
          if (cfg?.headers) headers = cfg.headers;
        } catch {}
      }
      if (finalUrl) proxied.push(proxyImg(finalUrl, headers));
    }
    return { images: proxied };
  }

  throw new Error(`未知 Venera 动作: ${action}`);
}

// ============================================================================
// 2. LEGADO JSON BOOKSOURCE RUNTIME (NOVEL + AUDIO/MANGA RULES)
// ============================================================================

function evalJsonPath(root, expr) {
  const clean = String(expr || '').trim();
  if (!clean.startsWith('$')) return null;
  let pathStr = clean.slice(1).replace(/^\./, '');
  if (!pathStr) return root;

  // Support simple recursive descent `$..key`
  if (pathStr.startsWith('.')) {
    const key = pathStr.slice(1);
    const found = [];
    const walk = (v) => {
      if (Array.isArray(v)) v.forEach(walk);
      else if (v && typeof v === 'object') {
        if (key in v) found.push(v[key]);
        Object.values(v).forEach(walk);
      }
    };
    walk(root);
    return found;
  }

  let cur = root;
  for (const seg of pathStr.split('.')) {
    if (cur == null) return null;
    if (seg === '*' || seg === '[*]') {
      return Array.isArray(cur) ? cur : Object.values(cur);
    }
    const m = seg.match(/^([^\[]+)\[(\d+|\*)\]$/);
    if (m) {
      const key = m[1];
      const idx = m[2];
      cur = cur[key];
      if (cur == null) return null;
      if (idx === '*') continue;
      cur = Array.isArray(cur) ? cur[Number(idx)] : null;
    } else {
      cur = cur[seg];
    }
  }
  return cur;
}

function legadoTokenToCss(tok) {
  const t = tok.trim();
  if (t.startsWith('class.')) {
    const parts = t.slice(6).split('.');
    const cls = parts[0].trim().split(/\s+/).map((c) => `.${c}`).join('');
    return { css: cls, index: parts[1] !== undefined ? Number(parts[1]) : null };
  }
  if (t.startsWith('id.')) {
    const parts = t.slice(3).split('.');
    return { css: `#${parts[0]}`, index: parts[1] !== undefined ? Number(parts[1]) : null };
  }
  if (t.startsWith('tag.')) {
    const parts = t.slice(4).split('.');
    return { css: parts[0], index: parts[1] !== undefined ? Number(parts[1]) : null };
  }
  const idxMatch = t.match(/^(.+)\.(-?\d+)$/);
  if (idxMatch && !t.includes(' ')) {
    return { css: idxMatch[1], index: Number(idxMatch[2]) };
  }
  return { css: t, index: null };
}

function evalLegadoSingleRule(ctxData, ruleStr, baseUrl, parseHtmlTree, queryAll, isList = false) {
  let expr = String(ruleStr || '').trim();
  if (!expr) return isList ? [] : '';

  // Handle `||` fallback alternatives
  if (expr.includes('||')) {
    for (const alt of expr.split('||')) {
      const res = evalLegadoSingleRule(ctxData, alt, baseUrl, parseHtmlTree, queryAll, isList);
      if (isList ? res.length > 0 : String(res).trim().length > 0) return res;
    }
    return isList ? [] : '';
  }

  // Strip optional `@js:...` suffix (executed at end)
  let jsSuffix = null;
  const jsIdx = expr.indexOf('@js:');
  if (jsIdx >= 0) {
    jsSuffix = expr.slice(jsIdx + 4);
    expr = expr.slice(0, jsIdx).trim();
  }

  // Split optional `##regex##replacement`
  let regexPat = null;
  let regexRep = '';
  if (expr.includes('##')) {
    const parts = expr.split('##');
    expr = parts[0].trim();
    regexPat = parts[1] || null;
    regexRep = parts[2] || '';
  }

  let output;
  if (expr.startsWith('$') || (typeof ctxData === 'object' && ctxData !== null && !ctxData._isHtmlNode && !expr.startsWith('@css:'))) {
    const jsonRoot = typeof ctxData === 'string'
      ? (() => { try { return JSON.parse(ctxData); } catch { return null; } })()
      : ctxData;
    const jp = expr.startsWith('$') ? expr : `$.${expr}`;
    const val = jsonRoot != null ? evalJsonPath(jsonRoot, jp) : null;
    output = isList ? (Array.isArray(val) ? val : []) : (val == null ? '' : String(val));
  } else {
    const rootNode = typeof ctxData === 'string'
      ? parseHtmlTree(ctxData)
      : (ctxData?._isHtmlNode ? ctxData : parseHtmlTree(String(ctxData || '')));

    const cleanCss = expr.replace(/^@css:/, '').trim();
    const segments = cleanCss.split('@').map((s) => s.trim()).filter(Boolean);
    const attrKeywords = new Set(['text', 'textNodes', 'ownText', 'html', 'href', 'src', 'data-src', 'data-original', 'alt', 'title', 'content', 'value']);

    let attr = 'text';
    if (!isList && segments.length > 0 && attrKeywords.has(segments[segments.length - 1])) {
      attr = segments.pop();
    }

    let nodes = [rootNode];
    for (const seg of segments) {
      const { css, index } = legadoTokenToCss(seg);
      const nextNodes = [];
      for (const n of nodes) {
        const matched = queryAll(n, css);
        if (index !== null && Number.isFinite(index)) {
          const picked = index < 0 ? matched[matched.length + index] : matched[index];
          if (picked) nextNodes.push(picked);
        } else {
          nextNodes.push(...matched);
        }
      }
      nodes = nextNodes;
    }

    if (isList) {
      for (const n of nodes) n._isHtmlNode = true;
      output = nodes;
    } else {
      const target = nodes[0];
      if (!target) {
        output = '';
      } else if (attr === 'text' || attr === 'textNodes' || attr === 'ownText') {
        output = target.innerText().trim();
      } else if (attr === 'html') {
        output = target.innerHtml().trim();
      } else {
        output = String(target.attrs[attr.toLowerCase()] || '').trim();
      }
    }
  }

  if (!isList && regexPat && typeof output === 'string') {
    try {
      output = output.replace(new RegExp(regexPat, 'g'), regexRep);
    } catch {}
  }

  if (jsSuffix) {
    try {
      const ctx = vm.createContext({
        result: output,
        baseUrl,
        JSON,
        String,
        Number,
        Array,
        Object,
        RegExp,
        encodeURIComponent,
        decodeURIComponent,
        java: {
          md5Encode: (s) => crypto.createHash('md5').update(String(s)).digest('hex'),
          base64Decode: (s) => Buffer.from(String(s), 'base64').toString('utf8'),
          base64Encode: (s) => Buffer.from(String(s), 'utf8').toString('base64'),
        },
      });
      const evaluated = vm.runInContext(jsSuffix, ctx, { timeout: 2000 });
      if (evaluated !== undefined) output = evaluated;
    } catch {}
  }

  return output;
}

function parseLegadoRequestSpec(rawSpec, baseUrl, vars = {}) {
  let text = String(rawSpec || '').trim();
  for (const [k, v] of Object.entries(vars)) {
    text = text.replaceAll(`{{${k}}}`, v);
  }
  let urlPart = text;
  let opts = {};
  const commaIdx = text.indexOf(',{');
  if (commaIdx > 0) {
    urlPart = text.slice(0, commaIdx).trim();
    try {
      opts = JSON.parse(text.slice(commaIdx + 1));
    } catch {}
  }
  const absUrl = /^https?:\/\//i.test(urlPart)
    ? urlPart
    : new URL(urlPart, baseUrl).toString();
  return { url: absUrl, opts };
}

async function fetchLegadoUrl(rawSpec, sourceCfg, vars = {}) {
  const baseUrl = String(sourceCfg.bookSourceUrl || '');
  const { url, opts } = parseLegadoRequestSpec(rawSpec, baseUrl, vars);
  let baseHeaders = {};
  if (sourceCfg.header) {
    try {
      baseHeaders = typeof sourceCfg.header === 'string'
        ? JSON.parse(sourceCfg.header)
        : sourceCfg.header;
    } catch {}
  }
  const headers = {
    'User-Agent':
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36',
    Referer: baseUrl,
    ...baseHeaders,
    ...(opts.headers || {}),
  };
  const method = String(opts.method || 'GET').toUpperCase();
  let body = opts.body;
  if (body && typeof body === 'object') {
    body = JSON.stringify(body);
    if (!headers['Content-Type'] && !headers['content-type']) {
      headers['Content-Type'] = 'application/json';
    }
  }
  const res = await fetch(url, {
    method,
    headers,
    body: method === 'GET' || method === 'HEAD' ? undefined : body,
  });
  const buf = Buffer.from(await res.arrayBuffer());
  const text = decodeTextWithCharset(buf, opts.charset || res.headers.get('content-type') || '');
  return { url: res.url || url, status: res.status, text };
}

function parseLegadoExploreTabs(exploreUrl) {
  const raw = String(exploreUrl || '').trim();
  if (!raw || raw.startsWith('@js:') || raw.startsWith('<js>')) return [];
  if (raw.startsWith('[')) {
    try {
      const arr = JSON.parse(raw);
      return arr
        .filter((x) => x && x.url)
        .map((x, idx) => ({ id: String(idx), label: String(x.title || `分类 ${idx + 1}`), url: String(x.url) }));
    } catch {
      return [];
    }
  }
  const tabs = [];
  for (const line of raw.split(/\r?\n|&&/)) {
    const clean = line.trim();
    if (!clean.includes('::')) continue;
    const [label, ...rest] = clean.split('::');
    const url = rest.join('::').trim();
    if (label.trim() && url) {
      tabs.push({ id: String(tabs.length), label: label.trim(), url });
    }
  }
  return tabs;
}

function htmlToCleanParagraphs(htmlOrText) {
  return String(htmlOrText || '')
    .replace(/<style[\s\S]*?<\/style>/gi, '')
    .replace(/<script[\s\S]*?<\/script>/gi, '')
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<\/p>/gi, '\n\n')
    .replace(/<\/div>/gi, '\n')
    .replace(/<[^>]+>/g, '')
    .replace(/&nbsp;/gi, ' ')
    .replace(/&amp;/gi, '&')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/\r\n?/g, '\n')
    .split('\n')
    .map((l) => l.trim())
    .filter(Boolean)
    .join('\n\n');
}

export async function executeLegadoAction(body, helpers) {
  const { parseHtmlTree, queryAll, makeProxiedImageUrl } = helpers;
  const cfg = body.config || {};
  const baseUrl = String(cfg.bookSourceUrl || '');
  const action = String(body.action || 'explore');
  const params = body.params || {};

  if (!baseUrl || baseUrl.includes('example.invalid')) {
    throw new Error('该 Legado 书源为示例模板，请导入真实书源规则后再检索');
  }

  const mapBookRow = (row, rule, pageUrl) => {
    const name = String(evalLegadoSingleRule(row, rule.name || '', pageUrl, parseHtmlTree, queryAll)).trim();
    if (!name) return null;
    const author = String(evalLegadoSingleRule(row, rule.author || '', pageUrl, parseHtmlTree, queryAll)).trim();
    const rawBookUrl = String(evalLegadoSingleRule(row, rule.bookUrl || '', pageUrl, parseHtmlTree, queryAll)).trim();
    const rawCover = String(evalLegadoSingleRule(row, rule.coverUrl || '', pageUrl, parseHtmlTree, queryAll)).trim();
    const intro = String(evalLegadoSingleRule(row, rule.intro || '', pageUrl, parseHtmlTree, queryAll)).trim();
    const bookUrl = rawBookUrl ? new URL(rawBookUrl, pageUrl).toString() : '';
    const coverAbs = rawCover ? new URL(rawCover, pageUrl).toString() : '';
    return {
      id: bookUrl || name,
      title: name,
      author: author || '未知作者',
      intro,
      cover: coverAbs ? makeProxiedImageUrl(coverAbs, { Referer: baseUrl }) : '',
      lastChapter: String(evalLegadoSingleRule(row, rule.lastChapter || '', pageUrl, parseHtmlTree, queryAll)).trim(),
    };
  };

  if (action === 'explore') {
    const tabs = parseLegadoExploreTabs(cfg.exploreUrl);
    if (!tabs.length) {
      return { tabs: [], sectionTitle: cfg.bookSourceName || 'Legado 书源', items: [] };
    }
    const idx = Math.max(0, Math.min(tabs.length - 1, Number(params.tabIndex || 0)));
    const tab = tabs[idx];
    const fetched = await fetchLegadoUrl(tab.url, cfg, { page: String(params.page || 1) });
    const rule = cfg.ruleExplore || cfg.ruleSearch || {};
    const rows = evalLegadoSingleRule(fetched.text, rule.bookList || '', fetched.url, parseHtmlTree, queryAll, true);
    const items = rows.map((r) => mapBookRow(r, rule, fetched.url)).filter(Boolean);
    return { tabs: tabs.map(({ id, label }) => ({ id, label })), sectionTitle: tab.label, items };
  }

  if (action === 'search') {
    const searchUrl = String(cfg.searchUrl || '').trim();
    if (!searchUrl) throw new Error('该 Legado 书源未配置 searchUrl');
    const q = String(params.query || '').trim();
    const fetched = await fetchLegadoUrl(searchUrl, cfg, {
      key: encodeURIComponent(q),
      page: String(params.page || 1),
      searchPage: String(params.page || 1),
    });
    const rule = cfg.ruleSearch || {};
    const rows = evalLegadoSingleRule(fetched.text, rule.bookList || '', fetched.url, parseHtmlTree, queryAll, true);
    const items = rows.map((r) => mapBookRow(r, rule, fetched.url)).filter(Boolean);
    return { items };
  }

  if (action === 'detail') {
    const bookUrl = String(params.id || '');
    if (!bookUrl) throw new Error('缺少书籍 URL');
    const bookRes = await fetchLegadoUrl(bookUrl, cfg);
    const infoRule = cfg.ruleBookInfo || {};
    const tocRule = cfg.ruleToc || {};

    const name = String(evalLegadoSingleRule(bookRes.text, infoRule.name || '', bookRes.url, parseHtmlTree, queryAll)).trim();
    const author = String(evalLegadoSingleRule(bookRes.text, infoRule.author || '', bookRes.url, parseHtmlTree, queryAll)).trim();
    const intro = htmlToCleanParagraphs(
      evalLegadoSingleRule(bookRes.text, infoRule.intro || '', bookRes.url, parseHtmlTree, queryAll),
    );
    const rawCover = String(evalLegadoSingleRule(bookRes.text, infoRule.coverUrl || '', bookRes.url, parseHtmlTree, queryAll)).trim();
    const rawTocUrl = String(evalLegadoSingleRule(bookRes.text, infoRule.tocUrl || '', bookRes.url, parseHtmlTree, queryAll)).trim();

    const tocRes = rawTocUrl
      ? await fetchLegadoUrl(new URL(rawTocUrl, bookRes.url).toString(), cfg)
      : bookRes;
    const chRows = evalLegadoSingleRule(tocRes.text, tocRule.chapterList || '', tocRes.url, parseHtmlTree, queryAll, true);
    const chapters = [];
    for (let i = 0; i < chRows.length; i++) {
      const chTitle = String(
        evalLegadoSingleRule(chRows[i], tocRule.chapterName || 'text', tocRes.url, parseHtmlTree, queryAll),
      ).trim();
      const chRawUrl = String(
        evalLegadoSingleRule(chRows[i], tocRule.chapterUrl || 'href', tocRes.url, parseHtmlTree, queryAll),
      ).trim();
      if (!chTitle) continue;
      chapters.push({
        id: chRawUrl ? new URL(chRawUrl, tocRes.url).toString() : `${tocRes.url}#${i}`,
        title: chTitle,
      });
    }

    const coverAbs = rawCover ? new URL(rawCover, bookRes.url).toString() : '';
    return {
      title: name,
      author,
      intro,
      cover: coverAbs ? makeProxiedImageUrl(coverAbs, { Referer: baseUrl }) : '',
      chapters,
    };
  }

  if (action === 'content') {
    const chapterUrl = String(params.chapterUrl || '');
    if (!chapterUrl) throw new Error('缺少章节 URL');
    const res = await fetchLegadoUrl(chapterUrl, cfg);
    const contentRule = cfg.ruleContent || {};
    const rawContent = evalLegadoSingleRule(
      res.text,
      contentRule.content || '',
      res.url,
      parseHtmlTree,
      queryAll,
    );
    const images = [];
    const seenImg = new Set();
    const pushImg = (rawUrl) => {
      const clean = String(rawUrl || '').trim();
      if (!clean || clean.startsWith('data:')) return;
      try {
        const abs = new URL(clean, res.url).toString();
        if (seenImg.has(abs)) return;
        seenImg.add(abs);
        images.push(makeProxiedImageUrl(abs, { Referer: res.url || baseUrl }));
      } catch {}
    };
    const rawStr = String(rawContent || '');
    const imgRe = /<img[^>]+(?:data-original|data-src|src)=["']([^"']+)["'][^>]*>/gi;
    let m;
    while ((m = imgRe.exec(rawStr)) !== null) {
      pushImg(m[1]);
    }
    if (images.length === 0) {
      const urlRe = /https?:\/\/[^\s"'<>]+?\.(?:jpg|jpeg|png|webp|gif|avif)(?:\?[^\s"'<>]*)?/gi;
      while ((m = urlRe.exec(rawStr)) !== null) {
        pushImg(m[0]);
      }
    }
    let cleaned = htmlToCleanParagraphs(rawContent);
    if (contentRule.replaceRegex) {
      for (const line of String(contentRule.replaceRegex).split('\n')) {
        if (!line.includes('##')) continue;
        const [pat, rep = ''] = line.split('##');
        if (pat) {
          try {
            cleaned = cleaned.replace(new RegExp(pat, 'g'), rep);
          } catch {}
        }
      }
    }
    return { content: cleaned, images };
  }

  throw new Error(`未知 Legado 动作: ${action}`);
}

// ============================================================================
// 3. WENKU8 RELAY PROXY RUNTIME (ZERO HARDCODED SECRETS)
// ============================================================================

export async function executeWenku8Action(body, helpers) {
  const cfg = body.config || {};
  const baseUrl = String(cfg.baseUrl || '').trim();
  if (!baseUrl || baseUrl.includes('example.invalid')) {
    throw new Error('轻小说文库尚未配置有效接口地址，请在「源库 → 配置轻小说文库」填入你的自有接口地址');
  }
  const actionStr = String(body.wenkuAction || '');
  const method = String(cfg.method || 'POST').toUpperCase();
  const headers = {
    'User-Agent': 'OmniArchive/0.1',
    ...(body.defaultHeaders || {}),
  };

  let url = baseUrl;
  let fetchOpts = { method, headers };
  if (method === 'GET') {
    const u = new URL(baseUrl);
    u.searchParams.set('request', actionStr);
    url = u.toString();
  } else {
    headers['Content-Type'] = 'application/x-www-form-urlencoded';
    fetchOpts.body = new URLSearchParams({ request: actionStr }).toString();
  }

  const res = await fetch(url, fetchOpts);
  if (!res.ok) throw new Error(`轻小说文库接口返回 HTTP ${res.status}`);
  const buf = Buffer.from(await res.arrayBuffer());
  let text = decodeTextWithCharset(buf, cfg.charset || res.headers.get('content-type') || '');

  // Rewrite embedded `<!--image-->http...<!--image-->` through local image proxy for Web CORS!
  text = text.replace(/<!--image-->(https?:\/\/[^<\s]+)<!--image-->/gi, (_, imgUrl) => {
    const proxied = helpers.makeProxiedImageUrl(imgUrl, headers);
    return `<!--image-->${proxied}<!--image-->`;
  });

  return { raw: text };
}


// ============================================================================
// 4. MACCMS / 苹果 CMS v10 & TVBOX HTTP SITE RUNTIME
// ============================================================================

function appendQuery(baseUrl, params) {
  const u = new URL(baseUrl);
  for (const [k, v] of Object.entries(params)) {
    if (v !== undefined && v !== null && String(v) !== '') {
      u.searchParams.set(k, String(v));
    }
  }
  return u.toString();
}

function parseMacCmsPlayUrl(playFromRaw, playUrlRaw, makeProxiedMediaUrl) {
  const froms = String(playFromRaw || '')
    .split('$$$')
    .map((s) => s.trim());
  const groups = String(playUrlRaw || '').split('$$$');
  const playlists = [];

  for (let i = 0; i < groups.length; i++) {
    const groupStr = groups[i].trim();
    if (!groupStr) continue;
    const label = froms[i] || `线路 ${i + 1}`;
    const episodes = [];
    const epTokens = groupStr.split('#');
    for (let j = 0; j < epTokens.length; j++) {
      const tok = epTokens[j].trim();
      if (!tok) continue;
      const parts = tok.split('$');
      const epTitle = parts.length >= 2 ? parts[0].trim() : `第 ${j + 1} 集`;
      const rawUrl = (parts.length >= 2 ? parts.slice(1).join('$') : parts[0]).trim();
      if (!rawUrl) continue;
      const isDirectStream = /^https?:\/\/.+\.(m3u8|mp4|flv|webm|mkv)(\?|$)/i.test(rawUrl) ||
        rawUrl.includes('.m3u8');
      const format = rawUrl.toLowerCase().includes('.mp4') ? 'mp4' : 'hls';
      episodes.push({
        id: rawUrl,
        label: epTitle || `第 ${j + 1} 集`,
        rawUrl,
        streamUrl: isDirectStream ? makeProxiedMediaUrl(rawUrl, {}) : '',
        format,
      });
    }
    if (episodes.length > 0) {
      // Prioritize direct m3u8/mp4 routes ahead of web-iframe routes!
      const hasDirect = episodes.some((e) => e.streamUrl);
      playlists.push({
        id: `cms_line_${i}`,
        label,
        hasDirect,
        episodes,
      });
    }
  }
  playlists.sort((a, b) => Number(b.hasDirect) - Number(a.hasDirect));
  return playlists;
}

function parseMacCmsXmlToList(xmlText) {
  const classes = [];
  const classRe = /<ty\s+id="([^"]+)"[^>]*>([\s\S]*?)<\/ty>/gi;
  let cm;
  while ((cm = classRe.exec(xmlText)) !== null) {
    classes.push({ type_id: cm[1], type_name: cm[2].replace(/<!\[CDATA\[|\]\]>/g, '').trim() });
  }
  const items = [];
  const videoRe = /<video>([\s\S]*?)<\/video>/gi;
  const pick = (block, tag) => {
    const m = block.match(new RegExp(`<${tag}[^>]*>([\\s\\S]*?)<\\/${tag}>`, 'i'));
    return m ? m[1].replace(/<!\[CDATA\[|\]\]>/g, '').trim() : '';
  };
  let vmMatch;
  while ((vmMatch = videoRe.exec(xmlText)) !== null) {
    const block = vmMatch[1];
    const dds = [];
    const froms = [];
    const ddRe = /<dd\s+flag="([^"]*)"[^>]*>([\s\S]*?)<\/dd>/gi;
    let dm;
    while ((dm = ddRe.exec(block)) !== null) {
      froms.push(dm[1].trim());
      dds.push(dm[2].replace(/<!\[CDATA\[|\]\]>/g, '').trim());
    }
    items.push({
      vod_id: pick(block, 'id'),
      vod_name: pick(block, 'name'),
      vod_pic: pick(block, 'pic'),
      vod_remarks: pick(block, 'note'),
      vod_year: pick(block, 'year'),
      vod_content: pick(block, 'des'),
      type_name: pick(block, 'type'),
      vod_play_from: froms.join('$$$'),
      vod_play_url: dds.join('$$$'),
    });
  }
  return { class: classes, list: items };
}

async function fetchMacCmsPayload(url) {
  const res = await fetch(url, {
    headers: {
      'User-Agent':
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36',
    },
  });
  if (!res.ok) throw new Error(`MacCMS 接口返回 HTTP ${res.status}`);
  const text = (await res.text()).trim();
  if (text.startsWith('<')) return parseMacCmsXmlToList(text);
  return JSON.parse(text);
}

export async function executeMacCmsAction(body, helpers) {
  const { makeProxiedImageUrl, makeProxiedMediaUrl } = helpers;
  const cfg = body.config || {};
  const apiUrl = String(cfg.apiUrl || body.apiUrl || '').trim();
  if (!apiUrl || !/^https?:\/\//i.test(apiUrl)) {
    throw new Error('MacCMS 源缺少有效的 HTTP/HTTPS apiUrl');
  }
  const action = String(body.action || 'home');
  const params = body.params || {};

  const mapVod = (v) => {
    const pic = String(v.vod_pic || '').trim();
    const desc = htmlToCleanParagraphs(v.vod_content || v.vod_blurb || '');
    return {
      id: String(v.vod_id ?? v.id ?? ''),
      title: String(v.vod_name || v.name || '').trim(),
      cover: pic ? makeProxiedImageUrl(pic, { Referer: apiUrl }) : '',
      badge: String(v.vod_remarks || v.type_name || '').trim(),
      year: String(v.vod_year || '').trim(),
      rating: String(v.vod_score || '').trim(),
      description: desc,
      tags: [v.type_name, v.vod_area, v.vod_lang, v.vod_year]
        .map((x) => String(x || '').trim())
        .filter(Boolean),
      playlists: parseMacCmsPlayUrl(
        v.vod_play_from,
        v.vod_play_url,
        makeProxiedMediaUrl,
      ),
    };
  };

  if (action === 'home') {
    const page = Number(params.page || 1);
    const tabId = params.tabId ? String(params.tabId) : '';
    const [listRes, detailRes] = await Promise.all([
      fetchMacCmsPayload(appendQuery(apiUrl, { ac: 'list', pg: 1 })).catch(() => ({ class: [] })),
      fetchMacCmsPayload(
        appendQuery(apiUrl, { ac: 'detail', pg: page, ...(tabId ? { t: tabId } : {}) }),
      ),
    ]);
    const tabs = (listRes.class || detailRes.class || []).map((c) => ({
      id: String(c.type_id),
      label: String(c.type_name || c.type_id),
    }));
    const items = (detailRes.list || []).map(mapVod).filter((x) => x.id && x.title);
    const activeTab = tabs.find((t) => t.id === tabId);
    return {
      tabs,
      sectionTitle: activeTab?.label || '最新片库',
      items,
    };
  }

  if (action === 'search') {
    const q = String(params.query || '').trim();
    if (!q) return { items: [] };
    const data = await fetchMacCmsPayload(
      appendQuery(apiUrl, { ac: 'detail', wd: q, pg: 1 }),
    );
    const items = (data.list || []).map(mapVod).filter((x) => x.id && x.title);
    return { items };
  }

  if (action === 'detail') {
    const id = String(params.id || '').trim();
    if (!id) throw new Error('缺少 MacCMS vod_id');
    const data = await fetchMacCmsPayload(appendQuery(apiUrl, { ac: 'detail', ids: id }));
    const first = (data.list || [])[0];
    if (!first) throw new Error('未查询到该影片详情');
    return mapVod(first);
  }

  throw new Error(`未知 MacCMS 动作: ${action}`);
}

// ============================================================================
// 5. KAZUMI ANIME RULE RUNTIME (XPATH-TO-CSS + STREAM SNIFFING)
// ============================================================================

function xpathToSimpleCssAndAttr(xpathExpr) {
  let expr = String(xpathExpr || '').trim();
  if (!expr) return { css: '', attr: 'text' };
  let attr = 'text';
  const attrMatch = expr.match(/\/@([a-zA-Z0-9_-]+)$/);
  if (attrMatch) {
    attr = attrMatch[1];
    expr = expr.slice(0, attrMatch.index);
  } else if (expr.endsWith('/text()')) {
    attr = 'text';
    expr = expr.slice(0, -7);
  }
  // Convert basic XPath predicates like `div[@class='x']` or `div[contains(@class,'x')]`
  let css = expr
    .replace(/^\/\//, '')
    .replace(/^\.\//, '')
    .replace(/\[\s*contains\(\s*@class\s*,\s*['"]([^'"]+)['"]\s*\)\s*\]/g, '.$1')
    .replace(/\[\s*@class\s*=\s*['"]([^'"]+)['"]\s*\]/g, (_, cls) =>
      cls.trim().split(/\s+/).map((c) => `.${c}`).join(''),
    )
    .replace(/\[\s*@id\s*=\s*['"]([^'"]+)['"]\s*\]/g, '#$1')
    .replace(/\[\d+\]/g, '')
    .replace(/\/\//g, ' ')
    .replace(/\//g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  if (css === '.' || css === '*') css = '';
  return { css, attr };
}

function evalKazumiNode(node, xpath, queryAll) {
  const { css, attr } = xpathToSimpleCssAndAttr(xpath);
  const target = css ? queryAll(node, css)[0] : node;
  if (!target) return '';
  if (attr === 'text') return target.innerText().trim();
  return String(target.attrs[attr.toLowerCase()] || '').trim();
}

export async function executeKazumiAction(body, helpers) {
  const { parseHtmlTree, queryAll, makeProxiedMediaUrl } = helpers;
  const cfg = body.config || {};
  const baseUrl = String(cfg.baseURL || '').trim();
  if (!baseUrl || !/^https?:\/\//i.test(baseUrl)) {
    throw new Error('Kazumi 规则缺少有效的 baseURL');
  }
  const action = String(body.action || 'search');
  const params = body.params || {};
  const ua =
    String(cfg.userAgent || '').trim() ||
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36';

  if (action === 'home') {
    // Kazumi rules focus on search + chapterRoads; surface empty home cleanly so search works seamlessly
    return { tabs: [], sectionTitle: cfg.name || 'Kazumi 番剧源', items: [] };
  }

  if (action === 'search') {
    const q = String(params.query || '').trim();
    const searchTpl = String(cfg.searchURL || '').trim();
    if (!q || !searchTpl) return { items: [] };
    const url = searchTpl.replaceAll('@keyword', encodeURIComponent(q));
    const res = await fetch(url, { headers: { 'User-Agent': ua, Referer: baseUrl } });
    const html = await res.text();
    const doc = parseHtmlTree(html);
    const { css: listCss } = xpathToSimpleCssAndAttr(cfg.searchList || '');
    const rows = listCss ? queryAll(doc, listCss) : [];
    const items = [];
    for (const row of rows) {
      const title = evalKazumiNode(row, cfg.searchName || '', queryAll);
      const rawHref = evalKazumiNode(row, cfg.searchResult || '', queryAll);
      if (!title || !rawHref) continue;
      items.push({
        id: new URL(rawHref, baseUrl).toString(),
        title,
        cover: '',
        badge: 'Kazumi',
      });
    }
    return { items };
  }

  if (action === 'detail') {
    const detailUrl = String(params.id || '').trim();
    if (!detailUrl) throw new Error('缺少 Kazumi 番剧详情 URL');
    const res = await fetch(detailUrl, { headers: { 'User-Agent': ua, Referer: baseUrl } });
    const html = await res.text();
    const doc = parseHtmlTree(html);
    const { css: roadsCss } = xpathToSimpleCssAndAttr(cfg.chapterRoads || '');
    const roadNodes = roadsCss ? queryAll(doc, roadsCss) : [doc];
    const { css: epCss } = xpathToSimpleCssAndAttr(cfg.chapterResult || 'a');
    const playlists = [];
    for (let i = 0; i < roadNodes.length; i++) {
      const links = epCss ? queryAll(roadNodes[i], epCss) : queryAll(roadNodes[i], 'a');
      const episodes = [];
      for (let j = 0; j < links.length; j++) {
        const href = String(links[j].attrs.href || '').trim();
        const label = links[j].innerText().trim() || `第 ${j + 1} 集`;
        if (!href) continue;
        episodes.push({
          id: new URL(href, detailUrl).toString(),
          label,
        });
      }
      if (episodes.length > 0) {
        playlists.push({ id: `road_${i}`, label: `线路 ${i + 1}`, episodes });
      }
    }
    return { playlists };
  }

  if (action === 'playback') {
    const epUrl = String(params.episodeId || '').trim();
    if (!epUrl) throw new Error('缺少集数 URL');
    const res = await fetch(epUrl, { headers: { 'User-Agent': ua, Referer: baseUrl } });
    const html = await res.text();
    const streams = [];
    const seen = new Set();
    const streamRe = /https?:\\?\/\\?\/[^"'\s<>\\]+?\.(?:m3u8|mp4)(?:\?[^"'\s<>\\]*)?/gi;
    let m;
    while ((m = streamRe.exec(html)) !== null) {
      const clean = m[0].replaceAll('\\/', '/');
      if (seen.has(clean)) continue;
      seen.add(clean);
      const format = clean.toLowerCase().includes('.mp4') ? 'mp4' : 'hls';
      streams.push({
        rawUrl: clean,
        playUrl: makeProxiedMediaUrl(clean, { Referer: epUrl, 'User-Agent': ua }),
        format,
        headers: { Referer: epUrl, 'User-Agent': ua },
        label: format.toUpperCase(),
      });
    }
    return { streams };
  }

  throw new Error(`未知 Kazumi 动作: ${action}`);
}
