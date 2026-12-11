#!/usr/bin/env node
/**
 * OmniArchive Web Preview + HGhub HPP 1.0 Local Runtime & Media Proxy Server
 *
 * Zero external npm dependencies (uses Node.js built-ins only).
 * - Serves `build/web` on http://127.0.0.1:8765
 * - `GET  /api/health`          -> server capability check
 * - `GET  /api/proxy/fetch`     -> CORS-free remote fetch for URL subscription/plugin imports
 * - `GET  /api/proxy/image`     -> Referer-aware poster cover image proxy
 * - `GET  /api/proxy/media`     -> HLS (.m3u8 rewriting) + MP4 Range streaming proxy with custom headers
 * - `POST /api/hpp/run`         -> Executes HGhub HPP 1.0 single-file JS plugins (`home`, `catalog`, `search`, `detail`, `playback`)
 */

import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import {
  executeKazumiAction,
  executeLegadoAction,
  executeMacCmsAction,
  executeVeneraAction,
  executeWenku8Action,
} from './media_runtimes.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT_DIR = path.resolve(__dirname, '..');

process.on('unhandledRejection', (reason) => {
  console.warn('[RUNTIME WARN] Unhandled plugin promise rejection:', reason?.message || reason);
});
process.on('uncaughtException', (err) => {
  console.warn('[RUNTIME WARN] Uncaught plugin exception:', err?.message || err);
});
const WEB_DIR = path.join(ROOT_DIR, 'build', 'web');
const PORT = Number(process.env.PORT || 8765);
const HOST = process.env.HOST || '127.0.0.1';

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.wasm': 'application/wasm',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
};

// ============================================================================
// Lightweight Zero-Dependency HTML5 DOM & CSS Selector Engine (`hg.html.parse`)
// ============================================================================

const VOID_TAGS = new Set([
  'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input',
  'link', 'meta', 'param', 'source', 'track', 'wbr',
]);

function decodeEntities(str) {
  if (!str || !str.includes('&')) return str || '';
  return str
    .replace(/&amp;/gi, '&')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/&#39;|&apos;/gi, "'")
    .replace(/&nbsp;/gi, ' ')
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)))
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)));
}

class HtmlNode {
  constructor(tag, attrs = {}, parent = null) {
    this.tag = tag; // lowercase tag name, or '#root' / '#text'
    this.attrs = attrs;
    this.parent = parent;
    this.children = [];
    this.textValue = '';
  }

  get classList() {
    return (this.attrs.class || '').trim().split(/\s+/).filter(Boolean);
  }

  innerText() {
    if (this.tag === '#text') return this.textValue;
    let out = '';
    for (const c of this.children) {
      if (c.tag === 'script' || c.tag === 'style') continue;
      out += c.innerText();
    }
    return out;
  }

  innerHtml() {
    if (this.tag === '#text') return this.textValue;
    return this.children
      .map((c) => {
        if (c.tag === '#text') return c.textValue;
        const attrs = Object.entries(c.attrs)
          .map(([k, v]) => ` ${k}="${String(v).replace(/"/g, '&quot;')}"`)
          .join('');
        if (VOID_TAGS.has(c.tag)) return `<${c.tag}${attrs}>`;
        return `<${c.tag}${attrs}>${c.innerHtml()}</${c.tag}>`;
      })
      .join('');
  }
}

function parseHtmlTree(html) {
  const root = new HtmlNode('#root');
  const stack = [root];
  const src = String(html || '');
  const len = src.length;
  let i = 0;

  while (i < len) {
    const lt = src.indexOf('<', i);
    if (lt < 0) {
      const txt = decodeEntities(src.slice(i));
      if (txt) {
        const node = new HtmlNode('#text', {}, stack[stack.length - 1]);
        node.textValue = txt;
        stack[stack.length - 1].children.push(node);
      }
      break;
    }

    if (lt > i) {
      const txt = decodeEntities(src.slice(i, lt));
      if (txt) {
        const node = new HtmlNode('#text', {}, stack[stack.length - 1]);
        node.textValue = txt;
        stack[stack.length - 1].children.push(node);
      }
    }

    // Comment <!-- ... -->
    if (src.startsWith('<!--', lt)) {
      const end = src.indexOf('-->', lt + 4);
      i = end < 0 ? len : end + 3;
      continue;
    }

    // Doctype / Processing instruction
    if (src.startsWith('<!', lt) || src.startsWith('<?', lt)) {
      const end = src.indexOf('>', lt + 2);
      i = end < 0 ? len : end + 1;
      continue;
    }

    // Closing tag </tag>
    if (src[lt + 1] === '/') {
      const gt = src.indexOf('>', lt + 2);
      const closeTag = (gt < 0 ? src.slice(lt + 2) : src.slice(lt + 2, gt))
        .trim()
        .toLowerCase();
      for (let s = stack.length - 1; s > 0; s--) {
        if (stack[s].tag === closeTag) {
          stack.length = s;
          break;
        }
      }
      i = gt < 0 ? len : gt + 1;
      continue;
    }

    // Opening tag <tag attr="val" ...>
    let pos = lt + 1;
    while (pos < len && /[a-zA-Z0-9:-]/.test(src[pos])) pos++;
    const tag = src.slice(lt + 1, pos).toLowerCase();
    if (!tag) {
      i = lt + 1;
      continue;
    }

    const attrs = {};
    let selfClosing = false;
    while (pos < len) {
      while (pos < len && /\s/.test(src[pos])) pos++;
      if (pos >= len) break;
      if (src[pos] === '>') {
        pos++;
        break;
      }
      if (src[pos] === '/' && src[pos + 1] === '>') {
        selfClosing = true;
        pos += 2;
        break;
      }
      const attrStart = pos;
      while (pos < len && !/[\s=/>]/.test(src[pos])) pos++;
      const attrName = src.slice(attrStart, pos).toLowerCase();
      while (pos < len && /\s/.test(src[pos])) pos++;
      let attrVal = '';
      if (src[pos] === '=') {
        pos++;
        while (pos < len && /\s/.test(src[pos])) pos++;
        const quote = src[pos];
        if (quote === '"' || quote === "'") {
          pos++;
          const valStart = pos;
          const endQuote = src.indexOf(quote, pos);
          if (endQuote < 0) {
            attrVal = decodeEntities(src.slice(valStart));
            pos = len;
          } else {
            attrVal = decodeEntities(src.slice(valStart, endQuote));
            pos = endQuote + 1;
          }
        } else {
          const valStart = pos;
          while (pos < len && !/[\s>]/.test(src[pos])) pos++;
          attrVal = decodeEntities(src.slice(valStart, pos));
        }
      }
      if (attrName) attrs[attrName] = attrVal;
    }

    const el = new HtmlNode(tag, attrs, stack[stack.length - 1]);
    stack[stack.length - 1].children.push(el);

    // Raw text tags: <script> / <style>
    if ((tag === 'script' || tag === 'style') && !selfClosing) {
      const closeRe = new RegExp(`</${tag}\\s*>`, 'i');
      const rest = src.slice(pos);
      const m = closeRe.exec(rest);
      if (m) {
        const rawText = rest.slice(0, m.index);
        if (rawText) {
          const tNode = new HtmlNode('#text', {}, el);
          tNode.textValue = rawText;
          el.children.push(tNode);
        }
        i = pos + m.index + m[0].length;
      } else {
        i = len;
      }
      continue;
    }

    if (!selfClosing && !VOID_TAGS.has(tag)) {
      stack.push(el);
    }
    i = pos;
  }

  return root;
}

function parseSimpleSelector(part) {
  const token = part.trim();
  const spec = { tag: null, id: null, classes: [], attrs: [], pseudos: [] };
  let rest = token;

  // Extract attribute selectors [...]
  rest = rest.replace(/\[([^\]]+)\]/g, (_, inner) => {
    const m = inner.match(/^\s*([a-zA-Z0-9_-]+)\s*(?:([*^$|~]?=)\s*(?:"([^"]*)"|'([^']*)'|([^\s\]]+)))?\s*$/);
    if (m) {
      spec.attrs.push({
        name: m[1].toLowerCase(),
        op: m[2] || null,
        val: m[3] ?? m[4] ?? m[5] ?? null,
      });
    }
    return '';
  });

  // Extract pseudo selectors (:first-child, :last-child, :nth-child(n), :not(...))
  rest = rest.replace(/:([a-zA-Z-]+)(?:\(([^)]*)\))?/g, (_, name, arg) => {
    spec.pseudos.push({ name: name.toLowerCase(), arg: (arg || '').trim() });
    return '';
  });

  // Extract #id and .class
  const pieces = rest.match(/[#.][^#.]+|[^#.]+/g) || [];
  for (const p of pieces) {
    if (p.startsWith('#')) spec.id = p.slice(1);
    else if (p.startsWith('.')) spec.classes.push(p.slice(1));
    else if (p !== '*') spec.tag = p.toLowerCase();
  }
  return spec;
}

function matchesSimple(node, spec) {
  if (!node || node.tag === '#root' || node.tag === '#text') return false;
  if (spec.tag && node.tag !== spec.tag) return false;
  if (spec.id && node.attrs.id !== spec.id) return false;
  if (spec.classes.length) {
    const cls = node.classList;
    for (const c of spec.classes) {
      if (!cls.includes(c)) return false;
    }
  }
  for (const a of spec.attrs) {
    if (!(a.name in node.attrs)) return false;
    if (a.op) {
      const v = String(node.attrs[a.name] ?? '');
      const target = String(a.val ?? '');
      if (a.op === '=' && v !== target) return false;
      if (a.op === '*=' && !v.includes(target)) return false;
      if (a.op === '^=' && !v.startsWith(target)) return false;
      if (a.op === '$=' && !v.endsWith(target)) return false;
      if (a.op === '~=' && !v.split(/\s+/).includes(target)) return false;
    }
  }
  for (const ps of spec.pseudos) {
    if (ps.name === 'first-child' || ps.name === 'last-child' || ps.name === 'nth-child') {
      const siblings = (node.parent?.children || []).filter((c) => c.tag !== '#text');
      const idx = siblings.indexOf(node);
      if (ps.name === 'first-child' && idx !== 0) return false;
      if (ps.name === 'last-child' && idx !== siblings.length - 1) return false;
      if (ps.name === 'nth-child') {
        const n = parseInt(ps.arg, 10);
        if (Number.isFinite(n) && idx + 1 !== n) return false;
      }
    } else if (ps.name === 'not' && ps.arg) {
      if (matchesSimple(node, parseSimpleSelector(ps.arg))) return false;
    }
  }
  return true;
}

function tokenizeComplexSelector(sel) {
  // Produces tokens like [{ combinator: null|' '|'>'|'+'|'~', spec }]
  const cleaned = sel.trim().replace(/\s*([>+~])\s*/g, ' $1 ');
  const raw = [];
  let buf = '';
  let bracket = 0;
  let paren = 0;
  for (let i = 0; i < cleaned.length; i++) {
    const ch = cleaned[i];
    if (ch === '[') bracket++;
    else if (ch === ']') bracket--;
    else if (ch === '(') paren++;
    else if (ch === ')') paren--;
    if (ch === ' ' && bracket === 0 && paren === 0) {
      if (buf) {
        raw.push(buf);
        buf = '';
      }
    } else {
      buf += ch;
    }
  }
  if (buf) raw.push(buf);

  const chain = [];
  let pendingCombinator = null;
  for (const tok of raw) {
    if (tok === '>' || tok === '+' || tok === '~') {
      pendingCombinator = tok;
    } else {
      chain.push({
        combinator: chain.length === 0 ? null : (pendingCombinator || ' '),
        spec: parseSimpleSelector(tok),
      });
      pendingCombinator = null;
    }
  }
  return chain;
}

function matchesChain(node, chain, idx, scopeRoot) {
  const part = chain[idx];
  if (!matchesSimple(node, part.spec)) return false;
  if (idx === 0) return true;
  const comb = part.combinator;
  if (comb === '>') {
    return node.parent && node.parent !== scopeRoot && matchesChain(node.parent, chain, idx - 1, scopeRoot);
  }
  if (comb === ' ') {
    let cur = node.parent;
    while (cur && cur !== scopeRoot) {
      if (matchesChain(cur, chain, idx - 1, scopeRoot)) return true;
      cur = cur.parent;
    }
    return false;
  }
  if (comb === '+' || comb === '~') {
    const siblings = (node.parent?.children || []).filter((c) => c.tag !== '#text');
    const pos = siblings.indexOf(node);
    if (comb === '+') {
      return pos > 0 && matchesChain(siblings[pos - 1], chain, idx - 1, scopeRoot);
    }
    for (let s = pos - 1; s >= 0; s--) {
      if (matchesChain(siblings[s], chain, idx - 1, scopeRoot)) return true;
    }
  }
  return false;
}

function queryAll(rootNode, selectorStr) {
  const selectors = String(selectorStr || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean)
    .map(tokenizeComplexSelector)
    .filter((c) => c.length > 0);

  if (!selectors.length) return [];
  const results = [];
  const seen = new Set();

  function walk(node) {
    for (const child of node.children) {
      if (child.tag === '#text') continue;
      for (const chain of selectors) {
        if (matchesChain(child, chain, chain.length - 1, rootNode)) {
          if (!seen.has(child)) {
            seen.add(child);
            results.push(child);
          }
          break;
        }
      }
      walk(child);
    }
  }
  walk(rootNode);
  return results;
}

function wrapElement(node) {
  return {
    select(selector) {
      return queryAll(node, selector).map(wrapElement);
    },
    first(selector) {
      const list = queryAll(node, selector);
      return list.length ? wrapElement(list[0]) : null;
    },
    text() {
      return node.innerText();
    },
    html() {
      return node.innerHtml();
    },
    attr(name) {
      const k = String(name || '').toLowerCase();
      return k in node.attrs ? node.attrs[k] : null;
    },
  };
}

// ============================================================================
// HGhub HPP 1.0 Sandbox Host Runtime
// ============================================================================

const pluginScriptCache = new Map();
const pluginStorage = new Map(); // pluginId -> Map(key -> { value, expiresAt })
const cookieJar = new Map(); // host -> Map(name -> value)

class PluginError extends Error {
  constructor(code, message, extra) {
    super(message || code);
    this.name = 'PluginError';
    this.code = code || 'PLUGIN_ERROR';
    this.extra = extra;
  }
}

function getCookieHeader(urlStr) {
  try {
    const host = new URL(urlStr).hostname;
    const bag = cookieJar.get(host);
    if (!bag || bag.size === 0) return '';
    return Array.from(bag.entries())
      .map(([k, v]) => `${k}=${v}`)
      .join('; ');
  } catch {
    return '';
  }
}

function saveSetCookies(urlStr, headers) {
  try {
    const host = new URL(urlStr).hostname;
    let rawCookies = [];
    if (typeof headers.getSetCookie === 'function') {
      rawCookies = headers.getSetCookie();
    } else {
      const single = headers.get('set-cookie');
      if (single) rawCookies = [single];
    }
    if (!rawCookies.length) return;
    if (!cookieJar.has(host)) cookieJar.set(host, new Map());
    const bag = cookieJar.get(host);
    for (const line of rawCookies) {
      const pair = String(line).split(';')[0];
      const eq = pair.indexOf('=');
      if (eq > 0) {
        bag.set(pair.slice(0, eq).trim(), pair.slice(eq + 1).trim());
      }
    }
  } catch {
    // Ignore cookie parse issues.
  }
}

function toBuffer(input) {
  if (Buffer.isBuffer(input)) return input;
  if (input instanceof Uint8Array) return Buffer.from(input.buffer, input.byteOffset, input.byteLength);
  if (input instanceof ArrayBuffer) return Buffer.from(input);
  return Buffer.from(String(input ?? ''), 'utf8');
}

function createHgHost(pluginId, defaultHeaders = {}) {
  if (!pluginStorage.has(pluginId)) pluginStorage.set(pluginId, new Map());
  const store = pluginStorage.get(pluginId);

  return {
    PluginError,
    endpoint: { current: null },
    settings: {
      get() {
        return undefined;
      },
    },
    storage: {
      async get(key) {
        const entry = store.get(String(key));
        if (!entry) return null;
        if (entry.expiresAt && Date.now() > entry.expiresAt) {
          store.delete(String(key));
          return null;
        }
        return entry.value;
      },
      async set(key, value, opts = {}) {
        const ttlSec = Number(opts && opts.ttlSec);
        const expiresAt = Number.isFinite(ttlSec) && ttlSec > 0 ? Date.now() + ttlSec * 1000 : 0;
        store.set(String(key), { value, expiresAt });
      },
      async delete(key) {
        store.delete(String(key));
      },
    },
    cookies: {
      async set({ url, cookie }) {
        if (!url || !cookie || !cookie.name) return;
        const host = new URL(url).hostname;
        if (!cookieJar.has(host)) cookieJar.set(host, new Map());
        cookieJar.get(host).set(String(cookie.name), String(cookie.value ?? ''));
      },
      async get({ url }) {
        if (!url) return [];
        const host = new URL(url).hostname;
        const bag = cookieJar.get(host);
        if (!bag) return [];
        return Array.from(bag.entries()).map(([name, value]) => ({ name, value }));
      },
    },
    codec: {
      base64Decode(str) {
        const buf = Buffer.from(String(str || ''), 'base64');
        return new Uint8Array(buf.buffer, buf.byteOffset, buf.byteLength);
      },
      base64Encode(bytes) {
        return toBuffer(bytes).toString('base64');
      },
      utf8Decode(bytes) {
        return toBuffer(bytes).toString('utf8');
      },
      utf8Encode(str) {
        const buf = Buffer.from(String(str ?? ''), 'utf8');
        return new Uint8Array(buf.buffer, buf.byteOffset, buf.byteLength);
      },
      hexEncode(bytes) {
        return toBuffer(bytes).toString('hex');
      },
      hexDecode(hex) {
        const buf = Buffer.from(String(hex || ''), 'hex');
        return new Uint8Array(buf.buffer, buf.byteOffset, buf.byteLength);
      },
    },
    crypto: {
      digest(alg, data) {
        const algo = String(alg || 'sha256').toLowerCase().replace('-', '');
        const hash = crypto.createHash(algo).update(toBuffer(data)).digest();
        return new Uint8Array(hash.buffer, hash.byteOffset, hash.byteLength);
      },
      randomUUID() {
        return crypto.randomUUID();
      },
      aesDecrypt(opts, ciphertext) {
        const keyBuf = toBuffer(opts.key);
        const ivBuf = opts.iv ? toBuffer(opts.iv) : Buffer.alloc(0);
        const mode = String(opts.mode || 'cbc').toLowerCase();
        const bits = keyBuf.length * 8;
        const alg = `aes-${bits}-${mode}`;
        const decipher = crypto.createDecipheriv(alg, keyBuf, mode === 'ecb' ? null : ivBuf);
        if (String(opts.padding || 'pkcs7').toLowerCase() === 'nopadding') {
          decipher.setAutoPadding(false);
        }
        const out = Buffer.concat([decipher.update(toBuffer(ciphertext)), decipher.final()]);
        return new Uint8Array(out.buffer, out.byteOffset, out.byteLength);
      },
    },
    html: {
      parse(html) {
        return wrapElement(parseHtmlTree(html));
      },
    },
    http: {
      async fetch(req) {
        const url = String(req.url || '');
        const method = String(req.method || 'GET').toUpperCase();
        const timeoutMs = Number(req.timeoutMs || 18000);
        const retries = Math.min(2, Math.max(0, Number(req.retry || 0)));
        const headers = { ...defaultHeaders, ...(req.headers || {}) };
        const cookieStr = getCookieHeader(url);
        if (cookieStr && !headers.Cookie && !headers.cookie) {
          headers.Cookie = cookieStr;
        }

        let body;
        if (req.body !== undefined && req.body !== null && method !== 'GET' && method !== 'HEAD') {
          if (typeof req.body === 'string' || req.body instanceof Uint8Array) {
            body = req.body;
          } else if (req.bodyType === 'form' || (headers['Content-Type'] || headers['content-type'] || '').includes('x-www-form-urlencoded')) {
            body = new URLSearchParams(req.body).toString();
          } else {
            body = JSON.stringify(req.body);
            if (!headers['Content-Type'] && !headers['content-type']) {
              headers['Content-Type'] = 'application/json';
            }
          }
        }

        let lastErr;
        for (let attempt = 0; attempt <= retries; attempt++) {
          const ctrl = new AbortController();
          const timer = setTimeout(() => ctrl.abort(), timeoutMs);
          try {
            const res = await fetch(url, {
              method,
              headers,
              body,
              redirect: req.redirect || 'follow',
              signal: ctrl.signal,
            });
            clearTimeout(timer);
            saveSetCookies(url, res.headers);

            const resHeaders = {};
            res.headers.forEach((v, k) => {
              resHeaders[k.toLowerCase()] = v;
            });

            let data;
            const rt = String(req.responseType || 'text').toLowerCase();
            if (rt === 'json') {
              const txt = await res.text();
              try {
                data = JSON.parse(txt);
              } catch {
                data = txt;
              }
            } else if (rt === 'bytes' || rt === 'arraybuffer') {
              data = new Uint8Array(await res.arrayBuffer());
            } else {
              data = await res.text();
            }

            return {
              ok: res.ok,
              status: res.status,
              url: res.url,
              headers: resHeaders,
              data,
            };
          } catch (err) {
            clearTimeout(timer);
            lastErr = err;
          }
        }
        throw new PluginError('NETWORK_ERROR', `上游网络请求失败: ${lastErr?.message || lastErr}`);
      },
    },
  };
}

function compileHppPlugin(scriptText, pluginId, defaultHeaders) {
  // Convert single-file ESM HPP 1.0 script (`export const meta = ...; export default function(hg) {...}`)
  // into a runnable function inside an isolated Node vm context.
  const transformed = String(scriptText)
    .replace(/export\s+const\s+meta\s*=/g, 'const meta =')
    .replace(/export\s+default\s+function/g, 'const __hpp_factory = function')
    .replace(/export\s+default\s+/g, 'const __hpp_factory = ');

  const wrapper = `
    ${transformed}
    ;({ meta: typeof meta !== 'undefined' ? meta : {}, factory: typeof __hpp_factory === 'function' ? __hpp_factory : null });
  `;

  const sandbox = {
    console,
    URL,
    URLSearchParams,
    TextEncoder,
    TextDecoder,
    Uint8Array,
    Int8Array,
    Uint16Array,
    Uint32Array,
    ArrayBuffer,
    DataView,
    atob: (s) => Buffer.from(String(s), 'base64').toString('binary'),
    btoa: (s) => Buffer.from(String(s), 'binary').toString('base64'),
    setTimeout,
    clearTimeout,
    unescape,
    escape,
    encodeURIComponent,
    decodeURIComponent,
    encodeURI,
    decodeURI,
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
  };

  const ctx = vm.createContext(sandbox);
  const loaded = vm.runInContext(wrapper, ctx, { timeout: 5000 });
  if (!loaded || typeof loaded.factory !== 'function') {
    throw new PluginError('INVALID_PLUGIN', '插件未导出默认工厂函数 export default function(hg)');
  }
  const mergedHeaders = { ...(loaded.meta?.defaultHeaders || {}), ...(defaultHeaders || {}) };
  const hg = createHgHost(loaded.meta?.id || pluginId || 'hpp', mergedHeaders);
  const instance = loaded.factory(hg);
  return { meta: loaded.meta || {}, instance, defaultHeaders: mergedHeaders };
}

async function resolvePluginScript({ script, remoteScriptUrl }) {
  if (script && String(script).trim().length > 20) {
    return String(script);
  }
  if (!remoteScriptUrl) {
    throw new PluginError('MISSING_SCRIPT', '插件既无本地脚本也无远程脚本地址');
  }
  const cached = pluginScriptCache.get(remoteScriptUrl);
  if (cached && Date.now() - cached.at < 10 * 60 * 1000) {
    return cached.script;
  }
  let res = await fetch(remoteScriptUrl, {
    headers: { 'User-Agent': 'OmniArchive-HPP/0.1' },
  });
  // Fallback for older imported subscriptions that resolved `subs/plugins/<id>.js`
  if (!res.ok && remoteScriptUrl.includes('/subs/plugins/')) {
    const fallbackUrl = remoteScriptUrl.replace('/subs/plugins/', '/plugins/');
    res = await fetch(fallbackUrl, {
      headers: { 'User-Agent': 'OmniArchive-HPP/0.1' },
    });
  }
  if (!res.ok) {
    throw new PluginError('SCRIPT_FETCH_FAILED', `拉取插件脚本失败（HTTP ${res.status}）: ${remoteScriptUrl}`);
  }
  const text = await res.text();
  pluginScriptCache.set(remoteScriptUrl, { script: text, at: Date.now() });
  return text;
}

function makeProxiedImageUrl(rawUrl, headers) {
  if (!rawUrl || !/^https?:\/\//i.test(rawUrl)) return rawUrl || '';
  const params = new URLSearchParams({ url: rawUrl });
  if (headers?.Referer) params.set('referer', headers.Referer);
  if (headers?.['User-Agent']) params.set('ua', headers['User-Agent']);
  return `/api/proxy/image?${params.toString()}`;
}

function makeProxiedMediaUrl(rawUrl, headers) {
  if (!rawUrl || !/^https?:\/\//i.test(rawUrl)) return rawUrl || '';
  const params = new URLSearchParams({ url: rawUrl });
  if (headers && Object.keys(headers).length > 0) {
    params.set('h', Buffer.from(JSON.stringify(headers), 'utf8').toString('base64url'));
  }
  return `/api/proxy/media?${params.toString()}`;
}

function decorateItems(items, defaultHeaders) {
  if (!Array.isArray(items)) return [];
  return items.map((item) => ({
    ...item,
    rawCover: item.cover || '',
    cover: item.cover ? makeProxiedImageUrl(item.cover, defaultHeaders) : '',
  }));
}

async function executeHppAction(body) {
  const script = await resolvePluginScript(body);
  const { meta, instance, defaultHeaders } = compileHppPlugin(
    script,
    body.pluginId,
    body.defaultHeaders,
  );
  const action = String(body.action || 'home');
  const params = body.params || {};
  const ctx = { signal: new AbortController().signal };

  if (action === 'home') {
    let categories = [];
    if (instance.catalog && typeof instance.catalog.getCategories === 'function') {
      try {
        categories = (await instance.catalog.getCategories(ctx)) || [];
      } catch {
        categories = [];
      }
    }

    let items = [];
    let sectionTitle = '最新发布';
    let next = null;

    if (params.categoryId && instance.catalog && typeof instance.catalog.list === 'function') {
      const cat = await instance.catalog.list(
        { categoryId: params.categoryId, cursor: params.cursor || null },
        ctx,
      );
      items = cat?.items || [];
      next = cat?.next ?? null;
      const found = categories.find((c) => String(c.id) === String(params.categoryId));
      if (found?.label) sectionTitle = found.label;
    } else if (instance.home && typeof instance.home.getSections === 'function') {
      const homeRes = await instance.home.getSections(params, ctx);
      const sections = homeRes?.items || [];
      for (const sec of sections) {
        if (Array.isArray(sec.items) && sec.items.length) {
          if (!items.length && sec.title) sectionTitle = sec.title;
          items.push(...sec.items);
        }
      }
      next = homeRes?.next ?? null;
    }

    if (!items.length && instance.catalog && typeof instance.catalog.list === 'function') {
      const firstCatId = params.categoryId || (categories[0] ? categories[0].id : '0');
      const cat = await instance.catalog.list(
        { categoryId: firstCatId, cursor: params.cursor || null },
        ctx,
      );
      items = cat?.items || [];
      next = cat?.next ?? null;
      if (categories[0]?.label) sectionTitle = categories[0].label;
    }

    return {
      meta,
      categories,
      sectionTitle,
      items: decorateItems(items, defaultHeaders),
      next,
    };
  }

  if (action === 'search') {
    if (!instance.search || typeof instance.search.search !== 'function') {
      return { items: [], next: null, unsupported: true };
    }
    const res = await instance.search.search(
      { query: params.query || '', cursor: params.cursor || null },
      ctx,
    );
    return {
      items: decorateItems(res?.items || [], defaultHeaders),
      next: res?.next ?? null,
    };
  }

  if (action === 'detail') {
    if (!instance.media || typeof instance.media.getDetail !== 'function') {
      throw new PluginError('UNSUPPORTED', '该插件未实现详情接口');
    }
    const detail = await instance.media.getDetail({ id: params.id }, ctx);
    return {
      ...detail,
      rawCover: detail?.cover || '',
      cover: detail?.cover ? makeProxiedImageUrl(detail.cover, defaultHeaders) : '',
    };
  }

  if (action === 'playback') {
    if (!instance.media || typeof instance.media.resolvePlayback !== 'function') {
      throw new PluginError('UNSUPPORTED', '该插件未实现播放解析接口');
    }
    const res = await instance.media.resolvePlayback(
      { episodeId: params.episodeId, mediaId: params.mediaId },
      ctx,
    );
    const streams = (res?.streams || []).map((s) => {
      const streamHeaders = { ...defaultHeaders, ...(s.headers || {}) };
      return {
        ...s,
        headers: streamHeaders,
        rawUrl: s.url,
        playUrl: makeProxiedMediaUrl(s.url, streamHeaders),
      };
    });
    return { ...res, streams };
  }

  throw new PluginError('INVALID_ACTION', `未知动作: ${action}`);
}

// ============================================================================
// HTTP Helpers & HLS Playlist Rewriter
// ============================================================================

function setCors(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Range');
  res.setHeader('Access-Control-Expose-Headers', 'Content-Length, Content-Range, Content-Type');
}

function sendJson(res, status, payload) {
  setCors(res);
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify(payload));
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', (c) => {
      total += c.length;
      if (total > 12 * 1024 * 1024) {
        reject(new Error('Body too large'));
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => {
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}'));
      } catch (err) {
        reject(err);
      }
    });
    req.on('error', reject);
  });
}

function rewriteHlsPlaylist(m3u8Text, baseUrl, headersParam) {
  const resolveAndWrap = (uri) => {
    const abs = new URL(uri.trim(), baseUrl).toString();
    const qs = new URLSearchParams({ url: abs });
    if (headersParam) qs.set('h', headersParam);
    return `/api/proxy/media?${qs.toString()}`;
  };

  return m3u8Text
    .split(/\r?\n/)
    .map((line) => {
      const trimmed = line.trim();
      if (!trimmed) return line;
      if (trimmed.startsWith('#')) {
        // Rewrite URI="..." inside #EXT-X-KEY, #EXT-X-MAP, #EXT-X-MEDIA
        return line.replace(/URI="([^"]+)"/g, (_, u) => `URI="${resolveAndWrap(u)}"`);
      }
      return resolveAndWrap(trimmed);
    })
    .join('\n');
}

async function handleProxyFetch(urlObj, res) {
  const target = urlObj.searchParams.get('url');
  if (!target || !/^https?:\/\//i.test(target)) {
    return sendJson(res, 400, { error: 'Missing valid http(s) url' });
  }
  try {
    const upstream = await fetch(target, {
      headers: { 'User-Agent': 'OmniArchive/0.1' },
    });
    const buf = Buffer.from(await upstream.arrayBuffer());
    setCors(res);
    res.writeHead(upstream.status, {
      'Content-Type': upstream.headers.get('content-type') || 'text/plain; charset=utf-8',
    });
    res.end(buf);
  } catch (err) {
    sendJson(res, 502, { error: `Proxy fetch failed: ${err.message}` });
  }
}

async function handleProxyImage(urlObj, res) {
  const target = urlObj.searchParams.get('url');
  if (!target || !/^https?:\/\//i.test(target)) {
    res.writeHead(400);
    return res.end('Bad image url');
  }
  const headers = {
    'User-Agent': urlObj.searchParams.get('ua') || 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36',
  };
  const referer = urlObj.searchParams.get('referer');
  if (referer) headers.Referer = referer;

  try {
    const upstream = await fetch(target, { headers });
    const buf = Buffer.from(await upstream.arrayBuffer());
    setCors(res);
    res.writeHead(upstream.status, {
      'Content-Type': upstream.headers.get('content-type') || 'image/jpeg',
      'Cache-Control': 'public, max-age=3600',
    });
    res.end(buf);
  } catch (err) {
    res.writeHead(502);
    res.end(`Image proxy failed: ${err.message}`);
  }
}

async function handleProxyMedia(urlObj, req, res) {
  const target = urlObj.searchParams.get('url');
  if (!target || !/^https?:\/\//i.test(target)) {
    return sendJson(res, 400, { error: 'Missing valid media url' });
  }
  const hParam = urlObj.searchParams.get('h') || '';
  let customHeaders = {};
  if (hParam) {
    try {
      customHeaders = JSON.parse(Buffer.from(hParam, 'base64url').toString('utf8'));
    } catch {
      customHeaders = {};
    }
  }
  const headers = {
    'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36',
    ...customHeaders,
  };
  if (req.headers.range) {
    headers.Range = req.headers.range;
  }

  try {
    const upstream = await fetch(target, { headers, redirect: 'follow' });
    const contentType = (upstream.headers.get('content-type') || '').toLowerCase();
    const isM3u8 =
      target.toLowerCase().includes('.m3u8') ||
      contentType.includes('mpegurl') ||
      contentType.includes('x-mpegurl');

    if (isM3u8 && upstream.ok) {
      const text = await upstream.text();
      if (text.includes('#EXTM3U')) {
        const rewritten = rewriteHlsPlaylist(text, upstream.url || target, hParam);
        setCors(res);
        res.writeHead(200, {
          'Content-Type': 'application/vnd.apple.mpegurl; charset=utf-8',
          'Cache-Control': 'no-cache',
        });
        return res.end(rewritten);
      }
      setCors(res);
      res.writeHead(200, { 'Content-Type': contentType || 'text/plain; charset=utf-8' });
      return res.end(text);
    }

    setCors(res);
    const outHeaders = {
      'Content-Type': upstream.headers.get('content-type') || 'application/octet-stream',
    };
    for (const key of ['content-length', 'content-range', 'accept-ranges']) {
      const val = upstream.headers.get(key);
      if (val) outHeaders[key] = val;
    }
    res.writeHead(upstream.status, outHeaders);
    if (!upstream.body) return res.end();

    const reader = upstream.body.getReader();
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (res.writableEnded) break;
      res.write(Buffer.from(value));
    }
    res.end();
  } catch (err) {
    if (!res.headersSent) {
      sendJson(res, 502, { error: `Media proxy failed: ${err.message}` });
    } else {
      res.end();
    }
  }
}

function serveStaticFile(urlPath, res) {
  let rel = decodeURIComponent(urlPath.split('?')[0]);
  if (rel === '/' || rel === '') rel = '/index.html';
  const filePath = path.normalize(path.join(WEB_DIR, rel));
  if (!filePath.startsWith(WEB_DIR)) {
    res.writeHead(403);
    return res.end('Forbidden');
  }
  const targetPath = fs.existsSync(filePath) && fs.statSync(filePath).isFile()
    ? filePath
    : path.join(WEB_DIR, 'index.html');

  if (!fs.existsSync(targetPath)) {
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
    return res.end('build/web not found. Run `flutter build web` first.');
  }

  const ext = path.extname(targetPath).toLowerCase();
  res.writeHead(200, {
    'Content-Type': MIME_TYPES[ext] || 'application/octet-stream',
    'Cache-Control': ext === '.html' || ext === '.js' ? 'no-cache' : 'public, max-age=3600',
  });
  fs.createReadStream(targetPath).pipe(res);
}

const server = http.createServer(async (req, res) => {
  if (req.method === 'OPTIONS') {
    setCors(res);
    res.writeHead(204);
    return res.end();
  }

  const urlObj = new URL(req.url || '/', `http://${req.headers.host || `${HOST}:${PORT}`}`);

  if (urlObj.pathname === '/api/health') {
    return sendJson(res, 200, {
      ok: true,
      runtimes: [
        'hpp-1.0',
        'maccms-tvbox',
        'kazumi-anime',
        'm3u-playlist',
        'venera-js',
        'legado-json',
        'wenku8-relay',
      ],
      hlsProxy: true,
    });
  }
  if (urlObj.pathname === '/api/proxy/fetch') {
    return handleProxyFetch(urlObj, res);
  }
  if (urlObj.pathname === '/api/proxy/image') {
    return handleProxyImage(urlObj, res);
  }
  if (urlObj.pathname === '/api/proxy/media') {
    return handleProxyMedia(urlObj, req, res);
  }

  const sharedHelpers = {
    parseHtmlTree,
    queryAll,
    getCookieHeader,
    saveSetCookies,
    cookieJar,
    makeProxiedImageUrl,
    makeProxiedMediaUrl,
  };

  if (urlObj.pathname === '/api/hpp/run' && req.method === 'POST') {
    try {
      const body = await readJsonBody(req);
      const data = await executeHppAction(body);
      const count = Array.isArray(data?.items)
        ? data.items.length
        : (Array.isArray(data?.streams) ? data.streams.length : 1);
      process.stdout.write(
        `[HPP] ${body.action || 'home'} ${body.pluginId || body.remoteScriptUrl || ''} -> ok (${count})\n`,
      );
      return sendJson(res, 200, { ok: true, data });
    } catch (err) {
      process.stdout.write(`[HPP] ERROR -> ${err?.message || err}\n`);
      return sendJson(res, 500, {
        ok: false,
        code: err?.code || 'HPP_RUNTIME_ERROR',
        error: err?.message || String(err),
      });
    }
  }
  if (urlObj.pathname === '/api/venera/run' && req.method === 'POST') {
    try {
      const body = await readJsonBody(req);
      const data = await executeVeneraAction(body, sharedHelpers);
      process.stdout.write(`[VENERA] ${body.action || 'explore'} -> ok\n`);
      return sendJson(res, 200, { ok: true, data });
    } catch (err) {
      process.stdout.write(`[VENERA] ERROR -> ${err?.message || err}\n`);
      return sendJson(res, 500, {
        ok: false,
        error: err?.message || String(err),
      });
    }
  }
  if (urlObj.pathname === '/api/legado/run' && req.method === 'POST') {
    try {
      const body = await readJsonBody(req);
      const data = await executeLegadoAction(body, sharedHelpers);
      process.stdout.write(`[LEGADO] ${body.action || 'explore'} -> ok\n`);
      return sendJson(res, 200, { ok: true, data });
    } catch (err) {
      process.stdout.write(`[LEGADO] ERROR -> ${err?.message || err}\n`);
      return sendJson(res, 500, {
        ok: false,
        error: err?.message || String(err),
      });
    }
  }
  if (urlObj.pathname === '/api/wenku8/run' && req.method === 'POST') {
    try {
      const body = await readJsonBody(req);
      const data = await executeWenku8Action(body, sharedHelpers);
      process.stdout.write(`[WENKU8] ${body.wenkuAction || ''} -> ok\n`);
      return sendJson(res, 200, { ok: true, data });
    } catch (err) {
      process.stdout.write(`[WENKU8] ERROR -> ${err?.message || err}\n`);
      return sendJson(res, 500, {
        ok: false,
        error: err?.message || String(err),
      });
    }
  }
  if (urlObj.pathname === '/api/maccms/run' && req.method === 'POST') {
    try {
      const body = await readJsonBody(req);
      const data = await executeMacCmsAction(body, sharedHelpers);
      const count = Array.isArray(data?.items) ? data.items.length : 1;
      process.stdout.write(`[MACCMS] ${body.action || 'home'} -> ok (${count})\n`);
      return sendJson(res, 200, { ok: true, data });
    } catch (err) {
      process.stdout.write(`[MACCMS] ERROR -> ${err?.message || err}\n`);
      return sendJson(res, 500, {
        ok: false,
        error: err?.message || String(err),
      });
    }
  }
  if (urlObj.pathname === '/api/kazumi/run' && req.method === 'POST') {
    try {
      const body = await readJsonBody(req);
      const data = await executeKazumiAction(body, sharedHelpers);
      const count = Array.isArray(data?.items) ? data.items.length : 1;
      process.stdout.write(`[KAZUMI] ${body.action || 'search'} -> ok (${count})\n`);
      return sendJson(res, 200, { ok: true, data });
    } catch (err) {
      process.stdout.write(`[KAZUMI] ERROR -> ${err?.message || err}\n`);
      return sendJson(res, 500, {
        ok: false,
        error: err?.message || String(err),
      });
    }
  }

  serveStaticFile(urlObj.pathname, res);
});

server.listen(PORT, HOST, () => {
  process.stdout.write(
    `OmniArchive Web Preview + HPP 1.0 Runtime listening at http://${HOST}:${PORT}/\n`,
  );
});
