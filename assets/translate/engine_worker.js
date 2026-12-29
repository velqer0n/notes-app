// One way of the light translator: Bergamot (Mozilla, MPL-2.0) with one
// network, some 400 MB when it works. The page ends it to give all back.
var Module = {};
// Apart from the engine's own names, which are global.
(function () {
  var model = null, service = null, starting = null;
  // Null = there is no such file.
  function bytes(name) {
    return fetch(name).then(function (r) {
      return r.ok ? r.arrayBuffer() : null;
    });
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
    return starting = starting || bytes('engine.wasm').then(function (wasm) {
      return new Promise(function (ok, no) {
        var gemm = {};
        Object.keys(GEMM).forEach(function (k) {
          gemm[k] = function () {
            return Module.asm[GEMM[k]].apply(null, arguments);
          };
        });
        Module.instantiateWasm = function (info, accept) {
          info.wasm_gemm = gemm;
          WebAssembly.instantiate(wasm, info).then(function (r) {
            accept(r.instance);
          }).catch(no);
          return {};
        };
        Module.onRuntimeInitialized = ok;
        Module.onAbort = function (e) { no(new Error('' + e)); };
        importScripts('engine.js');
      });
    }).then(function () {
      service = new Module.BlockingService({cacheSize: 0});
    });
  }
  // One file straight into the engine: no second copy is kept.
  function memory(name, align) {
    return bytes(name).then(function (b) {
      if (!b) return null;
      var m = new Module.AlignedMemory(b.byteLength, align);
      m.getByteArrayView().set(new Int8Array(b));
      return m;
    });
  }
  var CONFIG = [
    'beam-size: 1', 'normalize: 1.0', 'word-penalty: 0', 'cpu-threads: 0',
    'gemm-precision: int8shiftAlphaAll', 'skip-cost: true', 'alignment: soft',
    'quiet: true', 'quiet-translation: true', 'max-length-break: 128',
    'mini-batch-words: 1024', 'workspace: 128', 'max-length-factor: 2.0', ''
  ].join('\n');
  function load(pair) {
    if (model) return Promise.resolve();
    var v = new Module.AlignedMemoryList(), lex;
    return memory(pair + '.vocab', 64).then(function (m) {
      if (m) { v.push_back(m); return; }
      return memory(pair + '.srcvocab', 64).then(function (m) {
        v.push_back(m);
        return memory(pair + '.trgvocab', 64);
      }).then(function (m) { v.push_back(m); });
    }).then(function () { return memory(pair + '.lex', 64); })
      .then(function (m) { lex = m; return memory(pair + '.model', 256); })
      .then(function (m) {
        if (!m || !lex) throw new Error('no files of ' + pair);
        model = new Module.TranslationModel(CONFIG, m, lex, v, null);
      });
  }
  function run(texts) {
    var input = new Module.VectorString();
    var options = new Module.VectorResponseOptions();
    texts.forEach(function (t) {
      input.push_back(t);
      options.push_back({alignment: false, html: false, qualityScores: false});
    });
    var r = service.translate(model, input, options);
    var out = texts.map(function (_, i) { return r.get(i).getTranslatedText(); });
    [r, input, options].forEach(function (x) { x.delete(); });
    return out;
  }
  onmessage = function (e) {
    start().then(function () { return load(e.data.way); }).then(function () {
      postMessage({ok: run(e.data.texts)});
    }).catch(function (x) {
      postMessage({error: '' + (x && x.message || x)});
    });
  };
})();
