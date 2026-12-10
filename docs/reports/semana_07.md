# Semana 7 — Síntese integrada e baseline preliminar

Data: 01/12/2026. Base `6b39d70`, branch `feat/w07-synthesis-constraints`.
**Baseline genérico parcial. O mapeamento e a análise física permanecem pendentes.**

## Auditoria

A branch da Semana 6 estava limpa e continha o top-level `minisoc_top` e
suas dependências. Foram consultados README, Makefile, arquitetura v1.1,
contratos, relatórios das Semanas 5 e 6 e pendências. O Block Guide original
não foi localizado nos diretórios de projeto pesquisados. Os requisitos de
clock adotados vêm da arquitetura v1.1 que registra a leitura anterior do guia.
A única tag v1.0 encontrada é `w01-v1.0`, referente à Semana 1.

Não havia SDC versionado ou netlist integrada na árvore pesquisada. Os scripts
da Semana 6 sintetizam componentes separadamente. O PLL mock usa estado com
inicialização de simulação e uma trava de fase baixa. A RAM não tem reset e
deve preservar o conteúdo. O seletor de clock da RAM é um modelo funcional
cuja implementação física segue aberta em P19. O Verilator tem uma exceção
local de SYNCASYNCNET em `aes_gate_q`, documentada na Semana 6.

## Ferramentas e biblioteca

O fluxo portátil dispõe de Yosys 0.69+154, plugin Slang, ABC 1.01,
Verilator 5.053 devel, Icarus/VVP 14.0 devel e Make 4.4.1. A consulta do
ABC informou ausência de `abc.rc`, mas retornou a versão. OpenSTA e OpenROAD
não foram encontrados no PATH após ativação do toolchain. Não foi identificado
um PDK do instrutor ou Liberty/LEF de células e SRAM no projeto pesquisado.
Arquivos `.lib` de bibliotecas de programação encontrados fora do projeto
não são bibliotecas Liberty de células. Essas buscas não provam ausência de
um PDK em outros locais do computador.

## Arquitetura e método

O script `scripts/synth_week07.ys` lê os arquivos na ordem package, AES,
SPI/CDC/reset, RAM/ownership e top. O PLL comportamental é substituído por
`scripts/w07_pll_blackbox.sv`, com portas idênticas e sem modelo funcional
ou de timing. O RTL de simulação permanece intacto. `hierarchy -check`
confere dependências e `synth -run begin:fine -noabc` executa a fase coarse,
preservando memórias. `check -assert` reportou zero problemas e não foram
encontrados latches inferidos no circuito incluído. A abstração de PLL não é
analisada quanto a latches. Após gerar o relatório coarse e o RTLIL, `techmap`
reduz os operadores para exportar Verilog. O Icarus elaborou esse Verilog com
a caixa-preta da PLL, mas não foi executada equivalência da netlist.

Para reproduzir, na raiz e com as ferramentas disponíveis:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/run_week07_synth.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/validate_week06.ps1
```

O alvo `make synth-week07` também gera os artefatos. A síntese não consome o
SDC e não calcula timing. O [log](../../reports/synthesis/semana_07/synthesis.log),
a [netlist Verilog](../../reports/synthesis/semana_07/minisoc_generic.v),
o [RTLIL](../../reports/synthesis/semana_07/minisoc_generic.il) e a
[tabela de resultados](../../reports/synthesis/semana_07/area_timing.md)
registram o resultado. O RTLIL é a representação primária das memórias.

## Clocks e SDC

`constraints/minisoc_week07.sdc` descreve `clk` de 0,5 ns, `spi_sclk` de
40 ns e `mem_clk` de 5 ns conforme os limites da arquitetura. O parâmetro
`PLL_DIV` seleciona um cenário `/1`, `/2`, `/4` ou `/8` por execução e
`create_generated_clock` relaciona o clock de saída à referência. SPI e
memória são grupos independentes do conjunto `clk`/`sys_clk`.

O arquivo é um **template não validado por STA**. O pino de PLL e os clocks
propagados no mux de clock da RAM precisam ser adaptados à implementação
física e verificados nos modos de posse. Os grupos assíncronos não comprovam
coerência dos barramentos retidos. Limites de atraso/skew para dados CDC e
restrições específicas de reset precisam ser acrescentados. Input/output
delays, uncertainty, duty cycles e recovery/removal não foram preenchidos
por falta de especificação. Não há exceção `set_false_path` genérica.

## Área, timing e potência

| Métrica | Resultado |
|---|---|
| Células RTL genéricas coarse | 887 |
| `$adff` / `$adffe` vetoriais | 38 / 63 |
| Objetos `$mem_v2` | 38 |
| `$mux` / `$pmux` | 205 / 12 |
| XOR vetoriais | 199 |
| Área em µm², incluindo RAM e PLL | Indisponível |
| Caminho crítico, atraso, slack, WNS, TNS, fmax e dez caminhos | Indisponíveis |
| Potência dinâmica e estática | Indisponível |

As 38 memórias incluem tabelas de transformação AES, chaves e RAM, não 38
macros SRAM. As células são vetoriais e o fluxo ainda não executou mapeamento
de portas. Comparações de área por módulo e fanout precisam de uma rede
mapeada e uma biblioteca. O top foi achatado pelo frontend; por isso uma
atribuição de custo por hierarquia não é inferida da tabela acima.

Para STA e potência são necessários PDK e corners Liberty, modelos e área de
SRAM/PLL, ferramenta STA, restrições de entrada/saída e clocks, condições
ambientais e atividade representativa VCD/SAIF correlacionada à netlist.
O ambiente disponível não forneceu evidência suficiente para calcular esses
valores. A ausência de um arquivo VCD nesta execução impede também uma
estimativa de atividade específica do workload.

## Oportunidades e impedimentos

| Categoria | Situação e próxima verificação |
|---|---|
| Síntese | O top genérico elabora; implementação tecnológica da PLL e mapeamento da SRAM são necessários para o circuito físico |
| Timing | Falta STA e caracterização de clocks, IO, memória e CDC; P19 e P27 seguem abertas |
| Área | Investigar tabelas AES, bancos de chaves e muxes após mapeamento; a contagem coarse não ordena áreas por módulo |
| Potência | Gerar atividade representativa e usar biblioteca/ferramenta de potência caracterizada |
| Próxima otimização | Comparar baseline mapeado com alternativas de S-box, compartilhamento e enables, mantendo vetores e equivalência |

## Critérios

O fluxo de síntese genérica do top, a netlist e o template SDC foram gerados.
As regressões antes e depois da síntese passaram nas 12 suítes, incluindo
39.246 checks do engine e 3.304 do top. O lint passou com a exceção localizada
de SYNCASYNCNET já existente. As execuções usam o RTL original com PLL mock.
Área física, STA, potência e equivalência da netlist continuam sem resultado.
O fechamento de timing e a aprovação da Semana 7 dependem dessas evidências e
das respostas do instrutor. O arquivo `area_timing.md` registra essas ausências
em vez de atribuir números físicos a células genéricas.

## Auditoria do baseline

A auditoria repetiu a síntese em `build/w07_audit/`, preservando os artefatos
originais, e executou novamente `scripts/validate_week06.ps1`. O repositório
contém **11 arquivos alterados ou novos**, contando os artefatos individualmente:

| Situação | Arquivos |
|---|---|
| Alterados | `Makefile`, `README.md` |
| Novos | `constraints/minisoc_week07.sdc`, `docs/reports/semana_07.md`, `scripts/run_week07_synth.ps1`, `scripts/synth_week07.ys`, `scripts/w07_pll_blackbox.sv` |
| Gerados novos | `reports/synthesis/semana_07/area_timing.md`, `minisoc_generic.il`, `minisoc_generic.v`, `synthesis.log` |

`git diff --name-only 6b39d70 -- rtl tb` não retornou alterações e
`git diff --check` passou. O stub da PLL aparece no script de síntese e na
elaboração isolada da netlist; o fluxo funcional continua compilando o mock
em `rtl/minisoc_pll`. A síntese repete os hashes SHA-256 da primeira execução:

| Artefato | SHA-256 |
|---|---|
| RTLIL | `b63de1b683eba4e7a35de6ff0d7af30d0c926e4a8b4c78c5be102876fefd4271` |
| Verilog | `81bb3e5a335e79b9e0a9eddfd18a362ec045d96d1a659f0df5cc3d7fd87bee01` |

Os dois arquivos reproduzidos têm hashes idênticos aos originais. Os logs
podem diferir por caminhos de saída e tempo de execução. A regressão e o lint
repetiram as 12 suítes PASS, com as mesmas contagens publicadas. A netlist
exportada voltou a elaborar no Icarus com o stub da PLL. Essa elaboração
verifica sintaxe e conexões, sem comprovar equivalência funcional.

### Latches

O log integrado contém a passagem `PROC_DLATCH`, sem mensagem de latch
inferido. O script executa `select -assert-none t:$dlatch t:$_DLATCH_*`
após a síntese coarse e novamente após `techmap`; ambas as seleções passaram.
O RTLIL coarse não contém células `$dlatch`. O frontend achatou a hierarquia,
de modo que o resultado integrado cobre o conjunto, mas não atribui latches
a cada instância original. Foram também reexecutadas as oito sínteses isoladas
da Semana 6 e examinadas as estatísticas e mensagens dos logs.

| Unidade examinada | Latches encontrados | Evidência |
|---|---:|---|
| `minisoc_top`, lógica integrada | 0 | Duas seleções explícitas, coarse e após `techmap`, em `synthesis.log` |
| `minisoc_memory` | 0 | `memory_synth.log`, seleção explícita do script e memória preservada |
| `minisoc_mem_owner` | 0 | `ownership_synth.log`, seleção explícita após mapeamento genérico |
| `minisoc_aes_top`, incluindo core | 0 | `aes_engine_synth.log`, seleção explícita após mapeamento genérico |
| `minisoc_spi` e `minisoc_aes_cdc` | 0 | Estatísticas finais de `spi_synth.log` e `spi_cdc_synth.log` |
| `minisoc_aes_dp`, `minisoc_aes_key_exp`, `minisoc_aes_core` | 0 | Estatísticas finais de `aes_dp_synth.log`, `aes_key_synth.log` e `aes_core_synth.log` |
| `minisoc_pll_mock` | Não analisado no top | Caixa-preta na síntese integrada; o modelo comportamental contém uma trava intencional de fase baixa |

Os logs isolados estão em `build/`. Ausência de células de latch nesses
resultados genéricos não comprova a implementação física dos clocks ou reset.

### Objetos de memória

Os 38 objetos são células `$mem_v2` do RTLIL antes de `memory_map`, cada uma
representando uma memória com suas portas agregadas, não uma porta isolada:

| Grupo | Objetos | Dimensão | Portas de leitura | Portas de escrita |
|---|---:|---|---:|---:|
| `ram.words_q` | 1 | 1024 × 32 | 1 | 1 |
| `engine.core.key_exp.keys_q` | 1 | 11 × 128 | 1 | 1 |
| ROMs inferidas de tabelas AES | 36 | 256 × 8 cada | 36 | 0 |
| **Total** | **38** | — | **38** | **2** |

A RAM principal preserva tamanho, largura e uma porta de cada tipo no objeto
genérico. A escrita e a leitura são mutuamente exclusivas no RTL D25. Para
uma macro real faltam a SRAM adequada, seus modelos Liberty/LEF e funcionais,
regras de mapeamento, polaridades, enables e confirmação de latência e
read-during-write em P18. A verificação da inferência não demonstra esse
mapeamento nem uma quantidade de macros físicas.

### Equivalência

O Yosys disponível aceita `equiv_make` e `equiv_simple`, mas o primeiro
experimento entre RTLIL coarse e Verilog exportado parou porque o lado Verilog
contém memórias/processos. Após `proc` e `memory_map`, `equiv_make` criou
41.868 células `$equiv`; `equiv_simple -seq 2` parou ao encontrar um `$adff`
sem modelo SAT, sugerindo `async2sync` ou `clk2fflogic`.

Um experimento diagnóstico adicional com `clk2fflogic` iniciou provas locais,
mas foi interrompido antes de concluir. As duas entradas desse diagnóstico
vieram da própria síntese, e não constituem comparação independente entre RTL
de origem e netlist. Não há prova de equivalência RTL × netlist. Para uma prova
válida, o RTL de referência precisa usar a mesma caixa-preta da PLL e as mesmas
interfaces e semânticas da RAM; é necessário modelar estados iniciais, reset
assíncrono e clocks independentes, incluindo os clocks derivados e do handoff.
`clk2fflogic` adota uma hipótese específica de hold no reset assíncrono, que
precisa ser aceita para o ambiente. O tamanho após mapear memórias e a ligação
consistente das saídas da PLL abstrata exigem uma estratégia formal escalável
e pressupostos documentados. `equiv_induct` pode ajudar em partições, mas sua
indução condicional não substitui demonstrar o alinhamento inicial após reset.
Logs diagnósticos estão em `build/w07_audit/equiv*.log`.

### Revisão estática do SDC e parecer

Os períodos declarados são 0,5 ns para `clk`, 40 ns para `spi_sclk` e 5 ns
para `mem_clk`. O arquivo seleciona um único `PLL_DIV` em {1, 2, 4, 8} e
relaciona `sys_clk` à referência por `create_generated_clock`; os períodos
nominais esperados são 0,5, 1, 2 e 4 ns. O nome `pll/sys_clk`, a existência
da instância após mapeamento e a forma de representar o bypass /1 dependem da
ferramenta e do modelo físico. A seleção de clocks da RAM exige cenários
separados de posse, clocks propagados e revisão de exclusividade.

O SDC agrupa SPI, memória e conjunto `clk`/`sys_clk` como assíncronos, sem
separar `clk` de `sys_clk`. Isso deve ser revisto para cada cenário de posse:
`set_clock_groups -asynchronous` desabilita análise entre grupos, inclusive
caminhos de dados associados aos handshakes. Antes de signoff é necessário
especificar e verificar restrições de max delay/skew nos barramentos retidos,
sincronizadores, reset e clock da RAM, sem deixar a exceção encobri-los.
Input/output delays, uncertainty, duty cycle, modelos de PLL e SRAM e
restrições tecnológicas continuam ausentes por falta de dados. Não há STA
disponível para validar sintaxe, resolução dos objetos ou cobertura do SDC.

O baseline é **reproduzível para comparar a estrutura genérica sob o mesmo
fluxo e a mesma abstração da PLL**. Uma comparação futura deve verificar
equivalência e manter os mesmos parâmetros e ferramentas. A confiança para
PPA físico e correção RTL × netlist permanece pendente de prova formal,
PDK/corners, modelos de memória e PLL, STA, restrições externas e revisão
CDC/RDC. As decisões de P14 e P18–P27 precisam de revisão do instrutor/DV.
