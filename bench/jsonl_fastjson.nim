## JSONL pipeline, Nim + fastjson (macro tipada reutilizavel).
## Mesma especificacao/checksum do estudo. Uso: jsonl_fastjson <data.jsonl>
import std/[monotimes, os, strformat, times]
import fastjson

type Record = object
  ok: bool
  score: float64
  tokens: int64
  model: string

deriveFastJson(Record)

proc run(content: string): tuple[count, checksum: int64] =
  var sumTokens: int64 = 0
  var perModel: array[4, int64]
  var count: int64 = 0
  var i = 0
  while i < content.len:
    while i < content.len and content[i] in {' ', '\t', '\r', '\n'}: inc i
    if i >= content.len: break
    var rec: Record
    parseFastJson(content, i, rec)
    if rec.ok and rec.score > 0.5:
      inc count
      sumTokens += rec.tokens
      if rec.model.len > 0:
        let idx = ord(rec.model[^1]) - ord('0')
        if idx >= 0 and idx < 4: inc perModel[idx]
  var checksum = sumTokens
  for idx in 0 ..< 4: checksum += perModel[idx] * int64(idx + 1)
  (count, checksum)

when isMainModule:
  if paramCount() < 1: quit("usage: jsonl_fastjson <path>", 1)
  let content = readFile(paramStr(1))
  var count, checksum, sink: int64
  let t0 = getMonoTime()
  for _ in 0 ..< 3:
    let r = run(content)
    count = r.count; checksum = r.checksum; sink += checksum
  let elapsedMs = float64((getMonoTime() - t0).inNanoseconds) / 1e6
  if sink == 123456789: stderr.writeLine(sink)
  echo fmt"""{{"metric_ms":{elapsedMs / 3.0:.6f},"checksum":{checksum},"count":{count}}}"""
