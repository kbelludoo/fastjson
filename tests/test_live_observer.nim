import std/[os, json, strutils, tempfiles]
import fastjson

type
  Inner = object
    x: int
  Outer = object
    name: string
    inner: Inner

deriveFastJson(Inner)
deriveFastJson(Outer)

when defined(fastjsonMiniIa) and compileOption("threads") and not defined(js):
  proc worker() {.thread.} =
    for _ in 0..<8:
      doAssert fastFromJson("""{"name":"THREAD_SECRET","inner":{"x":1}}""", Outer).inner.x == 1

proc main() =
  let tmp = createTempDir("fastjson-live-", "")
  defer: removeDir(tmp)
  let path = tmp / "events.jsonl"
  let weights = tmp / "weights.log"
  putEnv("FASTJSON_MINI_IA_OBSERVATIONS", path)
  putEnv("FASTJSON_MINI_IA_WEIGHTS", weights)
  var checks = 0
  template check(cond: bool) =
    doAssert cond
    inc checks

  let text = """{"name":"PRIVATE_VALUE","inner":{"x":7},"PRIVATE_KEY":"PRIVATE_EXTRA"}"""
  let parsed = fastFromJson(text, Outer)
  check parsed.name == "PRIVATE_VALUE" and parsed.inner.x == 7

  var i = 0
  var v: Outer
  let buffer = "{} {}"
  parseFastJson(buffer, i, v)
  parseFastJson(buffer, i, v)
  check i == buffer.len

  var rejected = false
  try: discard fastFromJson("{", Outer)
  except ValueError: rejected = true
  check rejected

  when defined(fastjsonMiniIa) and not defined(js):
    check fileExists(path)
    let raw = readFile(path)
    let rows = raw.strip().splitLines()
    check rows.len == 4
    let one = parseJson(rows[0])
    check one["ok"].getBool()
    check one["bytes_consumed"].getInt() == text.len
    check one["elapsed_ns"].getBiggestInt() >= 0
    check one["fields"].getInt() == 4
    check one["string_values"].getInt() == 2
    check one["unknown_fields"].getInt() == 1
    check one["max_object_depth"].getInt() == 2
    check not one["strategy_applied"].getBool() and not one["trained"].getBool()
    check parseJson(rows[1])["ok"].getBool() and parseJson(rows[2])["ok"].getBool()
    check not parseJson(rows[3])["ok"].getBool()
    check not raw.contains("PRIVATE")
    check not fileExists(weights)

    putEnv("FASTJSON_MINI_IA_OBSERVATIONS", tmp / "missing" / "log.jsonl")
    check fastFromJson(text, Outer).inner.x == 7
    putEnv("FASTJSON_MINI_IA_OBSERVATIONS", "")
    check fastFromJson(text, Outer).inner.x == 7
    check readFile(path) == raw
    putEnv("FASTJSON_MINI_IA_OBSERVATIONS", path)
    when compileOption("threads"):
      let concurrent = tmp / "concurrent.jsonl"
      putEnv("FASTJSON_MINI_IA_OBSERVATIONS", concurrent)
      var threads: array[4, Thread[void]]
      for t in threads.mitems: createThread(t, worker)
      joinThreads(threads)
      let concurrentRaw = readFile(concurrent)
      let concurrentRows = concurrentRaw.strip().splitLines()
      check concurrentRows.len == 32
      check not concurrentRaw.contains("THREAD_SECRET")
      for row in concurrentRows:
        let event = parseJson(row)
        check event["ok"].getBool() and event["max_object_depth"].getInt() == 2
      putEnv("FASTJSON_MINI_IA_OBSERVATIONS", path)
    # A full log is intentionally not truncated or appended.
    let full = repeat('x', 16 * 1024 * 1024)
    writeFile(path, full)
    discard fastFromJson(text, Outer)
    check getFileSize(path) == full.len
  else:
    check not fileExists(path)
    check not fileExists(weights)
  echo "OK ", checks, " live observer checks"

main()
