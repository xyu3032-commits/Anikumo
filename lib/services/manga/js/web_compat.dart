import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_qjs/flutter_qjs.dart';

import '../manga_http.dart';

String resolveMangaUrl(String input, String? base) {
  final text = input.trim();
  var uri = base == null ? Uri.parse(text) : Uri.parse(base).resolve(text);
  if (!uri.hasScheme || (const {'http', 'https'}.contains(uri.scheme) && uri.host.isEmpty)) {
    throw const FormatException('Invalid URL');
  }
  if (uri.hasAuthority && uri.path.isEmpty) uri = uri.replace(path: '/');
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  final credentials = uri.userInfo.split(':');
  return jsonEncode({
    'href': uri.toString(), 'protocol': '${uri.scheme}:', 'hostname': host,
    'port': uri.hasPort ? '${uri.port}' : '', 'pathname': uri.path,
    'username': credentials.first, 'password': credentials.skip(1).join(':'),
    'search': uri.query.isEmpty ? '' : '?${uri.query}',
    'hash': uri.fragment.isEmpty ? '' : '#${uri.fragment}',
  });
}

void bindMangaWeb(JSInvokable setter) {
  final timers = <int, ({Timer timer, Completer<bool> done})>{};
  final secure = Random.secure();
  setter.invoke(['__mangaUrl', resolveMangaUrl]);
  setter.invoke(['__mangaEncode', (String text) => utf8.encode(jsonDecode(text) as String)]);
  setter.invoke(['__mangaText', (Uint8List bytes, String type) => jsonEncode(decodeMangaText(bytes, type))]);
  setter.invoke(['__mangaBase64', (String text, bool encode) => encode
      ? base64Encode(latin1.encode(jsonDecode(text) as String)) : jsonEncode(latin1.decode(base64Decode(text)))]);
  setter.invoke(['__mangaRandom', (int length) {
    RangeError.checkValueInInterval(length, 0, 65536);
    final bytes = Uint8List(length);
    for (var index = 0; index < length; index++) {
      bytes[index] = secure.nextInt(256);
    }
    return bytes;
  }]);
  setter.invoke(['__mangaTimer', (int id, int delay) {
    final pending = timers.remove(id);
    pending?.timer.cancel();
    pending?.done.complete(false);
    if (delay < 0) return null;
    if (timers.length >= 1024) throw StateError('Too many timers');
    final done = Completer<bool>();
    final timer = Timer(Duration(milliseconds: delay), () {
      timers.remove(id);
      done.complete(true);
    });
    timers[id] = (timer: timer, done: done);
    return done.future;
  }]);
}

const mangaWebScript = r'''
(() => {
  const root = globalThis;
  function scalar(text) {
    return Array.from(String(text), char => {
      const code = char.codePointAt(0);
      return code >= 0xd800 && code <= 0xdfff ? '\ufffd' : char;
    }).join('');
  }
  function escapePart(text) {
    return encodeURIComponent(scalar(text)).replace(/%20/g, '+')
      .replace(/[!'()~]/g, char => '%' + char.charCodeAt(0).toString(16).toUpperCase());
  }
  function unescapePart(text) {
    text = text.replace(/\+/g, ' ');
    try { return decodeURIComponent(text); } catch (_) { return text; }
  }
  root.URLSearchParams = class URLSearchParams {
    constructor(init = '') {
      this._pairs = [];
      this._notify = () => {};
      if (typeof init === 'string') {
        for (const field of init.replace(/^\?/, '').split('&')) {
          if (!field) continue;
          const parts = field.split('=');
          this.append(unescapePart(parts.shift()), unescapePart(parts.join('=')));
        }
      } else if (init != null) {
        for (const item of (init[Symbol.iterator] ? init : Object.entries(init))) {
          const pair = Array.from(item);
          if (pair.length !== 2) throw new TypeError('Expected a pair');
          this.append(...pair);
        }
      }
    }
    get size() { return this._pairs.length; }
    append(name,value) { this._pairs.push([scalar(name),scalar(value)]); this._notify(); }
    getAll(name) { return this._pairs.filter(pair => pair[0] === String(name)).map(pair => pair[1]); }
    get(name) { const values = this.getAll(name); return values.length ? values[0] : null; }
    has(name,value) { return this.getAll(name).some(item => value === undefined || item === String(value)); }
    delete(name,value) {
      this._pairs = this._pairs.filter(pair => pair[0] !== String(name) ||
        (value !== undefined && pair[1] !== String(value)));
      this._notify();
    }
    set(name,value) {
      name = scalar(name);
      const first = this._pairs.find(pair => pair[0] === name);
      if (!first) return this.append(name,value);
      first[1] = scalar(value);
      this._pairs = this._pairs.filter(pair => pair === first || pair[0] !== name);
      this._notify();
    }
    sort() {
      this._pairs.sort((left,right) => left[0] < right[0] ? -1 : left[0] > right[0] ? 1 : 0);
      this._notify();
    }
    *entries() { for (let index = 0; index < this.size; index++) yield this._pairs[index].slice(); }
    *keys() { for (const pair of this) yield pair[0]; }
    *values() { for (const pair of this) yield pair[1]; }
    [Symbol.iterator]() { return this.entries(); }
    forEach(fn,receiver) { for (const pair of this) fn.call(receiver,pair[1],pair[0],this); }
    toString() { return this._pairs.map(pair => pair.map(escapePart).join('=')).join('&'); }
  };
  root.URL = class URL {
    constructor(input,base) {
      this._params = new URLSearchParams();
      this._params._notify = () => { this.search = this._params.toString(); };
      this._parse(input,base);
    }
    _parse(input,base) {
      try { this._parts = JSON.parse(__mangaUrl(String(input), base === undefined ? null : String(base))); }
      catch (_) { throw new TypeError('Invalid URL'); }
      this._params._pairs = new URLSearchParams(this.search)._pairs;
    }
    _update(changes) {
      const parts = Object.assign({},this._parts,changes);
      const auth = parts.username || parts.password ? parts.username + (parts.password ? ':' + parts.password : '') + '@' : '';
      const authority = parts.hostname ? '//' + auth + parts.hostname + (parts.port ? ':' + parts.port : '') : '';
      this._parse(parts.protocol + authority + parts.pathname + parts.search + parts.hash);
    }
    static canParse(input,base) { try { new URL(input,base); return true; } catch (_) { return false; } }
    get href() { return this._parts.href; }
    set href(value) { this._parse(value); }
    get searchParams() { return this._params; }
    get host() { return this.hostname + (this.port ? ':' + this.port : ''); }
    set host(value) { const next = new URL(this.protocol + '//' + value); this._update({hostname:next.hostname,port:next.port}); }
    get origin() { return /^(https?|wss?|ftp):$/.test(this.protocol) ? this.protocol + '//' + this.host : 'null'; }
    toString() { return this.href; }
    toJSON() { return this.href; }
  };
  for (const field of ['username','password','hostname','port','protocol','pathname','search','hash']) {
    Object.defineProperty(URL.prototype,field,{
      get() { return this._parts[field]; },
      set(value) {
        value = String(value);
        if (field === 'protocol') value = value.replace(/:?$/, ':');
        if (field === 'pathname') value = '/' + value.replace(/^\//,'').replace(/\?/g,'%3F').replace(/#/g,'%23');
        if (field === 'search' && value) value = '?' + value.replace(/^\?/,'').replace(/#/g,'%23');
        if (field === 'hash' && value) value = '#' + value.replace(/^#/,'');
        this._update({[field]:value});
      }
    });
  }
  root.TextEncoder = class TextEncoder {
    get encoding() { return 'utf-8'; }
    encode(value = '') { return new Uint8Array(__mangaEncode(JSON.stringify(scalar(value)))); }
    encodeInto(value, target) {
      if (!(target instanceof Uint8Array)) throw new TypeError('Expected Uint8Array');
      const text = scalar(value);
      let read = 0, written = 0;
      for (const char of text) {
        const code = char.codePointAt(0);
        const count = code < 128 ? 1 : code < 2048 ? 2 : code < 65536 ? 3 : 4;
        if (written + count > target.length) break;
        read += char.length; written += count;
      }
      target.set(this.encode(text.slice(0,read)));
      return {read,written};
    }
  };
  root.__mangaDecode = (input,type) => {
    if (input == null || input.byteLength === 0) return '';
    if (ArrayBuffer.isView(input)) {
      const {buffer,byteOffset,byteLength} = input;
      input = byteLength === buffer.byteLength ? buffer : buffer.slice(byteOffset,byteOffset+byteLength);
    }
    if (!(input instanceof ArrayBuffer)) throw new TypeError('Expected BufferSource');
    return JSON.parse(__mangaText(input,type || ''));
  };
  root.TextDecoder = class TextDecoder {
    constructor(label = 'utf-8') { this.encoding = String(label).toLowerCase(); }
    decode(input) { return __mangaDecode(input,'charset=' + this.encoding); }
  };
  root.atob = value => {
    let text = String(value).replace(/[\t\n\f\r ]/g,'');
    if (text.length % 4 === 0) text = text.replace(/={1,2}$/,'');
    if (/[^A-Za-z0-9+/]/.test(text) || text.length % 4 === 1) throw new TypeError('Invalid base64');
    return JSON.parse(__mangaBase64(text.padEnd(Math.ceil(text.length/4)*4,'='),false));
  };
  root.btoa = value => {
    if (/[^\x00-\xff]/.test(String(value))) throw new TypeError('Expected Latin-1');
    return __mangaBase64(JSON.stringify(String(value)),true);
  };
  const crypto = root.crypto || (root.crypto = {});
  crypto.getRandomValues = view => {
    if (!ArrayBuffer.isView(view) || !/^\[object (?:U?Int|Uint|BigInt|BigUint)\d+(?:Clamped)?Array\]$/.test(Object.prototype.toString.call(view))) {
      throw new TypeError('Expected integer typed array');
    }
    if (view.byteLength > 65536) throw new RangeError('QuotaExceededError');
    if (view.byteLength) new Uint8Array(view.buffer,view.byteOffset,view.byteLength).set(new Uint8Array(__mangaRandom(view.byteLength)));
    return view;
  };
  crypto.randomUUID = () => {
    const bytes = crypto.getRandomValues(new Uint8Array(16));
    bytes[6] = (bytes[6] & 15) | 64; bytes[8] = (bytes[8] & 63) | 128;
    return Array.from(bytes,(value,index) => ([4,6,8,10].includes(index) ? '-' : '') + value.toString(16).padStart(2,'0')).join('');
  };
  root.__mangaError = (error,stage = 'JS') => {
    const message = String(error && error.message || error);
    const stack = String(error && error.stack || '').split('\n').filter(line => /\bat\s/.test(line)).slice(0,3);
    return [stage + ': ' + (error && error.name || 'Error') + ': ' + message,...stack].join('\n')
      .replace(/(https?:\/\/)[^\s/@]+@/gi,'$1').replace(/(https?:\/\/[^\s?#]+)[?#][^\s]*/gi,'$1')
      .replace(/(cookie|authorization|token|password|api[-_]?key)["']?\s*[:=][^\n]*/gi,'$1: ***').slice(0,700);
  };
  let next = 0;
  const active = new Set();
  function schedule(repeat,callback,ms,...args) {
    if (typeof callback !== 'function') throw new TypeError('Expected timer callback');
    const id = ++next;
    const delay = Math.max(repeat ? 1 : 0, Number(ms) | 0);
    function arm() {
      __mangaTimer(id,delay).then(ready => {
        if (!ready || !active.has(id)) return;
        if (!repeat) active.delete(id);
        try { callback.apply(root,args); }
        catch (error) { if (typeof console !== 'undefined' && console.error) console.error(__mangaError(error,'timer')); }
        finally { if (repeat && active.has(id)) arm(); }
      });
    }
    arm(); active.add(id); return id;
  }
  root.setTimeout = schedule.bind(null,false);
  root.setInterval = schedule.bind(null,true);
  root.clearInterval = root.clearTimeout = id => { if (active.delete(Number(id))) __mangaTimer(Number(id),-1); };
  if (!root.queueMicrotask) root.queueMicrotask = fn => Promise.resolve().then(fn);
})();
''';
