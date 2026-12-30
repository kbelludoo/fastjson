## Teste da mini IA do fastjson: empacotamento ternario, limites
## do ajuste e aprendizado. Roda sozinho, sem rede.
import std/[unittest, math, os, strutils]
import ../src/fastjson_mini_ia

suite "mini IA fastjson":
  test "empacotamento 5 pesos por byte, ida e volta exata":
    var pesos: seq[int]
    for i in 0 ..< 406: pesos.add((i mod 3) - 1)
    let bytes = empacotarTernario(pesos)
    check bytes.len == 82
    check desempacotarTernario(bytes, 406) == pesos

  test "perfil pequeno e simples: linha a linha, buffer no limite":
    let ajuste = ajustar(PerfilJson(tamanhoMedioLinha: 80,
      fracaoStrings: 0.2, profundidadeMedia: 1.0,
      fracaoDesconhecidos: 0.0, objetosPorBuffer: 1))
    check ajuste.estrategia == evLinhaALinha
    check ajuste.bufferInicial >= 256
    check ajuste.bufferInicial <= 65536
    check ajuste.confianca > 0.0 and ajuste.confianca <= 1.0

  test "buffer com muitos objetos: varredura do buffer inteiro":
    let ajuste = ajustar(PerfilJson(tamanhoMedioLinha: 400,
      fracaoStrings: 0.3, profundidadeMedia: 2.0,
      fracaoDesconhecidos: 0.1, objetosPorBuffer: 50000))
    check ajuste.estrategia == evBufferInteiro

  test "limites nunca estouram, mesmo com perfil extremo":
    let ajuste = ajustar(PerfilJson(tamanhoMedioLinha: 10_000_000,
      fracaoStrings: 1.0, profundidadeMedia: 99.0,
      fracaoDesconhecidos: 1.0, objetosPorBuffer: 10_000_000))
    check ajuste.bufferInicial <= 65536
    check ajuste.reservaSeq <= 4096

  test "aprender mantem peso ternario e muda a leitura":
    var ia = miniIaPadrao()
    let perfil = PerfilJson(tamanhoMedioLinha: 400,
      fracaoStrings: 0.9, profundidadeMedia: 6.0,
      fracaoDesconhecidos: 0.9, objetosPorBuffer: 10)
    for _ in 1 .. 3:
      ia.aprender(perfil, evBufferComReserva, true)
    for s in 0 ..< 3:
      for i in 0 ..< 5:
        check ia.pesos[s][i] in [-1, 0, 1]
    check ajustar(ia, perfil).estrategia == evBufferComReserva
  test "log persistente: aprender grava, nova instancia retoma":
    let caminho = getTempDir() / "mini-ia-log-fastjson.log"
    if fileExists(caminho): removeFile(caminho)
    var ia = miniIaComLog(caminho)  # ausente: iniciais, sem crash
    check ia.pesos == miniIaPadrao().pesos
    let medidas = PerfilJson(tamanhoMedioLinha: 400, fracaoStrings: 0.9, profundidadeMedia: 6.0, fracaoDesconhecidos: 0.9, objetosPorBuffer: 10)
    for _ in 1 .. 3:
      ia.aprender(medidas, evBufferComReserva, true)
    check fileExists(caminho)
    let conteudo = readFile(caminho)
    check "ts=" in conteudo
    check "entradas=" in conteudo
    check "ajuste=" in conteudo
    check "resultado=bom" in conteudo
    check "pesos=" in conteudo
    var retomada = miniIaComLog(caminho)
    check retomada.pesos == ia.pesos
    check $ajustar(retomada, medidas) == $ajustar(ia, medidas)
    writeFile(caminho, "lixo sem pesos validos\\n")
    var corrompida = miniIaComLog(caminho)
    check corrompida.pesos == miniIaPadrao().pesos
    zerarLog(caminho)
    check not fileExists(caminho)
