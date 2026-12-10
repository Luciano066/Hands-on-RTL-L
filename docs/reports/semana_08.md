# Semana 8 — Síntese lógica com SAED32 e baseline de PPA

Data: 10/12/2026. Base `6b39d70`, branch `feat/w07-synthesis-constraints`, alterações sem commit.
**Síntese sem erros e sem latches. clk a 2 GHz e sys_clk em /4 e /8 atendidos.
sys_clk em /1 e /2, o recovery do reset em /1 e o DRC de capacitância do
PrimeTime seguem com plano de correção.**

## Critério de aceite

| Critério | Resultado | Evidência |
|---|---|---|
| Síntese sem erros | Atendido | DC terminou com `MINISOC_DC_DONE`, sem linhas `Error:` no log |
| Sem latches não intencionais | Atendido: 0 latches | Tabela de inferência do `synthesis.log` |
| Timing nas frequências-alvo | Parcial | clk +0,040 ns; sys_clk /4 e /8 +0,068 ns; /2 −0,862 ns; /1 −1,362 ns; hold +0,057 ns em todos os cenários |
| Plano de correção documentado | Atendido | Seção [Plano de correção](#plano-de-correção) |
| Equivalência RTL × netlist (adiantada da Semana 9) | PASS | Formality: 4.425 pontos equivalentes, 0 falhas |
| Regressão do RTL sintetizado | 12/12 PASS | VCS, na mesma árvore lida pelo DC |

As frequências-alvo adotadas são as da arquitetura v1.1: clk de 2 GHz e
sys_clk nos quatro divisores do PLL. O plano da disciplina diz que o
instrutor define os alvos; se /1 e /2 não forem exigidos, todo o timing
fica atendido. Essa confirmação está entre as [pendências](#pendências-e-perguntas-ao-instrutor).

## Ambiente e fluxo

| Item | Valor |
|---|---|
| Ferramentas | Design Compiler e PrimeTime X-2025.06-SP2, Formality X-2025.06-SP3, VCS (servidor do laboratório) |
| Biblioteca | SAED32 RVT `saed32rvt_tt1p05v25c.db` (TT, 1,05 V, 25 °C) |
| Modelo de fio | Wire load por área, modo `enclosed` (modelo do topo 140000); sem SPEF |
| Clocks | Ideais, sem árvore de clock; corner único |
| Compilação | `compile_ultra -no_autoungroup -no_seq_output_inversion`, hierarquias preservadas |
| PLL e RAM | Caixas-pretas (`scripts/w07_pll_blackbox.sv`, `scripts/w08_ram_blackbox.sv`), com `dont_touch` |

Os scripts são `syn/dc_minisoc_top.tcl`, `syn/pt_minisoc_top.tcl`,
`syn/fm_minisoc_top.tcl` e `syn/minisoc_synopsys_common.tcl`. As restrições
ficam em `constraints/minisoc_synopsys_clocks.tcl`. `scripts/run_synopsys.sh`
e `scripts/run_vcs.sh` executam o fluxo. `syn/pt_w08_reports.tcl` gera os
relatórios extras desta semana: pior folga por grupo, famílias de endpoint,
caminhos de I/O e o SDC completo de cada cenário. No laboratório, na raiz
do projeto:

```sh
source /Tools/synopsys-scripts/snps.sh
make regression-vcs
make synth-synopsys
MINISOC_PT_EXTRA=$PWD/syn/pt_w08_reports.tcl make sta-synopsys SYNTH_DIR=CAMINHO_DA_SINTESE
make equiv-synopsys SYNTH_DIR=CAMINHO_DA_SINTESE
```

A síntese leva cerca de 2 minutos de CPU (124 s). O DC sintetiza no caso
mais apertado: sys_clk em /1 e os dois donos da RAM ao mesmo tempo. O
PrimeTime analisa 8 cenários: divisores /1, /2, /4 e /8, cada um com a RAM
pertencendo ao host de memória (MEM) ou ao AES. Em cada cenário, a análise
de caso fixa os flops de gate da RAM nos pinos Q e QN (D-W08-GATE).

## Restrições

### Clocks

| Clock | Origem | Período | Observação |
|---|---|---|---|
| `clk` | porta | 0,5 ns (2 GHz) | Sempre ativo: SPI, banco, CDC, controle e owner |
| `sys_clk` | `pll/sys_clk` | 0,5 × N ns, N ∈ {1, 2, 4, 8} | DC: gerado a partir de `clk` em /1. PT: forma de onda nominal na fronteira do PLL, com subida em 0,25 ns para N > 1 |
| `spi_sclk` | porta | 40 ns (25 MHz) | SPI modo 0 |
| `mem_clk` | porta | 5 ns (200 MHz) | Host externo da memória |
| `ram_clk_MEM`, `ram_clk_AES` | `owner/ram_clk_o` | do dono ativo | Gerados; o DC usa os dois, o PT só o do cenário |

### Exceções e orçamentos

- **Grupos assíncronos (D-W08-CDC):** `{clk, sys_clk, ram_clk_AES}`,
  `{spi_sclk}` e `{mem_clk, ram_clk_MEM}`. `clk` e `sys_clk` ficam no mesmo
  grupo porque o PLL deriva um do outro. Assim os mailboxes entre eles são
  temporizados como caminhos síncronos, o que é mais restritivo que o
  necessário.
- **Caminhos de sincronização (PT):** antes de declarar os grupos, cada
  cruzamento entre eles recebe `set_max_delay` de um período do destino, só
  com atraso de dados (`-ignore_clock_latency`, equivalente com clocks
  ideais). A folga medida fica no log. O sincronizador de `spi_cs_n` sai
  dessa medição porque o contrato de CS alto por pelo menos 12 ciclos de
  `clk` o cobre.
- **Entradas e saídas (D-W08-IO):** sem dados de placa, o dispositivo externo
  fica com 40% do período da interface. No SPI, o MOSI muda na descida do
  SCLK e o MISO é amostrado na subida. O CS só muda com o SCLK parado, pelo
  menos T/4 após a última descida; é um contrato provisório, como o de CS
  alto, e por isso o atraso mínimo do CS é T/4. Na porta de memória, tudo
  é referido ao `mem_clk`. A célula de acionamento é `NBUFFX2_RVT` e a
  carga é 4 fF; os dois valores são genéricos.
- **Reset:** `rst_n` é falso caminho. A asserção é assíncrona e a liberação
  passa por um sincronizador em cada domínio, cujas saídas continuam
  verificadas (recovery e removal). O caminho CS → MISO também é falso,
  porque o MISO fica em 0 com o CS alto.
- **RAM (D-W08-RAMIO):** os pinos da macro têm setup de 0,10 ns e clk→Q de
  0,20 ns, aplicados com `set_max_delay` no período do `ram_clk`. Entre o
  host e a RAM vale o orçamento de `mem_clk`. Os valores são provisórios até
  a escolha da macro SRAM.
- **Multiciclo do AES (D-W08-MCP):** a rodada tem 10 ciclos de setup e 9 de
  hold, aplicados nos caminhos por `datapath/state_o`. O passo da chave tem 6
  e 5, por `key_exp/key_step/next_key_o`. Asserções SVA verificam em toda a
  regressão que as entradas ficam estáveis dentro da janela.
- **Só no DC:** margem de setup de 50 ps no `clk` (D-W08-MARGIN), fanout
  máximo 32, transição máxima 0,25 ns e faixa crítica de 0,5 ns.

### Arquivos SDC

O mesmo Tcl (`constraints/minisoc_synopsys_clocks.tcl`) gera as restrições
do DC e do PT, porque cada cenário do PT precisa de parâmetros próprios
(divisor e dono da RAM) e da análise de caso. Há dois SDC gravados pelas
ferramentas:

| Arquivo | Origem | Conteúdo |
|---|---|---|
| `minisoc_top_synthesis.sdc` | DC | Restrições de síntese: /1 e os dois clocks da RAM |
| `pt/divN_DONO/pt_minisoc_top.sdc` | PT, um por cenário | Conjunto completo, com análise de caso |

O SDC do DC tem 3 `create_clock`, 3 `create_generated_clock`, 1
`set_clock_groups`, 90 `set_input_delay`, 66 `set_output_delay`, 47
`set_max_delay`, 4 `set_multicycle_path` e 2 `set_false_path`.

## Do RTL v1.0 ao baseline final

O baseline do RTL v1.0, de 08/12, usava compilação média e mapeava a RAM
em 32.800 flops, num total de 583.421 µm². Nas primeiras análises desta
semana, a árvore de reset do engine tinha −3,691 ns de recovery em /1. A
tabela mostra a folga do pior caminho de setup no PT depois de cada etapa:

| Etapa | Mudança principal | clk | sys_clk /1 · /2 · /4 · /8 | Área (µm²) |
|---|---|---|---|---|
| D-W08-RST | Registradores de dado sem reset | −1,04 | −2,27 · −1,77 · −0,77 · ok | 547.351 |
| RAM caixa-preta | RAM fora da síntese, com orçamento nos pinos | −0,78 | −4,08 · −3,58 · −2,58 · −0,58 | — |
| Rodada 1 | Multiciclo do AES; pinos da RAM saindo de flop | −0,82 | −1,46 · −0,96 · ok · ok | 95.249 |
| Rodada 2 | Domínio clk; RAM caixa-preta também no Formality | −0,40 | −1,48 · −0,98 · ok · ok | 94.995 |
| Rodada 3 | SPI em dois estágios | −0,27 | −1,55 · −1,05 · −0,048 · ok | 92.910 |
| Rodada 4 | Bloco `minisoc_ctrl` e handshakes registrados | −0,010 | −1,56 · −1,06 · −0,061 · ok | 85.961 |
| Rodada 5 | Flags de modo e cópias dos enables largos | −0,022 | −1,40 · −0,90 · +0,068 · +0,068 | 84.356 |
| Rodada 6 | FSM do owner one-hot; análise de caso no QN | +0,016 | −1,363 · −0,863 · +0,068 · +0,068 | 84.487 |
| **Final** | SDC completo: grupos, I/O e sincronização | **+0,040** | **−1,362 · −0,862 · +0,068 · +0,068** | **84.482** |

Com a RAM ainda mapeada em flops, o caminho interno de leitura dava −4,00 ns
em /1 e −0,50 ns em /8. Esse caminho deixou de existir com a caixa-preta. A
tentativa de pipeline com retiming (8 estágios) chegou a −2,39 ns em /1 e
foi descartada. Uma rodada AES tem cerca de 4,45 ns de lógica: o multiciclo
precisa de 10 ciclos e nenhum flop extra, enquanto o pipeline precisaria de
pelo menos 13 estágios bem balanceados.

| Decisão | O que mudou |
|---|---|
| D-W08-RST | Dados do AES, mailbox e SPI sem reset; o controle mantém reset assíncrono |
| D-W08-RAMIO | Todas as saídas para a RAM vêm direto de flop |
| D-W08-MCP | Rodada em 10 ciclos e passo de chave em 6, com exceção de STA e asserções |
| D-W08-SYN | `compile_ultra` com hierarquias preservadas, buffers em todas as redes e células DELLN reservadas para hold no P&R |
| D-W08-CLK | SPI em dois estágios; o mailbox segue a origem enquanto está vazio |
| D-W08-GLUE | Bloco `minisoc_ctrl`; handshakes registrados; enables de 128 bits saindo de flags one-hot |
| D-W08-CFG | O engine acompanha `cfg_i` em IDLE, sem validação no enable de carga |
| D-W08-MODE | Modo e direção guardados como flags decodificados |
| D-W08-FANOUT | Cópias dos enables de 356 bits, uma a cada 64 bits; fusão de registradores desligada |
| D-W08-MARGIN | Margem de 50 ps no `clk` só no DC |
| D-W08-OWNER | FSM do owner one-hot |
| D-W08-GATE | Análise de caso nos pinos Q e QN dos flops de gate da RAM |
| D-W08-IO, D-W08-CDC | Orçamentos de I/O, grupos assíncronos e limites dos sincronizadores |
| D-W08-DRC | Experimento rejeitado: teto de 21 fF no DC (detalhes no plano) |

### RTL sintetizado × RTL v1.0

A netlist entregue vem do RTL v1.0 com as mudanças acima, que alteram
latências internas:

| Medida | v1.0 | Semana 8 |
|---|---|---|
| Latência do core | 21 ciclos | 170 ciclos (rodada 10, chave 6) |
| Engine por bloco | 36 ciclos | 185 ciclos |
| Engine com 256 blocos | 9.216 ciclos | 47.360 ciclos |
| Despacho do START | — | 2 a 3 ciclos de `clk` a mais |
| Leitura pelo SPI | 2 estágios | 3 estágios |

Antes do multiciclo, nenhum divisor do sys_clk fechava: −0,58 ns em /8, já
com a RAM como caixa-preta. A versão atual fecha /4, onde um bloco leva 370 ns
(185 × 2 ns), cerca de 346 Mbit/s. A interface externa e os modos ECB, CBC e
CTR não mudaram. As 12 suítes passaram e os testbenches calculam a latência
a partir de `AES_ROUND_CYCLES` e `AES_KEY_CYCLES`. Não existe tag para este
RTL; ela fica entre as pendências.

## Resultados finais

### Área (DC)

| Bloco | Área (µm²) | % |
|---|---:|---:|
| `minisoc_top`, células | 84.482 | 100,0 |
| `engine` (`minisoc_aes_top`) | 65.445 | 77,5 |
| `engine/core` | 52.689 | 62,4 |
| `engine/core/datapath` | 25.939 | 30,7 |
| `engine/core/key_exp` | 23.889 | 28,3 |
| `spi` | 10.683 | 12,6 |
| `cdc` | 7.460 | 8,8 |
| `cdc/config_box` (mailbox de 356 bits) | 7.113 | 8,4 |
| `owner` | 475 | 0,6 |
| `ctrl` | 371 | 0,4 |

São 27.943 células, das quais 23.554 combinacionais e 4.344 sequenciais;
3.557 das combinacionais são buffers ou inversores (4.987 µm²). A área combinacional é 55.162 µm² e a
sequencial 29.320 µm². O wire load acrescenta 31.662 µm² estimados de
interconexão, num total de 116.144 µm². PLL e RAM são caixas-pretas e não
entram na área. A macro SRAM de 1.024 × 32 bits soma-se a esse total quando
for escolhida.

### Timing (PT, 8 cenários)

Folga do pior caminho de cada grupo, em ns:

| Cenário | clk | sys_clk | Recovery | Pinos da RAM | mem_clk | spi_sclk | Hold | Violações de setup |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| /1 AES | +0,040 | −1,362 | −0,335 | +0,101 | +2,358 | +3,050 | +0,057 | 2.900 (TNS −1.340,11) |
| /1 MEM | +0,040 | −1,362 | −0,335 | +2,748 | +1,857 | +3,050 | +0,057 | 2.900 (TNS −1.333,42) |
| /2 AES | +0,040 | −0,862 | +0,102 | +0,601 | +2,358 | +3,050 | +0,057 | 895 (TNS −489,43) |
| /2 MEM | +0,040 | −0,862 | +0,102 | +2,748 | +1,857 | +3,050 | +0,057 | 893 (TNS −482,80) |
| /4 AES | +0,040 | +0,068 | +0,102 | +1,601 | +2,358 | +3,050 | +0,057 | 0 |
| /4 MEM | +0,040 | +0,068 | +0,102 | +2,748 | +1,857 | +3,050 | +0,057 | 0 |
| /8 AES | +0,040 | +0,068 | +0,102 | +3,601 | +2,358 | +3,050 | +0,057 | 0 |
| /8 MEM | +0,040 | +0,068 | +0,102 | +2,748 | +1,857 | +3,050 | +0,057 | 0 |

"Pinos da RAM" é o grupo `default` dos `set_max_delay`. Não há violação de
hold em nenhum cenário. O mesmo +0,068 em /4 e /8 mostra que esse caminho
não depende do período do sys_clk. O candidato é a relação fixa de 0,25 ns
entre as bordas de `clk` e `sys_clk` na fronteira modelada do PLL, a
confirmar no `paths.rpt` desses cenários. Os caminhos de
controle internos do sys_clk chegam em cerca de 1,83 ns, o que corresponde
a um período mínimo de 1,86 ns (cerca de 537 MHz).

**Caminhos de sincronização,** com limite de um período do destino:

| Cruzamento | Limite | Folga | Pior caminho |
|---|---:|---:|---|
| spi_sclk → clk | 0,5 ns | +0,303 | `spi/rx/hold_q[38]` → `spi/rx/frame_o[38]` (dado do quadro) |
| clk → spi_sclk | 40 ns | +39,792 | `spi/response_q[14]` → `spi/tx_q[15]` (resposta) |
| clk → mem_clk | 5 ns | +4,870 | `owner/mem_request_q` → `owner/mem_req_sync_q[0]` |
| mem_clk → clk | — | sem caminho | `mem_gate_q` → `mem_ack_sync_q[0]`: o gate é constante em cada cenário |
| spi_sclk ↔ sys_clk, mem_clk ↔ sys_clk | — | sem caminho | Não há cruzamento direto; SPI e owner trocam com o AES por `clk` |

**Entradas e saídas:**

| Interface | Pior setup | Pior hold |
|---|---|---|
| SPI, entrada | +3,369 (`spi_cs_n` → `spi/rx/req_q`) | +10,124 (`spi_cs_n` → `spi/tx_q[26]/RSTB`, removal) |
| SPI, saída | +3,050 (`spi/miso_q` → `spi_miso`) | +20,942 |
| Memória, entrada (MEM) | +2,748 (`mem_i_wr_en` → `ram/wr_en_i`) | — |
| Memória, saída (MEM) | +1,857 (`ram/data_o[31]` → `mem_o_data[31]`) | — |

**Cobertura** em /4 AES: 20.915 checagens, 19.590 atendidas (94%), 0
violadas e 1.325 sem caminho temporizável. As 32 saídas `mem_o_data` sem
teste nos cenários AES são esperadas: com o gate da memória em 0, a saída é
constante. As demais ausências são pinos com valor constante ou excluídos
de propósito (`rst_n` falso caminho, gate fixo por cenário). O `check_timing`
de /4 AES tem um único aviso: uma porta sem atraso de entrada relativo a
clock. É o `rst_n`, a única entrada de dados sem `set_input_delay`, tratada
como falso caminho porque a asserção é assíncrona e cada domínio a libera
pelo próprio sincronizador.

### Potência (DC, estimativa)

`report_power -hier` com a atividade padrão do DC, propagada por simulação
de atraso zero (PWR-6), clocks ideais e sys_clk em /1:

| Hierarquia | Comutação | Interna | Fuga | Total | % |
|---|---:|---:|---:|---:|---:|
| `minisoc_top` | 4,79 mW | 55,4 mW | 8,51 mW | 68,7 mW | 100,0 |
| `engine` | 0,01 mW | 32,0 mW | 6,34 mW | 38,4 mW | 55,9 |
| `engine/core` | 0,01 mW | 23,8 mW | 4,94 mW | 28,8 mW | 41,9 |
| `engine/core/datapath` | < 0,01 mW | < 0,01 mW | 1,98 mW | 1,98 mW | 2,9 |
| `owner` | < 0,01 mW | 0,30 mW | 0,05 mW | 0,35 mW | 0,5 |

A potência interna dos flops domina; com clocks ideais, ela inclui a carga
dos pinos de clock, mas não a árvore de clock. O datapath quase não comuta
na simulação de atraso zero porque as entradas só mudam uma vez por janela
de 10 ciclos. Essa propagação não captura glitches. Os demais blocos e as
redes do topo somam cerca de 29,9 mW, por diferença. A fuga é 12% do total.
Sem um arquivo de atividade (SAIF/VCD) da regressão, o número serve só para
comparar versões no mesmo fluxo. A parcela dinâmica do engine escala com a
frequência do sys_clk, mas outros divisores não foram medidos.

### Regras de projeto

O DC não tem violação de DRC. O PT acusa 333 violações de
`max_capacitance`, a pior −6,35 fF, distribuídas assim: `engine/core/datapath`
185, `spi` 53, `engine/core/key_exp` 48, `cdc/config_box` 24, `engine` 12,
`spi/rx` 7, `engine/core` 3 e `cdc/status_box` 1.

O `check_design` do DC registra 16 avisos LINT-28 (porta sem conexão nas
hierarquias preservadas) e 12 LINT-60 (pino de entrada de hierarquia sem
carga). Dez dos LINT-60 são `engine_status_i[11:3]` e `engine_status_i[0]`
do `ctrl`, que só lê os bits [2:1] para detectar o término; o status
completo segue para o SPI pelo mailbox. Os dois restantes não foram listados
um a um, mas pertencem à mesma classe. São bits sem uso, não construções
problemáticas, e a síntese não teve erro de análise ou elaboração.

## Caminhos críticos

1. **sys_clk em /1 e /2:** do controle do engine para as cargas de 128 bits.
   Os endpoints são `engine/write_block_q` (128), `chaining_q` (128),
   `counter_q` (64), `num_blocks_q` (9), `chain_in_q` e `ctr_q`. A chegada é
   ~1,83 ns, com 7 níveis de lógica. A maior parte é a árvore de buffers do
   enable e o multiplexador de cada bit. A rodada AES em si não aparece:
   está coberta pelo multiciclo.
2. **Recovery em /1:** `engine_reset/release_q` → buffer → `engine/in_idle_q/SETB`,
   com chegada de 0,845 ns contra 0,51 ns exigidos. Passa a partir de /2 (+0,102).
3. **clk:** folga de +0,040 ns no PT. No DC, com a margem de 50 ps, os piores
   são `owner/select_q`, `spi/count_ok_q` e `spi/rx/ack_q` (−0,010).
4. **Só no DC:** `mem_o_data` com −0,51 ns. O caminho sai de
   `owner/mem_gate_q`, que muda na descida do `mem_clk`, e passa pelo mux de
   saída. O DC verifica meio ciclo menos o atraso de saída. O PT exclui esse
   caminho porque o gate é fixo em cada cenário: ele só muda na troca de
   dono, quando o host não lê a memória.

## Construções não sintetizáveis e ineficientes

**Não sintetizáveis:** o modelo do PLL usa inicialização de simulação e uma
trava intencional de fase baixa, e por isso entra como caixa-preta. A RAM
comportamental não tem reset e, sintetizada, viraria 32.800 flops; também
entra como caixa-preta, no lugar de uma macro SRAM. As asserções SVA ficam
entre `translate_off` e `translate_on`. O restante do RTL foi analisado e
elaborado pelo DC sem erros.

**Ineficiências encontradas e corrigidas nesta semana:**

| Construção | Efeito medido | Correção |
|---|---|---|
| RAM 1.024 × 32 descrita como registradores | 32.800 flops; −4,00 ns no caminho de leitura em /1 | Caixa-preta, a ser trocada por macro |
| Reset assíncrono em ~960 flops de dado | Recovery de −3,691 ns; o banco de chaves sem valor de reset ganhou um mux de retenção por bit | D-W08-RST: −36.071 µm² (−6,2%) |
| Rodada AES combinacional inteira em um ciclo | ~4,45 ns de lógica | D-W08-MCP |
| Decodificação de fase e modo de 3 bits na frente de seletores de 128 bits | Estouro em /4 e /8 | D-W08-GLUE e D-W08-MODE |
| Enables de 356 bits saindo de um único flop | Violação no `clk` | D-W08-FANOUT |

**Ineficiências que continuam:**

| Construção | Custo | Oportunidade |
|---|---|---|
| Configuração de 356 bits em três cópias: `spi/words_q`, o snapshot `spi/cfg_o` e o `cdc/config_box/hold_q` | Cerca de 1.070 flops; o `config_box` sozinho tem 7.113 µm² | Avaliar se o mailbox pode capturar direto de `words_q`, mantendo a atomicidade do START |
| Banco de 11 chaves de rodada (1.408 bits) | `key_exp` tem 23.889 µm², 10.281 deles sequenciais; seletores com 61 a 68 cargas geram parte do DRC | Expansão sob demanda, guardando só a chave inicial e a final |
| 16 S-boxes em lógica no datapath | 25.939 µm² combinacionais | Com o multiciclo há folga; S-box em corpo composto ou compartilhamento entre ciclos da janela |
| Cargas de 128 bits com enable decodificado no engine | Caminho crítico de /1 e /2 | Item 1 do plano |

## Plano de correção

| # | Problema | Medida | Correção proposta | Validação |
|---|---|---|---|---|
| 1 | sys_clk em /1 e /2 | −1,362 / −0,862 ns; 2.900 / 895 endpoints | (a) enables registrados e replicados por fatia de 32 bits, calculados um ciclo antes, como em D-W08-FANOUT; (b) janelas multiciclo para essas cargas, que só são lidas ciclos depois: 4 ciclos em /1 e 2 em /2, com asserções de estabilidade como em D-W08-MCP; (c) incremento do contador CTR pré-calculado; (d) células LVT, se a biblioteca for liberada | Regressão, PT nos 8 cenários e Formality |
| 2 | Recovery em /1 | −0,335 ns | Replicar o flop de liberação do reset por ramo da árvore do engine (um estágio registrado a mais) | PT `async_default` e os testes de reset do engine |
| 3 | DRC de capacitância no PT | 333 violações, pior −6,35 fF | O PT usa o topo da faixa de capacitância de pino da SAED32 (exemplo: 38,35 fF contra limite de 32) e o DC não sinaliza essas redes. O teto de 21 fF no DC (D-W08-DRC) piorou: 367 violações, clk −0,002 e recovery −0,489. Corrigir no P&R com parasitas reais ou por ECO de DRC no PT, e reduzir o fanout dos seletores do `key_exp` e do datapath | `report_constraint` do PT |
| 4 | Caminho do gate para `mem_o_data`, só no DC | −0,51 ns | Exceção equivalente à análise de caso do PT, justificada pelo protocolo de posse, ou registrar `mem_o_data` | Sem efeito no signoff |
| 5 | Troca de dono da RAM | Fora da STA, que fixa o dono por cenário | Mux de clock sem glitch ou célula ICG da biblioteca (P19) e análise dos instantes de troca; a travessia gate → ack fica coberta pelos testes de posse | Testes de ownership e STA dos modos de troca |

Ordem sugerida: o item 2 e o item 1(a) primeiro, porque são os que menos
mexem na latência. Para /2, o período mínimo de 1,86 ns precisa cair cerca de
46%; o ganho de 1(a) ainda precisa ser medido. Para /1 a queda necessária é
de cerca de 73%, o que exige o item 1(b) ou LVT. O item 3 depende de dados
físicos e fica para o P&R.

## Pendências e perguntas ao instrutor

- **Frequências-alvo:** clk em 2 GHz e quais divisores do sys_clk são
  obrigatórios?
- **Latência:** o multiciclo, com 185 ciclos por bloco, é aceitável?
- **Memória:** qual macro SRAM usar, com área, setup e clk→Q para substituir
  0,10 e 0,20 ns?
- **Biblioteca:** células LVT são permitidas?
- **Interfaces:** os orçamentos de 40%, o contrato de CS (T/4) e o
  tratamento de `clk` e `sys_clk` como síncronos estão adequados?
- **Potência:** gerar SAIF da regressão do top para uma estimativa com
  atividade real.
- **Versionamento:** commit desta semana e tag do RTL sintetizado. O
  repositório é público: decidir se a netlist e os relatórios da Synopsys
  entram nele.

## Entregáveis

| Entregável | Local |
|---|---|
| Scripts de síntese, STA e equivalência | `syn/`, `scripts/run_synopsys.sh`, `scripts/run_vcs.sh`, caixas-pretas em `scripts/` |
| Restrições | `constraints/minisoc_synopsys_clocks.tcl`; SDC gravados pelo DC e pelo PT no pacote |
| Netlist | `semana_08/netlist/minisoc_top.v`: 41.268 linhas, SHA-256 iniciado por `14685684ae40da32` |
| Relatórios DC, PT (8 cenários), Formality e regressão | `semana_08/{dc,pt,fm,sim}` |
| Relatório de baseline | Este documento |

O pacote `entrega_w08.h8yJMLPD.tar.gz` (700 KB, 135 arquivos com
`MANIFEST.sha256`) está no servidor, em `build/` do projeto, e foi gerado
pela execução `experimento-w08-final.Egt5LtMt`, síntese `synth.rY1OogyI`.
O arquivo `LEIAME.txt` do pacote registra a origem da netlist e as versões
das ferramentas.
