# Plano de correção da Semana 8: timing a 2 GHz

Data: 14/12/2026. Branch `feat/w08-correction-plan`, commits `1aebb2e` a
`29db290`. Ponto de partida: o baseline da [Semana 8](semana_08.md).
**Os cinco itens do plano foram aplicados. O PrimeTime fecha os 8
cenários (sys_clk em /1, /2, /4 e /8, com a RAM no host de memória ou no
AES) sem violação de setup, hold, recovery, removal, capacitância ou
transição. O DC fecha clk e sys_clk em /1 com a margem de 50 ps. Formality
e as 12 suítes de regressão passam.**

## Resultado

| Critério | Semana 8 | Agora | Observação |
|---|---|---|---|
| clk (PT) | +0,040 | +0,050 | 8 cenários |
| sys_clk /1 (PT) | −1,362 | +0,050 | 2.900 endpoints violados na Semana 8 |
| sys_clk /2 (PT) | −0,862 | +0,063 | 895 endpoints violados na Semana 8 |
| sys_clk /4 e /8 (PT) | +0,068 | +0,063 | |
| Recovery /1 (PT) | −0,335 | +0,099 | Demais divisores: +0,102 → +0,182 |
| Hold e removal (PT) | +0,057 | +0,054 | Pior caso: removal do sincronizador de pedido do owner |
| DRC no PT | 333 de capacitância | 0 | ECO no PT (item 3) |
| DC com margem de 50 ps | clk −0,010 | clk 0,00, sys_clk 0,00 | Alvo do sys_clk no DC: /1 |
| Equivalência (Formality) | 4.425 pontos | 4.846 pontos | 0 falhas |
| Regressão (VCS) | 12/12 | 12/12 | Com as asserções novas |

Folgas em ns. Com /1 fechado, o melhor caso de vazão passa de /4 para /1:
um bloco leva 195 ciclos de 0,5 ns (97,5 ns), cerca de 1,31 Gbit/s. Na
Semana 8, o melhor era /4, com 346 Mbit/s.

## Fluxo

O fluxo da Semana 8 ganhou duas etapas: a síntese multi-Vt e o ECO no
PrimeTime. Na raiz do projeto, no laboratório:

```sh
source /Tools/synopsys-scripts/snps.sh
make regression-vcs
make synth-synopsys
make eco-synopsys SYNTH_DIR=CAMINHO_DA_SINTESE
MINISOC_PT_EXTRA=syn/pt_w08_reports.tcl make sta-synopsys SYNTH_DIR=CAMINHO_DO_ECO
make equiv-synopsys SYNTH_DIR=CAMINHO_DO_ECO
make timing-summary SYNTH_DIR=CAMINHO_DO_ECO
```

| Etapa | O que faz |
|---|---|
| `synth-synopsys` | `compile_ultra` só com RVT, depois uma passada incremental com RVT e LVT no alvo (D-CP-VT). O sys_clk é criado no divisor `MINISOC_DC_SYS_DIV` (padrão /1) e recebe a mesma margem de 50 ps do clk (D-CP-DIV) |
| `eco-synopsys` | O PT carrega o cenário /1 AES e corrige capacitância e transição com `fix_eco_drc`. Em seguida aplica a margem de 50 ps e roda `fix_eco_timing` só com dimensionamento, mais uma passada de DRC (D-CP-ECO, D-CP-R11). O DC aplica as mudanças e grava a netlist em `eco.*` |
| `sta-synopsys` | PT nos 8 cenários, sem margem. `pt_w08_reports.tcl` grava a pior folga por grupo, as famílias de endpoint, os piores caminhos de recovery e removal (`recuperacao.rpt`) e o SDC de cada cenário |
| `timing-summary` | Resume área, potência, folgas, famílias, cruzamentos de clock e Formality contra o baseline da Semana 8 |

`MINISOC_CELL_DB_LVT=` (vazio) volta ao fluxo só com RVT e
`MINISOC_ECO_SETUP_MARGIN=0` desliga o ECO de setup.

## Rodadas

Pior folga de setup no PT em cada etapa, cenário AES (ns):

| Etapa | Mudança principal | clk | sys_clk /1 · /2 | Recovery /1 | Violações /1 · /2 | DC clk · sys_clk | Área (µm²) |
|---|---|---:|---:|---:|---:|---:|---:|
| Semana 8 | Baseline | +0,040 | −1,362 · −0,862 | −0,335 | 2.900 · 895 | −0,01 · — | 84.482 |
| Rodada 1 | Itens 1(a), 1(c), 2 e 4 | +0,050 | −1,010 · −0,510 | −0,437 | 2.790 · 602 | 0,00 · −1,01 | 81.593 |
| Rodada 2 | Controle do engine e do core em blocos pequenos | +0,050 | −0,796 · −0,295 | +0,102 | 2.700 · 923 | 0,00 · −0,80 | 82.094 |
| Rodada 3 | `start` fora da carga do core | +0,050 | −0,790 · −0,282 | +0,102 | 2.570 · 571 | 0,00 · −0,79 | 82.031 |
| Item 1(d) | LVT (4.323 células) | +0,050 | −0,605 · −0,105 | +0,102 | 1.678 · 345 | 0,00 · −0,61 | 82.125 |
| Item 5 | ICG no clock da RAM | +0,050 | −0,568 · −0,068 | +0,102 | 1.696 · 323 | 0,00 · −0,57 | 82.193 |
| Rodada 5 | Multiciclo nas fontes dos operandos | +0,050 | −0,693 · −0,178 | +0,102 | 1.847 · 195 | 0,00 · −0,69 | 82.171 |
| Rodada 6 | Cópias de 16 bits nos três enables críticos | +0,050 | −0,510 · +0,034 | +0,102 | 1.347 · 0 | 0,00 · −0,51 | 82.307 |
| Rodada 7 | DC com alvo em /2 | +0,050 | −0,983 · −0,035 | +0,102 | 2.807 · 64 | 0,00 · −0,16¹ | 81.010 |
| Rodada 8 | `iv_ld` por byte; janela da RAM no alvo do DC | +0,050 | −0,948 · +0,026 | +0,102 | 2.854 · 0 | 0,00 · −0,02¹ | 81.040 |
| Item 3 | ECO de DRC no PT | +0,041 | −0,948 · +0,030 | +0,082 | 2.826 · 0 | −0,01 · −0,02¹ | 81.607 |
| Rodada 9 | Fatias, flop a flop entre hierarquias; DC volta a /1 | +0,016 | +0,040 · +0,063 | −0,011² | 120 · 120 | −0,06 · −0,01 | 80.271 |
| Reset do SPI | Liberação local do reset nas palavras do SPI | +0,022 | +0,040 · +0,063 | +0,054 | 0 · 0 | −0,03 · −0,01 | 80.391 |
| Rodada 10 | Cópias com no máximo 8, 16 ou 32 cargas | +0,041 | +0,034 · +0,063 | +0,033 | 0 · 0 | −0,01 · −0,02 | 80.995 |
| Rodada 11 | ECO de setup com a margem do DC | +0,050 | +0,046 · +0,063 | +0,033 | 0 · 0 | 0,00 · −0,02 | 81.001 |
| **Rodada 12** | **Árvore de reset do engine; cópia local do estado** | **+0,050** | **+0,050 · +0,063** | **+0,099** | **0 · 0** | **0,00 · 0,00** | **81.905** |

¹ Folga no alvo /2 do DC. ² Recovery do reset do SPI, no domínio clk:
violava em 120 endpoints em todos os divisores.

Os itens 1(d) e 5 entraram entre as rodadas 3 e 5. O número de violações
sobe em algumas linhas porque a síntese muda de uma rodada para outra e o
DC redistribui a folga entre caminhos. A área é a do DC, só células.

### O que fez /1 fechar

O DC estima o fio pelo modelo de carga da menor hierarquia que envolve a
rede (`enclosed`). Uma rede dentro do engine, do core ou do topo usa um
modelo grande: na rodada 11, uma rede de reset com 6 cargas dentro do
engine custava 0,28 ns, mais da metade do período de 0,5 ns. Por isso
LVT e multiciclo pararam em torno de −0,5 ns em /1. O item 1(d) chegou a
−0,605 ns com 4.323 células LVT e 96 mW, e a rodada 6 a −0,510 ns com
4.786 células LVT e 100 mW.

O que funcionou foi tirar a lógica das hierarquias grandes. Primeiro o
controle saiu para blocos pequenos (rodada 2). Depois, na rodada 9, engine,
core e expansão de chave viraram só ligações entre fatias pequenas, e todo
sinal entre hierarquias passou a sair de flop e chegar em flop. O sys_clk
em /1 foi de −0,948 para +0,040 ns, com 331 células LVT. As rodadas
seguintes limitaram o fanout de cada fio que ainda atravessava uma
hierarquia grande: cópias de enable com no máximo 8, 16 ou 32 cargas, e
reset com no máximo 4 por fio.

O alvo do DC em /2 (rodadas 7 e 8) foi uma etapa intermediária. Enquanto
/1 não fechava, otimizar para /1 só espalhava LVT por caminhos sem solução.
Com /2, o PT fechou esse divisor (rodada 8), e a potência estimada caiu
para cerca de 52 mW, medida no alvo /2. A rodada 9 devolveu o alvo para /1.

### Recovery e reset

O recovery de /1 mudou de dono três vezes:

| Etapa | Pior recovery em /1 | Correção |
|---|---|---|
| Semana 8 | −0,335: liberação do reset do engine → buffer → `engine/in_idle_q` | D-CP2: flop local de liberação por ramo |
| Rodada 9 | −0,011: reset do SPI no domínio clk, cerca de 500 flops por uma árvore de 7 células | Palavras do SPI em `minisoc_spi_word`, com flop local de liberação |
| Rodada 11 | +0,033: liberação do engine → buffer → rede de 6 cargas → `rst_q` de uma fatia do core | D-CP-R12: `minisoc_aes_reset_fan` |
| Rodada 12 | +0,099: liberação do domínio AES no CDC → mailbox de configuração | Sem correção: acima da margem |

O `minisoc_aes_reset_fan` recebe o reset do engine num flop raiz, que
libera 9 cópias dentro do próprio bloco. Cada cópia leva o reset a no
máximo 4 flops locais de liberação. A ativação continua assíncrona; a
liberação chega duas bordas depois, ao mesmo tempo em todos os blocos do
engine. Na rodada 12, a árvore do engine não aparece entre os 20 piores
endpoints de recovery.

## Decisões

| Decisão | O que mudou |
|---|---|
| D-CP1A | Enables de carga e seletores de modo replicados por fatia de 32 bits, carregados do mesmo próximo estado da flag. Um ciclo CHECK valida `NUM_BLOCKS` e o modo a partir de flops |
| D-CP1C | Passo do contador CTR, carry, contagem de blocos e teste de último bloco calculados um ciclo antes |
| D-CP2 | Reset com liberação local por ramo: ativação assíncrona, liberação uma borda depois |
| D-CP4 | No DC, falso caminho dos gates de dono da RAM para `mem_o_data` e `aes_data_o`, equivalente à análise de caso do PT |
| D-CP-R2 | Controle em blocos pequenos: `minisoc_aes_engine_ctrl` e `minisoc_aes_core_ctrl` |
| D-CP-MCP | Valores pré-calculados e seus enables com 2 ciclos de setup, com asserções de estabilidade |
| D-CP-R3 | O estado do core acompanha a entrada em IDLE, e o `start` sai do enable de carga |
| D-CP-VT | Síntese RVT seguida de passada incremental com RVT e LVT |
| D-CP5 | Mux de clock da RAM com duas células ICG da biblioteca e OR dos clocks gated; só passam pulsos inteiros |
| D-CP-OP | Fontes estáveis dos operandos (seletores, `chaining_q`, `counter_q`, `input_block_q`) com 2 ciclos, conferidas por asserções |
| D-CP-R6, D-CP-R8 | Uma cópia por 16 bits nos três enables de borda exata; `iv_ld` com uma cópia por byte |
| D-CP-DIV | Alvo do sys_clk no DC configurável e margem de 50 ps também no sys_clk (amplia D-W08-MARGIN). O PT continua assinando os quatro divisores |
| D-CP-ECO | ECO de DRC no PT, com dimensionamento e buffers RVT, aplicado pelo DC; o Formality usa o SVF da síntese |
| D-CP-R9 | Engine, core e expansão de chave divididos em fatias. Sinais entre hierarquias saem de flop e chegam em flop. Configuração com valid/ready, leitura da RAM capturada em 2 ciclos e cópias locais da carga na mailbox |
| D-CP-R10 | Cada cópia de enable comanda no máximo 8, 16 ou 32 cargas. O ready da mailbox sai só do flop `empty_q`, e o reset deixa a lógica de aceite. ECO em /1 |
| D-CP-R11 | ECO de setup no PT com a incerteza de 50 ps do DC, só com dimensionamento, e uma segunda passada de DRC |
| D-CP-R12 | Árvore de reset do engine (raiz e 9 cópias, até 4 cargas por fio). Cópia `hold_q` do estado do core, usada só no laço de retenção |

## RTL corrigido × Semana 8

As portas do `minisoc_top` e o modelo de programação pelo SPI não mudaram.
As latências internas mudaram:

| Medida | v1.0 | Semana 8 | Agora |
|---|---:|---:|---:|
| Expansão de chave | — | 60 ciclos | 63 ciclos |
| Core | 21 ciclos | 170 ciclos | 176 ciclos |
| Engine, por bloco | 36 ciclos | 185 ciclos | 195 ciclos |
| Engine, 1 bloco | — | — | 196 ciclos (1 ciclo CHECK por operação) |
| Engine, 256 blocos | 9.216 ciclos | 47.360 ciclos | 49.921 ciclos |

A expansão de chave ganhou 3 ciclos e o core 6 com as interfaces flop a
flop da rodada 9. O engine ganhou mais 4 ciclos por bloco fora do core, na
leitura da RAM e nos handshakes. A rodada 1 acrescentou o ciclo CHECK por
operação.

Outras mudanças visíveis por dentro:
- o reset do engine é liberado duas bordas depois do `rst_n` sincronizado;
- o das palavras do SPI, uma borda depois;
- o registrador de palavra do SPI carrega um ciclo de clk depois do quadro, o que não aparece entre quadros.

Os testbenches calculam as latências a partir de `AES_ROUND_CYCLES` e
`AES_KEY_CYCLES`.

Na regressão final:
- core: 287.804 checagens, 362 KATs e 352 cortes de reset;
- engine: 39.281 checagens, 13 operações, 9 rejeições e 4 resets;
- topo: 3.384 checagens, 394 quadros SPI e 13 operações.

As asserções novas, que conferem cada cópia de enable e de estado, a
estabilidade dos operandos com multiciclo e os ramos de reset, rodam em
toda a regressão.

## Resultados finais

### Área, células e potência (DC)

| Medida | Semana 8 | Agora |
|---|---:|---:|
| Células | 27.943 | 26.602 |
| Área de células | 84.482 µm² | 81.905 µm² (−3,1%) |
| Células LVT | 0 | 387 (1,5% das células folha) |
| Células acrescentadas pelo ECO | — | 220 |
| Potência total (estimativa) | 68,7 mW | 76,4 mW (+11%) |

A potência é estimada como na Semana 8: atividade padrão do DC, clocks
ideais e sys_clk em /1. O aumento vem dos flops acrescentados, como as
cópias de enable, as cópias de reset e o `hold_q`, todos chaveando a 2 GHz,
e da fuga das células LVT. Sem SAIF, o número serve para comparar versões.

### Timing (PT, 8 cenários)

| Cenário | clk | sys_clk | Recovery | Pinos da RAM | mem_clk | spi_sclk | Hold | Violações | Cap · tran |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| /1 AES | +0,050 | +0,050 | +0,099 | +0,030 | +2,358 | +3,048 | +0,054 | 0 | 0 · 0 |
| /1 MEM | +0,050 | +0,050 | +0,099 | +2,748 | +1,896 | +3,048 | +0,054 | 0 | 0 · 0 |
| /2 AES | +0,050 | +0,063 | +0,182 | +0,530 | +2,358 | +3,048 | +0,054 | 0 | 0 · 0 |
| /2 MEM | +0,050 | +0,063 | +0,182 | +2,748 | +1,896 | +3,048 | +0,054 | 0 | 0 · 0 |
| /4 AES | +0,050 | +0,063 | +0,182 | +1,530 | +2,358 | +3,048 | +0,054 | 0 | 0 · 0 |
| /4 MEM | +0,050 | +0,063 | +0,182 | +2,748 | +1,896 | +3,048 | +0,054 | 0 | 0 · 0 |
| /8 AES | +0,050 | +0,063 | +0,182 | +3,530 | +2,358 | +3,048 | +0,054 | 0 | 0 · 0 |
| /8 MEM | +0,050 | +0,063 | +0,182 | +2,748 | +1,896 | +3,048 | +0,054 | 0 | 0 · 0 |

O +0,050 de clk e sys_clk em /1 é o efeito do ECO de setup: todo caminho
abaixo de 50 ps foi dimensionado até a margem. Os pinos da RAM em /1 AES
(+0,030) são o único grupo abaixo de 50 ps. São um orçamento
`set_max_delay` com o setup provisório de 0,10 ns, e a margem não se
aplica a eles. No DC, esse caminho aparece no grupo `default`, com 0,03.

Pior caminho por família em /1 AES:

| Família | Folga | Família | Folga |
|---|---:|---|---:|
| `ctrl` | +0,058 | `key_exp` | +0,055 |
| `owner` | +0,050 | Entradas da RAM | +0,030 |
| Controle do SPI | +0,052 | `chaining_q` | +0,050 |
| Dados do SPI | +0,061 | `write_block_q` | +0,124 |
| Mailbox | +0,055 | `input_q` | +0,152 |
| Dados do engine | +0,050 | Estado do core | +0,108 |
| Controle do engine | +0,053 | Banco de chaves | +0,086 |
| Core | +0,053 | Saída da RAM | +0,524 |

Caminhos de sincronização em /1 AES:
- spi_sclk → clk: +0,295 ns, com limite de 0,5 ns;
- clk → spi_sclk: +39,783 ns, com limite de 40 ns;
- clk → mem_clk: +4,866 ns, com limite de 5 ns.

Os demais cruzamentos não têm caminho, como na Semana 8.

**Recovery e removal em /1 AES:** o pior recovery é +0,099. Ele vai da
liberação do reset do domínio AES no CDC (`cdc/aes_reset`) até os flops
de saída e de carga da mailbox de configuração. O pior removal é +0,054,
de `owner/mem_reset` até o primeiro flop do sincronizador de pedido do
host de memória.

## Situação dos itens do plano

| # | Problema | Situação | Como |
|---|---|---|---|
| 1 | sys_clk em /1 e /2 | Resolvido | (a) D-CP1A, R6, R8 e R10; (b) D-CP-MCP e D-CP-OP; (c) D-CP1C; (d) D-CP-VT. O fechamento veio com D-CP-R2 e D-CP-R9 |
| 2 | Recovery em /1 | Resolvido | D-CP2, reset local do SPI e D-CP-R12 |
| 3 | DRC de capacitância no PT | Resolvido na netlist atual | D-CP-ECO. Precisa ser refeito no P&R com parasitas reais |
| 4 | Gate para `mem_o_data`, só no DC | Resolvido | D-CP4 |
| 5 | Troca de dono da RAM | Parcial | D-CP5 usa ICG da biblioteca. A STA continua com o dono fixo por cenário; os instantes de troca são cobertos pelos testes de ownership |

## Limitações e pendências

- **Parasitas:** o fechamento é com wire load, sem SPEF. A margem de 50
  ps é a única reserva para a diferença entre esse modelo e o P&R. As
  células DELLN continuam reservadas para o hold no P&R.
- **Memória:** os pinos da RAM usam setup de 0,10 ns e clk→Q de 0,20 ns
  provisórios. O caminho mais apertado do projeto, +0,030 ns em /1 AES,
  depende deles.
- **Latência:** 195 ciclos por bloco, contra 185 na Semana 8. Falta
  confirmar com o instrutor que o multiciclo e essa latência são aceitáveis.
- **Potência:** gerar SAIF da regressão do topo para uma estimativa com
  atividade real.
- **Área de replicação:** as cópias de enable e de reset e o `hold_q`
  ocupam área e potência. As ineficiências listadas na Semana 8
  (configuração em três cópias, banco de 11 chaves, S-boxes em lógica)
  continuam.
- **Versionamento:** ainda não existe tag para o RTL corrigido.
