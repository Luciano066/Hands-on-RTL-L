# Semana 6 — Memória, PLL e integração do MiniSoC AES

27/11/2026. Branch `feat/w06-memory-pll-integration`, base `c4286cfe6efb88a085ec7bb35b05682684cff778`.

O MiniSoC processa ECB, CBC e CTR em uma RAM compartilhada de 4 KiB. O teste
ponta a ponta escreve configuração e consulta status por SPI, carrega blocos
pela interface MEMORY DATA e confere o resultado pela mesma interface. A validação
é funcional. O contrato físico de clocks e o aceite do instrutor continuam pendentes.

## 1. Base e regressão de partida

A branch da Semana 5 estava limpa, com o mesmo HEAD local e remoto em `c4286cf`.
A auditoria usou `git status`, `git branch -a`, `git log --oneline -15` e
`git ls-remote origin refs/heads/feat/w05-spi-control-cdc`. Foram conferidos
README, backlog, Makefile, pendências P14–P27, arquitetura v1.1, contratos das
Semanas 4 e 5, relatórios, RTL e testbenches. A nova branch foi criada da base
após executar `scripts/validate_week05.ps1 -Synthesis`.

As sete suítes da base passaram com 8.655 verificações AES, 24.670 SPI, 514 CDC
e quatro casos XOR. As cinco sínteses genéricas da base também passaram.
O fluxo usa Make 4.4.1, Verilator 5.053 devel (`v5.052-119-g014c9820d`),
Icarus/VVP 14.0 devel (`s20260301-500-g2e81fcccb-dirty`) e Yosys/Slang
0.69+154 (`30d62572e-dirty`) do toolchain portátil.

## 2. Arquitetura e escopo

**R** identifica requisito confirmado, **D** uma decisão provisória testável,
**H** uma hipótese e **P** uma pendência. R nesta etapa inclui a RAM de uma
porta, as quatro frequências nominais, os grupos de portas oficiais, a
organização in-place e o XOR do contador no CTR. A hipótese para integração
física é que o controlador externo consiga cumprir a quiescência de P19 e
continuar fornecendo os clocks necessários ao handoff. O testbench segue esse
contrato e exercita o que ocorre quando um clock deixa de avançar.

```mermaid
flowchart LR
    HOST[Mestre SPI] <-->|40 bits| SPI[Periférico SPI e banco em clk]
    SPI -->|Solicitações| CTRL[Controle always-on]
    CTRL --> PLL[PLL mock]
    PLL -->|sys_clk e lock| AES[Engine em sys_clk]
    SPI <-->|Configuração e status| CDC[Mailboxes]
    CDC <--> AES
    AES --> CORE[Core AES de bloco único]
    CTRL -->|Posse aplicada| OWN[Controlador de ownership]
    AES <--> OWN
    EXT[MEMORY DATA] <-->|mem_clk e palavras de 32 bits| OWN
    OWN <-->|Uma porta| RAM[RAM 1024 × 32]
```

| Decisão D | Comportamento desta entrega | Pendência principal |
|---|---|---|
| D25 | Leitura registrada, saída retida em escrita ou com acesso desabilitado | P18 |
| D26 | Handoff com fechamento confirmado antes de abrir o outro clock | P19 |
| D27 | PLL mock com espera por semente, relock por divisor e drenagem de pulso | P20 |
| D28 | ECB/CBC/CTR, incremento do contador após uso e wrap módulo 2⁶⁴ | P16, P17 |
| D29 | START condicionado à posse/lock; reserva até retorno do ACK terminal | P20, P23, P25 |

O [contrato de integração](../architecture/integracao_semana_06.md) detalha
os domínios, a FSM de ownership e a sequência das portas públicas.

## 3. RAM e transferência de posse

A RAM tem 1.024 palavras de 32 bits, endereços de dez bits e nenhum reset de
conteúdo. Uma leitura habilitada na borda `N` atualiza a saída registrada para
captura pelo consumidor na borda `N+1`. Uma escrita atualiza somente a palavra
endereçada e mantém a saída registrada. O bloco `B` ocupa `4B..4B+3`, da
palavra mais significativa para a menos significativa. O bloco 255 alcança a
última palavra, no endereço 1023.

Em uma troca normal, o controlador pede o fechamento do gate anterior, espera
a mudança numa borda de descida local e sincroniza a confirmação para `clk`.
Só então abre o novo gate, também em borda de descida. Se o clock necessário
parar, a troca aguarda a retomada. Durante o uso pelo AES, a interface externa
fica com a saída zerada e suas escritas não chegam à RAM. Na reconcessão,
é preciso fazer uma leitura habilitada para obter a palavra desejada.

O mestre termina as transações externas antes de pedir a troca e mantém os
clocks necessários ao handoff. `mem_i_wr_en=0` continua sendo leitura. A
interface não informa ao mestre se a concessão está em trânsito, e `MEM_SEL_AES`
lido no SPI é uma solicitação. A implementação física e o protocolo final do
host seguem em P19. O reset global pode interromper um pulso do clock da RAM,
aborta a operação e não apaga nem reverte palavras já escritas. O teste de
reset após a primeira palavra mostra um bloco parcialmente atualizado.

## 4. PLL, reset e CDC

O PLL mock gera clocks pelos divisores `/1`, `/2`, `/4` e `/8` da referência.
Com os parâmetros padrão, a espera é de quatro a onze períodos a partir do
início da aquisição e a primeira espera mede cinco. O LFSR torna a sequência
reproduzível. Uma mudança de divisor invalida a aquisição ou o lock corrente.
Um pulso já alto termina antes da nova configuração. A referência continua
rodando para drenar esse pulso. LOCKED já pode estar baixo durante a drenagem.

Após reset, o banco always-on solicita PLL habilitada em `/1` e memória
externa. O engine recebe reset local assíncrono enquanto o lock está baixo e
liberação em duas bordas de `sys_clk` depois de lock. As duas pontas de cada
mailbox recebem o reset global coordenado. Assim, uma mudança de divisor
reinicializa o engine ocioso sem limpar unilateralmente `req` ou `ack`.

O controle aplica um novo enable/divisor depois de liberar a posse AES da
RAM. Se o host mantiver a solicitação de posse AES, o controlador retorna
a ela após relock. Durante uma operação, o controle conserva clock e posse.
O engine publica progresso após cada bloco e publica DONE ou ERROR na última
transferência. O banco consome o snapshot e a mailbox confirma ao domínio
`sys_clk`. Um toggle adicional confirma ao domínio `clk` que o ACK retornou.
Nesse ponto a operação deixa de reservar clock e posse. A SPI já pode expor
o DONE persistente enquanto a confirmação atravessa o último trecho.

Quando falta lock, posse efetiva ou configuração aplicada, o top consome a
solicitação pendente e devolve ERROR ao banco, encerrando BUSY. Uma nova
escrita START enquanto BUSY não dispara outra operação. Se chegar no mesmo
ciclo do status terminal, a conclusão tem prioridade. O fluxo usa o mock, que
perde lock por comando ou reset. Perda de lock física imprevista durante uma
operação ainda requer política de recuperação (P20).

## 5. Engine, modos e latência

| Estado | Ação e transição |
|---|---|
| `IDLE` | Aceita o snapshot. Valida NUM_BLOCKS com 32 bits e verifica MODE. Em erro publica status sem acesso à RAM |
| `READ_REQUEST` | Apresenta o endereço e habilita a leitura de uma palavra |
| `READ_CAPTURE` | Captura a saída registrada. Após a quarta palavra, o bloco está montado |
| `CORE_START` | Dispara um pulso no core ocioso, com o bloco ajustado pelo modo |
| `CORE_WAIT` | Aguarda DONE local, guarda o resultado e atualiza o encadeamento CBC |
| `WRITE_BACK` | Escreve quatro palavras in-place. Só após a quarta incrementa `BLOCKS_DONE` e prepara o snapshot |
| `REPORT_STATUS` | Mantém status estável se `ready=0`. Avança para o próximo bloco em progresso ou volta ao IDLE em conclusão/erro |

ECB usa o core em cifragem ou decifragem sem encadeamento. CBC começa com o
IV. Na decifragem, guarda o ciphertext lido antes da sobrescrita para usá-lo
como feedback no próximo bloco. CTR cifra `IV XOR {64'b0, counter64}` para
obter o fluxo, em ambos os sentidos. O contador de 64 bits começa no valor
configurado, incrementa após cada bloco e volta a zero após `2⁶⁴−1` sob D28.
PCBC, CFB e OFB retornam erro nesta versão intermediária.

O core de bloco único mantém sua latência de 21 ciclos entre o START local e
o DONE local. O engine levou 36 ciclos por bloco entre aceitação da configuração
e consumo do snapshot terminal sem stalls, incluindo leitura, core e escrita.
Foram medidos 36 ciclos para um bloco e 9.216 para 256, tanto isoladamente
quanto no top até a entrega à mailbox de status. No teste isolado, atrasar
`ready` por três ciclos adicionou três ciclos por snapshot retido. Essas
medições excluem aquisição de lock, concessão de RAM e as transações SPI.

## 6. Execução e evidências

Na raiz do projeto, com a instalação portátil existente:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/validate_week06.ps1 -Synthesis
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/test_week06_mutations.ps1
```

`scripts/run_week06_tests.ps1` executa as cinco suítes novas. A opção
`-Regression` inclui as anteriores e `-Synthesis` inclui a síntese da Semana 6.
Com as ferramentas no PATH, `sh scripts/run_week06_tests.sh` executa as cinco
suítes novas. O script também aceita alvos Make por argumento. Os alvos
individuais são `test-memory`, `test-pll`, `test-ownership`, `test-aes-engine`
e `test-minisoc-top`. `make regression-week05` reproduz as sete suítes da base.

| Suíte da Semana 6 | Resultado observado | Cobertura |
|---|---:|---|
| RAM | 6.411 verificações | 2.048 escritas, todos os endereços, 256 blocos, semente `6d5a56a9` |
| PLL mock | 196 verificações, 45 pulsos | 500, 1.000, 2.000 e 4.000 ps, desabilitação, relock e reset em fases diferentes |
| Ownership | 23 verificações de cenário, 50 pulsos e 282 amostras de exclusividade | Troca nas duas direções, clocks parados, bloqueio do não proprietário e retenção |
| Engine | 39.246 verificações | 13 operações, nove rejeições esperadas, quatro cortes de reset e backpressure |
| Top-level | 3.304 verificações | 341 frames SPI, 12 operações concluídas, três cortes de reset e acesso à RAM pelas portas oficiais |

A regressão completa terminou com **12 suítes aprovadas e zero reprovadas**.
As sete suítes anteriores repetiram as contagens da base. A matriz do top
incluiu ECB/CBC/CTR nos dois sentidos, 1/2/4/255/256 blocos, os quatro divisores,
limites de endereçamento e palavras sentinela. Os testes exercitaram START sem
lock, sem posse e com clock externo parado, modos inválidos/pendentes,
NUM_BLOCKS de 0/257/513, progresso com SCLK parado, START durante BUSY e junto
ao DONE, escritas no banco enquanto BUSY, mudanças deferidas de posse/PLL e
relock com posse AES ainda solicitada. Os cortes de reset no top avaliaram a
busca, a execução no core e a escrita parcial.

As comparações ECB e CBC usam os vetores oficiais de AES-128 do NIST.
Para CTR, `tb/vectors/generate_w06_ctr.ps1` usa a primitiva AES da .NET e
monta a entrada do contador por XOR de bytes, com sequência explícita dos
contadores. O fixture conferido cobre dois pares chave/IV, carry do LO para
o HI e wrap. A simulação lê o fixture pronto, sem depender da geração.
[NIST AES-ECB](https://csrc.nist.gov/CSRC/media/Projects/Cryptographic-Standards-and-Guidelines/documents/examples/AES_ECB.pdf) ·
[NIST AES-CBC](https://csrc.nist.gov/CSRC/media/Projects/Cryptographic-Standards-and-Guidelines/documents/examples/AES_CBC.pdf).

As sete mutações compilaram em cópias sob `build/w06_mutations/` e foram
detectadas na asserção esperada. Os casos foram saída da RAM alterada na
escrita, handoff sem ACK, bypass da PLL sem trava na fase baixa, CTR com
concatenação, feedback CBC incorreto, NUM_BLOCKS truncado e avanço sem `ready`.
Essas falhas são esperadas e ficam fora da contagem das 12 suítes regulares.

## 7. Lint, síntese e correções

Verilator `-Wall` e Icarus `-Wall` passaram no fluxo final. Há uma justificativa
local de `SYNCASYNCNET` no `aes_gate_q` em `minisoc_mem_owner`. O sinal participa
do clock derivado da RAM e sua confirmação volta a `clk` por dois flip-flops.
A exceção de lint se restringe a esse sinal e não substitui a análise de
clocks e CDC da implementação física.

O Yosys/Slang elaborou oito componentes com zero erros e warnings e todos
passaram em `check -assert`. A RAM permaneceu como um único `$mem_v2` com
`memory -nomap`. Ownership terminou com 193 células genéricas e o engine
com 21.997. Os três alvos novos verificam ausência de latches. As cinco
sínteses da base também passaram. O PLL mock usa estado inicial de simulação
e uma trava de fase baixa deliberada. A síntese exclui o PLL e o top completo.

Durante a integração, Icarus exigiu atribuições explícitas para estados enum
em vez de expressões condicionais. Os testes de handshake foram ajustados
para observar valores nas bordas apropriadas, sem depender da ordem de
atualização NBA. Para alinhar a colisão entre START e DONE, o TB manteve CS
baixo após o 40º bit e encerrou o frame na janela calculada do snapshot
terminal, confirmada por uma asserção na entrada do banco.

Os logs ficam em `build/w06_versions.log`, `build/w06_regression.log`,
`build/w06_synthesis.log`, `build/{memory,ownership,aes_engine}_synth.log`
e `build/w06_mutations/`.

## 8. Arquivos e critérios de conclusão

| Grupo | Arquivos |
|---|---|
| RTL novo | `rtl/minisoc_mem/minisoc_memory.sv`, `rtl/minisoc_mem/minisoc_mem_owner.sv`, `rtl/minisoc_pll/minisoc_pll_mock.sv`, `rtl/minisoc_aes/minisoc_aes_top.sv`, `rtl/minisoc_top.sv` |
| Bancadas novas | `tb/minisoc_memory_tb.sv`, `tb/minisoc_mem_owner_tb.sv`, `tb/minisoc_pll_mock_tb.sv`, `tb/minisoc_aes_top_tb.sv`, `tb/minisoc_top_tb.sv` |
| Oráculo | `tb/vectors/w06_aes_ctr.mem`, `tb/vectors/generate_w06_ctr.ps1` |
| Fluxo | `Makefile`, `scripts/run_week06_tests.ps1`, `scripts/run_week06_tests.sh`, `scripts/validate_week06.ps1`, `scripts/test_week06_mutations.ps1`, `scripts/synth_{memory,ownership,aes_engine}.ys` |
| Documentação | `README.md`, `BACKLOG.md`, `docs/spec/pendencias.md`, `docs/architecture/integracao_semana_06.md`, `docs/reports/semana_06.md`, `docs/reports/semana_06_defesa.md` |

| Critério | Situação |
|---|---|
| RAM, PLL mock, reset e inicialização | Demonstrados nos testes isolados e no top |
| Ownership exclusivo | Demonstrado sob D26, com handoff dependente dos clocks e da quiescência externa |
| Engine e os três modos nos dois sentidos | Demonstrados em testes isolados e ponta a ponta |
| CDC com engine real, progresso e conclusão | Demonstrados em simulação, com ACK terminal e retenção de configuração |
| Portas oficiais e integração | Demonstradas por transações SPI e MEMORY DATA |
| Regressão, lint e síntese aplicável | 12 suítes PASS, uma exceção localizada de lint, oito sínteses PASS |
| Documentação e organização | Relatório, contrato, [defesa oral](semana_06_defesa.md) e commits por componente |
| Critérios físicos e aceite do instrutor | Pendentes |

## 9. Atividade e próximos passos

O engine reutiliza um único core iterativo. A RAM usa enable por acesso no
lado AES. O engine mantém configuração e estado durante esperas, desabilita
o acesso à RAM fora de leitura/escrita e dirige zero nas saídas de endereço
e dado quando estão ociosas. A PLL pode parar por comando depois do ACK de
conclusão e da liberação da posse. Uma política de desligamento automático
em idle ou clock gating físico depende de especificação e medição.

Para a entrega prevista de RTL v1.0 em 04/12, os pontos de revisão prioritários
são o contrato do mestre SPI, a temporização do handoff da RAM, a sequência de
lock/relock, a observação do progresso, o overflow de CTR, o reset em escrita
parcial e a definição de alvos de verificação física. P14–P27 continuam
registradas em [pendências](../spec/pendencias.md). PCBC, CFB e OFB pertencem à
etapa posterior.
