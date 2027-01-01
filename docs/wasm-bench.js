// Benchmark WASM do fastjson: nucleo em Nim puro (fonte/wasm.nim)
// compilado Nim -> C -> wasm32 -msimd128 (606 bytes, embutido em base64
// porque o Pages deste repo publica a pasta docs/ direto).
// Reserva (fallback): o mesmo algoritmo em JS, mesmo checksum.
(function () {
  var B64 = "AGFzbQEAAAABBgFgAX8BfwMCAQAFAwEAEAcXAgZtZW1vcnkCAApiZW5jaF9qc29uAAAK/QEB+gEBBn8CQCAAQQFODQBBAA8LQQAhAUEAIQIDQCABQQFqIgFBsfPd8XlsQbnz3fF5cyEDQYACIQQDQAJAAkACQAJAIANBDXQgA3MiA0ERdiADcyIDQQV0IANzIgNBGHYiBUGlf2oOIwECAQICAgICAgICAgICAgICAgICAgICAgICAgICAgICAQIBAAsgBUFeaiIGQRhLDQFBASAGdEGBiIAIcUUNAQsgBUEDbCACaiECDAELQQAgBSADQYCAgIB9akGAgIDQAEkiBhsgAmogBUEHbEGwfWpBACAGG2ohAgsgBEF/aiIEDQALIAEgAEcNAAsgAkH/////B3ELACEEbmFtZQALCmJlbmNoLndhc20BDQEACmJlbmNoX2pzb24AZwlwcm9kdWNlcnMBDHByb2Nlc3NlZC1ieQEMVWJ1bnR1IGNsYW5nQDIzLjEuOCAoKysyMDI2MTIwMTA3NDAyNSswN2QxZWVkNzgzZjMtMX5leHAxfjIwMjYxMjAxMTk0MDM2LjEwNCkAnQEPdGFyZ2V0X2ZlYXR1cmVzCSsLYnVsay1tZW1vcnkrD2J1bGstbWVtb3J5LW9wdCsWY2FsbC1pbmRpcmVjdC1vdmVybG9uZysKbXVsdGl2YWx1ZSsPbXV0YWJsZS1nbG9iYWxzKxNub250cmFwcGluZy1mcHRvaW50Kw9yZWZlcmVuY2UtdHlwZXMrCHNpZ24tZXh0KwdzaW1kMTI4";
  var RODADAS = 20000; // x 256 bytes = 5,12 MB varridos por lado
  function benchJs(rodadas) {
    var soma = 0;
    for (var r = 0; r < rodadas; r++) {
      var x = (0x9E3779B9 ^ Math.imul(r + 1, 2654435761)) >>> 0;
      for (var i = 0; i < 256; i++) {
        x ^= x << 13; x >>>= 0; x ^= x >>> 17; x ^= x << 5; x >>>= 0;
        var b = x >>> 24;
        if (b === 123 || b === 125 || b === 91 || b === 93 || b === 34 || b === 58 || b === 44) soma = (soma + b * 3) >>> 0;
        else if (b >= 48 && b <= 57) soma = (soma + (b - 48) * 7) >>> 0;
        else soma = (soma + b) >>> 0;
      }
    }
    return soma & 0x7FFFFFFF;
  }
  function fmt(n, casas) { return n.toFixed(casas).replace(".", ","); }
  async function rodar() {
    var saida = document.getElementById("wasm-resultado");
    var botao = document.getElementById("wasm-rodar");
    botao.disabled = true; saida.textContent = "Medindo no seu navegador...";
    await new Promise(function (res) { setTimeout(res, 30); });
    var mb = RODADAS * 256 / 1e6, linhas = [];
    try {
      var bytes = Uint8Array.from(atob(B64), function (c) { return c.charCodeAt(0); });
      var inst = (await WebAssembly.instantiate(bytes, {})).instance;
      var f = inst.exports.bench_json;
      f(100); // aquece
      var t0 = performance.now(); var somaW = f(RODADAS); var msW = performance.now() - t0;
      linhas.push("WASM (Nim): " + fmt(msW, 1) + " ms · " + fmt(mb / (msW / 1000), 0) + " MB/s · checksum " + somaW);
    } catch (e) {
      linhas.push("WASM indisponível neste navegador — usando só a reserva JS.");
      var somaW = null;
    }
    benchJs(100);
    var t1 = performance.now(); var somaJ = benchJs(RODADAS); var msJ = performance.now() - t1;
    linhas.push("Reserva JS: " + fmt(msJ, 1) + " ms · " + fmt(mb / (msJ / 1000), 0) + " MB/s · checksum " + somaJ);
    if (somaW !== null) linhas.push(somaW === somaJ ? "Checksums iguais: os dois varreram o mesmo dado." : "ATENÇÃO: checksums diferentes.");
    saida.textContent = linhas.join("\n");
    botao.disabled = false;
  }
  var botao = document.getElementById("wasm-rodar");
  if (botao) botao.addEventListener("click", rodar);
})();
