# Semana 7 — Etapa 2

## Parecer

O baseline genérico em `feat/w07-synthesis-constraints`, base `6b39d70`, continua
adequado para comparações de síntese com as mesmas ferramentas e a mesma
abstração da PLL. O SDC candidato corrige a referência de fase dos divisores
e representa oito cenários estáticos. Seis verificações formais passaram no
escopo descrito abaixo. O fechamento de timing e a equivalência do MiniSoC
completo permanecem pendentes.

## Preservação

O snapshot inicial registra a branch, o commit, os 11 arquivos locais e os
artefatos da auditoria anterior em `build/w07*`. A lista inclui `Makefile`,
`README.md`, o SDC, o relatório da Semana 7, os quatro arquivos de síntese
(`area_timing.md`, RTLIL, Verilog e log) e os três scripts ou modelos em
`scripts/`. A netlist Verilog original tem SHA-256
`81bb3e5a335e79b9e0a9eddfd18a362ec045d96d1a659f0df5cc3d7fd87bee01`.
Os hashes finais coincidem com o snapshot. O diff de `rtl/` e `tb/` contra
`HEAD` está vazio. [Snapshot](../../reports/review_week07/baseline.txt)
[Conferência final](../../reports/review_week07/preservation.log)

## Clocks da PLL

Em `minisoc_pll_mock`, `locked_o` sobe numa descida de `clk` (F0).
A espera carrega `LOCK_FLOOR + lfsr_q[2:0]` na descida que inicia a aquisição.
Com seed e parâmetros padrão, o primeiro lock vem cinco períodos após essa
descida. Após reconfiguração, o instante absoluto depende da aquisição e da
semente. O teste inicia em reset, solta reset e habilita a PLL com a referência
baixa e verifica o primeiro lock, a forma de onda e a drenagem ao desabilitar
ou aplicar reset durante o pulso alto. [RTL](../../rtl/minisoc_pll/minisoc_pll_mock.sv)
[Log de simulação](../../reports/review_week07/pll_phase.log)

| Modo | Origem e borda real | Primeira subida após F0 | Primeira descida após F0 | Próxima subida após F0 | Período | Fase nominal em relação à referência | Representação SDC |
| --- | --- | ---: | ---: | ---: | ---: | --- | --- |
| /1 | Bypass de `clk`, com gate que aceita enable enquanto `clk` está baixo | T/2 | T | 3T/2 | T = 500 ps | 0 ps, passa a subida e descida da referência | `-divide_by 1` |
| /2 | Contador comuta na descida de `clk` | T | 2T | 3T | 2T = 1.000 ps | T/2 = 250 ps módulo T | `-edges {2 4 6}` |
| /4 | Contador comuta na descida de `clk` | T | 3T | 5T | 4T = 2.000 ps | T/2 = 250 ps módulo T | `-edges {2 6 10}` |
| /8 | Contador comuta na descida de `clk` | T | 5T | 9T | 8T = 4.000 ps | T/2 = 250 ps módulo T | `-edges {2 10 18}` |

A tabela usa referência ideal de 50%. Com o clock baixo em F0, /1 pode abrir
o gate antes da próxima subida. No divisor, a lógica na própria F0 ainda lê o
lock antigo. A primeira comutação ocorre na próxima descida. Depois, o
contador mantém cada meia onda por 1, 2 ou 4 períodos da referência. O reset
derruba o lock de imediato. O estado de forma de onda é `bit` no mock, inicia
em zero na simulação e deixa terminar um pulso alto com a referência
rodando. A perda de enable ou a troca de divisor inibe novas ondas. O SDC
representa o regime estacionário com lock, sem modelar aquisição, drenagem,
latência, jitter ou fase absoluta após relock.

No SDC original, `-divide_by $PLL_DIV` faz a subida nominal de divisores
potência de dois coincidir com a subida da referência. No OpenSTA, as bordas
são numeradas a partir de 1 e as pares são descidas. Para /N, selecionar
`{2 2+N 2+2N}` dá subida, descida e nova subida nas bordas do RTL.
`-edge_shift` junto com `-edges` poderia deslocar três bordas de subida
até as descidas, mas exigiria um deslocamento explícito dependente do duty
cycle. O candidato seleciona as descidas diretamente. `-divide_by 1` preserva
a forma de onda de origem no bypass estável. O uso de `-combinational` depende
dos arcos da implementação física. [SDC original](../../constraints/minisoc_week07.sdc)
[Candidato](../../constraints/review_week07/minisoc_week07_candidate.sdc)
[Parser OpenSTA](https://github.com/The-OpenROAD-Project/OpenSTA/blob/master/sdc/Sdc.tcl)
[Formas de onda OpenSTA](https://github.com/The-OpenROAD-Project/OpenSTA/blob/master/sdc/Clock.cc)

## Ownership e clock da RAM

`minisoc_mem_owner` forma `ram_clk_o = (mem_clk & mem_gate_q) | (sys_clk & aes_gate_q)`.
O FSM em `clk` fecha o gate antigo, espera observar seu ACK sincronizado e
só então solicita a abertura do novo. Cada pedido passa por dois FF na fonte
selecionada. O gate muda na borda de descida local, mesmo quando as duas
fontes continuam rodando. O datapath segue os gates locais. Os grants de
controle indicam o estado do protocolo e podem divergir momentaneamente do
gate durante o handoff. O host precisa parar as transações antes de pedir a
troca e manter `mem_clk` ativo até o final. `minisoc_top` reserva clock e
ownership durante a operação e espera o ACK terminal antes de liberar a
reserva. [Ownership](../../rtl/minisoc_mem/minisoc_mem_owner.sv)
[Integração](../../rtl/minisoc_top.sv)

| Caso em regime | Gate MEM | Gate AES | Master de `ram_clk` |
| --- | ---: | ---: | --- |
| MEM | 1 | 0 | `mem_clk`, 5 ns nominais |
| AES | 0 | 1 | `sys_clk`, do divisor selecionado |

O SDC aplica `set_case_analysis` nos pinos mapeados correspondentes e cria
uma única cópia da forma de onda selecionada no pino de saída do mux. As oito
combinações usam sessões separadas. Os casos fixam exclusivamente a operação
estável. Durante o handoff, um clock parado pode impedir a conclusão e o reset
assíncrono pode cortar um pulso alto ou interromper uma escrita na RAM. O
modelo lógico de fechamento antes da abertura e a prova de exclusividade
abaixo não certificam largura de pulso, glitch, metastabilidade ou skew.
A implementação precisa de mux/ICGs aprovados para o PDK, verificação das
polaridades, arcos de enable e clock, largura mínima de pulso e revisão do
handoff e reset (P19). [Uso do candidato](../../constraints/review_week07/README.md)

## Relações de clock e CDC

O original agrupava `spi_sclk`, `mem_clk` e `{clk sys_clk}` como assíncronos.
Embora os dois clocks externos sejam independentes, esse comando excluía
análise entre grupos também para caminhos de dados com requisito de captura
coerente. O candidato deixa esses caminhos visíveis. Ele não aplica
`set_clock_groups`, `set_false_path` ou relaxamento multicycle.

| Origem → destino | Tipo e contrato do RTL | Escopo de eventual exceção e risco |
| --- | --- | --- |
| `spi.rx.req_q` → `req_sync_q[0]` em `clk`, `spi.rx.ack_q` → `ack_sync_q[0]` em `spi_sclk` | Handshake do frame retido e confirmação após captura | Avaliar waiver de setup/hold entre domínios só no primeiro D identificado. Preservar as verificações entre FF locais e entre controle e datapath. |
| `spi_cs_n` e `spi.rx.overrun_q` → `cs_sync_q[0]` e `overrun_sync_q[0]` em `clk` | Seleção externa para qualificação de fim de frame e status sticky | Mesmo escopo no primeiro D. Uma exceção global de CS também esconderia o caminho de framing e o reset local em `spi_sclk`. |
| `spi.rx.hold_q[39:0]`, `long_q` → `frame_o`, `frame_valid_o`, `frame_reject_o` em `clk` | Frame retido até ACK. A marca de frame longo pode mudar no 41º bit. A captura exige guarda e qualificação de CS alto. | Manter análise dos dados e de `long_q`, com atraso máximo e skew de acordo com a janela de captura e o contrato de CS. Uma exclusão do par de clocks esconderia atraso ou incoerência. |
| `spi.response_pending_q` em `clk` → `response_sync_q[0]` em `spi_sclk` | Evento persistente de resposta, três estágios. Um NOP válido observado em `clk` consome a resposta. | Avaliar waiver só no primeiro D. Preservar os estágios e o timing até a captura no serializador. |
| `spi.response_q[31:0]` → `tx_q` e `miso_q` na descida de `spi_sclk` | Dados retidos, capturados após os oito bits do cabeçalho do NOP | Orçar atraso e skew até a descida de captura, incluindo o caso de SCLK pausado. Uma exceção no barramento esconderia o prazo do primeiro bit. |
| `cdc.config_box` (356 bits) `clk → sys_clk` e `cdc.status_box` (12 bits) `sys_clk → clk` | `req_q`/ACK em sincronizadores de dois FF, `hold_q → dst_data_o` após guarda, retenção até consumo. O snapshot evita amostrar status ou configuração bit a bit. | Manter relação `clk/sys_clk` em cada divisor. Revisar `req_sync_q[0]` e `ack_sync_q[0]` sob clocks em lock. Verificar atraso e skew dos dois barramentos até captura. Um waiver entre domínios esconderia os bundles. |
| `terminal_ack_q → terminal_ack_sync_q[0]`, `sys_clk → clk` | Toggle após o ACK de status retornar à origem. Libera `operation_q`. | Preservar relação de fase e timing dos dois estágios. Validar retenção quando `sys_clk` pode parar. |
| `owner.mem_request_q → mem_req_sync_q[0]` e `owner.mem_gate_q → mem_ack_sync_q[0]` | Pedido `clk → mem_clk` e confirmação `mem_clk → clk`, em dois FF por sentido | Avaliar waiver no primeiro D de cada direção após conferir pinos. Manter o caminho negedge do gate, o ACK local e as verificações do mux. |
| `owner.aes_request_q → aes_req_sync_q[0]` e `owner.aes_gate_q → aes_ack_sync_q[0]` | Pedido entre `clk` e `sys_clk` e ACK de volta | Manter a relação derivada e verificar setup/hold para gate negedge e sincronizadores posedge em cada modo. |
| `pll_*_applied_q` → PLL, `PLL locked_o` → controle/SPI e reset engine | Controle posedge de `clk`, amostragem/geração de lock na descida no mock. O SPI lê lock diretamente em `clk`. | No mock há relação de meia fase. Confirmar a interface física do PLL e sincronizar lock se a macro não garantir essa relação. Remover o caminho esconderia o risco no dispatch e no reset. |
| `rst_n` → reset local de `clk`, `spi_sclk`, `mem_clk` e `sys_clk`; `pll_locked` → `engine_reset`; `spi_cs_n` → `frame_rst_n` | Assert assíncrono e release em dois posedges locais para sincronizadores. O engine depende também de lock. Transportes usam reset global. CS é enquadramento assíncrono para estado do frame. | Revisar recovery/removal, largura de pulso, ordem de liberação e caminho de CS/reset que habilita escritas e gates. Evitar excluir reset inteiro. RAM não tem reset de conteúdo nem de saída. |
| Porta da RAM `mem_clk/sys_clk ↔ ram_clk` | No modo MEM, o bus externo alimenta a porta. No modo AES, os sinais do engine e a RAM seguem `sys_clk`. Ambos usam `ram_clk` como clock da mesma porta física. | Preservar o timing de leitura/escrita em cada caso e qualificar separadamente o intervalo entre proprietários. Os casos estáticos não cobrem o handoff. |

Os endpoints são nomes RTL. Qualquer waiver futuro exige localizar pinos
mapeados, documentar o par de lançamento/captura e confirmar seu efeito nos
reports. Para bundles, definir o atraso máximo a partir do primeiro instante
possível de captura, incluindo fase, propagação, setup e margens. Definir
skew entre bits se for necessário para atender a mesma janela. Na fonte
OpenSTA consultada, `set_max_delay` tem `-ignore_clock_latency`. A
implementação consultada não expõe `-datapath_only` nem `set_bus_skew` nesse
parser. A equivalência de opções e a estratégia de skew dependem da versão e
da ferramenta de implementação. [SPI](../../rtl/minisoc_spi/minisoc_spi.sv)
[RX](../../rtl/minisoc_spi/minisoc_spi_rx.sv)
[Mailboxes](../../rtl/minisoc_spi/minisoc_aes_cdc.sv)
[Reset local](../../rtl/minisoc_spi/minisoc_reset_sync.sv)
[Parser OpenSTA](https://github.com/The-OpenROAD-Project/OpenSTA/blob/master/sdc/Sdc.tcl)

## STA e informações de interface pendentes

O candidato usa os alvos da arquitetura v1.1 para os três clocks de entrada
(`clk` 0,500 ns, `spi_sclk` 40 ns, `mem_clk` 5 ns) e assume formas de onda
ideais a 50% para revisão. Ele exige a seleção do divisor e proprietário e
quatro pinos exatos e distintos. O Tcl 8.6.13 conferiu os oito cenários e
rejeitou seis configurações inválidas ou duplicadas com objetos simulados.
OpenSTA/OpenROAD e a Liberty do PDK não estavam disponíveis no ambiente.
Os pinos, arcos, endpoints, exceções e slack ainda precisam de STA da netlist
mapeada. Executar `report_clock_properties` (ou o comando de clocks da versão),
`check_setup`, `report_checks` e relatório de exceções se suportado.
[Arquitetura](../architecture/arquitetura_v1.1.md)
[Validação estrutural](../../reports/review_week07/sdc_structure.log)
[Ferramentas](../../reports/review_week07/tools.log)
[Comando de clocks do OpenSTA](https://github.com/The-OpenROAD-Project/OpenSTA/blob/master/tcl/Sta.tcl)

| Portas ou componente | Dados a fornecer |
| --- | --- |
| `spi_mosi`, `spi_cs_n`, `spi_miso` | Delays min/max do master, bordas de referência de Mode 0, setup/hold de CS, pausas e prazo do primeiro bit de resposta (P14/P21/P22). |
| `mem_i_addr[9:0]`, `mem_i_data[31:0]`, `mem_i_wr_en`, `mem_o_data[31:0]` | Delays min/max contra `mem_clk`, latência da macro, read-during-write e contrato de quiescência externa (P18/P19). |
| `rst_n` e resets locais | Origem, largura mínima, assert/release e recovery/removal. Ordem permitida e recuperação em reconfiguração ou perda de lock (P20/P21). |
| `clk`, `spi_sclk`, `mem_clk`, PLL, mux e SRAM | Tolerância, duty cycle, slew, jitter, uncertainty, latência, skew, arcos Liberty, modos/corners e requisitos de largura de pulso (P19/P20/P27). |
| Bundles de frame, resposta, configuração e status | Orçamento por janela de captura, limite de skew e regra de exceção por endpoint, após confirmar o protocolo e o mapeamento (P14/P22/P23/P27). |

## Estratégia e resultados formais

GOLD é elaborado diretamente dos arquivos RTL originais com Slang, ou pelo
frontend Verilog nas propriedades isoladas. GATE é reimportado do Verilog
integrado preservado, com o hash registrado no log. A extração de cones usa
as conexões da própria netlist, valida os limites e falha se encontrar
dependências inesperadas. A tentativa anterior em `build/w07_equiv*.ys`
comparava RTLIL já sintetizado com a exportação Verilog e não serve como
prova da transformação do RTL. [Procedimento formal](../../formal/week07/README.md)
[Resumo das partições](../../reports/review_week07/partitions.txt)

| Etapa | Verificação | Resultado | Evidência e alcance |
| --- | --- | --- | --- |
| A | Datapath de cifragem | PASS | Miter SAT com 128 bits arbitrários de estado e chave, e quatro códigos de fase do core. Cobre SubBytes, ShiftRows, MixColumns e AddRoundKey, incluindo entrada e rodada final. [Log](../../reports/review_week07/round_cipher.log) |
| A | Datapath de decifragem | PASS | Mesmo escopo com os caminhos inversos e AddRoundKey. As transformações foram verificadas em composição. [Log](../../reports/review_week07/round_decipher.log) |
| B | Transição do controle e estado de `minisoc_aes_core` | PASS | Prova do próximo estado de `state_q`, `phase_q`, `round_q`, `decrypt_q`, `done_o` e `data_o` para qualquer estado atual, mais `busy_o` e `key_start`. Os seis bancos têm clock posedge, reset assíncrono ativo baixo e os mesmos valores de reset. Resultado da rodada e flags do key schedule são entradas comuns ao recorte. [Log](../../reports/review_week07/core_transition.log) |
| B | Key Expansion | NOT RUN | Captura K0, calcula K1…K10 com contador, Rcon e S-box, e mascara o banco 11 × 128 até `valid_o`. A prova precisa incluir conteúdo e endereçamento do banco, reset do controle e sequência `busy/done/valid`. A composição do core depende dessa partição. |
| C | Retenção e ACK do mailbox RTL | PASS | ABC PDR com o mailbox de 356 bits. `hold_q` e request só mudam após aceitação na origem, e mudança de ACK exige consumo anterior no destino. Os resets têm assert em comum e cada lado libera no seu clock. [Log](../../reports/review_week07/property_mailbox.log) |
| C | SPI, banco, START/BUSY/DONE e equivalência dos mailboxes | NOT RUN | START no SPI é rejeitado com BUSY, configuração pendente ou status chegando. DONE/ERROR ficam sticky até novo START aceito ou reset. A prova complementar do mailbox não cobre o front-end, o ACK terminal, o ACK via NOP nem a equivalência do transporte integrado. |
| D | Porta síncrona da RAM | PASS | Checagem do modelo `$mem_v2` e miter SAT dos sinais de porta, writes, habilitação de leitura e máscara da saída a partir da primeira leitura habilitada. [Log](../../reports/review_week07/ram_port.log) |
| D | Ownership RTL | PASS | ABC PDR provou grants exclusivos, gates exclusivos e acesso desabilitado em reset ou com ambos os gates fechados. Não é prova de handoff físico ou de correspondência de todos os dados e comandos com o proprietário. [Log](../../reports/review_week07/property_owner.log) |
| D/E | Equivalência do owner, engine e MiniSoC integrado | NOT RUN | O miter de integração elaborou com fronteira comum da PLL. Ainda dependem de provas sequenciais, matching das interfaces de memória e hipótese explícita de clocks/reset. [Fronteira](../../reports/review_week07/system_boundary.txt) [Elaboração](../../reports/review_week07/system_miter.log) |

Seis verificações chegaram a uma conclusão, todas PASS. Nenhum contraexemplo
válido foi encontrado. Tentativas de preparação que pararam em erro de
elaboração, como o primeiro harness SBY com Slang, ficaram inconclusivas e
foram substituídas pelos harnesses executados. O help local mostra
`equiv_make`, `equiv_simple`, `equiv_induct` e `clk2fflogic`. O primeiro
emparelha pontos `$equiv`. O segundo faz tentativas SAT locais.
`equiv_induct` exige que a igualdade se estabeleça antes do passo indutivo.
O recorte sequencial desta etapa prova a relação de transição diretamente
com reset correspondente. Nas propriedades com múltiplos clocks, o lowering do SBY
usa a semântica amostrada de `clk2fflogic` e sua convenção de hold negativo
nas entradas assíncronas. Os clocks são livres para pausar e a prova inicia
em reset. Ela não verifica progresso, pulsos analógicos ou metastabilidade.
Não houve uso global de `async2sync`. [Help local](../../reports/review_week07/yosys_help.log)

### Abstração da PLL

Os dois lados usam a mesma fronteira de seis pinos, preservando todas as
portas de `minisoc_top`. `expose -evert` remove a instância `pll` e torna
`pll.sys_clk` e `pll.locked_o` entradas compartilhadas. Compara
`spi_miso`, `mem_o_data`, `pll.clk`, `pll.rst_n`,
`pll.pll_enable_i` e `pll.pll_div_sel_i` como saídas. Enable e divisor
permanecem calculados pelos dois lados. Para a prova do sistema, validar
lock e clock sob reset, disable e troca de divisor. Uma opção é ligar ambos
ao mesmo modelo dirigido pelo controle GOLD e provar também a igualdade dos
pinos de controle GATE. A elaboração atual não pressupõe igualdade desses
pinos e não prova a PLL comportamental ou física.

### RAM e inicialização

Depois de `proc; opt -keepdc; memory_share; memory_dff; memory_collect`,
ambos os lados têm uma `$mem_v2` de 1024 × 32, com endereço de 10 bits,
uma leitura e uma escrita síncronas de subida, sem reset no array ou na
saída. Os 32.768 bits de array e 32 bits do registrador de saída aparecem
como `x` inicial. A máscara de colisão de leitura fica habilitada no modelo
interno, mas o miter demonstrou que leitura e escrita nunca são selecionadas
no mesmo ciclo. Com enable baixo ou em escrita, a saída mantém o último
valor. [Inventário](../../reports/review_week07/system_boundary.txt)

A prova da porta usa a mesma semântica de array e o mesmo estado inicial
simbólico em GOLD e GATE. Como os endereços, os enables e os dados escritos
coincidem em cada borda, qualquer palavra inicial arbitrária compartilhada
permanece igual entre os lados. Uma leitura de palavra nunca escrita também
é coberta sob essa hipótese. A netlist exporta um FF extra de máscara
(`_15415_`), que começa sem inicialização. O miter prova que a primeira
leitura habilitada grava zero nessa máscara e que ela permanece zero
enquanto a porta opera. A igualdade do dado observado vale dessa primeira
leitura em diante. O valor anterior continua indefinido pelo contrato D25.
A prova integrada ainda precisa rastrear quando `mem_o_data` e o AES
consomem o primeiro resultado e acoplar a inicialização das duas memórias.
O mapeamento para SRAM requer macro com latência/enable compatíveis, política
de colisão aprovada, Liberty e verificação da saída retida.

## Continuação

1. Confirmar interface e PDK com o instrutor. Rodar os oito cenários na
   netlist mapeada, revisar endpoints sem restrição, recuperar arcos de
   PLL/mux/SRAM e fechar os orçamentos de I/O, CDC e reset.
2. Isolar o key schedule, o banco do SPI e o transporte sequencial com
   pontos de comparação e base de reset. Provar ownership e engine contra
   GATE e confirmar a primeira leitura observável da RAM.
3. Compor as partições, aplicar o contrato da PLL comum e concluir a
   equivalência do top. O baseline fica disponível como referência genérica
   enquanto essas validações seguem abertas.
