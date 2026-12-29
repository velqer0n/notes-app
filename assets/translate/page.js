// The hidden page of the light translator. Every address it asks for is
// answered by the app (LightPage.kt): there is no way to the network.
var T = (function () {
  // One way at a time; ended when another is wanted or nothing is for a while.
  var worker = null, way = '', idle = 0;
  function end() {
    if (worker) worker.terminate();
    worker = null;
    way = '';
  }
  function step(pair, texts) {
    if (way !== pair) end();
    if (!worker) worker = new Worker('engine_worker.js');
    way = pair;
    return new Promise(function (ok, no) {
      worker.onmessage = function (e) {
        e.data.ok ? ok(e.data.ok) : no(new Error(e.data.error));
      };
      worker.onerror = function (e) { no(new Error(e.message || 'worker')); };
      worker.postMessage({way: pair, texts: texts});
    });
  }
  return {
    end: end,
    ask: function (id, pairs, texts) {
      clearTimeout(idle);
      pairs.reduce(function (a, p) {
        return a.then(function (t) { return step(p, t); });
      }, Promise.resolve(texts)).then(function (t) {
        Out.say(id, JSON.stringify({ok: t}));
      }).catch(function (e) {
        // Broken inside once, it is not to be trusted.
        end();
        Out.say(id, JSON.stringify({error: '' + (e && e.message || e)}));
      }).then(function () { idle = setTimeout(end, 60000); });
    }
  };
})();
