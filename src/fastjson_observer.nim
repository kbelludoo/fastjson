## Opt-in telemetry for real native parser calls; no input text or keys.
import std/[monotimes, times, os, json, locks]
import fastjson_mini_ia

type
  ParseObservation = object
    started: MonoTime
    fields, strings, unknown, maxObjectDepth: int

var depth {.threadvar.}: int
var observation {.threadvar.}: ParseObservation
var mini {.threadvar.}: MiniIaFastJson
var initialized {.threadvar.}: bool
var logLock: Lock
initLock(logLock)

proc fjObservationBegin*() =
  inc depth
  if depth == 1:
    observation = ParseObservation(started: getMonoTime(), maxObjectDepth: 1)
  else:
    observation.maxObjectDepth = max(observation.maxObjectDepth, depth)

proc fjObservationField*(isString, unknown: bool) =
  if depth <= 0: return
  inc observation.fields
  if isString: inc observation.strings
  if unknown: inc observation.unknown

proc fjObservationEnd*(consumed: int, ok: bool) =
  dec depth
  if depth != 0: return
  let elapsed = (getMonoTime() - observation.started).inNanoseconds
  try:
    let path = getEnv("FASTJSON_MINI_IA_OBSERVATIONS", "mini_ia.observations.jsonl")
    if path.len == 0: return
    if not initialized:
      mini = miniIaComLog(getEnv("FASTJSON_MINI_IA_WEIGHTS", "mini_ia.log"))
      initialized = true
    let p = PerfilJson(
      tamanhoMedioLinha: max(0, consumed),
      fracaoStrings: observation.strings.float / max(1, observation.fields).float,
      profundidadeMedia: observation.maxObjectDepth.float,
      fracaoDesconhecidos: observation.unknown.float / max(1, observation.fields).float,
      objetosPorBuffer: 1)
    # The parser does not apply the suggested strategy, so no learning
    # signal or weight update is manufactured. These are observations.
    let adjustment = mini.ajustar(p)
    let event = %*{
      "schema": 1, "event": "parse", "ok": ok,
      "bytes_consumed": max(0, consumed), "elapsed_ns": max(0'i64, elapsed),
      "fields": observation.fields, "string_values": observation.strings,
      "unknown_fields": observation.unknown,
      "max_object_depth": observation.maxObjectDepth,
      "strategy_suggested": $adjustment.estrategia,
      "strategy_applied": false, "trained": false
    }
    let line = $event & "\n"
    withLock logLock:
      # Do not grow a diagnostic log without a limit or erase old data.
      const MaxLogBytes = 16 * 1024 * 1024
      if fileExists(path) and getFileSize(path) > MaxLogBytes - line.len:
        return
      var f: File
      if open(f, path, fmAppend):
        try: f.write(line)
        finally: f.close()
  except CatchableError:
    discard  # logging failure must never change the parser outcome
