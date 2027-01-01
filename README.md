# fastjson

Parser JSON tipado gerado por macro em Nim, estilo serde derive.
Nasceu do estudo Nim vs Rust para IA: o `std/json` (DOM) era o
gargalo isolado do Nim no workload JSONL (462 ms vs 64 ms do
serde_json), e o scanner tipado escrito à mão fazia 31,5 ms.
Esta biblioteca transforma esse scanner em macro reutilizável.

## Instalação

```sh
nimble install https://github.com/kbelludoo/fastjson
```

Requer Nim >= 2.0. Sem dependências além da stdlib.

## Uso

```nim
import fastjson

type Record = object
  ok: bool
  score: float64
  tokens: int64
  model: string

deriveFastJson(Record)

let rec = fastFromJson(line, Record)

# ou sobre um buffer inteiro (JSONL), sem split nem DOM:
var i = 0
var rec: Record
parseFastJson(content, i, rec)  # avanca i para o proximo objeto
```

## Escopo

- Objetos planos ou aninhados (tipo interno também com `deriveFastJson`)
- Campos `bool`, `string`, inteiros e floats
- `seq[T]` e `Option[T]`, combináveis (`seq[Option[int]]`, `Option[seq[Inner]]`, `seq[Inner]`); `null` só em `Option[T]`
- Campos desconhecidos são pulados, inclusive objetos/arrays aninhados
- Campos ausentes mantêm o valor atual/default
- Escapes em strings e chaves, incluindo `\uXXXX` com surrogate pairs
- Erro de parse levanta `ValueError` com a posição em bytes

Limitações: sem tabelas ainda; float parseado à mão
(rápido, sem garantia de arredondamento correto no último ulp);
validação estrutural mínima comparada a um parser completo.

## Benchmark (2026-12-22)

Mesmo dataset/checksum do estudo (200 mil linhas JSONL, filtro +
agregação ×3), 15 rodadas intercaladas, mediana:

| Variante | Mediana |
|---|---:|
| Scanner tipado à mão (schema fixo, sem alocar string) | 31,5 ms |
| **fastjson (macro reutilizável)** | **43,1 ms** |
| Rust serde_json | 63,6 ms |
| Nim jsony (buffer) | 99,1 ms |
| Nim `std/parsejson` | 187,7 ms |
| Nim `std/json` DOM | 462,0 ms |

Ou seja: a macro reutilizável fica 1,48× à frente do serde_json e
2,3× à frente do jsony neste workload, pagando 37% sobre o scanner
artesanal pelo custo de generalidade (alocação da string `model`,
validação, dispatch por chave).

Testes: `nim c -r --path:src tests/test_fastjson.nim` (23 checks).
Bench: `bench/jsonl_fastjson.nim`.

## v0.2.0 (2026-12-22)

`seq[T]`/`Option[T]` + validação literal de `true`/`false`/`null`.
Bench do workload original, v1 vs v2 intercaladas (7 rodadas,
mesmo checksum 185309829): mediana ~32,3 ms vs ~32,7 ms — sem
regressão fora do ruído.

## v0.2.1 (2026-12-23)

Conserto: tipo público com campo exportado (`nome*: string`) quebrava
a macro (`node lacks field: strVal`) — o caso normal de quem usa a
biblioteca de outro módulo. A macro agora desembrulha campo
exportado/com pragma até o ident, com teste de regressão (23 checks).

## Mini IA do fastjson (opt-in)

Módulo opcional `src/fastjson_mini_ia.nim`: uma mini IA especialista
somente neste programa, com pesos ternários -1/0/+1 (1,58 bit,
empacotados 5 por byte). Ela lê o perfil medido do JSON (tamanho de
linha, fração de strings, profundidade, campos desconhecidos,
objetos por buffer) e sugere, dentro de limite com número, buffer
inicial (256–65536 bytes), estratégia de varredura e reserva de
`seq` (0–4096). Não conversa e **não muda o parser nem a API**:
quem não importar o módulo não sente diferença. Aprende com o
resultado via `aprender`. Teste: `tests/test_mini_ia.nim`.
**Log da mini IA:** cada aprendizado anexa uma linha legível em `mini_ia.log` (`ts= entradas= ajuste= resultado= pesos=<hex ternário>`), pra IA/programador ler depois; ao abrir com `miniIaComLog()` ela retoma os pesos da última linha válida e não perde o que coletou. Zerar: apagar o arquivo ou `zerarLog()`. Biblioteca não escreve sozinha: o log só liga quando o programa pede `miniIaComLog(caminho)`.

**Exemplo de ligação no loop:** `examples/mini_ia_loop.nim` mostra um
programa ligando o aprendizado de verdade, sem mudar a biblioteca:
mede o perfil de um buffer JSONL real, pede a sugestão, parseia com a
estratégia sugerida, compara o tempo com a referência fixa (buffer
inteiro) e chama `aprender` com o sinal medido (parse correto e tempo
≤ referência × 1,10), gravando no log que o próprio programa pediu
via `miniIaComLog(caminho)` e provando a retomada dos pesos ao
reabrir. Rodar: `nim c -r -d:release examples/mini_ia_loop.nim [log]`.

### Coleta no parser real (build nativa opcional)

Compile o programa que usa FastJSON com `-d:fastjsonMiniIa`. Tanto
`fastFromJson` quanto `parseFastJson` geram uma observação por chamada
de nível superior, inclusive falhas; objetos derivados aninhados entram
nos mesmos contadores. O arquivo local `mini_ia.observations.jsonl`
registra bytes consumidos, tempo monotônico (inclui contadores, não
a escrita do log), quantidade de campos encontrados, valores string,
campos desconhecidos pulados e profundidade de objetos derivados.
Arrays e conteúdo interno de valores desconhecidos não são analisados
por este contador. Nenhum texto, nome de chave, valor ou exceção é gravado.

Defina `FASTJSON_MINI_IA_OBSERVATIONS` para escolher outro caminho (vazio
desativa) e, opcionalmente, `FASTJSON_MINI_IA_WEIGHTS` para ler os pesos
existentes; o padrão é `mini_ia.log`. A coleta para ao alcançar 16 MiB,
sem apagar os dados anteriores. A mini IA registra o regime sugerido,
**não o aplica nem aprende** com uma estratégia que não foi executada.
Para treinar, use a comparação real do exemplo acima. Sem a flag de
compilação, a biblioteca não abre arquivos nem insere os contadores;
no backend JS, essa coleta nativa não é habilitada.

```sh
nim c -r --path:src -d:fastjsonMiniIa tests/test_live_observer.nim
```
