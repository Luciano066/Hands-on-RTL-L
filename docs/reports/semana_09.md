# Semana 9 — Verificação formal de equivalência

Data: 17/12/2026. RTL do commit `50661c1` (com a D-W09-SYNC), branch `feat/w08-correction-plan`.
**O Formality prova a equivalência entre o RTL corrigido e a netlist final
(pós-ECO) em 4.848 pontos de comparação, sem pontos com falha, não
casados, não verificados ou abortados. Os 8 pontos não lidos do RTL
estão justificados. No exercício de diagnóstico, as duas alterações
intencionais foram detectadas.**

## Critério de aceite

| Critério | Resultado | Evidência |
|---|---|---|
| Fluxo executado a partir de scripts | Atendido | `make fluxo` (ou `make equiv`, `diag-rtl`, `diag-netlist` e `resumo-equiv`), sem passo manual |
| Equivalência confirmada | PASS | 4.848 pontos equivalentes, 0 com falha, na netlist da síntese e na netlist pós-ECO |
| Sem pontos não casados ou não verificados sem justificativa | Atendido | 0 não casados, 0 não verificados, 0 abortados; 8 pontos não lidos, todos explicados em [Pontos não lidos](#pontos-não-lidos) |
| Exercício de diagnóstico | Atendido | RTL: 112 pontos com falha, todos na cadeia da S-box; netlist: 3 pontos com falha em volta da porta trocada |

O RTL de referência é o que gerou a netlist: o RTL v1.0 com as correções do
[plano da Semana 8](plano_correcao.md) e a correção D-W09-SYNC desta semana
(seção [Correção encontrada na análise](#correção-encontrada-na-análise)). A
netlist é o baseline final: síntese com margem de 50 ps e ECO do PrimeTime,
que fecha os oito cenários sem violações. A rodada da Semana 8 (4.425 pontos
equivalentes) fica como referência da netlist anterior.

## Ambiente e fluxo

| Item | Valor |
|---|---|
| Ferramenta | Formality X-2025.06-SP3 |
| Referência | RTL do `Makefile` (`list-minisoc-rtl`), lido com `read_sverilog -r` |
| Implementação | Netlist do DC após o ECO (`eco.*/minisoc_top.v`), lida com `read_verilog -i`; a netlist da síntese (`synth.*/minisoc_top.v`) também é verificada |
| Bibliotecas | SAED32 RVT e LVT (`.db`), lidas com `read_db -technology_library` |
| Guidance | SVF gravado pelo DC na síntese (`set_svf`); o ECO copia o mesmo SVF |
| Caixas-pretas | PLL e RAM, nos dois lados |
| Modo | `synopsys_auto_setup true` |

O script é `syn/fm_minisoc_top.tcl`, com a lista de arquivos de
`syn/minisoc_synopsys_common.tcl`. `scripts/run_synopsys.sh` executa a
rodada e `scripts/equiv_summary.sh` resume os relatórios. No laboratório, na
raiz do projeto:

```sh
source /Tools/synopsys-scripts/snps.sh
make fluxo           # síntese, ECO, STA, equivalências e diagnósticos
make resumo-equiv    # resumo da equivalência pós-ECO
make resumo-rtl      # resumo do diagnóstico no RTL
make resumo-netlist  # resumo do diagnóstico na netlist
```

Sem `SYNTH_DIR`, cada comando usa a rodada mais recente do clone. As etapas
também rodam separadas (`make sintese`, `eco`, `sta`, `equiv`,
`equiv-sintese`, `diag-rtl`, `diag-netlist`), e os nomes longos
(`make equiv-synopsys SYNTH_DIR=...`) continuam valendo.

Cada rodada grava os relatórios em uma pasta própria:

| Arquivo | Conteúdo |
|---|---|
| `equivalence.log` | Log do Formality |
| `black_boxes.rpt` | Caixas-pretas e número de instâncias |
| `guidance.rpt` | Comandos do SVF aceitos e rejeitados, por tipo |
| `svf_rejeitadas.rpt` | Operações do SVF rejeitadas |
| `unmatched.rpt`, `unread.rpt` | Pontos não casados e pontos não lidos |
| `passed.rpt`, `failing.rpt`, `aborted.rpt`, `unverified.rpt` | Resultado do verify por ponto |
| `analise.rpt` | `analyze_points -failing`, só quando o verify falha |

O script termina com erro se o verify não provar a equivalência. No
exercício de diagnóstico (`MINISOC_FM_EXPECT_FAIL=1`) a regra se inverte: a
rodada só passa se o Formality encontrar a diferença, e a lista de pontos
com falha não tem limite.

### Auto setup

Com `synopsys_auto_setup`, o Formality adota as escolhas do DC que mudam a
interpretação do RTL. O resumo do log registra as que valem para este
projeto:

| Variável | Valor | Efeito |
|---|---|---|
| `hdlin_ignore_parallel_case`, `hdlin_ignore_full_case` | `false` | Diretivas `parallel_case`/`full_case` seguem valendo, como no DC (o RTL não usa nenhuma) |
| `verification_set_undriven_signals` | `synthesis` | Sinal sem driver recebe o mesmo tratamento da síntese |
| `verification_verify_directly_undriven_output` | `false` | Saída sem driver não vira ponto de comparação |

O RTL não tem sinais sem driver nem diretivas de `case`, então nenhuma
dessas regras muda o resultado.

### Caixas-pretas

| Módulo | Instância | No DC | No Formality |
|---|---|---|---|
| `minisoc_pll_mock` | `pll` | `hdlin_sv_interface_only_modules` (só a interface) | Stub `scripts/w07_pll_blackbox.sv` + `set_black_box` nos dois lados |
| `minisoc_memory` | `ram` | `hdlin_sv_interface_only_modules` (só a interface) | Stub `scripts/w08_ram_blackbox.sv` + `set_black_box` nos dois lados |

Os stubs têm as mesmas portas dos módulos originais. `black_boxes.rpt`
confirma uma instância de cada um em `r:/WORK` e em `i:/WORK`, e nenhuma
outra caixa-preta instanciada no projeto. As entradas das duas caixas viram
50 pontos de comparação (`BBPin`) e as saídas entram como entradas casadas.

O relatório também lista 42 modelos de células da SAED32 sem função lógica
(power gating, isolamento, antena, bus keeper), lidos como caixa-preta da
biblioteca. Nenhum deles tem instância no projeto.

O gate de clock da RAM usa a célula ICG da biblioteca (`CGLPPSX2_RVT`, D-CP5)
nos dois lados. O latch de cada ICG é um ponto de comparação (`LAT`).

## Resultados

### Match e verify

| Rodada | Pontos | BBPin | Port | DFF | LAT | Falha | Não casados | Não lidos |
|---|---|---|---|---|---|---|---|---|
| Semana 8 (netlist anterior) | 4.425 | | | | | 0 | 0 | |
| Síntese (`synth.*`) | 4.848 | 50 | 33 | 4.763 | 2 | 0 | 0 | 8 |
| Pós-ECO (`eco.*`) | 4.848 | 50 | 33 | 4.763 | 2 | 0 | 0 | 8 |

Todos os pontos casam por nome; nenhum precisou de casamento por assinatura
ou topologia. As 83 entradas primárias e saídas de caixa-preta
também casam. Os relatórios de pontos não verificados e abortados vêm vazios.

O número de pontos subiu em relação à Semana 8 porque o RTL corrigido tem
mais registradores: cópias dos sinais de carga por fatia, estágios de
reset por ramo e as hierarquias pequenas do engine.

O ECO não muda a contagem: troca de tamanho de células e buffers não criam
nem removem registradores.

### Guidance

| Comando | Aceitos | Rejeitados |
|---|---|---|
| `constant` | 140 | 0 |
| `change_names` | 53 | 0 |
| `mark` | 52 | 0 |
| `hier_map` | 26 | 0 |
| `file_info` | 17 | 0 |
| `environment` | 9 | 0 |
| `uniquify` | 4 | 0 |
| `replace`, `ununiquify` | 2 cada | 0 |
| `architecture_netlist`, `boundary`, `boundary_netlist`, `datapath`, `merge`, `reg_constant` | 1 cada | 0 |
| **Total** | **311** | **0** |

Nenhuma operação do SVF foi rejeitada. As 140 de `constant` e a de
`reg_constant` correspondem aos registradores que o DC provou constantes
(entre eles `tx_q[0]`, OPT-1206). `change_names` acompanha a troca de
nomes da netlist (`reg[0]` → `reg_0_`). Os 26 de `hier_map` vêm do
`hdlin_enable_hier_map` ligado no DC nesta semana: registram como a
hierarquia do RTL foi mapeada na netlist.

### Pontos não lidos

Um ponto não lido é um registrador do RTL cuja saída não chega a nenhum
ponto de comparação. O DC o remove; o Formality o lista como não casado só
do lado da referência. Todos os 8 têm causa conhecida:

| Registradores | Motivo | Confirmação |
|---|---|---|
| `spi/rx/overrun_q`, `spi/rx/overrun_sync_q[0]`, `spi/rx/overrun_sync_q[1]` | Só alimentam a saída `overrun_o` do SPI, que o topo deixa sem conexão (`unused_overrun`) | DC: OPT-1207 para cada um |
| `spi/rx/frame_reject_o`, `spi/long_reject_q`, `spi/act_reject_q`, `spi/command_reject_o` | Só alimentam a saída `command_reject_o`, também sem conexão no topo (`unused_command_reject`) | DC: OPT-1207 para cada um |
| `spi/read_sel_q[13]` | Seleciona o registrador de versão, que ainda vale 0 (`VERSION_VALUE`, P24); o produto com 0 não chega à resposta | Fica sem carga depois da propagação da constante |

Os sinais de overrun e de rejeição continuam no bloco SPI porque são
testados na suíte do SPI e podem virar pino ou bit de status se a
interface mudar. Quando o valor de versão for definido (P24),
`read_sel_q[13]` passa a ser lido.

Antes da correção D-W09-SYNC havia mais dois pontos não lidos:
`cdc/config_box/ack_sync_q[1]` e `cdc/status_box/ack_sync_q[1]`. A análise
deles revelou o problema descrito abaixo.

### Avisos e notas do log

| Mensagem | Quantidade | Causa |
|---|---|---|
| FMR_VLOG-954 `Default nettype set to 'none'` | 15 | Cada arquivo começa com `` `default_nettype none `` (regra do projeto) |
| FMR_VLOG-063 `Signed to unsigned assignment` | 1 | `stage_q <= SW'(1)` no `minisoc_aes_core_ctrl.sv`: constante inteira positiva convertida para a largura do contador, sem mudança de valor |
| `unlinked power cell(s) with unread pg pins` | 6 | Uma por biblioteca lida: células de alimentação da SAED32 sem modelo lógico, que a netlist não usa |
| `Inconsistency detected in design data with SVF` (FM-622) | 1 | O SVF não tem registro dos arquivos `scripts/w07_pll_blackbox.sv` e `scripts/w08_ram_blackbox.sv`: o DC leu a PLL e a RAM originais (só a interface), e o Formality lê os stubs. Os dois módulos são caixa-preta nos dois lados, então nenhuma lógica deles é comparada e o aviso não afeta o resultado |

O log não tem linhas de erro.

## Correção encontrada na análise

**D-W09-SYNC.** Os dois pontos não lidos da mailbox do CDC
(`ack_sync_q[1]`) mostraram que o lado de origem usava o primeiro estágio do
sincronizador do ACK. Desde D-W08-GLUE, `empty_q` e as cópias `load_q` eram
calculados com `ack_sync_q[0]`, por uma XNOR e uma AND, para que o READY
voltasse no mesmo ciclo de antes. Com isso o segundo estágio só era lido
pela asserção, e o primeiro estágio, que pode estar metaestável, alimentava
`1 + COPIES` flops (7 na mailbox de configuração).

Se o primeiro estágio demorar a resolver, `empty_q` e uma das cópias podem
capturar valores diferentes: READY em 1 com uma fatia de 64 bits do
`hold_q` sem carregar. A origem aceitaria a transferência e a configuração
chegaria ao AES com uma fatia antiga.

A correção calcula `empty_q` e `load_q` a partir de `ack_sync_q[1]`. O
primeiro estágio passa a ir só para o segundo, e a asserção virou
`empty_q → req_q == ack_sync_q[1] && ack_sync_q[0] == ack_sync_q[1]`
(READY só com o pedido reconhecido pelos dois estágios). O READY volta um
ciclo de `clk` mais tarde a cada transferência; as latências do AES (key 63,
core 176, engine 196 ciclos por bloco) não mudam. O lado de destino já usava
`req_sync_q[1]`.

| Verificação | Resultado |
|---|---|
| Regressão (12 suítes, VCS) | PASS nas 12, com as asserções da mailbox; CDC com 513 checagens, topo com 3.384 checagens e 394 quadros SPI |
| DC (margem de 50 ps) e ECO | 26.589 células, 81.894,35 µm², 76,7 mW (antes: 26.602, 81.904,77 µm², 76,4 mW) |
| PT, 8 cenários | Sem violação de setup, hold, recovery ou DRC; clk +0,050, sys_clk +0,050 em /1, hold +0,054 |
| Formality | PASS, 4.848 pontos; os dois `ack_sync_q[1]` deixam de ser não lidos e viram pontos comparados (DFF 4.761 → 4.763) |

## Exercício de diagnóstico

`make equiv-diag-synopsys` altera uma cópia do RTL ou da netlist, roda o
mesmo fluxo e só termina com sucesso se o Formality apontar a diferença.
Os arquivos do projeto não mudam.

### Alteração no RTL: uma entrada da S-box

A cópia de `aes_transforms_pkg.sv` troca `S(0x00) = 0x63` por `0x62`: o bit 0
da saída da S-box fica errado quando a entrada é 0x00.

| Resultado | Valor |
|---|---|
| Verify | FAILED |
| Pontos com falha | 112 (todos DFF, todos casados) |
| Pontos que passam | 4.736 |
| Não verificados, abortados | 0 |

| Registradores com falha | Pontos | Por quê |
|---|---|---|
| `key_exp/ks0..ks3/bank10_q` | 4 cada | SubWord da expansão de chave: bit 0 de cada byte da palavra |
| `st0..st3/state_q` | 8 cada | SubBytes do datapath: bit 0 de cada byte e, depois do MixColumns (×2), bit 1 |
| `st0..st3/hold_q` | 8 cada | Mesmo cone de `state_q` |
| `st0..st3/result_q` | 8 cada | Mesmo cone, na carga do resultado |

As outras cópias de banco do `key_exp` não falham porque são cópias de
`bank10_q` registradas, e o Formality compara cada uma com a cópia
correspondente do outro lado. O padrão dos bits (só 0 e 1 de cada byte)
aponta para a S-box sem precisar abrir o cone.

`analyze_points` encontra 85 entradas de cone não casadas e 178 entradas
obrigatórias. São entradas que existem no cone de referência e não no de
implementação (ou o contrário) porque a função mudou, e não uma falha de
casamento: os 112 pontos estão casados.

### Alteração na netlist: uma porta trocada

A cópia da netlist troca a primeira AND2 ou OR2 do módulo `minisoc_ctrl`
(o nome da célula fica em `mutacao.txt`). Nas rodadas feitas, a porta
trocada foi a OR2 de `operation_d = start_run || (operation_q &&
!terminal_seen)`, que virou AND2.

| Resultado | Valor |
|---|---|
| Verify | FAILED |
| Pontos com falha | 3 |
| Pontos que passam | 4.838 |
| Não comparados (não lidos na implementação) | 7 DFF |

| Ponto | Referência | Implementação | Causa |
|---|---|---|---|
| `ctrl/operation_q` | DFF | DFF0 | Com AND, `operation_q` só sobe se já estiver em 1; sai do reset em 0 e fica constante |
| `ctrl/select_aes_q` | DFF | DFF | Depende de `operation_q` |
| `owner/select_q` | DFF | DFF | Cópia de `select_aes_q` no dono da RAM |

`analyze_points` aponta uma entrada obrigatória: `ctrl/owner_term_q`, com
valor 0 em todos os padrões que falham e saída para 2 pontos com falha e 1
que passa. Ela está no mesmo cone da porta alterada. Os 7 registradores
não comparados ficaram sem carga na implementação, porque a lógica depois
de `operation_q` constante foi simplificada.

### O que o exercício mostra

- Uma alteração de 1 bit no RTL aparece em todos os registradores do cone,
  dos dois lados do datapath (chave e estado). O agrupamento por
  registrador e o padrão de bits localizam a origem.
- Na netlist, o Formality marca o registrador que virou constante (DFF0) e
  `analyze_points` leva à vizinhança da porta trocada.
- Os dois casos terminam com o script em sucesso (`MINISOC_FM_DIAG_DONE`), o
  que deixa o exercício repetível.

## Não equivalências e causas

| Rodada | Não equivalências | Causa |
|---|---|---|
| RTL × netlist da síntese | 0 | — |
| RTL × netlist pós-ECO | 0 | — |
| Diagnóstico no RTL | 112 | Alteração intencional na S-box (`S(0x00)`) |
| Diagnóstico na netlist | 3 | Alteração intencional de OR2 para AND2 em `minisoc_ctrl/U6` |
| Semana 8 → Semana 9 | — | A D-W09-SYNC muda a lógica do READY da mailbox; a equivalência é contra o RTL corrigido |

## Pendências

- **Versão (P24):** com o valor definido, `read_sel_q[13]` deixa de ser
  ponto não lido.
- **Saídas de diagnóstico do SPI:** `overrun_o` e `command_reject_o` só
  chegam ao topo se a interface ganhar pino ou bit de status para elas.
- **P&R:** depois do layout, repetir a equivalência com a netlist pós-layout
  (CTS e buffers de hold).

## Entregáveis

| Entregável | Local |
|---|---|
| Scripts do Formality | `syn/fm_minisoc_top.tcl`, `syn/minisoc_synopsys_common.tcl`, `scripts/run_synopsys.sh` (`equiv`, `equiv-diag`), `scripts/equiv_summary.sh`, `scripts/rodada.sh` |
| Caixas-pretas | `scripts/w07_pll_blackbox.sv`, `scripts/w08_ram_blackbox.sv` |
| Relatórios do Formality | No servidor, em cada pasta `equiv.*` e `diag_*.*` (não publicados) |
| Relatório de equivalência | Este documento |
| Demonstração | `make demo-w09` (lê os relatórios, sem rodar ferramenta) |
