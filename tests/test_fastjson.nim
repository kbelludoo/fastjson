import std/[math, strutils]
import fastjson

type
  Record = object
    ok: bool
    score: float64
    tokens: int64
    model: string
  Inner = object
    x: int
    label: string
  Outer = object
    name: string
    inner: Inner
    ratio: float32
    active: bool

deriveFastJson(Record)
deriveFastJson(Inner)
deriveFastJson(Outer)

var passed = 0
template check(cond: bool) =
  doAssert cond
  inc passed

# basico, ordem trocada, campos desconhecidos (incl. aninhados)
let r = fastFromJson(
  """{"model":"m2","extra":{"a":[1,2,{"b":"c\"d"}]},"tokens":42,"ok":true,"score":0.75,"user":"u1"}""",
  Record)
check r.ok and r.tokens == 42 and r.model == "m2" and abs(r.score - 0.75) < 1e-12

# espacos, negativo, expoente, campo ausente mantem default
let r2 = fastFromJson("""{ "ok" : false , "score" : -1.5e2 , "tokens" : -7 }""", Record)
check not r2.ok and r2.tokens == -7 and abs(r2.score + 150.0) < 1e-9 and r2.model == ""

# escapes em string, incl. aspas e unicode
let r3 = fastFromJson("""{"ok":true,"score":1,"tokens":1,"model":"a\"b\\c\ndAé"}""", Record)
check r3.model == "a\"b\\c\ndAé"

# objeto vazio
let r4 = fastFromJson("{}", Record)
check not r4.ok and r4.tokens == 0 and r4.model == ""

# segundo schema + objeto aninhado derivado
let o = fastFromJson(
  """{"active":true,"inner":{"label":"oi","x":3},"name":"n","ratio":0.5}""", Outer)
check o.active and o.name == "n" and o.inner.x == 3 and o.inner.label == "oi" and
      abs(o.ratio - 0.5'f32) < 1e-6

# buffer com varios objetos (JSONL): parseFastJson avanca o indice
let content = "{\"ok\":true,\"score\":0.9,\"tokens\":10,\"model\":\"m0\"}\n" &
              "{\"ok\":false,\"score\":0.1,\"tokens\":20,\"model\":\"m1\"}\n"
var i = 0
var count = 0
var sum = 0'i64
while i < content.len:
  while i < content.len and content[i] in {' ', '\t', '\r', '\n'}: inc i
  if i >= content.len: break
  var rec: Record
  parseFastJson(content, i, rec)
  if rec.ok and rec.score > 0.5:
    inc count
    sum += rec.tokens
check count == 1 and sum == 10

# chave com escape (caminho lento)
let r5 = fastFromJson("""{"ok":true,"score":1,"tok\u0065ns":99,"model":"m0"}""", Record)
check r5.tokens == 99

# malformado levanta ValueError
var raised = false
try:
  discard fastFromJson("""{"ok":tru}""", Record)
except ValueError:
  raised = true
check raised

raised = false
try:
  discard fastFromJson("""{"ok":true,"tokens":"abc"}""", Record)
except ValueError:
  raised = true
check raised

echo "OK ", passed, " checks"

# --- v2: seq / Option ---
import std/options

type
  WithSeq = object
    name: string
    tags: seq[string]
    scores: seq[float64]
    ids: seq[int]
    matrix: seq[seq[int]]
    items: seq[Inner]
    maybe: Option[int]
    nick: Option[string]
    optItems: Option[seq[Inner]]
    sparse: seq[Option[int]]

deriveFastJson(WithSeq)

let w = fastFromJson(
  """{"name":"a","tags":["x","y"],"scores":[0.5,1.5],"ids":[1,2,3],
      "matrix":[[1,2],[3]],"items":[{"x":1,"label":"p"},{"x":2,"label":"q"}],
      "maybe":7,"nick":null,"optItems":[{"x":9,"label":"z"}],
      "sparse":[1,null,3]}""", WithSeq)
check w.tags == @["x", "y"] and w.ids == @[1, 2, 3]
check w.scores.len == 2 and abs(w.scores[1] - 1.5) < 1e-12
check w.matrix == @[@[1, 2], @[3]]
check w.items.len == 2 and w.items[1].label == "q"
check w.maybe == some(7) and w.nick.isNone
check w.optItems.isSome and w.optItems.get[0].x == 9
check w.sparse == @[some(1), none(int), some(3)]

# arrays vazios, Option ausente mantem default, espacos
let w2 = fastFromJson("""{ "tags" : [ ] , "ids" : [ ] , "maybe" : null }""", WithSeq)
check w2.tags.len == 0 and w2.ids.len == 0 and w2.maybe.isNone and w2.nick.isNone

# seq substitui (nao acumula) ao reusar o objeto
var w3 = fastFromJson("""{"ids":[1,2,3]}""", WithSeq)
var idx = 0
parseFastJson("""{"ids":[9]}""", idx, w3)
check w3.ids == @[9]

# null em campo nao-Option e erro; array malformado e erro
for bad in ["""{"ids":null}""", """{"ids":[1,]}""", """{"tags":["a"}""",
            """{"maybe":tru}"""]:
  raised = false
  try:
    discard fastFromJson(bad, WithSeq)
  except ValueError:
    raised = true
  check raised

# campos exportados (`nome*`), o caso normal de tipo publico de biblioteca:
# regressao encontrada ao usar a fastjson num modulo separado (2026-12-23)
type Publico = object
  nome*: string
  valor*: int

deriveFastJson(Publico)
let pub = fastFromJson("""{"nome":"divine","valor":3}""", Publico)
check pub.nome == "divine" and pub.valor == 3

echo "OK v2 total ", passed, " checks"
