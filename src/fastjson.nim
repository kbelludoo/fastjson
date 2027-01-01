## fastjson — parser JSON tipado gerado por macro (estilo serde derive).
##
## Uso:
##   type Record = object
##     ok: bool
##     score: float64
##     tokens: int64
##     model: string
##   deriveFastJson(Record)
##
##   var i = 0
##   var rec: Record
##   parseFastJson(content, i, rec)   # avanca `i`, sem DOM, sem split
##   let rec2 = fastFromJson(line, Record)
##
## Escopo: objetos (planos ou aninhados, se o tipo interno tambem
## tiver deriveFastJson) com campos bool/string/inteiros/floats,
## `seq[T]` e `Option[T]` (combinaveis: `seq[Option[T]]`,
## `Option[seq[T]]`, `seq[ObjetoDerivado]`).
## Campos desconhecidos sao pulados (incl. objetos/arrays aninhados).
## Campos ausentes mantem o valor atual/default; `null` so e aceito
## em `Option[T]`. Chaves com escapes funcionam via caminho lento.
## Float e parseado a mao (rapido, mas nao garante arredondamento
## correto no ultimo ulp).
import std/[macros, options, strutils]
when defined(fastjsonMiniIa) and not defined(js):
  import fastjson_observer
  export fastjson_observer

proc fjError*(s: string, i: int, msg: string) {.noreturn.} =
  raise newException(ValueError, "fastjson: " & msg & " at byte " & $i)

template fjSkipWs*(s: string, i: var int) =
  while i < s.len and s[i] in {' ', '\t', '\r', '\n'}: inc i

template fjExpect*(s: string, i: var int, c: char) =
  if i >= s.len or s[i] != c: fjError(s, i, "expected '" & c & "'")
  inc i

proc fjSkipString(s: string, i: var int) {.inline.} =
  ## i aponta para a aspa de abertura.
  fjExpect(s, i, '"')
  while i < s.len:
    let c = s[i]
    if c == '"':
      inc i
      return
    if c == '\\': inc i
    inc i
  fjError(s, i, "unterminated string")

proc fjSkipValue*(s: string, i: var int) =
  fjSkipWs(s, i)
  if i >= s.len: fjError(s, i, "unexpected end")
  case s[i]
  of '"': fjSkipString(s, i)
  of '{', '[':
    var depth = 0
    while i < s.len:
      case s[i]
      of '"': fjSkipString(s, i); continue
      of '{', '[': inc depth
      of '}', ']':
        dec depth
        inc i
        if depth == 0: return
        continue
      else: discard
      inc i
    fjError(s, i, "unterminated container")
  else:
    while i < s.len and s[i] notin {',', '}', ']', ' ', '\t', '\r', '\n'}:
      inc i

proc fjLiteral(s: string, i: var int, lit: string): bool {.inline.} =
  if i + lit.len > s.len: return false
  for k in 0 ..< lit.len:
    if s[i + k] != lit[k]: return false
  i += lit.len
  true

proc parseFastValue*(s: string, i: var int, v: var bool) {.inline.} =
  if fjLiteral(s, i, "true"):
    v = true
  elif fjLiteral(s, i, "false"):
    v = false
  else:
    fjError(s, i, "expected bool")

proc parseFastValue*[T: SomeInteger](s: string, i: var int, v: var T) {.inline.} =
  let neg = i < s.len and s[i] == '-'
  if neg: inc i
  if i >= s.len or s[i] notin '0'..'9':
    fjError(s, i, "expected integer")
  if s[i] == '0' and i + 1 < s.len and s[i + 1] in '0'..'9':
    fjError(s, i, "leading zero in integer")
  # Use unsigned magnitude so low(int64) and high(uint64) are representable.
  # Check before arithmetic, independent of compiler overflow/range flags.
  let limit = when T is SomeUnsignedInt:
    (if neg: 0'u64 else: uint64(high(T)))
  else:
    (if neg: uint64(high(T)) + 1'u64 else: uint64(high(T)))
  let cutoff = limit div 10'u64
  let cutlim = limit mod 10'u64
  var acc = 0'u64
  while i < s.len and s[i] in '0'..'9':
    let digit = uint64(ord(s[i]) - ord('0'))
    if acc > cutoff or (acc == cutoff and digit > cutlim):
      fjError(s, i, "integer out of range")
    acc = acc * 10'u64 + digit
    inc i
  when T is SomeUnsignedInt:
    v = T(acc)
  else:
    if neg:
      if acc == uint64(high(T)) + 1'u64:
        v = low(T)
      else:
        v = -T(acc)
    else:
      v = T(acc)

proc parseFastValue*[T: SomeFloat](s: string, i: var int, v: var T) {.inline.} =
  var neg = false
  if i < s.len and s[i] == '-': neg = true; inc i
  var acc = 0.0
  var any = false
  while i < s.len and s[i] in '0'..'9':
    acc = acc * 10 + float64(ord(s[i]) - ord('0'))
    inc i
    any = true
  if i < s.len and s[i] == '.':
    inc i
    var scale = 0.1
    while i < s.len and s[i] in '0'..'9':
      acc += float64(ord(s[i]) - ord('0')) * scale
      scale *= 0.1
      inc i
      any = true
  if not any: fjError(s, i, "expected float")
  if i < s.len and s[i] in {'e', 'E'}:
    inc i
    var eneg = false
    if i < s.len and s[i] == '-': eneg = true; inc i
    elif i < s.len and s[i] == '+': inc i
    var e = 0
    while i < s.len and s[i] in '0'..'9':
      e = e * 10 + ord(s[i]) - ord('0')
      inc i
    var mult = 1.0
    for _ in 0 ..< e: mult *= 10
    acc = if eneg: acc / mult else: acc * mult
  v = T(if neg: -acc else: acc)

proc fjHex4(s: string, i: var int): int =
  result = 0
  for _ in 0 ..< 4:
    if i >= s.len: fjError(s, i, "bad \\u escape")
    let c = s[i]
    inc i
    result = result * 16 +
      (if c in '0'..'9': ord(c) - ord('0')
       elif c in 'a'..'f': ord(c) - ord('a') + 10
       elif c in 'A'..'F': ord(c) - ord('A') + 10
       else: fjError(s, i, "bad \\u escape"))

proc fjAddUtf8(v: var string, cp: int) =
  if cp < 0x80:
    v.add(char(cp))
  elif cp < 0x800:
    v.add(char(0xC0 or (cp shr 6)))
    v.add(char(0x80 or (cp and 0x3F)))
  elif cp < 0x10000:
    v.add(char(0xE0 or (cp shr 12)))
    v.add(char(0x80 or ((cp shr 6) and 0x3F)))
    v.add(char(0x80 or (cp and 0x3F)))
  else:
    v.add(char(0xF0 or (cp shr 18)))
    v.add(char(0x80 or ((cp shr 12) and 0x3F)))
    v.add(char(0x80 or ((cp shr 6) and 0x3F)))
    v.add(char(0x80 or (cp and 0x3F)))

proc parseFastValue*(s: string, i: var int, v: var string) {.inline.} =
  fjExpect(s, i, '"')
  let start = i
  var hasEscape = false
  while i < s.len and s[i] != '"':
    if s[i] == '\\':
      hasEscape = true
      inc i # pula o caractere escapado (pode ser aspas)
    inc i
  if i >= s.len: fjError(s, i, "unterminated string")
  if not hasEscape:
    v = s[start ..< i]
    inc i
    return
  # caminho lento: desescapa
  v = newStringOfCap(i - start)
  var j = start
  while j < i:
    if s[j] != '\\':
      v.add(s[j])
      inc j
    else:
      inc j
      if j >= i: fjError(s, j, "bad escape")
      case s[j]
      of '"': v.add('"'); inc j
      of '\\': v.add('\\'); inc j
      of '/': v.add('/'); inc j
      of 'b': v.add('\b'); inc j
      of 'f': v.add('\f'); inc j
      of 'n': v.add('\n'); inc j
      of 'r': v.add('\r'); inc j
      of 't': v.add('\t'); inc j
      of 'u':
        inc j
        var cp = fjHex4(s, j)
        if cp in 0xD800 .. 0xDBFF and j + 1 < i and s[j] == '\\' and s[j + 1] == 'u':
          j += 2
          let lo = fjHex4(s, j)
          if lo in 0xDC00 .. 0xDFFF:
            cp = 0x10000 + ((cp - 0xD800) shl 10) + (lo - 0xDC00)
        fjAddUtf8(v, cp)
      else: fjError(s, j, "bad escape")
  inc i

proc parseFastValue*[T](s: string, i: var int, v: var seq[T]) =
  ## Array JSON -> seq[T]. Substitui o conteudo anterior de `v`
  ## (nao acumula). Elementos podem ser primitivos, objetos
  ## derivados, `seq[...]` ou `Option[...]`.
  fjExpect(s, i, '[')
  v.setLen(0)
  fjSkipWs(s, i)
  if i < s.len and s[i] == ']':
    inc i
    return
  while true:
    fjSkipWs(s, i)
    var elem: T
    parseFastValue(s, i, elem)
    v.add(elem)
    fjSkipWs(s, i)
    if i < s.len and s[i] == ',':
      inc i
    elif i < s.len and s[i] == ']':
      inc i
      break
    else:
      fjError(s, i, "expected ',' or ']'")

proc parseFastValue*[T](s: string, i: var int, v: var Option[T]) =
  ## `null` -> none(T); qualquer outro valor -> some(parse(T)).
  if fjLiteral(s, i, "null"):
    v = none(T)
  else:
    var inner: T
    parseFastValue(s, i, inner)
    v = some(inner)

macro deriveFastJson*(T: typedesc): untyped =
  ## Gera parseFastJson(s, i, v: var T) e fastFromJson(s, T).
  let typeDef = getImpl(T)
  var impl = if typeDef.kind == nnkTypeDef: typeDef[2] else: typeDef
  if impl.kind == nnkRefTy: impl = impl[0]
  var recList: NimNode
  if impl.kind == nnkObjectTy:
    recList = impl[2]
  else:
    error("deriveFastJson: tipo nao e objeto: " & T.repr, T)
  if recList.kind != nnkRecList:
    error("deriveFastJson: objeto sem campos: " & T.repr, T)

  # Dispatch por campo gerado como codigo (evita higiene de quote):
  # condicao rapida = comprimento + bytes da chave; chave com escape
  # cai para comparacao com a string desescapada.
  var dispatch = ""
  var first = true
  for fieldDef in recList:
    if fieldDef.kind != nnkIdentDefs: continue
    for k in 0 ..< fieldDef.len - 2:
      # Campo exportado (`nome*`) vem como nnkPostfix; com pragma,
      # como nnkPragmaExpr. Desembrulha ate o ident.
      var fieldNode = fieldDef[k]
      while fieldNode.kind in {nnkPostfix, nnkPragmaExpr}:
        fieldNode = if fieldNode.kind == nnkPostfix: fieldNode[1]
                    else: fieldNode[0]
      let fname = fieldNode.strVal
      var cond = "(kLen == " & $fname.len & " and not kEscaped"
      for pos, ch in fname:
        cond &= " and s[kStart + " & $pos & "] == '" & ch & "'"
      cond &= ") or (kEscaped and kStr == \"" & fname & "\")"
      dispatch &= (if first: "    if " else: "    elif ") & cond & ":\n"
      when defined(fastjsonMiniIa) and not defined(js):
        dispatch &= "      fjObservationField(i < s.len and s[i] == '\"', false)\n"
      dispatch &= "      parseFastValue(s, i, v." & fname & ")\n"
      first = false
  if first:
    when defined(fastjsonMiniIa) and not defined(js):
      dispatch = "    fjObservationField(i < s.len and s[i] == '\"', true)\n"
    dispatch &= "    fjSkipValue(s, i)\n"
  else:
    dispatch &= "    else:\n"
    when defined(fastjsonMiniIa) and not defined(js):
      dispatch &= "      fjObservationField(i < s.len and s[i] == '\"', true)\n"
    dispatch &= "      fjSkipValue(s, i)\n"

  const rawName = when defined(fastjsonMiniIa) and not defined(js):
                    "fjParseObservedBody"
                  else: "parseFastJson*"
  var code = """
proc $3(s: string, i: var int, v: var $1) =
  fjSkipWs(s, i)
  fjExpect(s, i, '{')
  fjSkipWs(s, i)
  if i < s.len and s[i] == '}':
    inc i
    return
  while true:
    fjSkipWs(s, i)
    fjExpect(s, i, '"')
    let kStart = i
    var kEscaped = false
    while i < s.len and s[i] != '"':
      if s[i] == '\\':
        kEscaped = true
        inc i
      inc i
    if i >= s.len: fjError(s, i, "unterminated key")
    let kLen = i - kStart
    var kStr = ""
    if kEscaped:
      var j = kStart - 1
      parseFastValue(s, j, kStr)
    inc i
    fjSkipWs(s, i)
    fjExpect(s, i, ':')
    fjSkipWs(s, i)
$2    fjSkipWs(s, i)
    if i < s.len and s[i] == ',':
      inc i
    elif i < s.len and s[i] == '}':
      inc i
      break
    else:
      fjError(s, i, "expected ',' or '}'")

""" % [T.repr, dispatch, rawName]
  when defined(fastjsonMiniIa) and not defined(js):
    code &= """
proc parseFastJson*(s: string, i: var int, v: var $1) =
  let start = i
  fjObservationBegin()
  var success = false
  try:
    fjParseObservedBody(s, i, v)
    success = true
  finally:
    fjObservationEnd(i - start, success)
""" % [T.repr]
  code &= """
proc parseFastValue*(s: string, i: var int, v: var $1) {.inline.} =
  parseFastJson(s, i, v)

proc fastFromJson*(s: string, t: typedesc[$1]): $1 =
  var i = 0
  parseFastJson(s, i, result)
""" % [T.repr]
  result = parseStmt(code)
