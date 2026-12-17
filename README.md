# MiniSoC AES — AES-128 com SPI e RAM compartilhada

Acelerador AES-128 (cifragem e decifragem) nos modos ECB, CBC e CTR, com 1 a
256 blocos processados in-place numa RAM de 1024 × 32 bits. Um mestre SPI
(Mode 0, frames de 40 bits) configura e monitora o sistema. Os blocos entram
e saem pelas portas MEMORY DATA. O controle roda em `clk` (2 GHz) e o AES em
`sys_clk`, gerado por um PLL com divisores /1, /2, /4 e /8; o SPI tem o
próprio SCLK, e a RAM recebe o clock do dono da vez (host de memória ou AES).

## Estado atual

Em 17/12/2026, no branch `feat/w08-correction-plan`:

| Item | Resultado |
|---|---|
| Regressão RTL | 12 suítes autochecking passando no VCS; no Icarus, as suítes com asserções concorrentes não compilam |
| Síntese (DC, SAED32 RVT + LVT) | Sem erros e sem latches; 26.589 células, 81.894 µm² |
| Timing (PT, 8 cenários) | clk a 2 GHz e sys_clk em /1, /2, /4 e /8 sem violação de setup, hold, recovery ou removal; DRC 0 |
| Potência estimada (DC) | 76,7 mW, atividade padrão, sys_clk em /1 |
| Equivalência (Formality) | RTL × netlist pós-ECO: 4.848 pontos equivalentes, 0 falhas, 0 não casados; 8 pontos não lidos justificados |
| Latência | 195 ciclos de `sys_clk` por bloco; em /1, cerca de 1,31 Gbit/s |

PCBC, CFB e OFB ficam para o RTL v1.1. A PLL é um modelo funcional e a RAM
ocupa o lugar de uma macro SRAM ainda não escolhida: as duas entram como
caixas-pretas na síntese, na STA e na equivalência.

## Semanas

| Semana | Tema | Relatório |
|---|---|---|
| 1 | Ambiente, estudo de AES, SPI e CDC, smoke test com XOR | [semana_01](docs/reports/semana_01.md) |
| 2 | Arquitetura v1.1 e desafio SubBytes/ShiftRows (647 checks) | [semana_02](docs/reports/semana_02.md) |
| 3 | Transformações e rodada AES (datapath, 2.345 checks) | [semana_03](docs/reports/semana_03.md) |
| 4 | Expansão de chave e core sequencial (8.655 checks AES) | [semana_04](docs/reports/semana_04.md) |
| 5 | Periférico SPI, banco de registradores e CDC (24.670 checks SPI) | [semana_05](docs/reports/semana_05.md) |
| 6 | RAM, PLL mock, engine multibloco e `minisoc_top` | [semana_06](docs/reports/semana_06.md) |
| RTL v1.0 | Top-level, modelo de programação, CDC e lint | [rtl_v1.0_integracao](docs/reports/rtl_v1.0_integracao.md) |
| 7 | Síntese genérica do top integrado e restrições | [semana_07](docs/reports/semana_07.md) |
| 8 | Síntese com DC/SAED32, STA no PrimeTime, baseline de PPA | [semana_08](docs/reports/semana_08.md) |
| 8 (correção) | Fechamento de timing a 2 GHz nos 8 cenários | [plano_correcao](docs/reports/plano_correcao.md) |
| 9 | Verificação formal de equivalência (Formality) | [semana_09](docs/reports/semana_09.md) |

## Como rodar

### Simulação local (ferramentas open source)

Requer GNU Make, um shell POSIX, Verilator, Icarus Verilog e vvp no `PATH`.

```sh
make smoke          # ambiente: lint, compilação e simulação da XOR
make -j4 regression # as 12 suítes
make test-minisoc-top
```

Qualquer falha faz o `make` retornar código diferente de zero. Não use
`make -j clean smoke`: limpeza e construção não devem concorrer.

**Windows.** O bootstrap baixa versões fixadas do OSS CAD Suite e do GNU Make
do MSYS2, confere o SHA-256, extrai em `.tools/` e roda o smoke. Requer
Windows x64, Git for Windows, PowerShell, `curl.exe` e `tar.exe`; o download
tem cerca de 600 MB. Nada é instalado fora da pasta do projeto.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/bootstrap_windows.ps1
```

Depois, sem baixar de novo:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/run_smoke.ps1 -Clean
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/validate_week06.ps1 -Synthesis
```

Para usar os alvos do `make` numa sessão interativa, ative as ferramentas
só naquele processo:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass
. ./scripts/activate_tools.ps1
make -j4 regression
```

No Windows, a ativação usa `verilator_bin` e define `VERILATOR_ROOT`, porque
o lançador Perl do Verilator depende de módulos que o Git não traz.

**Linux (Debian/Ubuntu).** `sudo apt-get install make bash verilator iverilog`
e depois `make smoke`. As versões podem ser diferentes das do OSS CAD Suite;
`make versions` registra as usadas.

### Fluxo Synopsys (servidor do laboratório)

Carregue o ambiente em cada sessão SSH nova e rode na raiz do clone. Sem
`SYNTH_DIR`, cada comando usa a rodada mais recente do clone: a última
síntese ou, se ela já passou pelo ECO, o último `eco.*`.

```sh
source /Tools/synopsys-scripts/snps.sh
make regression-vcs
make fluxo            # síntese, ECO, STA, equivalências e diagnósticos, em sequência
```

Ou por etapa: `make sintese`, `eco`, `sta`, `equiv`, `equiv-sintese`,
`diag-rtl`, `diag-netlist`; e os resumos `make resumo`, `resumo-equiv`,
`resumo-rtl`, `resumo-netlist`. Para outra rodada, passe `SYNTH_DIR=...`.

Bibliotecas, restrições, cenários de STA, caixas-pretas e variáveis estão em
[syn/README.md](syn/README.md).

### Demonstrações

| Comando | O que mostra | Precisa de |
|---|---|---|
| `make demo-check` | Clone, fim de linha, ferramentas no `PATH` e os dados de cada demonstração | Nada; rode antes de apresentar |
| `make demo [ETAPA=interfaces\|modelo\|regressao\|lint]` | Portas do top, os 14 passos do modelo de programação, regressão e lint | VCS |
| `make demo-w08 [SYNTH_DIR=...]` | SDC, caixas-pretas, síntese, área, timing, potência, Formality e netlist | Uma rodada do fluxo em `build/` ou o pacote da entrega |
| `make demo-w08-antes` / `make demo-w08-depois` | A demo da Semana 8 sobre o pacote da entrega (antes da correção) ou sobre a rodada mais recente do clone (depois) | O pacote da Semana 8 (antes); uma rodada em `build/` (depois) |
| `make demo-w08-compara [ANTES=...] [DEPOIS=...]` | Semana 8 antes e depois do plano de correção: folgas e violações por cenário, DRC, área, potência e Formality | Uma rodada corrigida em `build/`; para o antes, o pacote da Semana 8 ou, sem ele, os números do relatório |
| `make demo-w09 [SYNTH_DIR=...]` | Fluxo do Formality, match, verify, pontos não lidos e exercício de diagnóstico | Uma rodada com `equiv.*`, `diag_rtl.*` e `diag_netlist.*` |

A pasta `build/` não vai para o git. Sem `SYNTH_DIR`, as demonstrações usam
a rodada mais recente do próprio clone; num clone novo, rode o fluxo antes
ou aponte `SYNTH_DIR` para a rodada de outro clone.

## Alvos do Makefile

| Alvo | Comportamento |
|---|---|
| `make smoke` | Lint, compilação e simulação da XOR da Semana 1 |
| `make regression` | As 12 suítes (Icarus), seguro com `-j4` |
| `make regression-aes` / `regression-week05` | Escopos anteriores: AES; AES, SPI e CDC |
| `make test-aes-transforms` | S-box, SubBytes e ShiftRows (647 checks) |
| `make test-aes-dp` / `test-aes-key` / `test-aes-core` | Datapath, expansão de chave e core sequencial |
| `make test-spi` / `test-spi-cdc` | Periférico SPI e adaptador CDC |
| `make test-memory` / `test-pll` / `test-ownership` / `test-aes-engine` / `test-minisoc-top` | Suítes da Semana 6 e do top |
| `make lint-*` | Verilator `--lint-only -Wall` de cada escopo |
| `make synth-aes` / `synth-spi` / `synth-week06` / `synth-week07` | Sínteses genéricas com Yosys/slang (opcionais) |
| `make regression-vcs` / `regression-vcs-all` | As 12 suítes no VCS; `-all` inclui o teste de fase da PLL |
| `make synth-synopsys` | Design Compiler: netlist, DDC, SVF, SDC e relatórios |
| `make eco-synopsys SYNTH_DIR=...` | ECO de DRC e de setup no PrimeTime, aplicado pelo DC |
| `make sta-synopsys SYNTH_DIR=...` | PrimeTime nos 8 cenários |
| `make equiv-synopsys SYNTH_DIR=...` | Formality: RTL × netlist |
| `make equiv-diag-synopsys SYNTH_DIR=... MUTACAO=rtl\|netlist` | Exercício de diagnóstico com uma alteração intencional |
| `make equiv-summary EQUIV_DIR=...` / `timing-summary SYNTH_DIR=...` | Resumos de uma rodada |
| `make wave SUITE=... [MODO=...]` | Formas de onda no VCS |
| `make demo` / `demo-w08` / `demo-w08-antes` / `demo-w08-depois` / `demo-w08-compara` / `demo-w09` / `demo-check` | Demonstrações (seção acima) |
| `make versions` / `make clean` | Versões das ferramentas; remove os binários das suítes |

`VERILATOR`, `IVERILOG`, `VVP` e `YOSYS` escolhem os executáveis.

## Organização

```text
rtl/
  minisoc_top.sv           top-level, controle e ligação dos blocos
  minisoc_aes/             package, S-box, datapath, expansão de chave, core e engine
  minisoc_spi/             periférico SPI, sincronizadores de reset, mailboxes CDC
  minisoc_mem/             RAM 1024 x 32, dono da RAM e gate de clock
  minisoc_pll/             PLL mock
tb/                        testbenches autochecking e vetores (tb/vectors/README.md)
constraints/               restrições do DC e do PrimeTime
syn/                       scripts do DC, PrimeTime e Formality (syn/README.md)
scripts/                   execução local, fluxo Synopsys, resumos e demonstrações
docs/architecture/         arquitetura v1.1 e contratos internos
docs/reports/              relatórios semanais
docs/spec/pendencias.md    perguntas abertas
BACKLOG.md                 backlog e cronograma
```

`build/`, `obj_dir/`, formas de onda e `.tools/` são artefatos locais
ignorados pelo git. O Block Guide é confidencial e não faz parte do
repositório.

## Documentação

- [Arquitetura v1.1](docs/architecture/arquitetura_v1.1.md) e o [índice da arquitetura](docs/architecture/README.md).
- Contratos internos: [core e expansão](docs/architecture/aes_core_semana_04.md), [SPI e CDC (D21–D24)](docs/architecture/spi_semana_05.md), [integração (D25–D29)](docs/architecture/integracao_semana_06.md).
- [Decisões da Semana 2](docs/architecture/decisoes_semana_02.md) e [perguntas abertas](docs/spec/pendencias.md).
- [Backlog e cronograma](BACKLOG.md).

A [arquitetura v1.0](docs/architecture/arquitetura_v1.0.md) é anterior ao
Block Guide e fica só como histórico.

## Cronograma

São 13 semanas, com entregas às sextas-feiras e encerramento em 29/01/2027.
O recesso vai de 21/12/2026 a 03/01/2027.

| Data | Entrega |
|---|---|
| 30/10/2026 | Desafio SubBytes e ShiftRows |
| 06/11/2026 | Microarquitetura e demais transformações de rodada |
| 04/12/2026 | RTL v1.0 com ECB, CBC e CTR |
| 18/12/2026 | Verificação formal de equivalência (Semana 9) |
| 08/01/2027 | RTL v1.1 com PCBC, CFB e OFB |
| 29/01/2027 | Encerramento |

Os contatos com o verificador e as pautas estão no
[relatório da Semana 2](docs/reports/semana_02.md#6-dúvidas-e-contato-com-o-verificador).

## Referências

[NIST FIPS 197-upd1](https://nvlpubs.nist.gov/nistpubs/FIPS/NIST.FIPS.197-upd1.pdf) ·
[Analog Devices: introdução ao SPI](https://www.analog.com/en/resources/analog-dialogue/articles/introduction-to-spi-interface.html) ·
[OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) ·
[GNU Make do MSYS2](https://packages.msys2.org/packages/make)
