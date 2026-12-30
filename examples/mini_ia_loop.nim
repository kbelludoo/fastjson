## Exemplo de ligacao (opt-in) da mini IA do fastjson no loop de
## um programa de verdade: medir -> ajustar -> parsear -> aprender.
##
## A biblioteca nao escreve nada sozinha: quem liga o log e este
## programa, ao pedir `miniIaComLog(caminho)`. Quem nao importar
## `fastjson_mini_ia` nao sente diferenca; o parser nao muda.
##
## Sinal de aprendizado, medido aqui (nada inventado):
##   funcionou = parse correto (contagem + checksum conferem)
##               E tempo da estrategia sugerida <= tempo da
##               referencia fixa (buffer inteiro) x 1,10.
## Os dois tempos sao o melhor de 5 lotes de 10 parses do mesmo
## buffer, medidos com relogio monotonico neste processo.
##
## Uso:
##   nim c -r -d:release examples/mini_ia_loop.nim [caminho-do-log]
## Sem argumento o log e `mini_ia.log` na pasta atual; rodar de
## novo retoma os pesos gravados. Apagar o arquivo zera.
import std/[monotimes, os, strformat, strutils, times]
import ../src/fastjson
import ../src/fastjson_mini_ia

type Record = object
  ok: bool
  score: float64
  tokens: int64
  model: string

deriveFastJson(Record)

const Objetos = 2000

# Buffer JSONL de exemplo, com um campo desconhecido (`extra`)
# por objeto para a fracao de desconhecidos ser medida de verdade.
var buffer = newStringOfCap(Objetos * 96)
var checksumEsperado = 0'i64
for n in 0 ..< Objetos:
  let tokens = int64(n mod 97)
  checksumEsperado += tokens
  buffer.add(&"{{\"ok\":{n mod 2 == 0},\"score\":0.5,\"tokens\":{tokens}," &
             &"\"model\":\"m{n mod 7}\",\"extra\":\"x\"}}\n")

# Perfil medido do buffer real: 5 campos por objeto, 2 strings
# (model + extra), 1 desconhecido (extra), profundidade 1.
let linhas = buffer.strip().splitLines()
var bytesLinhas = 0
for linha in linhas: bytesLinhas += linha.len
let perfil = PerfilJson(
  tamanhoMedioLinha: bytesLinhas div linhas.len,
  fracaoStrings: 2.0 / 5.0,
  profundidadeMedia: 1.0,
  fracaoDesconhecidos: 1.0 / 5.0,
  objetosPorBuffer: linhas.len)

proc parsear(estrategia: EstrategiaVarredura,
             reservaSeq: int): tuple[objetos: int, checksum: int64] =
  ## Executa a estrategia sugerida de verdade: linha a linha usa
  ## `fastFromJson` por linha; buffer (com ou sem reserva) usa
  ## `parseFastJson` varrendo o buffer inteiro sem split.
  var registros = newSeqOfCap[Record](max(reservaSeq, 0))
  if estrategia == evLinhaALinha:
    for linha in linhas:
      registros.add(fastFromJson(linha, Record))
  else:
    var i = 0
    while i < buffer.len:
      while i < buffer.len and buffer[i] in {' ', '\t', '\r', '\n'}:
        inc i
      if i >= buffer.len: break
      var rec: Record
      parseFastJson(buffer, i, rec)
      registros.add(rec)
  result.objetos = registros.len
  for rec in registros: result.checksum += rec.tokens

proc medirMs(estrategia: EstrategiaVarredura,
             reservaSeq: int): tuple[ms: float, objetos: int,
                                      checksum: int64] =
  ## Melhor de 5 lotes de 10 parses: o minimo e a medida menos
  ## contaminada por ruido da maquina.
  result.ms = Inf
  for _ in 1 .. 5:
    let t0 = getMonoTime()
    for _ in 1 .. 10:
      let r = parsear(estrategia, reservaSeq)
      result.objetos = r.objetos
      result.checksum = r.checksum
    let ms = float((getMonoTime() - t0).inNanoseconds) / 1e6
    result.ms = min(result.ms, ms)

let caminhoLog = if paramCount() >= 1: paramStr(1) else: "mini_ia.log"
var ia = miniIaComLog(caminhoLog)  # retoma pesos, se ja houver log
let ajuste = ajustar(ia, perfil)
echo &"perfil: {perfil.objetosPorBuffer} objetos, " &
     &"{perfil.tamanhoMedioLinha} bytes/linha"
echo &"sugestao: estrategia={ajuste.estrategia} " &
     &"bufferInicial={ajuste.bufferInicial} " &
     &"reservaSeq={ajuste.reservaSeq} " &
     &"confianca={ajuste.confianca:.2f}"

let sugerido = medirMs(ajuste.estrategia, ajuste.reservaSeq)
let referencia = medirMs(evBufferInteiro, 0)
let parseOk = sugerido.objetos == Objetos and
              sugerido.checksum == checksumEsperado and
              referencia.objetos == Objetos and
              referencia.checksum == checksumEsperado
let funcionou = parseOk and sugerido.ms <= referencia.ms * 1.10
echo &"parse ok={parseOk} objetos={sugerido.objetos} " &
     &"checksum={sugerido.checksum}"
echo &"tempo sugerido={sugerido.ms:.2f} ms  " &
     &"referencia(buffer inteiro)={referencia.ms:.2f} ms  " &
     &"(melhor de 5 lotes de 10 parses)"
echo &"sinal para aprender: funcionou={funcionou}"

# O loop fecha aqui: resultado medido vira aprendizado ternario
# e uma linha legivel no log pedido por este programa.
ia.aprender(perfil, ajuste.estrategia, funcionou)

# Prova de retomada: nova instancia le o log e volta com os
# mesmos pesos que acabaram de ser gravados.
let retomada = miniIaComLog(caminhoLog)
doAssert retomada.pesos == ia.pesos,
  "pesos retomados do log diferem dos gravados"
doAssert fileExists(caminhoLog)
echo &"log gravado e retomado: {caminhoLog} " &
     &"(pesos iguais apos reabrir)"
if not parseOk:
  quit("parse incorreto: contagem/checksum nao conferem", 1)
