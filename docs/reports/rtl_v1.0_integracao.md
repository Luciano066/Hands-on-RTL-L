# RTL v1.0 — integração do top-level, modelo de programação, CDC e lint

Este relatório fecha a entrega do RTL v1.0: top-level integrado, teste de
ponta a ponta pelo modelo de programação, análise de CDC e lint. O trabalho
de integração está descrito no [relatório da Semana 6](semana_06.md); aqui
ficam as evidências organizadas pelo critério de aceite.

| Critério | Evidência | Situação |
|---|---|---|
| Interfaces de topo idênticas às do Block Guide | Tabela de portas abaixo | Atendido |
| Fluxo memória → configuração → PLL → START → DONE → leitura | `programming_model_case` em `tb/minisoc_top_tb.sv` | Atendido: PASS no VCS |
| Nenhuma violação de CDC sem justificativa | Inventário de cruzamentos abaixo | Atendido |
| Lint | Verilator e Icarus `-Wall`, uma exceção justificada | Atendido |
| Baseline das fases seguintes | Tag `rtl-v1.0` | Pendente de criação |

## 1. Interfaces de topo

O `minisoc_top` expõe só os quatro grupos da seção 3, com os mesmos nomes,
direções e larguras:

| Grupo | Porta | Dir. | Largura |
|---|---|---|---|
| CLK | `clk` | entrada | 1 |
| RESET | `rst_n` | entrada | 1 |
| SPI | `spi_sclk`, `spi_cs_n`, `spi_mosi` | entrada | 1 cada |
| SPI | `spi_miso` | saída | 1 |
| MEMORY DATA | `mem_clk`, `mem_i_wr_en` | entrada | 1 cada |
| MEMORY DATA | `mem_i_data` | entrada | 32 |
| MEMORY DATA | `mem_i_addr` | entrada | 10 |
| MEMORY DATA | `mem_o_data` | saída | 32 |

Os quatro blocos funcionais (SPI, PLL mock, engine AES e memória) ficam
dentro do top, junto com o controle always-on (`minisoc_ctrl`), as mailboxes
de CDC e o controlador de posse da RAM.

## 2. Sequência de reset

O `rst_n` entra em sincronizadores de reset (`minisoc_reset_sync`), com
asserção assíncrona e liberação após duas bordas do clock local, em cada
domínio: `clk`, `spi_sclk`, `mem_clk` e `sys_clk`. O reset do engine é
`rst_n && pll_locked`: o domínio do sistema fica em reset enquanto o PLL não
trava e só é liberado duas bordas de `sys_clk` depois do lock. Um domínio com
clock parado permanece em reset. A memória não é apagada pelo reset global.

## 3. Teste de ponta a ponta pelo modelo de programação

A tarefa `programming_model_case` executa os 14 passos da seção 9 na ordem
do Block Guide. Ela roda logo após o reset, antes dos demais casos, com
CBC de 4 blocos, chave e IV dos exemplos NIST e `sys_clk` em /2. Cada passo
imprime uma linha `MODELO PASSO nn` no log da simulação.

| Passo | Ação no testbench | Checagem |
|---|---|---|
| 1 | `SYSTEM_CONTROL` com `MEM_SEL_AES=0` e PLL desligada | `PLL_LOCKED=0` |
| 2 | 4 blocos de plaintext e uma sentinela pela MEMORY DATA | — |
| 3 | `KEY0..KEY3` (registradores 0 a 3) | — |
| 4 | `IV0..IV3` (registradores 4 a 7) | — |
| 5 | `COUNTER_HI/COUNTER_LO` (registradores 8 e 9) | — |
| 6 | `NUM_BLOCKS=4` (registrador 10) | — |
| 7 | `AES_CONTROL` com MODE=CBC, DECRYPT=0 e START=0 | Leitura de volta; `AES_STATUS` sem BUSY, DONE ou ERROR |
| 8 | `PLL_DIV_SEL=/2` e `PLL_ENABLE=1` | — |
| 9 | Leitura de `SYSTEM_STATUS` até `PLL_LOCKED=1` | Falha se não travar em 8 leituras |
| 10 | `MEM_SEL_AES=1` | — |
| 11 | `START=1` em `AES_CONTROL` | — |
| 12 | Leitura de `AES_STATUS` até DONE | `ERROR=0`, BUSY enquanto não termina, progresso monotônico, contagem final igual a 4 |
| 13 | `MEM_SEL_AES=0` | — |
| 14 | Leitura dos 4 blocos pela MEMORY DATA | Ciphertext igual ao CBC do NIST e sentinela intacta |

Os demais casos do mesmo testbench repetem o fluxo para ECB, CBC e CTR,
cifrando e decifrando, de 1 a 256 blocos e com todos os divisores. Esses
casos programam o PLL antes da configuração e escrevem MODE, DECRYPT e START
numa única escrita; o caso acima existe para seguir a ordem literal da
seção 9. O teste também cobre os caminhos de erro: START sem posse, sem
lock, com `NUM_BLOCKS` inválido e com modos não implementados ou reservados.

## 4. Análise de CDC

São quatro domínios de clock: `clk` (2 GHz, always-on), `sys_clk` (saída do
PLL, /1 a /8), `spi_sclk` (até 25 MHz) e `mem_clk` (até 200 MHz). Todo
cruzamento usa um dos padrões abaixo; nenhum dado de vários bits é
sincronizado bit a bit.

| Cruzamento | Sinal | Mecanismo | Justificativa |
|---|---|---|---|
| `spi_sclk` → `clk` | Frame recebido de 40 bits | Toggle req/ack com dois flops (`minisoc_spi_rx`) | O frame fica parado em `hold_q` até o ACK voltar; só o toggle cruza |
| `spi_sclk` → `clk` | `spi_cs_n`, overrun | Dois flops cada | Sinais de um bit, níveis estáveis |
| `clk` → `spi_sclk` | Resposta de leitura | Evento sincronizado em três flops (`response_sync_q`) | Dado de resposta fica parado até o mestre ler; o evento sobrevive a SCLK parado |
| `clk` → `sys_clk` | Configuração de 356 bits | Mailbox req/ack (`config_box`) | Dado congelado até o destino consumir e confirmar |
| `sys_clk` → `clk` | Status de 12 bits | Mailbox req/ack (`status_box`) | Mesmo padrão; DONE e ERROR ficam presos no banco |
| `clk` → `mem_clk` | Pedido de posse da RAM | Dois flops (`mem_req_sync_q`) | Handshake de quatro fases |
| `mem_clk` → `clk` | Confirmação de posse | Dois flops (`mem_ack_sync_q`) | Idem |
| `clk` → `sys_clk` | Pedido de posse pelo AES | Dois flops (`aes_req_sync_q`) | Idem |
| `sys_clk` → `clk` | Confirmação de posse pelo AES | Dois flops (`aes_ack_sync_q`) | Idem |
| `mem_clk` × `sys_clk` | Clock da RAM | Gates `mem_gate_q` e `aes_gate_q`, cada um no domínio do seu clock | Um clock só é liberado depois que o outro confirmou o desligamento; o host fica parado durante a troca |
| PLL → `clk` | `locked` | Gerado pelo mock na borda de descida de `clk` | Síncrono ao domínio de controle por construção |
| `rst_n` → todos | Reset | `minisoc_reset_sync` em cada domínio | Asserção assíncrona, liberação síncrona |

Os sincronizadores levam o atributo `ASYNC_REG`. No SDC da Semana 8, os
domínios são declarados como grupos assíncronos e cada cruzamento ganha um
limite de um período do destino. A pior folga medida no PrimeTime é
+0,303 ns, de `spi_sclk` para `clk` (detalhes no
[relatório da Semana 8](semana_08.md)).

Limitações conhecidas, registradas nas pendências:

- **Troca de dono da RAM (P19):** a troca é funcional e verificada em
  simulação, mas a célula de mux de clock da tecnologia ainda precisa ser
  escolhida. A análise estática cobre cada dono como um modo fixo.
- **Perda de lock inesperada (P20):** o mock só perde o lock por comando ou
  reset; a política para perda física durante uma operação está aberta.
- **Contrato do mestre SPI:** CS alto por pelo menos 12 ciclos de `clk`
  entre frames, para o frame cruzar antes do próximo.

## 5. Lint

O Verilator `-Wall` e o Icarus `-Wall` passaram sobre o RTL completo. A
única exceção é `SYNCASYNCNET` em `aes_gate_q`, no `minisoc_mem_owner`: o
sinal participa do clock derivado da RAM, e sua confirmação volta a `clk`
por dois flops. A supressão vale só para esse sinal. Na síntese da
Semana 8, o `check_design` do Design Compiler terminou sem erros, com 16
avisos LINT-28 (porta sem conexão em hierarquia preservada) e 12 LINT-60
(bits de status sem uso no `ctrl`), todos classificados no relatório da
Semana 8.

O lint do VCS (`+lint=all`) sobre o `minisoc_top` gerou 211 avisos e
nenhum erro:

| Aviso | Qtd. | Origem | Classificação |
|---|---|---|---|
| `WMIA-L`: largura diferente na atribuição | 164 | Constantes sem largura em resets e atribuições (`x <= 0`, `x <= 1`), que o Verilog trata como inteiros de 32 bits | Inofensivo: a constante é estendida ou truncada sem perda de valor |
| `SVA-DIU`: `disable iff` usado | 18 | Asserções desligadas durante o reset | Informativo; asserções ficam fora da síntese |
| `SVA-CE`: expressão complexa em asserção | 18 | Asserções com expressões compostas | Informativo; mesma origem |
| `FIAAS`: função em `always @*` | 9 | Funções puras do pacote AES (S-box, xtime, MixColumns) | Intencional; sintetizam como lógica combinacional |
| `ULCO`: comparação de larguras diferentes | 2 | `addr == i` em `minisoc_spi.sv` (linhas 110 e 154): endereço de 6 bits contra o índice inteiro do laço | Inofensivo: o índice vai de 0 a 15 e cabe em 6 bits |

Os `WMIA-L` foram conferidos nas linhas mais frequentes: mailboxes, SPI,
receptor SPI, controle, sincronizador de reset e PLL mock. Todos são
constantes sem largura. A correção seria trocar `0` por `'0` ou por
constantes com largura; não foi aplicada para não alterar o RTL v1.0, e fica
como limpeza opcional.

Para gerar o log de lint com o VCS no servidor:

```bash
mkdir -p build/lint && cd build/lint
vcs -full64 -sverilog +lint=all -top minisoc_top \
    $(cd ../.. && make --no-print-directory list-minisoc-rtl | sed 's|^|../../|') \
    > lint_vcs.log 2>&1
grep 'Lint-\[' lint_vcs.log | sort | uniq -c | sort -rn
```

## 6. Como reproduzir

```bash
source /Tools/synopsys-scripts/snps.sh
bash scripts/run_vcs.sh top
grep 'MODELO' build/vcs/run.*/test-minisoc-top/simulation.log
```

O esperado são as 14 linhas `MODELO PASSO`, a linha
`MODELO DE PROGRAMACAO PASS` e, no fim, `MINISOC TOP TEST PASS`.

Resultado no VCS: os 14 passos e `MODELO DE PROGRAMACAO PASS` aparecem no
log, e a suíte termina com `MINISOC TOP TEST PASS: 3384 checks, 394 SPI
frames, 13 completed operations, 3 phase resets`.
