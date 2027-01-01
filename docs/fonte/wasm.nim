# Benchmark WASM do site fastjson (Nim puro -> C -> wasm32 -msimd128).
# Varre bytes sinteticos no formato de uma linha JSON (chaves, numeros,
# texto) e soma um checksum. Sem alocacao, sem libc: standalone.
# Compilar:
#   nim c --cpu:wasm32 --os:standalone --cc:clang -d:release --mm:arc \
#     --threads:off --exceptions:goto --noMain:on --compileOnly \
#     --nimcache:nimcache bench.nim
#   clang --target=wasm32 -O3 -msimd128 -nostdlib -I<nim>/lib \
#     -Wl,--no-entry -Wl,--export=bench_json -o bench.wasm nimcache/*.c
# O mesmo algoritmo roda em JS como reserva (fallback) na pagina;
# os dois tem que devolver o mesmo checksum.
proc benchJson*(rodadas: cint): cint {.exportc: "bench_json".} =
  var soma: uint32 = 0
  var r: int32 = 0
  while r < rodadas:
    var x: uint32 = 0x9E3779B9'u32 xor uint32(r + 1) * 2654435761'u32
    var i = 0
    while i < 256:
      x = x xor (x shl 13); x = x xor (x shr 17); x = x xor (x shl 5)
      let b = x shr 24  # byte sintetico da linha JSON
      # classifica como um scanner JSON: estrutura, digito ou texto
      if b in [uint32('{'), uint32('}'), uint32('['), uint32(']'),
               uint32('"'), uint32(':'), uint32(',')]:
        soma += b * 3'u32
      elif b >= uint32('0') and b <= uint32('9'):
        soma += (b - uint32('0')) * 7'u32
      else:
        soma += b
      inc i
    inc r
  result = cint(soma and 0x7FFFFFFF'u32)
