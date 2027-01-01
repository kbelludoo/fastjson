## Offline paired CPU benchmark for the FastJSON mini IA. Generated inputs
## only. Does not read or alter production logs, apply a model or call aprender.
import std/[algorithm, json, math, monotimes, os, random, sequtils, strutils, times]
import ../src/fastjson
import ../src/fastjson_mini_ia

type Row = object
  ok: bool
  score: float64
  tokens: int64
  model: string

deriveFastJson(Row)

type
  Fixture = object
    buffer: string
    expected: seq[Row]
    profile: PerfilJson
  Trial = object
    timesNs: array[EstrategiaVarredura, seq[float64]]
    ratios: array[EstrategiaVarredura, seq[float64]]
  Outcome = enum uncertain, good, bad

const
  StrategyNames = ["evLinhaALinha", "evBufferInteiro", "evBufferComReserva"]
  Alternatives = [evLinhaALinha, evBufferComReserva]
  Reference = evBufferInteiro
  Threshold = 1.10
  Rounds = 9
  # Unchanged reference is not a learned action.
  # 10 neutral ternary zeros are represented by two base-3 bytes 0x79.
  NeutralLegacyWeights = "7979"

proc features(p: PerfilJson): array[5, float64] =
  # Exact normalization used by fastjson_mini_ia (pre-action features).
  [clamp(ln(max(1,p.tamanhoMedioLinha).float)/ln(65536.0),0.0,1.0),
   clamp(p.fracaoStrings,0.0,1.0),
   clamp(p.profundidadeMedia/8.0,0.0,1.0),
   clamp(p.fracaoDesconhecidos,0.0,1.0),
   clamp(ln(max(1,p.objetosPorBuffer).float)/ln(100000.0),0.0,1.0)]

proc fixture(rng: var Rand): Fixture =
  # Vary independent workload characteristics, not labels.
  let n = [8, 32, 128, 512, 2048, 8192][rng.rand(5)]
  let width = [1, 8, 32, 128, 512][rng.rand(4)]
  let extraCount = rng.rand(4)
  let nested = rng.rand(3)
  var fields, strings, unknown, depthSum, totalBytes: int
  for i in 0..<n:
    let row = Row(ok: i mod 2 == 0, score: (i mod 33).float / 8.0,
                  tokens: int64(i)*17-31,
                  model: repeat(char(ord('a') + rng.rand(25)), width) & "\"\\")
    result.expected.add(row)
    var obj = %*{"ok": row.ok, "score": row.score, "tokens": row.tokens, "model": row.model}
    var depth = 1
    for e in 0..<extraCount:
      if (e+i) mod 2 == 0:
        obj["extra" & $e] = %repeat("s", max(1,width div 2))
        inc strings
      else:
        var value = %i
        for _ in 0..<nested:
          value = %*{"nested": value}
        obj["extra" & $e] = value
        depth = max(depth,nested+1)
    inc strings
    inc unknown,extraCount
    inc fields,4+extraCount
    inc depthSum,depth
    let line = $obj
    totalBytes += line.len
    result.buffer.add(line & "\n")
  result.profile = PerfilJson(tamanhoMedioLinha: totalBytes div n,
    fracaoStrings: strings.float/fields.float,
    profundidadeMedia: depthSum.float/n.float,
    fracaoDesconhecidos: unknown.float/fields.float, objetosPorBuffer: n)

proc reserved(p: PerfilJson): int =
  clamp(p.objetosPorBuffer div 10,16,4096)

proc parseRows(f: Fixture, action: EstrategiaVarredura): seq[Row] =
  result = newSeqOfCap[Row](if action == evBufferComReserva: reserved(f.profile) else: 0)
  if action == evLinhaALinha:
    # Include splitting cost in the measurement. All actions receive same buffer.
    for line in f.buffer.splitLines():
      if line.len != 0: result.add(fastFromJson(line,Row))
  else:
    var i = 0
    while i < f.buffer.len:
      while i < f.buffer.len and f.buffer[i] in {' ', '\t', '\r', '\n'}: inc i
      if i >= f.buffer.len: break
      var row: Row
      parseFastJson(f.buffer,i,row)
      result.add(row)

proc verify(f: Fixture, rows: seq[Row]) =
  # FastJSON explicitly does not guarantee the last float ULP.
  # Our bounded finite scores use relative/absolute tolerance 1e-15.
  # Every other field is exact; all strategies must also match each other
  # bit for bit (including their parsed floats) in measure().
  doAssert rows.len == f.expected.len, "typed oracle count mismatch"
  for i,r in rows:
    let want = f.expected[i]
    doAssert r.ok == want.ok and r.tokens == want.tokens and r.model == want.model,
      "typed oracle field mismatch"
    doAssert r.score.classify notin {fcNan,fcInf,fcNegInf} and
      abs(r.score-want.score) <= 1e-15*max(1.0,abs(want.score)),
      "typed oracle float mismatch"

proc measure(f: Fixture, action: EstrategiaVarredura,
             expectedReference: seq[Row]): float64 =
  let started = getMonoTime()
  let parsed = parseRows(f,action)
  result = max(1.0,(getMonoTime()-started).inNanoseconds.float)
  verify(f,parsed)
  doAssert parsed == expectedReference, "strategy mismatch vs reference"

proc median(data: seq[float64]): float64 =
  var values = data
  values.sort()
  values[values.len div 2]

proc trial(f: Fixture, rng: var Rand): Trial =
  let reference = parseRows(f,Reference)
  verify(f,reference)
  for action in Alternatives:
    let warm = parseRows(f,action)
    verify(f,warm)
    doAssert warm == reference
  # Independently shuffle each round; compare only within the same round.
  for _ in 0..<Rounds:
    var order = [evLinhaALinha,evBufferInteiro,evBufferComReserva]
    rng.shuffle(order)
    var ns: array[EstrategiaVarredura,float64]
    for action in order:
      ns[action] = measure(f,action,reference)
      result.timesNs[action].add(ns[action])
    for action in Alternatives: result.ratios[action].add(ns[action]/ns[Reference])

proc classify(ratios: seq[float64]): Outcome =
  var wins,losses: int
  for r in ratios:
    if r <= Threshold: inc wins
    else: inc losses
  # Predeclared stability condition: 7/9 paired rounds agree.
  # Ambiguous measurements do not become labels.
  if wins >= 7: good
  elif losses >= 7: bad
  else: uncertain

proc legacyLine(ts: int64, x: array[5,float64], action: EstrategiaVarredura,
                outcome: Outcome): string =
  doAssert action in Alternatives and outcome != uncertain
  var values: seq[string]
  for v in x: values.add(v.formatFloat(ffDecimal,9))
  "ts=" & $ts & " entradas=" & values.join(",") & " ajuste=" &
    StrategyNames[ord(action)] & " resultado=" & (if outcome==good: "bom" else:"ruim") &
    " pesos=" & NeutralLegacyWeights & "\n"

proc main() =
  if paramCount()!=3:
    quit("usage: mini_ia_paired_bench <new-output-dir> <fixture-count:1..120> <seed>",2)
  let destination = paramStr(1)
  let n = parseInt(paramStr(2))
  let seed = parseBiggestInt(paramStr(3))
  if n notin 1..120 or dirExists(destination) or fileExists(destination) or symlinkExists(destination):
    quit("invalid fixture count or output already exists",2)
  createDir(destination)
  var rng = initRand(seed)
  var labels, observations: string
  var goodCounts,badCounts,uncertainCounts: array[EstrategiaVarredura,int]
  var lastTs = -1'i64
  for idx in 0..<n:
    let f = fixture(rng)
    let t = trial(f,rng)
    # Real timestamps, one complete fixture per timestamp. Preserve groups
    # across the trainer's chronological split; no manufactured time.
    while int64(epochTime()) <= lastTs: sleep(20)
    let ts = int64(epochTime())
    lastTs = ts
    let x = features(f.profile)
    for action in Alternatives:
      let outcome = classify(t.ratios[action])
      case outcome
      of good: inc goodCounts[action]
      of bad: inc badCounts[action]
      of uncertain: inc uncertainCounts[action]
      if outcome != uncertain: labels.add(legacyLine(ts,x,action,outcome))
      let row = %*{
        "schema":1,"kind":"fastjson_paired_bench","seed":seed,"fixture":idx,
        "ts":ts,"inputs":x,"action":StrategyNames[ord(action)],
        "reserve":(if action==evBufferComReserva: reserved(f.profile) else:0),
        "rows":f.expected.len,"bytes":f.buffer.len,
        "reference":StrategyNames[ord(Reference)],"oracle_pass":true,
        "reference_ns":t.timesNs[Reference],"action_ns":t.timesNs[action],
        "ratios":t.ratios[action],"median_ratio":median(t.ratios[action]),
        "outcome": $outcome
      }
      observations.add($row & "\n")
  # Explicit artifact names; never a production mini_ia.log.
  writeFile(destination/"bench-audit.jsonl",observations)
  writeFile(destination/"bench-labels.log",labels)
  let manifest = %*{"schema":1,"kind":"generated_cpu_benchmark","seed":seed,
    "fixtures":n,"rounds":Rounds,"threshold":Threshold,
    "coverage_rule":"7/9 paired rounds agree",
    "legacy_weights":"neutral format placeholder, not model",
    "reference":StrategyNames[ord(Reference)],
    "actions":Alternatives.mapIt(StrategyNames[ord(it)]),
    "good":goodCounts,"bad":badCounts,"uncertain":uncertainCounts,
    "oracle":"every field checked (float tolerance 1e-15); exact equality to reference per parse"}
  writeFile(destination/"manifest.json",pretty(manifest))
  echo pretty(manifest)

when isMainModule: main()
