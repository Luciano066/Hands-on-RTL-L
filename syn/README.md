# Síntese e verificação

## Fluxo Synopsys do MiniSoC integrado

Roda no Linux do laboratório, com VCS, Design Compiler, PrimeTime e
Formality no `PATH`: `source /Tools/synopsys-scripts/snps.sh` em cada sessão
nova. Todos os fluxos usam a mesma lista de RTL do `Makefile`
(`make list-minisoc-rtl`). Cada execução grava numa pasta nova. Sem
`SYNTH_DIR`, os comandos usam a rodada mais recente: a última síntese ou,
se ela já passou pelo ECO, o último `eco.*` dela.

```sh
make regression-vcs
make fluxo            # tudo abaixo, em sequência
make sintese          # cria synth.*
make eco              # cria synth.*/eco.*
make sta              # 8 cenários, com syn/pt_w08_reports.tcl
make equiv            # Formality RTL × netlist do ECO
make equiv-sintese    # Formality RTL × netlist da síntese
make diag-rtl         # diagnóstico com alteração no RTL
make diag-netlist     # diagnóstico com alteração na netlist
make resumo           # DC, PT e Formality contra o baseline da Semana 8
make resumo-equiv     # resumo do Formality (também resumo-rtl, resumo-netlist)
```

Os nomes longos abaixo continuam valendo, com `SYNTH_DIR` opcional.

| Comando | Artefatos e escopo |
| --- | --- |
| `make regression-vcs` | 12 suítes RTL, com logs de compilação e simulação em `build/vcs/`. |
| `make regression-vcs-all` | Regressão regular e teste da fase da PLL da Semana 7. |
| `make synth-synopsys` | Síntese de `minisoc_top` com netlist, DDC, SVF, SDC de síntese e relatórios. |
| `make eco-synopsys SYNTH_DIR=...` | ECO de DRC e de setup no PrimeTime, aplicado pelo DC em `SYNTH_DIR/eco.*`, que serve de `SYNTH_DIR` para os comandos seguintes. |
| `make sta-synopsys SYNTH_DIR=...` | Oito sessões PrimeTime, uma por divisor da PLL e dono da RAM. |
| `make equiv-synopsys SYNTH_DIR=...` | Formality: RTL × netlist, com os relatórios de caixas-pretas, guidance, pontos não casados, não lidos, não verificados, abortados e com falha. |
| `make equiv-diag-synopsys SYNTH_DIR=... MUTACAO=rtl\|netlist` | Exercício de diagnóstico: uma alteração intencional numa cópia do RTL (uma entrada da S-box) ou da netlist (troca de AND2 por OR2 no `minisoc_ctrl`). Termina com sucesso só se o Formality apontar a diferença. |
| `make equiv-summary EQUIV_DIR=...` | Resumo de uma rodada do Formality: avisos por código, match, verify, caixas-pretas e o início de cada relatório. |
| `make timing-summary SYNTH_DIR=...` | Área, potência, folgas dos oito cenários e Formality contra o baseline da Semana 8. |
| `make demo-w08` / `make demo-w09 [SYNTH_DIR=...]` | Demonstrações a partir dos relatórios de uma rodada, sem rodar ferramenta. |
| `make demo-w08-antes` / `make demo-w08-depois` | A demo da Semana 8 sobre o pacote da entrega ou sobre a rodada mais recente, sem digitar caminho. |
| `make demo-w08-compara [ANTES=...] [DEPOIS=...]` | Semana 8 antes e depois do plano de correção, lado a lado: folgas e violações dos 8 cenários, DRC, área, potência e Formality. |
| `make demo-check [SYNTH_DIR=...]` | Checagem antes de apresentar: clone, fim de linha, ferramentas no `PATH` e dados de cada demonstração. |

### Arquivos

| Arquivo | Função |
| --- | --- |
| `syn/minisoc_synopsys_common.tcl` | Lista de RTL, bibliotecas e troca do gate de clock da RAM pela célula ICG |
| `syn/dc_minisoc_top.tcl` | Síntese no Design Compiler |
| `syn/pt_eco_drc.tcl`, `syn/dc_apply_eco.tcl` | ECO: correções no PrimeTime, aplicadas pelo DC |
| `syn/pt_minisoc_setup.tcl`, `syn/pt_minisoc_top.tcl` | STA no PrimeTime, um cenário por sessão |
| `syn/pt_w08_reports.tcl` | Relatórios extras do PT (`MINISOC_PT_EXTRA`): pior folga por grupo, famílias de endpoint, I/O, recovery e SDC completo |
| `syn/fm_minisoc_top.tcl` | Equivalência no Formality, normal e diagnóstico |
| `syn/minisoc_clock_gate_icg.sv` | Visão de síntese do gate de clock da RAM: célula `CGLPPSX2_RVT` |
| `constraints/minisoc_synopsys_clocks.tcl` | Clocks, multiciclo do AES, orçamento da RAM, I/O, grupos assíncronos e exceções dos gates |
| `scripts/run_synopsys.sh`, `scripts/run_vcs.sh` | Execução de cada etapa |
| `scripts/w07_pll_blackbox.sv`, `scripts/w08_ram_blackbox.sv` | Stubs da PLL e da RAM para a referência do Formality |

### Síntese (Design Compiler)

- **Bibliotecas:** SAED32 TT 1,05 V a 25 °C. O primeiro `compile_ultra` mapeia
  só em RVT; um passe incremental com RVT e LVT corrige o que ainda viola
  (D-CP-VT). `MINISOC_CELL_DB_LVT=` (vazio) volta ao fluxo só RVT.
- **Compilação:** `compile_ultra -no_autoungroup -no_seq_output_inversion`,
  com as hierarquias preservadas, porque as restrições e a STA citam pinos
  hierárquicos. A fusão de registradores fica desligada para manter as cópias
  dos enables largos. `MINISOC_DC_COMPILE=medium` volta à compilação média.
- **Alvo:** `clk` a 2 GHz e `sys_clk` em /1 (`MINISOC_DC_SYS_DIV`), com 50 ps
  de incerteza de setup só no DC (D-W08-MARGIN). O PrimeTime assina sem essa
  margem.
- **Modelo de fio:** wire load por área, modo `enclosed`, sem SPEF.
- **PLL e RAM:** o DC lê só a interface dos módulos reais
  (`hdlin_sv_interface_only_modules`) e os mantém com `dont_touch`. Os pinos
  da RAM recebem um orçamento de macro síncrona: setup de 0,10 ns e clk→Q de
  0,20 ns (`MINISOC_RAM_TSU`, `MINISOC_RAM_TCQ`), até a escolha da SRAM.
- **Gate de clock da RAM:** célula ICG da biblioteca nos dois donos (D-CP5);
  a simulação usa o modelo comportamental de `rtl/minisoc_mem`.
- **Guidance:** o SVF traz o mapa de hierarquia (`hdlin_enable_hier_map` e
  `set_verification_top`) para o Formality.

### ECO (PrimeTime e DC)

O PrimeTime carrega o cenário mais apertado (/1 com a RAM no AES), corrige
capacitância e transição e depois faz um ECO de setup com 50 ps de margem
(`MINISOC_ECO_SETUP_MARGIN`; 0 desliga), trocando tamanho ou Vt de células
sem quebrar o hold. O DC aplica as mudanças e grava a netlist, o DDC e os
relatórios em `eco.*`, com o mesmo SVF da síntese.

### STA (PrimeTime)

Oito cenários: divisores /1, /2, /4 e /8, cada um com a RAM no host de
memória (MEM) ou no AES. A análise de caso fixa o dono da RAM nos pinos Q e
QN dos flops de gate. Clocks ideais, corner único, wire load por área. O PLL
não tem arcos internos: o PrimeTime recebe a forma de onda nominal na saída
dele. Os orçamentos de I/O usam a fração `MINISOC_IO_BUDGET` (padrão 0,4) do
período da interface. Os relatórios cobrem setup, hold, recovery, removal,
DRC, cobertura e `check_timing`. A troca dinâmica de dono da RAM fica com as
suítes RTL.

A potência é a estimativa do DC com a atividade padrão, sem SAIF.

### Equivalência (Formality)

- **Referência:** o RTL da lista do `Makefile`, com os stubs da PLL e da RAM
  (mesmas portas dos módulos reais) e o gate de clock da RAM como célula ICG,
  como no DC.
- **Implementação:** a netlist de `synth.*` ou de `eco.*`.
- **Configuração:** bibliotecas RVT e LVT, SVF da síntese,
  `synopsys_auto_setup` e `set_black_box` na PLL e na RAM dos dois lados.
- **Saída:** cada rodada grava `equivalence.log` e um relatório por item
  (`black_boxes`, `guidance`, `svf_rejeitadas`, `unmatched`, `unread`,
  `passed`, `failing`, `aborted`, `unverified` e, se falhar, `analise`). O
  script retorna erro se o Formality não provar a equivalência; no
  diagnóstico, retorna erro se a alteração não for detectada.
- `MINISOC_FM_TIMEOUT` limita o tempo (`horas:minutos:segundos`).

### Outras variáveis

`MINISOC_SYNOPSYS_OUT` muda a pasta de saída da síntese. `MINISOC_PDK` muda a
raiz do PDK, e `MINISOC_CELL_DB` e `MINISOC_CELL_DB_LVT` apontam as
bibliotecas `.db`. Com outra biblioteca, confira os nomes dos pinos do ICG e
a unidade de tempo. `MINISOC_ECO_DIV` e `MINISOC_ECO_OWNER` escolhem o cenário
do ECO.

### Resultados

| Rodada | Resultado | Detalhes |
|---|---|---|
| 08/12/2026, RAM mapeada | Síntese e STA de referência; Formality com 36.931 pontos | Anterior às caixas-pretas da RAM |
| 10/12/2026, Semana 8 | 84.482 µm²; clk e sys_clk em /4 e /8 fecham, /1 e /2 violam; Formality com 4.425 pontos | [Relatório da Semana 8](../docs/reports/semana_08.md) |
| 14/12/2026, plano de correção | 81.905 µm²; os 8 cenários sem violação; DRC 0; Formality com 4.846 pontos | [Plano de correção](../docs/reports/plano_correcao.md) |
| 17/12/2026, Semana 9 (D-W09-SYNC) | 81.894 µm²; os 8 cenários sem violação; DRC 0; Formality com 4.848 pontos e 8 não lidos | [Relatório da Semana 9](../docs/reports/semana_09.md) |

## Histórico open source

Antes do fluxo Synopsys, as Semanas 3 a 7 usaram síntese genérica com
Yosys e o frontend slang, sem biblioteca, timing ou potência:

| Alvo | Escopo |
|---|---|
| `make synth-aes` (`synth-aes-dp`, `-key`, `-core`) | Datapath, expansão de chave e core sequencial |
| `make synth-spi` | Periférico SPI e adaptador CDC |
| `make synth-week06` | RAM, lógica de posse e engine |
| `make synth-week07` | Top integrado, com PLL em caixa-preta |

Os scripts são `scripts/synth_*.ys`. Os resultados estão nos relatórios das
[Semanas 3](../docs/reports/semana_03.md), [4](../docs/reports/semana_04.md),
[5](../docs/reports/semana_05.md), [6](../docs/reports/semana_06.md) e
[7](../docs/reports/semana_07.md).
