// The light translator: Bergamot (Mozilla, MPL-2.0) inside a hidden page.
// Files come as scripts with base64 (a page off the disk may not read files
// otherwise): put(name, text).
var Module = {};
var T = (function () {
  var got = {}, models = {}, service = null, said = {}, starting = null;
  function bytes(b64) {
    var s = atob(b64), n = s.length, a = new Uint8Array(n);
    for (var i = 0; i < n; i++) a[i] = s.charCodeAt(i);
    return a;
  }
  function script(src) {
    return new Promise(function (ok, no) {
      var e = document.createElement('script');
      e.src = src;
      e.onload = function () { e.remove(); ok(); };
      e.onerror = function () { e.remove(); no(new Error('no file ' + src)); };
      document.head.appendChild(e);
    });
  }
  function take(name) {
    var b = got[name];
    delete got[name];
    if (!b) throw new Error('no part ' + name);
    return b;
  }
  var GEMM = {
    int8_prepare_a: 'int8PrepareAFallback',
    int8_prepare_b: 'int8PrepareBFallback',
    int8_prepare_b_from_transposed: 'int8PrepareBFromTransposedFallback',
    int8_prepare_b_from_quantized_transposed:
      'int8PrepareBFromQuantizedTransposedFallback',
    int8_prepare_bias: 'int8PrepareBiasFallback',
    int8_multiply_and_add_bias: 'int8MultiplyAndAddBiasFallback',
    int8_select_columns_of_b: 'int8SelectColumnsOfBFallback'
  };
  function start() {
    return starting = starting || script('engine_wasm.js').then(function () {
      return new Promise(function (ok, no) {
        var gemm = {};
        Object.keys(GEMM).forEach(function (k) {
          gemm[k] = function () {
            return Module.asm[GEMM[k]].apply(null, arguments);
          };
        });
        Module.instantiateWasm = function (info, accept) {
          info.wasm_gemm = gemm;
          WebAssembly.instantiate(take('wasm'), info).then(function (r) {
            accept(r.instance);
          }).catch(no);
          return {};
        };
        Module.onRuntimeInitialized = ok;
        Module.onAbort = function (e) { no(new Error('' + e)); };
        script('engine.js').catch(no);
      });
    }).then(function () {
      service = new Module.BlockingService({cacheSize: 0});
    });
  }
  function memory(b, align) {
    var m = new Module.AlignedMemory(b.byteLength, align);
    m.getByteArrayView().set(new Int8Array(b.buffer, b.byteOffset, b.length));
    return m;
  }
  var CONFIG = [
    'beam-size: 1', 'normalize: 1.0', 'word-penalty: 0', 'cpu-threads: 0',
    'gemm-precision: int8shiftAlphaAll', 'skip-cost: true', 'alignment: soft',
    'quiet: true', 'quiet-translation: true', 'max-length-break: 128',
    'mini-batch-words: 1024', 'workspace: 128', 'max-length-factor: 2.0', ''
  ].join('\n');
  function load(pair) {
    if (models[pair]) return Promise.resolve();
    return script(pair + '.js').then(function () {
      var v = new Module.AlignedMemoryList();
      if (got.vocab) v.push_back(memory(take('vocab'), 64));
      else {
        v.push_back(memory(take('srcvocab'), 64));
        v.push_back(memory(take('trgvocab'), 64));
      }
      models[pair] = new Module.TranslationModel(
        CONFIG, memory(take('model'), 256), memory(take('lex'), 64), v, null);
    });
  }
  function run(pairs, texts) {
    var input = new Module.VectorString();
    var options = new Module.VectorResponseOptions();
    texts.forEach(function (t) {
      input.push_back(t);
      options.push_back({alignment: false, html: false, qualityScores: false});
    });
    var m = pairs.map(function (p) { return models[p]; });
    var r = m.length > 1
      ? service.translateViaPivoting(m[0], m[1], input, options)
      : service.translate(m[0], input, options);
    var out = texts.map(function (_, i) { return r.get(i).getTranslatedText(); });
    [r, input, options].forEach(function (x) { x.delete(); });
    return out;
  }
  window.put = function (name, b64) { got[name] = bytes(b64); };
  return {
    // Asks for texts by way of the pairs; the answer is picked up by poll.
    ask: function (id, pairs, texts) {
      said[id] = '';
      start().then(function () {
        // Two models at the most: the phone's memory.
        Object.keys(models).forEach(function (p) {
          if (pairs.indexOf(p) < 0) { models[p].delete(); delete models[p]; }
        });
        return pairs.reduce(function (a, p) {
          return a.then(function () { return load(p); });
        }, Promise.resolve());
      }).then(function () {
        said[id] = JSON.stringify({ok: run(pairs, texts)});
      }).catch(function (e) {
        said[id] = JSON.stringify({error: '' + (e && e.message || e)});
      });
      return 'ok';
    },
    poll: function (id) {
      var x = said[id];
      if (x === undefined) return JSON.stringify({error: 'lost'});
      if (x) delete said[id];
      return x;
    }
  };
})();
