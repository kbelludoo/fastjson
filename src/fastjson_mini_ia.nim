## Mini IA especialista do fastjson (opt-in, nao muda o parser).
##
## Ela entende somente deste programa: le o perfil medido do JSON
## que voce parseia (tamanho de linha, strings, profundidade,
## campos desconhecidos) e ajusta parametros de uso dentro de
## limite com numero: buffer inicial sugerido, estrategia de
## varredura e reserva de seq. Nao conversa, nao sabe do mundo,
## nao altera `fastFromJson`/`parseFastJson` nem a API existente:
## quem nao importar este modulo nao sente diferenca nenhuma.
##
## Pesos ternarios -1/0/+1 (1,58 bit, estilo BitNet), empacotados
## 5 por byte; a leitura e soma/subtracao das entradas. Aprende
## com o resultado: `aprender` reforca ou enfraquece a estrategia
## escolhida conforme o parse ficou mais rapido ou nao.

import std/math

type
  PerfilJson* = object
    ## Medidas internas do uso real do fastjson.
    tamanhoMedioLinha*: int      ## bytes por objeto/linha JSONL
    fracaoStrings*: float        ## 0..1 dos campos que sao string
    profundidadeMedia*: float    ## niveis de aninhamento
    fracaoDesconhecidos*: float  ## 0..1 de campos pulados
    objetosPorBuffer*: int       ## objetos num buffer inteiro

  EstrategiaVarredura* = enum
    evLinhaALinha, evBufferInteiro, evBufferComReserva

  AjusteFastJson* = object
    bufferInicial*: int          ## 256..65536 bytes
    estrategia*: EstrategiaVarredura
    reservaSeq*: int             ## 0..4096 itens
    confianca*: float            ## 0..1

const
  NumEntradas = 5
  NumSaidas = 3

type MiniIaFastJson* = object
  ## Pesos ternarios [estrategia][entrada], sempre -1, 0 ou +1.
  pesos*: array[NumSaidas, array[NumEntradas, int]]
  vies*: array[NumSaidas, float]

proc empacotarTernario*(pesos: openArray[int]): seq[byte] =
  ## Pesos -1/0/+1 empacotados 5 por byte, base 3 (3^5=243<256).
  var i = 0
  while i < pesos.len:
    var valor = 0
    var potencia = 1
    for j in 0 ..< 5:
      if i + j < pesos.len:
        valor += (clamp(pesos[i + j], -1, 1) + 1) * potencia
      potencia *= 3
    result.add(byte(valor))
    i += 5

proc desempacotarTernario*(bytes: openArray[byte],
                           quantidade: int): seq[int] =
  for b in bytes:
    var valor = int(b)
    for _ in 0 ..< 5:
      if result.len >= quantidade: return
      result.add(valor mod 3 - 1)
      valor = valor div 3

proc miniIaPadrao*(): MiniIaFastJson =
  ## Pesos iniciais de especialista: linha pequena e simples pede
  ## linha a linha; buffer com muitos objetos pede varredura do
  ## buffer inteiro; string longa/desconhecido pede reserva.
  result.pesos = [
    [-1, 0, -1, 0, -1],   # linha a linha
    [1, 0, 0, 0, 1],      # buffer inteiro
    [0, 1, 1, 1, 0],      # buffer com reserva
  ]
  result.vies = [0.8, -0.3, -0.2]

proc entradas(p: PerfilJson): array[NumEntradas, float] =
  result[0] = clamp(ln(max(1, p.tamanhoMedioLinha).float) / ln(65536.0),
                    0.0, 1.0)
  result[1] = clamp(p.fracaoStrings, 0.0, 1.0)
  result[2] = clamp(p.profundidadeMedia / 8.0, 0.0, 1.0)
  result[3] = clamp(p.fracaoDesconhecidos, 0.0, 1.0)
  result[4] = clamp(ln(max(1, p.objetosPorBuffer).float) / ln(100000.0),
                    0.0, 1.0)

proc pontuar(ia: MiniIaFastJson,
             x: array[NumEntradas, float]): array[NumSaidas, float] =
  for s in 0 ..< NumSaidas:
    var soma = ia.vies[s]
    for i in 0 ..< NumEntradas:
      # Peso ternario: soma, subtrai ou ignora. Sem multiplicar float.
      case ia.pesos[s][i]
      of 1: soma += x[i]
      of -1: soma -= x[i]
      else: discard
    result[s] = soma

proc ajustar*(ia: MiniIaFastJson, p: PerfilJson): AjusteFastJson =
  ## Ajuste dentro de limite com numero, a partir do perfil medido.
  let escores = pontuar(ia, entradas(p))
  var melhor = 0
  for s in 1 ..< NumSaidas:
    if escores[s] > escores[melhor]: melhor = s
  result.estrategia = EstrategiaVarredura(melhor)
  # Buffer: proxima potencia de 2 acima de 4 linhas medias.
  var buffer = 256
  while buffer < p.tamanhoMedioLinha * 4 and buffer < 65536:
    buffer *= 2
  result.bufferInicial = clamp(buffer, 256, 65536)
  result.reservaSeq = if result.estrategia == evBufferComReserva:
                        clamp(p.objetosPorBuffer div 10, 16, 4096)
                      else: 0
  var somaExp = 0.0
  for s in 0 ..< NumSaidas: somaExp += exp(escores[s] - escores[melhor])
  result.confianca = 1.0 / somaExp

proc ajustar*(p: PerfilJson): AjusteFastJson =
  ajustar(miniIaPadrao(), p)

proc aprender*(ia: var MiniIaFastJson, p: PerfilJson,
               estrategia: EstrategiaVarredura, funcionou: bool) =
  ## Resultado do uso vira aprendizado ternario: entrada alta que
  ## acompanhou sucesso reforca +1; fracasso empurra para -1.
  let x = entradas(p)
  let s = ord(estrategia)
  for i in 0 ..< NumEntradas:
    let sinal = if x[i] >= 0.5: 1 else: -1
    let passo = if funcionou: sinal else: -sinal
    ia.pesos[s][i] = clamp(ia.pesos[s][i] + passo, -1, 1)
