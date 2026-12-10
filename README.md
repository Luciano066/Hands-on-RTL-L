# MiniSoC AES — AES-128 com SPI e RAM compartilhada

## Fluxo Synopsys no servidor Linux

No laboratório, carregue `source /Tools/synopsys-scripts/snps.sh` na sessão
e rode os alvos na raiz. A síntese imprime o caminho a usar em `SYNTH_DIR`.

```sh
make regression-vcs-all
make synth-synopsys
make sta-synopsys SYNTH_DIR=CAMINHO_DA_SINTESE
make equiv-synopsys SYNTH_DIR=CAMINHO_DA_SINTESE
```

`make regression-vcs` roda as 12 suítes regulares. `bash scripts/run_vcs.sh 6`
seleciona apenas a Semana 6 e `bash scripts/run_vcs.sh top` testa o MiniSoC integrado.
Veja o [escopo, as bibliotecas e os relatórios](syn/README.md#fluxo-synopsys-do-minisoc-integrado).

A Semana 7 acrescenta síntese genérica do top integrado, com PLL em caixa-preta
e memória inferida, e um template SDC para os quatro divisores. A análise é
um baseline parcial, aguardando PDK, modelos de timing e STA. Os comandos e
resultados estão no [relatório da Semana 7](docs/reports/semana_07.md).

A Semana 8 sintetiza o top com Design Compiler e a biblioteca SAED32 RVT,
com PLL e RAM em caixa-preta, e analisa oito cenários no PrimeTime. A
síntese terminou sem erros e sem latches; `clk` a 2 GHz e `sys_clk` em /4 e
/8 fecham, e /1 e /2 têm plano de correção. Veja o
[relatório da Semana 8](docs/reports/semana_08.md).

A Semana 1 validou o ambiente com uma XOR. A Semana 2 recebeu uma
[arquitetura v1.1](docs/architecture/arquitetura_v1.1.md) revisada após leitura
do Block Guide v1.0.0; **segue sem apresentação/aceite registrados**.
A Semana 3 implementa transformações e rodada combinacional AES-128
forward/inverse, com testes autochecking. A Semana 4 acrescenta expansão de
chave e núcleo sequencial de bloco único, testados em ambos os sentidos.
O aceite do instrutor permanece pendente.

## Semana 6 — integração funcional

O `minisoc_top` conecta SPI, mailboxes CDC, PLL mock, engine multibloco e
RAM single-port de 4 KiB. ECB, CBC e CTR foram testados nos dois sentidos,
com até 256 blocos processados in-place. O mestre configura e lê status por
SPI, e transfere os blocos pelas portas MEMORY DATA.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/validate_week06.ps1 -Synthesis
```

O comando executa as 12 suítes e as oito sínteses aplicáveis, com logs em
`build/`. Para rodar apenas as cinco suítes novas, use
`scripts/run_week06_tests.ps1` ou `sh scripts/run_week06_tests.sh` com as
ferramentas no PATH. A campanha de verificação com falhas deliberadas usa
`scripts/test_week06_mutations.ps1`.

O handoff adota um contrato provisório. Termine os acessos externos antes
de alterar a posse e mantenha os clocks envolvidos ativos até a troca.
Uma pausa pode adiá-la. SPI indica o `MEM_SEL_AES` solicitado, e START sem
lock ou posse concedida gera ERROR. Reset preserva as palavras já gravadas,
portanto pode deixar um bloco parcialmente atualizado. O PLL e a seleção de
clocks são modelos funcionais para esta integração. P14–P27 permanecem abertas.
[Relatório e resultados](docs/reports/semana_06.md) ·
[Contrato D25–D29](docs/architecture/integracao_semana_06.md) ·
[Defesa com 44 perguntas](docs/reports/semana_06_defesa.md).

A Semana 5 acrescenta o periférico SPI Mode 0, banco always-on e adaptador
isolado de snapshots clk↔sys_clk. Em 18/11/2026, lint/regressão/síntese
genérica passaram; **o protocolo detalhado D21–D24 é provisório e a Semana 5
não está aprovada**. Veja o [relatório](docs/reports/semana_05.md), o
[contrato interno](docs/architecture/spi_semana_05.md) e a
[defesa com 40 perguntas](docs/reports/semana_05_defesa.md).

## Semana 5 — executar e conhecer os limites

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/validate_week05.ps1 -Synthesis
```

Executa limpeza dos binários conhecidos, lint, todas as suítes e síntese
genérica SPI/CDC/AES, preservando logs em build e códigos de erro. Não baixa
ferramentas nem altera política global. Sem `-Synthesis`, Yosys é dispensável.
Somente Semana 5: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File
scripts/run_spi_tests.ps1`; acrescentar `-FullRegression`/`-Synthesis` conforme
necessário. Com ferramentas no PATH: `make -j4 regression`.

Resultado final: **24.670 checks SPI em 604 frames + 514 checks CDC**, além
dos **8.655 checks AES anteriores e quatro XOR**. Lint Verilator -Wall e
compilação Icarus sem warnings. Cinco sínteses genéricas com zero problemas,
sem latches; não comprovam CDC físico, timing a 25 MHz/2 GHz ou potência.

Para reproduzir o protocolo **provisório**, fornecer duas subidas SCLK com
CS alto após reset e manter CS alto por pelo menos 12 ciclos ativos de clk
entre frames. Read usa solicitação e NOP de escrita 0x3F; MISO retorna
`{8'h00, DATA[31:0]}`. Um slot retém o comando até ack; excesso com clk parado
é descartado e gera diagnóstico interno. P14/P20–P25 seguem abertas; esses
detalhes ainda dependem da revisão do instrutor. Os testes do adaptador de
snapshots cobrem as interfaces em `clk` e `sys_clk`. A Semana 6 usa o mesmo
protocolo SPI para testar o sistema integrado.

Em **30/10/2026**, o desafio obrigatório acrescenta três módulos
combinacionais com os nomes `minisoc_aes_sbox`, `minisoc_aes_sub_bytes` e
`minisoc_aes_shift_rows`. Eles reutilizam o package existente, com byte 0 do
State em `[127:120]`. Datapath, expansão e core sequencial foram preservados.
Veja o [relatório atualizado da Semana 2](docs/reports/semana_02.md) e o
[relatório histórico de 09/10](docs/reports/semana_02_historico_2026-10-09.md).

## Desafio de 30/10 e execução em um comando

No Windows com o toolchain portátil existente, este comando executa lint,
compilação e todas as suítes, incluindo o novo desafio:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/run_aes_tests.ps1 -Clean
```

Com as ferramentas no PATH: `make -j4 regression` ou
`bash scripts/run_aes_tests.sh`. Para somente os três módulos:
`make test-aes-transforms`; lint isolado: `make lint-aes-transforms`.
Falhas interrompem o alvo e retornam código diferente de zero.

| Módulo | Entrada | Saída | Função reutilizada |
|---|---|---|---|
| `minisoc_aes_sbox` | `byte_i[7:0]` | `byte_o[7:0]` | `aes_sbox` |
| `minisoc_aes_sub_bytes` | `state_i[127:0]` | `state_o[127:0]` | `sub_bytes` |
| `minisoc_aes_shift_rows` | `state_i[127:0]` | `state_o[127:0]` | `shift_rows` |

Os três módulos usam atribuições contínuas, sem clock, reset ou armazenamento.
`s[row,col]` corresponde ao byte `row+4*col`. O novo TB realiza **647 checks**:
256 entradas da S-box, 256 estados SubBytes cobrindo todas as posições,
comparações individuais de SubBytes/ShiftRows nas rodadas 1 e 10 do
Apêndice B da FIPS-197 e 131 casos de permutação. As constantes e a origem
pública estão documentadas em [tb/vectors](tb/vectors/README.md).

## Cronograma de 13 semanas e revisão com DV

Conforme o comunicado do professor confirmado pelo solicitante, o cronograma
tem **13 semanas**, entregas semanais às **sextas-feiras** e encerramento em
**29/01/2027**. O recesso vai de **21/12/2026 a 03/01/2027**.
**Data inicial: a confirmar**; ela não foi explicitada no comunicado.

| Data | Entrega / atividade confirmada |
|---|---|
| 30/10/2026 | Desafio SubBytes e ShiftRows: módulos combinacionais, TB autochecking e relatório da Semana 2 |
| 06/11/2026 | Microarquitetura e demais transformações de rodada; contato com o verificador programado |
| 04/12/2026 | RTL v1.0 com ECB, CBC e CTR; contato com o verificador programado |
| 08/01/2027 | RTL v1.1 acrescentando PCBC, CFB e OFB; contato com o verificador programado |
| 22/01/2027 | Contato com o verificador programado |
| 29/01/2027 | Encerramento |

As datas das demais entregas e os critérios detalhados de aceite permanecem
a confirmar no [BACKLOG](BACKLOG.md#cronograma-de-13-semanas). A numeração das
entregas históricas não estabelece a data inicial do novo cronograma.

Os quatro contatos estão **programados**, sem contato realizado documentado
ou aceite do parceiro obtido. Nome do parceiro, data de contato realizado,
canal utilizado e retorno: **não informado/sem registro**. As pautas propostas
e o quadro de acompanhamento estão no
[relatório de 30/10](docs/reports/semana_02.md#6-dúvidas-e-contato-com-o-verificador).

## Documentação vigente

- [Arquitetura v1.1](docs/architecture/arquitetura_v1.1.md): contratos, quatro grupos de portas, clocks, RAM, SPI, modos e interface do datapath.
- [Retomada, auditoria e checklist de defesa](docs/reports/semana_02_retomada.md).
- [ADRs e supersessão das decisões antigas](docs/architecture/decisoes_semana_02.md).
- [Pendências e perguntas OPEN](docs/spec/pendencias.md).
- [Semana 3: implementação e testes reais](docs/reports/semana_03.md).
- [Semana 4: expansão, controle e evidências](docs/reports/semana_04.md).
- [Contrato interno do núcleo sequencial](docs/architecture/aes_core_semana_04.md).
- [Semana 5: SPI, banco, CDC e resultados](docs/reports/semana_05.md).
- [Contrato provisório SPI/CDC D21–D24](docs/architecture/spi_semana_05.md).
- [Semana 6: RAM, PLL, engine e integração](docs/architecture/integracao_semana_06.md).
- [Backlog](BACKLOG.md).

O contrato revisado prevê AES-128 cipher/inverse, seis modos, 1..256 blocos
em RAM 1024 x 32 in-place; SPI Mode 0 com frames de 40 bits configura/monitora
o sistema. MEMORY DATA transfere os blocos. O periférico SPI e o adaptador CDC
usam D21–D24. A Semana 6 integra o engine `minisoc_aes_top` para ECB, CBC e
CTR, a memória e o PLL mock sob D25–D29. PCBC, CFB e OFB ficam para a próxima versão.
`minisoc_aes_core` é o auxiliar sequencial de um bloco, com a interface da
Semana 4; não altera as portas oficiais do MiniSoC.

A [arquitetura v1.0](docs/architecture/arquitetura_v1.0.md) e os materiais de
defesa de 09/10 são históricos superados. Seu mapa, frame de 48 bits, máscaras,
domínio do banco e cronograma não são contratos vigentes. O PDF confidencial
e a revisão técnica recebidos não integram o repositório.

## Núcleo sequencial e regressão completa

Com o toolchain ativado, `make -j4 regression` executa XOR, transformações,
datapath, Key Expansion, core e as suítes SPI/CDC e da Semana 6. Os alvos
`regression-aes` e `regression-week05` reproduzem os escopos anteriores.
Em 30/10 foram observadas **8.655 verificações AES PASS**,
além dos quatro casos XOR, sem warnings. Key Expansion: 535 checks e
22 chaves oficiais; core: 5.128 checks, 52 operações e 42 cortes por reset.
Latências locais medidas: expansão 10 ciclos; core 21 ciclos, nos dois sentidos.
O núcleo expande novamente a chave a cada operação e retém a saída até
outra conclusão/reset. DONE é um pulso local; START durante BUSY é ignorado.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/run_aes_tests.ps1 -Clean -Synthesis
```

Sem `-Synthesis`, Yosys não é necessário. Alvos individuais:
`make test-aes-key`, `make test-aes-core`; síntese genérica: `make synth-aes`.
`bash scripts/run_aes_tests.sh` executa a regressão e localiza a raiz.
A síntese genérica anterior de dp/key/core passou com zero problemas; não valida
timing dos clocks do PLL. Consulte o relatório da Semana 4 para comandos,
versões e limites. As políticas SPI/CDC/RAM ainda OPEN não foram aprovadas.

## Testar o datapath AES

Com o toolchain no PATH: `make test-aes-dp`. Esse alvo encadeia
`lint-aes-dp` → `compile-aes-dp` → `sim-aes-dp`, inclusive com `make -j4`.
Em Windows com a instalação portátil já existente:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/run_aes_dp.ps1
```

Resultado observado em 29/10/2026: **2.345 verificações PASS**, incluindo
quatro cifragens e quatro decifragens com constantes NIST, sem warnings no
fluxo final. Veja os [vetores e seus oráculos independentes](tb/vectors/README.md).
O TB fornece chaves e reaplica a rodada; isso não implementa uma FSM/SoC.
`bash scripts/run_aes_dp.sh` também localiza a raiz automaticamente.

`make synth-aes-dp` executa uma síntese genérica opcional com Yosys/slang.
Foi executada com zero problemas no check; não usa PDK, não mede área física
e não valida timing dos clocks do PLL. Yosys não é dependência do smoke/AES sim.

## Executar

Com GNU Make, shell POSIX, Verilator, Icarus Verilog e vvp disponíveis no ambiente:

```sh
make smoke
```

Para demonstrar a reconstrução:

```sh
make clean
make smoke
```

Execute os comandos separadamente; não use `make -j clean smoke`, pois limpeza e construção não devem concorrer. `make -j4 smoke` é suportado e mantém a ordem das etapas.

Saída de sucesso:

```text
SMOKE TEST PASS
Semana 1: fluxo minimo concluido com sucesso.
```

Qualquer etapa com erro faz o make retornar código diferente de zero. Dependências ausentes são informadas; não são ignoradas nem instaladas por `make smoke`.

## Windows: preparação portátil em um comando

Pré-requisitos: Windows x64, Git for Windows com `git` no PATH, PowerShell, `curl.exe` e `tar.exe` com suporte a gzip e zstd. O Git fornece o shell POSIX e as DLLs MSYS usadas pelo Make. O bootstrap não instala Git, WSL nem altera configurações globais.

Na raiz deste projeto:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/bootstrap_windows.ps1
```

Esse comando baixa versões fixadas, verifica SHA256, extrai em `.tools/` e executa `make clean` seguido de `make smoke`. O download principal tem aproximadamente 600 MB; reserve alguns GB para pacote e extração. A rede só é necessária na preparação inicial. `-ExecutionPolicy Bypass` vale apenas para esse processo PowerShell.

O pacote OSS CAD Suite Windows não fornece GNU Make nem shell. O bootstrap acrescenta GNU Make do MSYS2 localmente. No Windows, a ativação seleciona `verilator_bin`, o executável nativo do Verilator, e configura `VERILATOR_ROOT`: o lançador Perl `verilator` requer módulos ausentes no Git instalado. Isso não pula lint nem muda suas opções.

Execuções posteriores, sem baixar novamente:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/run_smoke.ps1 -Clean
```

Para usar literalmente os alvos Make em uma sessão interativa, abra uma sessão PowerShell que permita os scripts apenas naquele processo:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass
. ./scripts/activate_tools.ps1
make clean
make smoke
make versions
```

Fechar essa sessão descarta o PATH e as variáveis locais. Não há alteração de perfil, registro ou política global.

O bootstrap reutiliza downloads com SHA256 correto. Se houver falha de hash ou extração parcial, ele retorna erro; inspecione o caminho informado antes de substituir o arquivo/diretório local. Fontes nunca são sobrescritos pela instalação.

## Linux: dependências e execução

Em Debian/Ubuntu, uma opção de preparação é instalar `make`, `bash`, `verilator` e `iverilog` pelo gerenciador de pacotes; `vvp` acompanha Icarus. Exemplo a executar conscientemente nesse sistema:

```sh
sudo apt-get update
sudo apt-get install make bash verilator iverilog
make clean
make smoke
```

Essa receita Linux não foi executada nesta sessão Windows. Versões podem diferir; registre `make versions` ao validar outro ambiente. Também é possível usar uma distribuição portátil compatível com o sistema.

“Ambiente limpo” para o fluxo significa fontes sem artefatos de compilação, com dependências disponíveis. O teste foi repetido em uma cópia sem build. Um sistema operacional sem make não pode interpretar um Makefile; por isso há instruções explícitas de preparação e um bootstrap Windows separado.

## Organização

```text
.
|-- README.md
|-- BACKLOG.md
|-- Makefile
|-- docs/
|   |-- spec/pendencias.md
|   |-- architecture/README.md
|   |-- architecture/arquitetura_v1.0.md
|   |-- architecture/arquitetura_v1.1.md
|   |-- architecture/aes_core_semana_04.md
|   |-- architecture/spi_semana_05.md
|   |-- architecture/integracao_semana_06.md
|   |-- architecture/decisoes_semana_02.md
|   |-- reports/
|       |-- semana_01.md
|       |-- semana_01_defesa.md
|       |-- semana_01_validacao.md
|       |-- semana_01_alteracoes.md
|       |-- semana_02.md
|       |-- semana_02_historico_2026-10-09.md
|       |-- semana_02_diagnostico.md
|       |-- semana_02_defesa.md
|       |-- semana_02_verificador.md
|       |-- semana_02_retomada.md
|       |-- semana_03.md
|       |-- semana_04.md
|       |-- semana_05.md / semana_05_defesa.md
|       |-- semana_06.md / semana_06_defesa.md
|-- rtl/minisoc_aes/{aes_transforms_pkg.sv,minisoc_aes_dp.sv}
|-- rtl/minisoc_aes/{minisoc_aes_sbox.sv,minisoc_aes_sub_bytes.sv,minisoc_aes_shift_rows.sv}
|-- rtl/minisoc_aes/{minisoc_aes_key_exp.sv,minisoc_aes_core.sv}
|-- rtl/minisoc_spi/{minisoc_spi.sv,minisoc_spi_rx.sv,minisoc_reset_sync.sv}
|-- rtl/minisoc_spi/{minisoc_cdc_mailbox.sv,minisoc_aes_cdc.sv}
|-- rtl/minisoc_aes/minisoc_aes_top.sv
|-- rtl/minisoc_mem/{minisoc_memory.sv,minisoc_mem_owner.sv}
|-- rtl/minisoc_pll/minisoc_pll_mock.sv
|-- rtl/minisoc_top.sv
|-- tb/minisoc_aes_dp_tb.sv
|-- tb/minisoc_aes_transforms_tb.sv
|-- tb/{minisoc_aes_key_exp_tb.sv,minisoc_aes_core_tb.sv}
|-- tb/{minisoc_spi_tb.sv,minisoc_spi_cdc_tb.sv}
|-- tb/{minisoc_memory_tb.sv,minisoc_mem_owner_tb.sv,minisoc_pll_mock_tb.sv}
|-- tb/{minisoc_aes_top_tb.sv,minisoc_top_tb.sv}
|-- tb/vectors/README.md
|-- rtl/smoke_top.sv
|-- tb/tb_smoke_top.sv
|-- formal/README.md
|-- syn/README.md
|-- upf/README.md
|-- scripts/
|   |-- run_smoke.sh
|   |-- run_smoke.ps1
|   |-- run_aes_dp.sh
|   |-- run_aes_dp.ps1
|   |-- synth_aes_dp.ys
|   |-- run_aes_tests.ps1 / run_aes_tests.sh
|   |-- run_spi_tests.ps1 / validate_week05.ps1
|   |-- synth_spi.ys / synth_spi_cdc.ys
|   |-- run_week06_tests.ps1 / run_week06_tests.sh / validate_week06.ps1
|   |-- test_week06_mutations.ps1 / synth_memory.ys / synth_ownership.ys / synth_aes_engine.ys
|   |-- synth_aes_key.ys / synth_aes_core.ys
|   |-- activate_tools.ps1
|   |-- bootstrap_windows.ps1
|-- .gitattributes
|-- .gitignore
```

`build/`, `obj_dir/`, ondas e `.tools/` são artefatos locais ignorados pelo Git. A base inspecionada para a Semana 2 está em `de477dd`, com a tag `w01-v1.0`. A descrição “sem commit ou remoto” dos relatórios da Semana 1 registra o estado histórico daquela preparação. A pasta duplicada recebida foi normalizada para esta raiz; consulte o [inventário de alterações](docs/reports/semana_01_alteracoes.md).

## O que cada alvo faz

| Alvo | Comportamento |
|---|---|
| `make smoke` | Verifica dependências, lint, compila, simula e anuncia sucesso |
| `make lint` | Verifica ferramentas e executa Verilator no RTL |
| `make compile` | Inclui lint e gera build/smoke.vvp com Icarus |
| `make sim` | Inclui lint e compilação antes de executar vvp |
| `make test-aes-transforms` | Lint dos três módulos obrigatórios, compilação e 647 checks, incluindo FIPS B rodadas 1 e 10 |
| `make lint-aes-transforms` | Verilator `--lint-only -Wall` individualmente em S-box, SubBytes e ShiftRows |
| `make test-aes-dp` | Lint, compilação e simulação autochecking do datapath AES |
| `make lint-aes-dp` | Verilator no package e módulo de rodada |
| `make compile-aes-dp` | Lint e compilação Icarus, sem executar a simulação |
| `make sim-aes-dp` | Compila e executa o testbench AES |
| `make synth-aes-dp` | Síntese genérica opcional e check no Yosys com frontend slang |
| `make test-aes-key` / `make test-aes-core` | Lint, compilação e TBs independentes dos módulos sequenciais |
| `make lint-aes-key` / `make lint-aes-core` | Lint Verilator dos novos módulos e suas dependências |
| `make test-aes` | Quatro suítes AES: transformações obrigatórias, datapath, chaves e core |
| `make regression-aes` | Smoke XOR e todas as suítes AES anteriores |
| `make regression-week05` | XOR, AES, SPI e CDC anteriores à integração |
| `make regression` | As sete suítes anteriores e as cinco da Semana 6, seguro para make -j4 |
| `make test-week06` | RAM, PLL, ownership, engine e top com lint e simulação |
| `make test-memory` / `test-pll` / `test-ownership` / `test-aes-engine` / `test-minisoc-top` | Suítes individuais da Semana 6 |
| `make synth-week06` | Síntese genérica de RAM, lógica de ownership e engine |
| `make lint-spi` / `make lint-spi-cdc` | Verilator -Wall no periférico e adaptador de snapshots |
| `make test-spi` / `make test-spi-cdc` | Lint, compilação e TBs autochecking da Semana 5 |
| `make synth-spi` | Duas sínteses genéricas: periférico SPI e adaptador CDC |
| `make synth-aes` | Síntese genérica dp/key/core; alvos individuais synth-aes-key e synth-aes-core |
| `make versions` | Mostra versões reais das ferramentas |
| `make clean` | Remove os doze binários .vvp das suítes regulares |

As variáveis `VERILATOR`, `IVERILOG`, `VVP` e `YOSYS` permitem escolher executáveis no PATH. Para ferramentas em caminhos com espaços, prefira ativar o diretório no PATH e usar o nome do executável.

`bash scripts/run_smoke.sh` também executa o fluxo e localiza a raiz independentemente do diretório de chamada. Não depende do bit executável do arquivo em uma extração ZIP.

## Documentação e escopo futuro

- [Estudo AES, SPI e CDC](docs/reports/semana_01.md).
- [20 decisões e 60 perguntas para arguição](docs/reports/semana_01_defesa.md).
- [Comandos, versões e resultados observados](docs/reports/semana_01_validacao.md).
- [Requisitos confirmados e decisões pendentes](docs/spec/pendencias.md).
- [Backlog](BACKLOG.md).

As dúvidas funcionais originalmente abertas foram reavaliadas frente ao Block
Guide; a evolução e as questões ainda OPEN estão nas pendências. Não foram
executados síntese mapeada, formal, análise física de CDC ou medição de potência.

Referências principais: [NIST FIPS 197-upd1](https://nvlpubs.nist.gov/nistpubs/FIPS/NIST.FIPS.197-upd1.pdf) e [Analog Devices: SPI](https://www.analog.com/en/resources/analog-dialogue/articles/introduction-to-spi-interface.html). Distribuições usadas: [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) e [GNU Make do MSYS2](https://packages.msys2.org/packages/make).
