// bridge.js
// 随心听书 iOS 内置的插件运行环境：DOM 解析、CSS 选择器、宿主能力 this.host 与 JSON 工具。
// 原生侧只提供最小的同步 I/O 钩子（__n 开头），其余全部在这里用纯 JavaScript 实现。

var __fl_sources = [];
var __fl_sourcesById = {};

function registerSource(src) {
  if (!src || typeof src !== 'object') throw new Error('registerSource 需要一个源对象');
  if (!src.id) throw new Error('源缺少 id');
  src.id = String(src.id);
  if (!src.host) src.host = host;
  if (src.name === undefined || src.name === null) src.name = '';
  if (src.url === undefined || src.url === null) src.url = '';
  if (__fl_sourcesById[src.id]) {
    var old = __fl_sourcesById[src.id];
    old.__replaced = true;
  }
  var list = [];
  for (var i = 0; i < __fl_sources.length; i++) {
    if (__fl_sources[i].id !== src.id) list.push(__fl_sources[i]);
  }
  list.push(src);
  __fl_sources = list;
  __fl_sourcesById[src.id] = src;
}

// ===================== 基础工具 =====================

function __fl_isArray(v) {
  return Object.prototype.toString.call(v) === '[object Array]';
}

function at(obj, path) {
  if (obj === null || obj === undefined) return null;
  if (path === undefined || path === null || path === '') return obj;
  var parts = String(path).split('.');
  var cur = obj;
  for (var i = 0; i < parts.length; i++) {
    if (cur === null || cur === undefined) return null;
    var k = parts[i];
    if (__fl_isArray(cur)) {
      if (k === 'length') { cur = cur.length; continue; }
      var idx = parseInt(k, 10);
      cur = isNaN(idx) ? undefined : cur[idx];
    } else if (typeof cur === 'object') {
      cur = cur[k];
    } else {
      return null;
    }
  }
  return cur === undefined ? null : cur;
}

function str(obj, path) {
  var v = at(obj, path);
  if (v === null || v === undefined) return '';
  if (typeof v === 'object') return '';
  return String(v);
}

function int(obj, path, def) {
  var v = at(obj, path);
  var n = parseInt(v, 10);
  if (isNaN(n)) return def === undefined ? 0 : def;
  return n;
}

function items(obj, path) {
  var v = at(obj, path);
  return __fl_isArray(v) ? v : [];
}

function regexInt(text, re, def) {
  try {
    var m = re.exec(String(text === null || text === undefined ? '' : text));
    if (m && m[1] !== undefined) {
      var n = parseInt(m[1], 10);
      if (!isNaN(n)) return n;
    }
  } catch (e) {}
  return def === undefined ? 0 : def;
}

function parseJson(text) {
  if (text === null || text === undefined) return null;
  if (typeof text === 'object') return text;
  var t = String(text).replace(/^\uFEFF/, '').trim();
  if (!t) return null;
  try { return JSON.parse(t); } catch (e) {}
  var m = /^[\w$.]+\s*\(([\s\S]*)\)\s*;?$/.exec(t);
  if (m) {
    try { return JSON.parse(m[1]); } catch (e1) {}
  }
  var i = t.search(/[\{\[]/);
  if (i > 0) {
    try { return JSON.parse(t.substring(i)); } catch (e2) {}
  }
  var j = t.lastIndexOf('}');
  if (j > 0) {
    try { return JSON.parse(t.substring(0, j + 1)); } catch (e3) {}
  }
  return null;
}

function __fl_toString(v) {
  if (v === null || v === undefined) return '';
  if (typeof v === 'string') return v;
  return String(v);
}

// ===================== HTML 解析 =====================

var __HTML_VOID = { area: 1, base: 1, br: 1, col: 1, embed: 1, hr: 1, img: 1, input: 1, link: 1, meta: 1, param: 1, source: 1, track: 1, wbr: 1 };
var __HTML_RAW = { script: 1, style: 1, textarea: 1, title: 1 };
var __BLOCK_CLOSE_P = { p: 1, div: 1, ul: 1, ol: 1, li: 1, table: 1, h1: 1, h2: 1, h3: 1, h4: 1, h5: 1, h6: 1, section: 1, article: 1, header: 1, footer: 1, dl: 1, dt: 1, dd: 1, form: 1, blockquote: 1, pre: 1 };

function decodeEntities(s) {
  if (!s || s.indexOf('&') < 0) return s || '';
  var map = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: '\u00a0', copy: '©', reg: '®', hellip: '…', mdash: '—', ndash: '–', ldquo: '“', rdquo: '”', lsquo: '‘', rsquo: '’', middot: '·', times: '×', laquo: '«', raquo: '»', bull: '•', yen: '¥', deg: '°' };
  return s.replace(/&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z][a-zA-Z0-9]*);/g, function (m, e) {
    if (e.charAt(0) === '#') {
      var code = (e.charAt(1) === 'x' || e.charAt(1) === 'X') ? parseInt(e.substring(2), 16) : parseInt(e.substring(1), 10);
      if (!isNaN(code) && code > 0) {
        try { return String.fromCodePoint(code); } catch (err) { return ''; }
      }
      return m;
    }
    var v = map[e.toLowerCase()];
    return v !== undefined ? v : m;
  });
}

function __findTagEnd(html, start) {
  var quote = '';
  for (var i = start; i < html.length; i++) {
    var ch = html.charAt(i);
    if (quote) {
      if (ch === quote) quote = '';
    } else if (ch === '"' || ch === "'") {
      quote = ch;
    } else if (ch === '>') {
      return i;
    }
  }
  return -1;
}

function __parseAttrs(str) {
  var attrs = {};
  if (!str) return attrs;
  var re = /([a-zA-Z_:][a-zA-Z0-9_:.-]*)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;
  var m;
  while ((m = re.exec(str)) !== null) {
    var key = m[1].toLowerCase();
    var val = m[2] !== undefined ? m[2] : (m[3] !== undefined ? m[3] : (m[4] !== undefined ? m[4] : ''));
    if (!(key in attrs)) attrs[key] = decodeEntities(val);
  }
  return attrs;
}

function HtmlNode(tag, attrs) {
  this.tagName = tag || '';
  this.attrs = attrs || {};
  this.kids = [];
  this.parentNode = null;
  this.baseUrl = '';
}

function parseHtmlString(html, baseUrl) {
  html = __fl_toString(html);
  var doc = new HtmlNode('#document', {});
  doc.baseUrl = baseUrl || '';
  var stack = [doc];
  var i = 0;
  var n = html.length;

  function top() { return stack[stack.length - 1]; }
  function appendText(t) {
    if (!t) return;
    var c = top().kids;
    if (c.length && typeof c[c.length - 1] === 'string') c[c.length - 1] += t;
    else c.push(t);
  }

  while (i < n) {
    var lt = html.indexOf('<', i);
    if (lt < 0) { appendText(decodeEntities(html.substring(i))); break; }
    if (lt > i) appendText(decodeEntities(html.substring(i, lt)));
    if (html.substr(lt, 4) === '<!--') {
      var endc = html.indexOf('-->', lt + 4);
      i = endc < 0 ? n : endc + 3;
      continue;
    }
    if (html.charAt(lt + 1) === '!' || html.charAt(lt + 1) === '?') {
      var ge = html.indexOf('>', lt);
      i = ge < 0 ? n : ge + 1;
      continue;
    }
    var gt = __findTagEnd(html, lt + 1);
    if (gt < 0) { appendText(decodeEntities(html.substring(lt))); break; }
    var inner = html.substring(lt + 1, gt);
    i = gt + 1;

    if (inner.charAt(0) === '/') {
      var cname = inner.substring(1).replace(/\s+.*$/, '').toLowerCase();
      for (var k = stack.length - 1; k > 0; k--) {
        if (stack[k].tagName === cname) { stack.length = k; break; }
      }
      continue;
    }

    var selfClose = /\/\s*$/.test(inner);
    if (selfClose) inner = inner.replace(/\/\s*$/, '');
    var nameMatch = /^([a-zA-Z][a-zA-Z0-9:_-]*)/.exec(inner);
    if (!nameMatch) { appendText(decodeEntities(html.substring(lt, gt + 1))); continue; }
    var tname = nameMatch[1].toLowerCase();
    var attrs = __parseAttrs(inner.substring(nameMatch[0].length));

    var t = top();
    if (tname === 'li' && t.tagName === 'li') stack.pop();
    else if ((tname === 'dt' || tname === 'dd') && (t.tagName === 'dt' || t.tagName === 'dd')) stack.pop();
    else if (tname === 'tr' && t.tagName === 'tr') stack.pop();
    else if ((tname === 'td' || tname === 'th') && (t.tagName === 'td' || t.tagName === 'th')) stack.pop();
    else if (tname === 'option' && t.tagName === 'option') stack.pop();
    else if (__BLOCK_CLOSE_P[tname] && t.tagName === 'p') stack.pop();

    var node = new HtmlNode(tname, attrs);
    node.parentNode = top();
    top().kids.push(node);

    if (__HTML_VOID[tname] || selfClose) continue;
    stack.push(node);
    if (__HTML_RAW[tname]) {
      var closeRe = new RegExp('</' + tname + '\\s*>', 'i');
      var rest = html.substring(i);
      var mm = closeRe.exec(rest);
      var raw;
      if (mm) { raw = rest.substring(0, mm.index); i = i + mm.index + mm[0].length; }
      else { raw = rest; i = n; }
      if (tname === 'textarea' || tname === 'title') raw = decodeEntities(raw);
      if (raw) node.kids.push(raw);
      stack.pop();
    }
  }
  return doc;
}

function __docOf(node) {
  var cur = node;
  while (cur && cur.parentNode) cur = cur.parentNode;
  return cur;
}

function __resolveUrl(base, rel) {
  if (!rel) return '';
  rel = String(rel).replace(/^\s+|\s+$/g, '');
  if (!rel) return '';
  if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(rel)) return rel;
  if (rel.indexOf('//') === 0) {
    var pm = /^([a-zA-Z][a-zA-Z0-9+.-]*:)/.exec(base || '');
    return (pm ? pm[1] : 'http:') + rel;
  }
  if (!base) return rel;
  var m = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^\/?#]+)([^?#]*)/.exec(base);
  if (!m) return rel;
  var scheme = m[1];
  var hostPart = m[2];
  var path = m[3] || '/';
  if (rel.charAt(0) === '/') return scheme + '//' + hostPart + rel;
  if (rel.charAt(0) === '?') return scheme + '//' + hostPart + path + rel;
  if (rel.charAt(0) === '#') return base;
  var dir = path.substring(0, path.lastIndexOf('/') + 1);
  if (!dir) dir = '/';
  var joined = dir + rel;
  var parts = joined.split('/');
  var out = [];
  for (var i = 0; i < parts.length; i++) {
    var p = parts[i];
    if (p === '.') continue;
    if (p === '..') { if (out.length > 1) out.pop(); continue; }
    out.push(p);
  }
  return scheme + '//' + hostPart + out.join('/');
}

function __collectElements(node, out) {
  for (var i = 0; i < node.kids.length; i++) {
    var c = node.kids[i];
    if (typeof c === 'string') continue;
    out.push(c);
    __collectElements(c, out);
  }
}

function __splitTopLevel(str, sep) {
  var out = [];
  var buf = '';
  var depth = 0;
  var quote = '';
  for (var i = 0; i < str.length; i++) {
    var ch = str.charAt(i);
    if (quote) { buf += ch; if (ch === quote) quote = ''; continue; }
    if (ch === '[' || ch === '(') depth++;
    if (ch === ']' || ch === ')') depth = Math.max(0, depth - 1);
    if (ch === '"' || ch === "'") quote = ch;
    if (ch === sep && depth === 0) { out.push(buf); buf = ''; continue; }
    buf += ch;
  }
  out.push(buf);
  return out;
}

function __tokenizeGroup(g) {
  var out = [];
  var buf = '';
  var depth = 0;
  var quote = '';
  var pendingSpace = false;

  function flushBuf() {
    if (buf) { out.push(buf); buf = ''; }
  }
  for (var i = 0; i < g.length; i++) {
    var ch = g.charAt(i);
    if (quote) { buf += ch; if (ch === quote) quote = ''; continue; }
    if (ch === '[') { depth++; buf += ch; continue; }
    if (ch === ']') { depth = Math.max(0, depth - 1); buf += ch; continue; }
    if (ch === '"' || ch === "'") { quote = ch; buf += ch; continue; }
    if (depth > 0) { buf += ch; continue; }
    if (ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r' || ch === '\f') {
      flushBuf();
      if (out.length) pendingSpace = true;
      continue;
    }
    if (ch === '>' || ch === '+' || ch === '~') {
      flushBuf();
      out.push('>');
      pendingSpace = false;
      continue;
    }
    if (pendingSpace) { out.push(' '); pendingSpace = false; }
    buf += ch;
  }
  flushBuf();
  return out;
}

function __parseCompound(part) {
  var c = { tag: '', id: '', classes: [], attrs: [] };
  part = part.trim();
  if (!part || part === '*') return c;
  var i = 0;
  var re = /^([a-zA-Z][a-zA-Z0-9_-]*)|^#([a-zA-Z0-9_-]+)|^\.([a-zA-Z0-9_-]+)|^\[([^\]]+)\]/;
  while (i < part.length) {
    var m = re.exec(part.substring(i));
    if (!m) { i++; continue; }
    if (m[1] !== undefined && m[1] !== null) {
      if (!c.tagName) c.tagName = m[1].toLowerCase();
    } else if (m[2] !== undefined && m[2] !== null) {
      c.id = m[2];
    } else if (m[3] !== undefined && m[3] !== null) {
      c.classes.push(m[3]);
    } else if (m[4] !== undefined && m[4] !== null) {
      var a = m[4];
      var am = /^\s*([a-zA-Z_:][a-zA-Z0-9_:.-]*)\s*(?:([~|^$*]?=)\s*(?:"([^"]*)"|'([^']*)'|([^\]]*)))?\s*$/.exec(a);
      if (am) {
        var val = am[3] !== undefined ? am[3] : (am[4] !== undefined ? am[4] : (am[5] !== undefined ? am[5].trim() : ''));
        c.attrs.push({ name: am[1].toLowerCase(), op: am[2] || '', value: val });
      }
    }
    i += m[0].length;
  }
  return c;
}

function __parseSelector(selector) {
  selector = __fl_toString(selector).trim();
  if (!selector) return [];
  var groups = [];
  var rawGroups = __splitTopLevel(selector, ',');
  for (var gi = 0; gi < rawGroups.length; gi++) {
    var g = rawGroups[gi].trim();
    if (!g) continue;
    var tokens = __tokenizeGroup(g);
    var steps = [];
    var comb = null;
    for (var ti = 0; ti < tokens.length; ti++) {
      var tk = tokens[ti];
      if (tk === '>' || tk === ' ') { comb = tk; continue; }
      steps.push({ sel: __parseCompound(tk), comb: comb });
      comb = ' ';
    }
    if (steps.length) groups.push(steps);
  }
  return groups;
}

function __matchCompound(node, c) {
  if (!node || !node.tagName || node.tagName.charAt(0) === '#') return false;
  if (c.tagName && node.tagName !== c.tagName) return false;
  if (c.id && node.attrs.id !== c.id) return false;
  if (c.classes.length) {
    var cls = ' ' + (node.attrs['class'] || '').replace(/\s+/g, ' ') + ' ';
    for (var i = 0; i < c.classes.length; i++) {
      if (cls.indexOf(' ' + c.classes[i] + ' ') < 0) return false;
    }
  }
  for (var j = 0; j < c.attrs.length; j++) {
    var rule = c.attrs[j];
    var has = Object.prototype.hasOwnProperty.call(node.attrs, rule.name);
    if (!rule.op) { if (!has) return false; continue; }
    if (!has) return false;
    var v = String(node.attrs[rule.name]);
    var t = String(rule.value);
    if (rule.op === '=') { if (v !== t) return false; }
    else if (rule.op === '^=') { if (t && v.indexOf(t) !== 0) return false; }
    else if (rule.op === '$=') { if (t && v.lastIndexOf(t) !== v.length - t.length) return false; }
    else if (rule.op === '*=') { if (t && v.indexOf(t) < 0) return false; }
    else if (rule.op === '~=') { if ((' ' + v.replace(/\s+/g, ' ') + ' ').indexOf(' ' + t + ' ') < 0) return false; }
    else if (rule.op === '|=') { if (v !== t && v.indexOf(t + '-') !== 0) return false; }
  }
  return true;
}

function __matchChain(node, steps, idx) {
  if (!node || !node.tagName || node.tagName.charAt(0) === '#') return false;
  if (!__matchCompound(node, steps[idx].sel)) return false;
  if (idx === 0) return true;
  var comb = steps[idx].comb;
  if (comb === '>') return __matchChain(node.parentNode, steps, idx - 1);
  var p = node.parentNode;
  while (p && p.tagName && p.tagName.charAt(0) !== '#') {
    if (__matchChain(p, steps, idx - 1)) return true;
    p = p.parentNode;
  }
  return false;
}

function __serializeChildren(node) {
  var out = [];
  for (var i = 0; i < node.kids.length; i++) {
    var c = node.kids[i];
    if (typeof c === 'string') { out.push(c); continue; }
    out.push(__outerHtml(c));
  }
  return out.join('');
}

function __outerHtml(node) {
  if (!node || !node.tagName) return '';
  if (node.tagName.charAt(0) === '#') return __serializeChildren(node);
  var attrsStr = '';
  for (var k in node.attrs) {
    if (Object.prototype.hasOwnProperty.call(node.attrs, k)) {
      attrsStr += ' ' + k + '="' + String(node.attrs[k]).replace(/"/g, '&quot;') + '"';
    }
  }
  if (__HTML_VOID[node.tagName]) return '<' + node.tagName + attrsStr + '>';
  var inner = (node.tagName === 'script' || node.tagName === 'style')
    ? (typeof node.kids[0] === 'string' ? node.kids[0] : __serializeChildren(node))
    : __serializeChildren(node);
  return '<' + node.tagName + attrsStr + '>' + inner + '</' + node.tagName + '>';
}

function __textOf(node) {
  var buf = [];
  (function walk(n) {
    for (var i = 0; i < n.kids.length; i++) {
      var c = n.kids[i];
      if (typeof c === 'string') { buf.push(c); continue; }
      if (c.tagName === 'script' || c.tagName === 'style' || c.tagName === 'noscript') continue;
      walk(c);
    }
  })(node);
  return buf.join(' ').replace(/\s+/g, ' ').replace(/^\s+|\s+$/g, '');
}

function __ownTextOf(node) {
  var buf = [];
  for (var i = 0; i < node.kids.length; i++) {
    var c = node.kids[i];
    if (typeof c === 'string') buf.push(c);
  }
  return buf.join(' ').replace(/\s+/g, ' ').replace(/^\s+|\s+$/g, '');
}

HtmlNode.prototype.exists = function () { return !!this.tagName && this.tagName.charAt(0) !== '#'; };

HtmlNode.prototype.select = function (selector) {
  var groups = __parseSelector(selector);
  if (!groups.length) return [];
  var all = [];
  __collectElements(this, all);
  var res = [];
  for (var i = 0; i < all.length; i++) {
    for (var g = 0; g < groups.length; g++) {
      if (__matchChain(all[i], groups[g], groups[g].length - 1)) { res.push(all[i]); break; }
    }
  }
  return res;
};

HtmlNode.prototype.first = function (selector) {
  if (!selector) return __FL_EMPTY;
  var list = this.select(selector);
  return list.length ? list[0] : __FL_EMPTY;
};

HtmlNode.prototype.text = function () { return __textOf(this); };
HtmlNode.prototype.ownText = function () { return __ownTextOf(this); };

HtmlNode.prototype.attr = function (name) {
  if (!name) return '';
  var v = this.attrs[String(name).toLowerCase()];
  return v === undefined || v === null ? '' : String(v);
};

HtmlNode.prototype.absUrl = function (name) {
  var v = this.attr(name);
  if (!v) return '';
  var root = __docOf(this);
  return __resolveUrl(root ? root.baseUrl : '', v);
};

HtmlNode.prototype.html = function () { return __serializeChildren(this); };
HtmlNode.prototype.outerHtml = function () { return __outerHtml(this); };
HtmlNode.prototype.tag = function () { var t = this.tagName; return (t === '#document' || !t) ? '' : t; };

HtmlNode.prototype.hasClass = function (name) {
  if (!name) return false;
  var cls = ' ' + (this.attrs['class'] || '').replace(/\s+/g, ' ') + ' ';
  return cls.indexOf(' ' + name + ' ') >= 0;
};

HtmlNode.prototype.children = function () {
  var out = [];
  for (var i = 0; i < this.kids.length; i++) {
    if (typeof this.kids[i] !== 'string') out.push(this.kids[i]);
  }
  return out;
};

HtmlNode.prototype.parent = function () {
  if (this.parentNode && this.parentNode.tagName && this.parentNode.tagName.charAt(0) !== '#') return this.parentNode;
  return __FL_EMPTY;
};

HtmlNode.prototype.byId = function (id) {
  var root = __docOf(this);
  var all = [];
  __collectElements(root, all);
  for (var i = 0; i < all.length; i++) {
    if (all[i].attrs.id === id) return all[i];
  }
  return __FL_EMPTY;
};

var __FL_EMPTY = new HtmlNode('', {});
__FL_EMPTY.exists = function () { return false; };
__FL_EMPTY.first = function () { return __FL_EMPTY; };
__FL_EMPTY.select = function () { return []; };
__FL_EMPTY.parent = function () { return __FL_EMPTY; };
__FL_EMPTY.byId = function () { return __FL_EMPTY; };

function parseHtml(html, baseUrl) {
  return parseHtmlString(html, baseUrl || '');
}

// ===================== 宿主能力 =====================

var __FL_DEFAULT_AUDIO_RE = /\.(m4a|mp3|m4b|flac|aac|ogg|wav|mp4|aa3|ac3|wma|m3u8)(\?|$)/i;

function __fl_defaultAudioValidate(url) {
  url = String(url || '');
  if (!/^https?:\/\//i.test(url)) return false;
  return __FL_DEFAULT_AUDIO_RE.test(url);
}

function __fl_parseOptions(options) {
  if (!options) return {};
  if (typeof options === 'object') return options;
  try { return JSON.parse(String(options)); } catch (e) { return {}; }
}

function __fl_request(url, options) {
  var json = __nRequest(String(url), JSON.stringify(__fl_parseOptions(options) || {}));
  var r = null;
  try { r = JSON.parse(String(json)); } catch (e) {}
  if (!r) return { status: 0, url: String(url), body: '', error: '网络请求失败' };
  return r;
}

function __fl_throwHttp(r, url) {
  if (r.error) {
    var e = new Error(r.error);
    e.status = r.status || 0;
    e.url = r.url || url;
    throw e;
  }
  if (r.status < 200 || r.status >= 300) {
    var e2 = new Error('HTTP ' + r.status);
    e2.status = r.status;
    e2.url = r.url || url;
    throw e2;
  }
}

var host = {
  getString: function (url, options) {
    var r = __fl_request(url, options);
    __fl_throwHttp(r, url);
    return r.body === undefined || r.body === null ? '' : String(r.body);
  },

  getHtml: function (url, options) {
    var r = __fl_request(url, options);
    __fl_throwHttp(r, url);
    return parseHtmlString(r.body || '', r.url || url);
  },

  getJson: function (url, options) {
    var text = host.getString(url, options);
    return parseJson(text);
  },

  getStrings: function (urls, options, concurrency) {
    var out = [];
    if (!urls) return out;
    if (typeof __nRequestBatch === 'function') {
      try {
        var arr = JSON.parse(String(__nRequestBatch(JSON.stringify(urls.map(function (u) { return String(u); })), JSON.stringify(__fl_parseOptions(options) || {}), concurrency || 4)));
        if (arr && Object.prototype.toString.call(arr) === '[object Array]') {
          for (var k = 0; k < urls.length; k++) out.push(arr[k] === null || arr[k] === undefined ? null : String(arr[k]));
          return out;
        }
      } catch (eB) {}
    }
    for (var i = 0; i < urls.length; i++) {
      try {
        var r = __fl_request(urls[i], options);
        if (!r.error && r.status >= 200 && r.status < 300) out.push(String(r.body || ''));
        else out.push(null);
      } catch (e) {
        out.push(null);
      }
    }
    return out;
  },

  finalUrl: function (url, options) {
    var opts = __fl_parseOptions(options) || {};
    opts.__finalOnly = true;
    var r = __fl_request(url, opts);
    return r.url || String(url);
  },

  fetch: function (url, options) {
    var r = __fl_request(url, options);
    return { status: r.status || 0, body: r.body || '' };
  },

  status: function (url, options) {
    var code = __nStatus(String(url), JSON.stringify(__fl_parseOptions(options) || {}));
    var n = parseInt(code, 10);
    return isNaN(n) ? 0 : n;
  },

  parseHtml: function (html, baseUrl) {
    return parseHtmlString(html, baseUrl || '');
  },

  cookies: function (url) {
    return String(__nCookies(String(url || '')) || '');
  },

  webViewUA: function () {
    return String(__nWebViewUA() || '');
  },

  userAgent: function (desktop) {
    return String(__nUserAgent(desktop ? 1 : 0) || '');
  },

  getPref: function (key, def) {
    var v = __nPrefGet(String(key));
    if (v === null || v === undefined || v === '') return def === undefined ? '' : def;
    return String(v);
  },

  setPref: function (key, value) {
    __nPrefSet(String(key), __fl_toString(value));
  },

  toast: function (message) {
    try { __nToast(__fl_toString(message)); } catch (e) {}
  },

  log: function (message) {
    try { __nLog(__fl_toString(message)); } catch (e) {}
  },

  progress: function (info) {
    try { __nProgress(info === null || info === undefined ? '' : __fl_toString(info)); } catch (e) {}
  },

  sleep: function (ms) {
    var n = parseInt(ms, 10);
    if (isNaN(n) || n <= 0) return;
    __nSleep(n);
  },

  readCache: function (name) {
    var v = __nCacheRead(String(name));
    return v === null || v === undefined ? '' : String(v);
  },

  writeCache: function (name, text) {
    __nCacheWrite(String(name), __fl_toString(text));
  },

  cacheAge: function (name) {
    var n = Number(__nCacheAge(String(name)));
    return isNaN(n) ? -1 : n;
  },

  base64Decode: function (s) { return String(__nBase64Decode(__fl_toString(s)) || ''); },
  base64Encode: function (s) { return String(__nBase64Encode(__fl_toString(s)) || ''); },
  md5: function (s) { return String(__nMD5(__fl_toString(s)) || ''); },
  sha256: function (s) { return String(__nSHA256(__fl_toString(s)) || ''); },
  uuid: function () { return String(__nUUID() || ''); },
  htmlDecode: function (s) { return String(__nHtmlDecode(__fl_toString(s)) || ''); },

  aesEcbDecrypt: function (data, keyHex) {
    try {
      return String(__nAesEcbDecrypt(__fl_toString(data), __fl_toString(keyHex)) || '');
    } catch (e) {
      return '';
    }
  },

  render: function (url, options) {
    options = __fl_parseOptions(options) || {};
    var timeout = options.timeout || 16000;
    var deadline = Date.now() + timeout;
    var lastError = null;
    while (Date.now() < deadline) {
      try {
        var rawRender = String(__nRenderOnce(String(url), JSON.stringify({
          desktop: !!options.desktop,
          nativeUA: !!options.nativeUA,
          script: options.script ? String(options.script) : '',
          waitMs: options.waitMs || 1200
        })));
        var renderResp = null;
        try { renderResp = JSON.parse(rawRender); } catch (eR) {}
        if (!renderResp || !renderResp.ok) {
          var renderErr = new Error((renderResp && renderResp.error) ? renderResp.error : '页面加载失败');
          if (renderResp && renderResp.cancelled) renderErr.cancelled = true;
          throw renderErr;
        }
        var html = String(renderResp.html || '');
        if (typeof options.parse === 'function') {
          var parsed = options.parse(html);
          if (parsed !== '' && parsed !== null && parsed !== undefined && parsed !== false) return parsed;
        } else {
          return html;
        }
      } catch (e) {
        lastError = e;
        if (e && e.cancelled) throw e;
      }
      host.sleep(700);
    }
    throw lastError || new Error('页面加载超时');
  },

  sniff: function (url, options) {
    options = __fl_parseOptions(options) || {};
    var timeout = options.timeout || 16000;
    var deadline = Date.now() + timeout;
    var validate = typeof options.validate === 'function' ? options.validate : __fl_defaultAudioValidate;
    while (Date.now() < deadline) {
      try {
        var json = String(__nSniffOnce(String(url), JSON.stringify({
          desktop: !!options.desktop,
          nativeUA: !!options.nativeUA,
          script: options.script ? String(options.script) : '',
          waitMs: options.waitMs || 3500
        })));
        var sniffResp = null;
        try { sniffResp = JSON.parse(json); } catch (eS) {}
        if (!sniffResp || !sniffResp.ok) throw new Error((sniffResp && sniffResp.error) ? sniffResp.error : '嗅探失败');
        var list = sniffResp.urls || [];
        for (var i = 0; i < list.length; i++) {
          var candidate = list[i];
          if (typeof candidate !== 'string' || !candidate) continue;
          try { if (validate(candidate)) return candidate; } catch (e2) {}
        }
      } catch (e3) {}
      host.sleep(600);
    }
    throw new Error('没有嗅探到音频地址');
  }
};

// ===================== 供原生调用的入口 =====================

function __sourceDescriptors() {
  var out = [];
  for (var i = 0; i < __fl_sources.length; i++) {
    var s = __fl_sources[i];
    if (!s || s.__replaced) continue;
    var config = [];
    try { if (__fl_isArray(s.config)) config = s.config; } catch (e) {}
    out.push({
      id: String(s.id),
      name: __fl_toString(s.name),
      url: __fl_toString(s.url),
      description: __fl_toString(s.description || s.desc),
      group: s.group ? __fl_toString(s.group) : '听书',
      enabledByDefault: s.enabledByDefault !== false,
      hasSearch: typeof s.search === 'function',
      hasCategory: typeof s.categoryMenus === 'function',
      hasAudio: typeof s.audio === 'function',
      hasLogin: typeof s.loginUrl === 'string' && s.loginUrl.length > 0,
      configJson: JSON.stringify(config),
      loginUrl: s.loginUrl ? __fl_toString(s.loginUrl) : '',
      loginDesktop: s.loginDesktop === true
    });
  }
  return JSON.stringify(out);
}

function __callSource(id, method, argsJson) {
  var src = __fl_sourcesById[id];
  if (!src) {
    return JSON.stringify({ ok: false, error: '源不存在：' + id });
  }
  var args = [];
  try { args = JSON.parse(argsJson || '[]') || []; } catch (e) { args = []; }
  try {
    var result;
    if (method === 'audio') {
      var episodeUrl = args[0];
      var r = null;
      if (typeof src.audio === 'function') r = src.audio(episodeUrl);
      if (r === null || r === undefined || r === '') r = { url: episodeUrl };
      if (typeof r === 'string') r = { url: r };
      if (typeof r === 'object') {
        var audioUrl = r.url || r.src || episodeUrl;
        var headers = {};
        if (typeof src.audioHeaders === 'function') {
          try {
            var h = src.audioHeaders(audioUrl);
            if (h && typeof h === 'object') {
              for (var hk in h) {
                if (Object.prototype.hasOwnProperty.call(h, hk)) headers[hk] = String(h[hk]);
              }
            }
          } catch (eH) {}
        }
        if (r.headers && typeof r.headers === 'object') {
          for (var hk2 in r.headers) {
            if (Object.prototype.hasOwnProperty.call(r.headers, hk2)) headers[hk2] = String(r.headers[hk2]);
          }
        }
        result = { url: String(audioUrl), headers: headers };
      } else {
        result = { url: String(episodeUrl), headers: {} };
      }
    } else if (method === 'bookDetail') {
      if (typeof src.bookDetail !== 'function') throw new Error('源不支持读取书籍详情');
      var loadEp = args.length > 1 ? !!args[1] : true;
      var loadFull = args.length > 2 ? !!args[2] : true;
      result = src.bookDetail(args[0], loadEp, loadFull);
    } else if (method === 'sniffAudio') {
      var sniffUrl = String(args[0] || '');
      var sr = host.sniff(sniffUrl, { desktop: true, timeout: 15000, waitMs: 4500 });
      if (typeof sr === 'string') sr = { url: sr, headers: {} };
      if (!sr || typeof sr !== 'object') sr = { url: sniffUrl, headers: {} };
      if (!sr.headers) sr.headers = {};
      if (!sr.url) sr.url = sniffUrl;
      result = sr;
    } else if (method === 'categoryMenus') {
      result = typeof src.categoryMenus === 'function' ? src.categoryMenus() : [];
    } else if (method === 'updateEpisodes') {
      if (typeof src.updateEpisodes !== 'function') return JSON.stringify({ ok: true, result: null });
      result = src.updateEpisodes(args[0], args[1] || []);
    } else {
      var fn = src[method];
      if (typeof fn !== 'function') throw new Error('源不支持 ' + method);
      result = fn.apply(src, args);
    }
    if (result === undefined) result = null;
    return JSON.stringify({ ok: true, result: result });
  } catch (err) {
    var msg = (err && err.message) ? String(err.message) : String(err);
    var status = (err && err.status) ? Number(err.status) : 0;
    return JSON.stringify({ ok: false, error: msg, status: status });
  }
}

function __coverHeaders(sourceId, coverUrl) {
  var src = __fl_sourcesById[sourceId];
  if (!src || typeof src.coverHeaders !== 'function') return JSON.stringify({});
  try {
    var h = src.coverHeaders(String(coverUrl || ''));
    if (!h || typeof h !== 'object') return JSON.stringify({});
    var out = {};
    for (var k in h) {
      if (Object.prototype.hasOwnProperty.call(h, k)) out[k] = String(h[k]);
    }
    return JSON.stringify(out);
  } catch (e) {
    return JSON.stringify({});
  }
}

function __checkLogin(sourceId) {
  var src = __fl_sourcesById[sourceId];
  if (!src) return JSON.stringify({ ok: false, error: '源不存在' });
  if (typeof src.checkLogin !== 'function') return JSON.stringify({ ok: true, result: '' });
  try {
    var r = src.checkLogin();
    if (r === false || r === null || r === undefined) return JSON.stringify({ ok: false, error: '未登录' });
    return JSON.stringify({ ok: true, result: r === true ? '已登录' : String(r) });
  } catch (err) {
    return JSON.stringify({ ok: false, error: (err && err.message) ? String(err.message) : '未登录' });
  }
}

function __notifyPlaybackState(state) {
  for (var i = 0; i < __fl_sources.length; i++) {
    var s = __fl_sources[i];
    if (s && typeof s.onPlaybackState === 'function') {
      try { s.onPlaybackState(String(state)); } catch (e) {}
    }
  }
}