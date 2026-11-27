# Integração da Semana 6 — memória, PLL e engine AES

Este contrato descreve o caminho de configuração e dados implementado no
`minisoc_top`. A [arquitetura v1.1](arquitetura_v1.1.md) define os requisitos
de sistema. O [contrato da Semana 5](spi_semana_05.md) detalha o SPI e o
empacotamento dos snapshots. **R** identifica um requisito confirmado,
**D** uma escolha provisória de implementação, **H** uma hipótese e **P**
uma pergunta ainda aberta. D25–D29 são escolhas do RTL funcional.

## Interfaces e domínios

| Grupo | Entradas | Saídas |
|---|---|---|
| Referência do sistema | `clk` | — |
| Reset global | `rst_n` ativo baixo | — |
| SPI Mode 0 | `spi_sclk`, `spi_cs_n`, `spi_mosi` | `spi_miso` |
| MEMORY DATA | `mem_clk`, `mem_i_addr[9:0]`, `mem_i_data[31:0]`, `mem_i_wr_en` | `mem_o_data[31:0]` |

O SPI transporta a configuração e o status. Plaintext e ciphertext usam
MEMORY DATA. O mestre enxerga o mapa de registradores da Semana 5 e os
grupos de portas da v1.1. Seleção aplicada, concessões e handshakes
permanecem internos. P14/P21/P22/P24 continuam abertas.

```mermaid
flowchart LR
    Host["Mestre SPI"] <-->|"SCLK · configuração e status"| SPI["minisoc_spi<br/>framing em SCLK · banco em clk"]
    SPI <-->|"snapshots e erros de admissão"| Ctrl["minisoc_top<br/>controle always-on em clk"]
    Ctrl -->|"enable e divisor aplicados"| PLL["minisoc_pll_mock"]
    PLL -->|"LOCKED"| Ctrl
    PLL -->|"sys_clk"| Engine["minisoc_aes_top<br/>engine multibloco"]
    Ctrl -->|"configuração · 356 bits"| CDC["minisoc_aes_cdc<br/>mailboxes da Semana 5"]
    CDC -->|"cfg valid/ready"| Engine
    Engine -->|"status · 12 bits"| CDC
    CDC -->|"status valid/ready"| Ctrl
    Ctrl -->|"pedido de posse"| Owner["minisoc_mem_owner"]
    Owner -->|"concessão e AES estacionado"| Ctrl
    Engine <-->|"endereço, dados e comando em sys_clk"| Owner
    Engine <-->|"bloco · START/DONE"| Core["minisoc_aes_core<br/>expansão e datapath existentes"]
    Mem["MEMORY DATA em mem_clk"] <-->|"palavras de 32 bits"| Owner
    Owner <-->|"porta única · clock selecionado"| RAM["minisoc_memory<br/>1.024 × 32 bits"]
```

`clk` referencia o controle e o modelo de PLL. `spi_sclk` e `mem_clk`
são clocks externos independentes. `sys_clk` vem da PLL e alimenta o
engine, a ponta AES das mailboxes e a entrada AES do controlador de posse.
O clock da RAM vem de uma das duas origens habilitadas pelo controlador.

## D25 — RAM e ordem das palavras (P18)

**R:** uma porta síncrona, 1.024 palavras de 32 bits, capacidade de 4.096
bytes e endereços de dez bits. O bloco `B` ocupa `4*B` a `4*B+3`. A ordem é
`[127:96]`, `[95:64]`, `[63:32]`, `[31:0]`. O bloco 255 termina no endereço
1023.

**D25:** `en_i` habilita o acesso da borda de subida. Se `wr_en_i=0`, o dado
da palavra endereçada aparece na saída registrada após essa borda. Um
consumidor síncrono como o engine captura o resultado na borda seguinte.
Se `wr_en_i=1`, a RAM atualiza a palavra e retém a saída de leitura
anterior. Com `en_i=0`, palavras e saída conservam seus valores. A leitura
seguinte do endereço escrito devolve a palavra nova.

A RAM e seu registrador de saída não têm reset ou inicialização. O dono
externo deve carregar as palavras antes de usá-las. Após devolver a posse,
uma nova borda de leitura torna `mem_o_data` válido para o endereço solicitado.
O seletor devolve zero ao lado que estiver com sua passagem fechada.
Esse zero se refere à interface, pois a palavra na RAM permanece como estava.

## D26 — posse e transferência da porta única (P19)

**R:** `MEM_SEL_AES=0` solicita a interface externa e `MEM_SEL_AES=1`
solicita o AES. A troca pressupõe AES ocioso e ausência de transação externa
em andamento. `mem_i_wr_en=0` representa leitura. Pelas portas oficiais,
o controle não consegue descobrir quando o mestre terminou seus acessos.

**D26:** o mestre conclui as escritas e deixa de emitir acessos que precisem
ser efetivados antes de pedir a troca. Ele mantém `mem_clk` disponível para
sincronizar a solicitação e fechar a passagem do clock. Pode manter
`mem_i_wr_en=0` durante essa espera e descartar o resultado das leituras
residuais. Só volta a usar a interface externa depois de pedir a devolução
e dar tempo à transferência com os clocks ativos. O testbench usa uma
espera fixa para suas condições de clock. Não há um tempo universal de
troca em nanossegundos se um domínio puder ficar parado.

O árbitro em `clk` pede o fechamento da origem atual. O pedido passa por
dois flip-flops no domínio da origem e atualiza a habilitação na descida
do clock. O árbitro espera o retorno sincronizado do fechamento para pedir
a abertura do destino. Assim, a saída combina duas passagens de clock e
a operação normal só permite uma aberta de cada vez. Endereço, dados,
comando e saída da RAM seguem a habilitação no domínio local. Os sinais
de concessão em `clk` confirmam a abertura após a sincronização.

| Estado do árbitro | Função |
|---|---|
| `OPEN_MEM` | Aguarda a confirmação de abertura da passagem de `mem_clk` |
| `OWN_MEM` | Mantém a posse externa até a seleção pedir AES |
| `CLOSE_MEM` | Aguarda o fechamento de `mem_clk` e consulta a seleção atual |
| `OPEN_AES` | Aguarda a confirmação de abertura de `sys_clk` |
| `OWN_AES` | Mantém a posse AES até a seleção pedir a saída desse lado |
| `CLOSE_AES` | Aguarda o fechamento de `sys_clk` e consulta a seleção atual |

Se um clock parar, sua abertura ou fechamento pode esperar indefinidamente.
Uma solicitação invertida durante a abertura aguarda a confirmação do
pedido que já atravessou para então fechar aquela passagem. O controle
preserva o `sys_clk` até `aes_parked_o` confirmar que a passagem AES está
fechada e sem pedido pendente de abertura. O reset global é uma interrupção
assíncrona: fecha as passagens e inibe o acesso, com a recuperação em
direção a `OPEN_MEM`. Não há compromisso de completar o pulso da **RAM** ou
as quatro palavras em voo durante reset. Células de clock, setup/hold,
recovery/removal, limites do mestre e validação física pertencem a P19/P27.

## D27 — PLL mock e liberação do reset do engine (P20/P21)

| `PLL_DIV_SEL` | Divisor | Frequência nominal com referência de 2 GHz | Período nominal |
|---|---:|---:|---:|
| `00` | /1 | 2 GHz | 500 ps |
| `01` | /2 | 1 GHz | 1.000 ps |
| `10` | /4 | 500 MHz | 2.000 ps |
| `11` | /8 | 250 MHz | 4.000 ps |

O modelo usa um LFSR de 16 bits com `LOCK_SEED=16'hace1` por padrão. A cada
aquisição, a espera recebe `max(LOCK_MIN_CYCLES, 1) + lfsr_q[2:0]`, em
ciclos de referência. A contagem padrão carregada fica entre 4 e 11. A
primeira captura do pedido e a saída do primeiro pulso pertencem à lógica
da forma de onda e podem acrescentar bordas a essa espera. O lock é
registrado nas descidas de `clk` e amostrado pelo banco na subida.

Após habilitar, o modelo aguarda lock para gerar pulsos. Em /1, a permissão
de passagem só varia com a referência baixa. Em /2, /4 e /8, o período alto
iniciado tem sua própria contagem. Disable, troca de divisor e reset
cancelam novos pulsos e invalidam lock. Se houver um pulso alto em curso,
ele termina na duração prevista, enquanto a referência continuar. Um
novo divisor exige nova aquisição. O latch de bypass é intencional no
modelo funcional. A futura implementação precisa de células de clock ou
IP de PLL com requisitos físicos próprios.

| Reset no top | Asserção local | Liberação |
|---|---|---|
| Always-on | `rst_n=0` | Duas subidas de `clk` |
| Transporte e `ack` terminal em `sys_clk` | `rst_n=0` | Duas subidas de `sys_clk` |
| Engine e núcleo | `rst_n=0` ou `PLL_LOCKED=0` | Duas subidas de `sys_clk` com `rst_n=1` e lock |

O controle inicia com PLL solicitada e aplicada em `/1`. Ele consegue
escrever os controles sem depender do clock do engine. A perda de lock
reinicializa o engine ocioso, enquanto as pontas das mailboxes permanecem
no mesmo estado de protocolo. O reset global, em contraste, limpa os dois
lados das mailboxes e o rastreio do ACK terminal. Assim o relock não altera
apenas um dos toggles. A regra de preparação do SCLK permanece D21.

## D28 — engine, modos e latência (P16/P17/P23)

O engine recebe `{KEY, IV, COUNTER, NUM_BLOCKS, MODE, DECRYPT}`. Valida o
campo NUM_BLOCKS de 32 bits na faixa 1..256 antes de armazenar nove bits
para a operação. Captura a configuração na aceitação do snapshot. Se a
quantidade ou o modo for inválido para esta versão, publica ERROR com
contagem zero e preserva a RAM. As duas direções usam o núcleo iterativo
da Semana 4.

| Modo | Entrada e saída do núcleo | Atualização entre blocos |
|---|---|---|
| ECB `000` | `C = E(P)` ou `P = D(C)` | Nenhuma |
| CBC `001`, cifrar | `C = E(P xor Q)` | `Q` começa no IV e recebe `C` |
| CBC `001`, decifrar | `P = D(C) xor Q` | `Q` começa no IV e recebe o ciphertext original, preservado antes da escrita |
| CTR `101` | `saida = entrada xor E(IV xor zero_extend_128(counter64))` | Usa o contador inicial no primeiro bloco e incrementa após cada quarta escrita, em 64 bits módulo 2^64 |

CTR usa AES encrypt mesmo com DECRYPT ativo. O carry de COUNTER_LO para
COUNTER_HI ocorre na soma de 64 bits. O wrap e o instante do incremento são
D28 e permanecem em P16. PCBC, CFB e OFB geram ERROR no engine desta versão.
O SPI continua aplicando D24 para os códigos reservados 6/7.

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> READ_REQUEST: configuração válida aceita
    IDLE --> REPORT_STATUS: configuração inválida aceita / ERROR
    READ_REQUEST --> READ_CAPTURE: borda registra palavra na RAM
    READ_CAPTURE --> READ_REQUEST: palavra 0 a 2 capturada
    READ_CAPTURE --> CORE_START: quarta palavra capturada
    CORE_START --> CORE_WAIT: START local de um ciclo
    CORE_WAIT --> WRITE_BACK: done do núcleo / saída do modo pronta
    WRITE_BACK --> WRITE_BACK: escreve palavra 0 a 2
    WRITE_BACK --> REPORT_STATUS: escreve palavra 3 / incrementa contagem
    REPORT_STATUS --> REPORT_STATUS: destino ainda ocupado
    REPORT_STATUS --> READ_REQUEST: progresso aceito
    REPORT_STATUS --> IDLE: DONE ou ERROR aceito
```

A leitura alterna pedido e captura da saída registrada. O quarto dado
completa o bloco de 128 bits. O engine prepara a entrada do núcleo com
base no modo e, quando o núcleo termina, captura o resultado com o XOR de
saída quando aplicável. A escrita envia quatro palavras em bordas
consecutivas, no mesmo endereço do bloco de entrada. Depois da quarta
escrita, `BLOCKS_DONE` aumenta e o engine apresenta o snapshot.

| Borda a partir da aceitação em `sys_clk` | Ação no primeiro bloco |
|---:|---|
| 0 | Configuração aceita |
| 1–8 | Quatro pares de pedido e captura da RAM |
| 9 | START do núcleo |
| 30 | Núcleo publica DONE local |
| 31 | Engine captura o resultado e prepara escrita |
| 32–35 | Quatro escritas, incremento e status válido após a última |
| 36 | Consumo de status, se `ready=1` |

O teste isolado mediu 36 ciclos por bloco da aceitação inicial até o
handshake de status sem pausas, com 9.216 ciclos para 256 blocos. Se a
saída estiver sob backpressure, `REPORT_STATUS` retém `valid` e a palavra
de status até consumo. Consultas SPI, travessias de CDC e troca de posse
acrescentam latência à sequência completa.

## D29 — admissão, reserva e confirmação terminal (P20/P23/P25)

1. O SPI publica a configuração e registra BUSY pelas regras D24. O top
   despacha somente se `MEM_SEL_AES` foi pedido, a concessão AES chegou,
   o PLL aplicado está habilitado e em lock e não há troca de PLL pendente.
   Sem essas condições, consome o pedido localmente e publica um terminal
   ERROR para desfazer BUSY. Assim, START antes de lock ou sem posse não
   espera indefinidamente pela configuração do sistema.
2. Quando a mailbox aceita o snapshot, `operation_q` reserva a posse AES
   e a configuração **aplicada** de PLL. Escritas durante BUSY atualizam
   o banco. A operação usa o snapshot já aceito. O top segura alterações
   na posse e na PLL até fechar a operação.
3. O engine apresenta um status por bloco, com `BUSY=1` durante progresso
   e `DONE=1` no snapshot final de sucesso. O banco consome snapshots em
   `clk` e mantém DONE persistente segundo D24.
4. Após a aceitação local de DONE/ERROR, o rastreador em `sys_clk` espera
   `status_ready` voltar a 1. Isso indica que o ACK do banco retornou à
   origem. O rastreador alterna então um bit próprio que cruza de volta a
   `clk` por dois FF. Só nessa confirmação `operation_q` é liberado.
5. Uma mudança de PLL pendente retira a seleção AES para estacionar a RAM
   no lado externo. O divisor ou enable aplicado só muda quando não há
   reserva e `aes_parked_o=1`. Se MEM_SEL_AES continuar solicitado, o top
   volta a selecioná-lo após o novo lock. `SYSTEM_CONTROL` lê os valores
   solicitados. `PLL_LOCKED` reflete o modelo aplicado, não a confirmação
   de posse nem o estado final de uma escrita ainda pendente.

Se o banco aceitar um novo START depois de publicar DONE e antes de o ACK
completar o percurso, `cfg_valid` conserva o pedido no banco até o fim da
reserva. O top reavalia as condições de admissão quando pode consumir essa
configuração. Durante BUSY, a prioridade de conclusão e a rejeição de
START concorrente continuam as da Semana 5. Os dois lados usam a mesma
estrutura de snapshots: 356 bits de configuração e 12 de status
`{BLOCKS_DONE[8:0], ERROR, DONE, BUSY}`.

## Atividade de comutação e pendências

O engine só habilita a RAM durante pedido de leitura ou escrita. O dado
de escrita fica em zero fora da escrita e o endereço fica em zero fora do
acesso. As palavras são capturadas apenas durante leitura e deslocadas
para escrita apenas quando necessário. A operação reutiliza um único
núcleo e o mesmo datapath de rodada em todos os blocos. O banco permanece
always-on para receber SPI e guardar status. O clock de processamento
pode ser desligado por comando quando o top já tiver encerrado a operação
e estacionado a RAM. Com PLL habilitada, `sys_clk` continua em repouso
operacional entre comandos. Enable automático por ociosidade, células de
clock qualificadas e análise de energia dependem da etapa física.

| Pendência | Questão que permanece para integração e validação |
|---|---|
| P14 | Formato e temporização oficiais do retorno SPI e regras de reads consecutivos |
| P15/P17 | Segmento CFB, feedback e DECRYPT nos modos de fluxo, além da revisão do comportamento CTR aplicado |
| P16 | Uso do contador inicial, incremento e tratamento de overflow |
| P18 | Latência oficial da RAM, saída em escrita e observação pelo lado sem posse |
| P19 | Sinalização de quiescência, confirmação externa da posse e implementação física do handoff |
| P20 | Política de aquisição/relock, relação entre referência e clocks e sequência final de reset |
| P21/P22 | Preparação do SPI após reset, gaps e capacidade de comandos |
| P23 | Cadência de progresso e requisitos de latência do status |
| P24/P25 | Valores oficiais de reset/versionamento, política de erros e prioridade de comandos concorrentes |
| P26 | Procedimento do mestre para recuperar uma operação parcialmente escrita. Palavras já confirmadas sobrevivem ao reset e precisam ser recarregadas para repetir a operação completa |
| P27 | Tecnologia de destino, restrições IO/clock/data, verificação CDC/RDC e MTBF, STA, potência e aceite |

**H:** a interface externa poderá usar uma espera garantida com clocks
ativos se instrutor e verificador especificarem seu limite. Até lá a
transferência de posse é um contrato funcional condicionado à disciplina do
mestre. Os valores nominais da PLL e a síntese genérica, quando aplicável,
não medem frequência máxima, área física ou potência. Os resultados de
execução e comandos de reprodução estão no [relatório da Semana 6](../reports/semana_06.md).
