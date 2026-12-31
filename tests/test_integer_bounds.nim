import std/unittest
import fastjson

type Bounds = object
  i8: int8
  i64: int64
  u8: uint8
  u64: uint64
deriveFastJson(Bounds)

suite "integer JSON bounds":
  test "exact extremes":
    let r = fastFromJson("""{"i8":-128,"i64":-9223372036854775808,"u8":255,"u64":18446744073709551615}""", Bounds)
    check r.i8 == low(int8)
    check r.i64 == low(int64)
    check r.u8 == high(uint8)
    check r.u64 == high(uint64)
    let p = fastFromJson("""{"i8":127,"i64":9223372036854775807,"u8":0,"u64":9223372036854775808}""", Bounds)
    check p.i8 == high(int8)
    check p.i64 == high(int64)
    check p.u8 == 0
    check p.u64 == 9223372036854775808'u64
  test "overflow always raises ValueError instead of wrapping or defect":
    for bad in ["""{"i8":128}""", """{"i8":-129}""", """{"i64":9223372036854775808}""", """{"i64":-9223372036854775809}""", """{"u8":256}""", """{"u8":-1}""", """{"u64":18446744073709551616}""", """{"u64":-1}""", """{"i64":999999999999999999999999999999999999999}"""]:
      expect ValueError: discard fastFromJson(bad, Bounds)
  test "reject invalid leading zeros but allow negative zero":
    for bad in ["""{"i64":01}""", """{"i64":-01}""", """{"u64":00}"""]:
      expect ValueError: discard fastFromJson(bad, Bounds)
    check fastFromJson("""{"i64":-0,"u64":-0}""", Bounds).i64 == 0
  test "all int8 and uint8 values round trip":
    for i in -128..127:
      check fastFromJson("{\"i8\":" & $i & "}", Bounds).i8 == int8(i)
    for i in 0..255:
      check fastFromJson("{\"u8\":" & $i & "}", Bounds).u8 == uint8(i)
