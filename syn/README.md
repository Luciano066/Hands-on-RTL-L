# Síntese e verificação

## Fluxo Synopsys do MiniSoC integrado

Rode no Linux com VCS, Design Compiler, PrimeTime e Formality disponíveis no
`PATH`. No laboratório, `source /Tools/synopsys-scripts/snps.sh` carrega o
ambiente. Os fluxos usam como referência a mesma lista de RTL do `Makefile`.

| Comando | Artefatos e escopo |
| --- | --- |
| `make regression-vcs` | 12 suítes RTL, com logs de compilação e simulação em `build/vcs/`. |
| `make regression-vcs-all` | Regressão regular e teste da fase da PLL da Semana 7. |
| `make synth-synopsys` | Síntese de `minisoc_top` com netlist, DDC, SVF, SDC de síntese e relatórios. |
| `make sta-synopsys SYNTH_DIR=...` | Oito sessões PrimeTime, uma por divisor da PLL e dono estável da RAM. |
| `make eco-synopsys SYNTH_DIR=...` | ECO de DRC e de setup no PrimeTime, aplicado pelo DC em `SYNTH_DIR/eco.*`, que serve de `SYNTH_DIR` para os comandos seguintes. |
| `make equiv-synopsys SYNTH_DIR=...` | Comparação do RTL digital com a netlist mapeada, com PLL e RAM na mesma fronteira nos dois lados. Grava os relatórios de caixas-pretas, guidance, pontos não casados, não verificados, abortados e com falha. |
| `make equiv-diag-synopsys SYNTH_DIR=... MUTACAO=rtl\|netlist` | Exercício de diagnóstico: uma alteração intencional numa cópia do RTL (uma entrada da S-box) ou da netlist (troca de AND2 por OR2 no `minisoc_ctrl`). Termina com sucesso só se o Formality apontar a diferença. |
| `make equiv-summary EQUIV_DIR=...` | Resumo de uma rodada do Formality: match, verify e o início de cada relatório. |
| `make timing-summary SYNTH_DIR=...` | Área, potência, folgas dos oito cenários e Formality contra o baseline da Semana 8. |
| `make demo-w08 [SYNTH_DIR=...]` | Demonstração da Semana 8: lê o pacote da entrega ou uma pasta `synth.*`/`eco.*`. Sem argumento, usa o que houver em `build/` deste clone. |
| `make demo-w09 [SYNTH_DIR=...]` | Demonstração da Semana 9: match, verify, pontos não lidos e os dois diagnósticos da rodada `eco.*` mais recente. |
| `make demo-check [SYNTH_DIR=...]` | Checagem antes de apresentar: clone, fim de linha, ferramentas no `PATH` e os dados de cada demonstração. |

Use o diretório `synth.*` impresso pelo Design Compiler em `SYNTH_DIR`.
Cada execução escreve em um diretório novo. `MINISOC_SYNOPSYS_OUT` controla
a pasta de saída da síntese. `MINISOC_PDK` controla a raiz do PDK e
`MINISOC_CELL_DB` permite escolher explicitamente a biblioteca `.db`. A
biblioteca padrão é SAED32 RVT TT 1,05 V a 25 °C. Com outra biblioteca,
confirme os nomes dos pinos de controle dos gates da RAM e a unidade de tempo.
`MINISOC_FM_TIMEOUT` configura o limite do Formality em `horas:minutos:segundos`.

O Design Compiler elabora a PLL e a RAM como caixas-pretas
(`scripts/w07_pll_blackbox.sv` e `scripts/w08_ram_blackbox.sv`) e usa
`compile_ultra -no_autoungroup -no_seq_output_inversion`, preservando as
hierarquias que as restrições citam. `MINISOC_DC_COMPILE=medium` volta à
compilação média anterior. Os pinos da RAM recebem um orçamento de macro
síncrona: setup de 0,10 ns e clk→Q de 0,20 ns, ajustáveis por
`MINISOC_RAM_TSU` e `MINISOC_RAM_TCQ` até a escolha da macro SRAM.

As restrições do DC e do PT vêm de `constraints/minisoc_synopsys_clocks.tcl`:
clocks, multiciclo do AES, orçamento da RAM, atrasos de I/O (fração
`MINISOC_IO_BUDGET`, padrão 0,4 do período da interface), grupos
assíncronos e, no PT, o limite dos caminhos de sincronização. O DC grava
`minisoc_top_synthesis.sdc`. Com `MINISOC_PT_EXTRA` apontando para
`syn/pt_w08_reports.tcl` (caminho absoluto), cada cenário do PT grava também
o SDC completo, a pior folga por grupo e os caminhos de I/O.

A STA usa clocks ideais, corner nominal, wire load por área e um dono
estável da RAM por cenário, fixado por análise de caso nos pinos Q e QN dos
flops de gate. O PLL não tem arcos internos; o PrimeTime recebe a forma de
onda nominal na saída dele. Os relatórios incluem setup, hold, recovery,
cobertura e `check_timing`. A potência usa a atividade padrão da ferramenta,
sem atividade anotada. A troca dinâmica de dono da RAM continua verificada
nas suítes RTL. A equivalência usa o SVF da mesma síntese, com PLL e RAM
como caixas-pretas nos dois lados, e retorna erro se o Formality não provar
o escopo.

### Baseline validado

Em 08/12/2026, `regression-vcs-all` passou nas 13 suítes no servidor. O
Design Compiler exportou o `minisoc_top` com a memória de 1.024 palavras de
32 bits mapeada. O PrimeTime gerou relatórios nos oito cenários e encontrou
32.800 registradores da RAM no clock correspondente em todos eles. O
Formality aprovou 36.931 pontos de comparação, sem pontos não correspondidos,
com a PLL como caixa-preta dos dois lados.

O baseline foi preservado no servidor em
`build/synopsys/minisoc_top/synth.baseline.DULD7FGl/`. As pastas `reports/`,
`prime-time/` e `formality/` guardam as evidências. `SHA256SUMS` registra a
identidade da netlist, do DDC, do SVF e do SDC exportado. O `check_timing`
ainda aponta lacunas de interface, incluindo entradas sem atraso relativo
ao clock. Os relatórios correspondem ao baseline anterior ao layout.

### Baseline da Semana 8

Em 10/12/2026, com RAM e PLL em caixa-preta e o SDC completo, a regressão
passou nas 12 suítes, a síntese terminou sem erros e sem latches (84.482 µm²
de células) e o Formality provou 4.425 pontos. O PrimeTime atendeu `clk` a
2 GHz (+0,040 ns) e `sys_clk` em /4 e /8 (+0,068 ns) nos oito cenários.
/1 e /2 seguem violando. Resultados, histórico e plano de correção estão no
[relatório da Semana 8](../docs/reports/semana_08.md).

## Histórico open source

Semana 4, 29/10/2026: `make synth-aes` também verifica Key Expansion e core
sequencial, com scripts `scripts/synth_aes_key.ys` e `scripts/synth_aes_core.ys`.
Os três checks passaram sem problemas. O core contém FFs, sem latches na
estatística final; não houve mapeamento físico ou análise de timing/potência.
Veja [evidências da Semana 4](../docs/reports/semana_04.md).

Atualização de 29/10/2026: foi executada síntese **genérica** do datapath AES
com Yosys/slang (`make synth-aes-dp`), com zero problemas no check e sem
FF/latches na estatística final. O [script](../scripts/synth_aes_dp.ys) não
usa biblioteca/PDK, ABC ou constraints físicos. Veja [Semana 3](../docs/reports/semana_03.md).
Área, timing e potência continuam sem medição. O parágrafo abaixo preserva
o estado histórico da Semana 1.

Diretório reservado para scripts de síntese, bibliotecas e restrições SDC após definição da tecnologia e dos clocks. A XOR atual é descrita em um subconjunto sintetizável, mas esta entrega não executa síntese nem mede área, timing ou potência. Compilar para simulação não produz uma netlist mapeada para o PDK.
