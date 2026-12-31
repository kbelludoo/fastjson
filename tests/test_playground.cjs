// Run with Node after compiling docs/fonte/app.nim to docs/app.js.
// Exercises the actual generated bundle and public button handler, no network.
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const { runInNewContext } = require('node:vm');
const { test } = require('node:test');
const assert = require('node:assert/strict');
const root = resolve(__dirname, '..');
const config = readFileSync(resolve(root, 'docs/index.html'), 'utf8')
  .match(/<script id="config" type="application\/json">([\s\S]*?)<\/script>/)[1];
let click;
const elements = {
  config: { textContent: config }, ferramenta: {}, entrada: { value: '{}' },
  resultado: {}, calcular: { addEventListener: (event, fn) => { click = fn; } }
};
runInNewContext(readFileSync(process.env.PLAYGROUND_BUNDLE || resolve(root, 'docs/app.js'), 'utf8'), {
  document: { getElementById: id => elements[id] }, console
});
function render(input) {
  elements.entrada.value = input;
  click({});
  return elements.resultado.innerHTML;
}
function pretty(html) {
  return html.match(/<h3>Formatado<\/h3><pre>([\s\S]*?)<\/pre>/)[1]
    .replaceAll('&quot;', '"').replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>').replaceAll('&amp;', '&');
}
// Remove only JSON whitespace outside strings (independent of the formatter).
const tokens = text => text.match(/"(?:\\[\s\S]|[^"\\])*"|[^ \t\r\n]/g)?.join('') ?? '';
const cases = [
  ['unsafe positive int64', '{"tokens":9007199254740993}', true],
  ['safe neighbor', '{"tokens":9007199254740991}', false],
  ['unsafe negative int64', '{"x":-9223372036854775808}', true],
  ['uint64 maximum', '{"x":18446744073709551615}', true],
  ['overflow exponent', '{"x":1e400}', true],
  ['underflow exponent', '{"x":-1e-400}', true],
  ['zero mantissa', '{"x":0e-400}', false],
  ['decimal precision', '{"x":0.123456789012345678901}', false],
  ['negative zero', '{"x":-0}', false],
  ['quoted large digits', '{"x":"9007199254740993"}', false],
  ['escaped quotes and slashes', JSON.stringify({x:'" \\ 9007199254740993 <&>', y:'字'}), false],
  ['nested unsafe', ' { "a" : [ {}, [], null, { "n": 9007199254740993 } ] } ', true],
  ['empty containers', ' [ {} , [ ] , { "a": [ ] } ] ', false],
  ['duplicate keys', '{"x":1,"x":2}', false],
  ['literal escapes', '{"x":"\\u0061\\n\\t"}', false],
  ['scalar number', '9007199254740993', true],
  ['scalar string', '"9007199254740993"', false],
  ['scientific notation preserved', '{"x":1.234e+03}', false],
  ['valid normal sample', '{"ok":true,"score":0.98,"tokens":128,"model":"exemplo"}', false],
];
for (const [name, input, unsafe] of cases) test(name, () => {
  const html = render(input);
  assert.match(html, /JSON válido/);
  const result = pretty(html);
  assert.equal(tokens(result), tokens(input));
  assert.equal(html.includes('Tipo Nim sugerido'), !unsafe);
  assert.equal(html.includes('sugestão de tipos foi omitida'), unsafe);
});
for (const invalid of ['{"x":01}', '{"x":1e}', '{"x":}', '[1,]', '{"x":"bad\\q"}'])
  test('reject invalid: ' + invalid, () => {
    assert.match(render(invalid), /JSON inválido/);
    assert.doesNotMatch(render(invalid), /<h3>Formatado/);
  });
test('empty input', () => assert.match(render('  '), /Cole um JSON/));
