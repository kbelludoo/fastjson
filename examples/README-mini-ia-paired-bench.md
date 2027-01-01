# Piloto de aprendizado FastJSON (CPU, offline)

O exemplo `mini_ia_loop.nim` registra uma estratégia escolhida em um perfil
fixo; seu resultado não deve ser reutilizado como rótulo auditado deste
piloto. Quando a estratégia coincide com a referência sem reserva, comparar
a mesma operação duas vezes não avalia uma alternativa.

Este novo executável gera somente JSONL artificial para **medir operações
reais** do parser, sem dados do usuário. Compara, para cada fixture:

- referência sempre disponível: `evBufferInteiro`, sequência sem reserva;
- `evLinhaALinha`: inclui custo de split;
- `evBufferComReserva`: reserva da política existente,
  `clamp(objetosPorBuffer div 10,16,4096)`.

Com 9 rodadas intercaladas e ordem aleatória reproduzível, cronometra o
parse e materialização da sequência (não inclui a verificação externa ao
cronômetro). Após cada parse verifica todos os campos contra o objeto
tipado usado para gerar o JSON; float finito com tolerância de 1e-15,
compatível com o limite de arredondamento documentado do parser. As rotas
também têm de retornar exatamente a mesma sequência que a referência.
Qualquer divergência interrompe a execução sem exportar rótulos.

O objetivo **pré-definido** é não exceder em 10% o tempo da referência no
mesmo round. São necessários 7 dos 9 pares em acordo: classifica bom/ruim;
qualquer outro resultado fica incerto, somente na auditoria, sem rótulo.
Medidas de fixtures independentes recebem segundos reais distintos;
o treinador divide cronologicamente sem separar o par de uma fixture.
Não cria rótulos para a referência comparada a si mesma. Não deduz
qualidade de produção a partir destes dados.

```sh
nim c -d:release --mm:orc -o:paired-bench examples/mini_ia_paired_bench.nim
./paired-bench new-run 72 20270101
# Treinador separado em TorchNim tools/mini_ia_train_logs.nim:
mini_ia_train_logs fastjson-paired 5 evLinhaALinha,evBufferComReserva \
  new-run/bench-labels.log new-run/report.json --verified-labels
# Uma sessão posterior com seed diferente, nunca adicionada ao treino:
./paired-bench later-run 24 20270102
```

O diretório precisa ser novo. São gravados `bench-audit.jsonl`,
`bench-labels.log` (compatibilidade de entrada com o treinador) e
`manifest.json`. `pesos=7979` no log de rótulos é exclusivamente
o placeholder neutro para dois neurônios de cinco entradas, exigido
pelo formato legado; não são pesos treinados nem arquivo de produção.
Nenhum payload, chave, URL, conteúdo da página ou estado do usuário
é gravado. Não chame `carregarLog` com estes dados. Não há treinamento
no loop, deploy, GPU ou acesso à rede.

O treinador deve manter a cobertura mínima de bons/ruins por ação
em ambos os conjuntos, além das métricas de teste. Se não houver
candidato, registre o motivo e mantenha a referência. Se houver,
ainda é necessário avaliar a seleção em uma sessão posterior, comparando
a latência com a referência e a melhor estratégia fixa; o sucesso binário
previsto sozinho não mede ganho de desempenho. Não afrouxe a cobertura
para forçar um modelo.

## Primeira medição confirmatória (Linux x86-64, Nim 2.4.4 release/ORC)

Em 01/01/2027, a repetição com seeds 20270103 (72 fixtures) e 20270104
(24 fixtures posteriores, separadas) executou 2.592 parses cronometrados
e 288 warmups, todos aprovados pelo oráculo. A auditoria independente
`python examples/verify_paired_bench.py RUN_DIR` reconstruiu cada rótulo
a partir dos nove pares e conferiu a separação de timestamps.

| Sessão | Estratégia | Bom | Ruim | Incerto | Mediana da razão vs referência |
|---|---|---:|---:|---:|---:|
| 72 | Linha a linha | 0 | 72 | 0 | 1,3395 |
| 72 | Buffer com reserva | 70 | 0 | 2 | 0,9962 |
| 24 posterior | Linha a linha | 0 | 23 | 1 | 1,3895 |
| 24 posterior | Buffer com reserva | 23 | 0 | 1 | 0,9976 |

O treinador (PR TorchNim #17, sem alterações na sua cobertura) leu
142 rótulos válidos, separou 113 treino e 29 teste, e recusou corretamente
o candidato (`insufficient_per_action_coverage`, `model=null`, exit 3):
nenhuma ação tinha ambas as categorias. Isso indica, nos cenários
gerados desta máquina, que escolher linha a linha adicionaria custo
e que reservar sequência não trouxe um ganho mediano significativo.
Não prova que a referência ganha em toda distribuição de produção.
Nenhuma rede foi implantada ou promovida. Uma sessão exploratória
anterior com seeds 20270101/02 também recusou o candidato, com 137
rótulos e 24 fixtures posteriores; não agregamos sessões ao treinamento.
