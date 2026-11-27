# Defesa técnica da Semana 6 — MiniSoC AES

O exercício desta semana é acompanhar um bloco da RAM até o núcleo AES e
de volta à mesma posição. Para demonstrar, carregue dois blocos CBC pelos
pinos de memória, programe chave e IV por SPI, transfira a posse da RAM e
envie START. Consulte o status até DONE, devolva a posse e confira as oito
palavras de saída. O segundo bloco é o melhor ponto para explicar por que
o encadeamento importa.

Para preparar a demonstração, execute o roteiro de validação na raiz do projeto.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/validate_week06.ps1 -Synthesis
```

Os diagramas, os estados e as decisões provisórias estão no
[contrato de integração](../architecture/integracao_semana_06.md).
As contagens, latências observadas e condições de reprodução estão no
[relatório da Semana 6](semana_06.md).

## Caminho dos dados

### 1. O que muda da Semana 5 para a Semana 6?

O SPI passa a controlar um sistema que processa dados. O mestre externo
carrega palavras pela interface MEMORY DATA. O engine usa a
configuração recebida por SPI, processa a região da RAM com a primitiva AES
da Semana 4 e devolve progresso e conclusão ao banco de registradores.

### 2. Por que separar SPI e porta de memória?

O SPI transporta chave, IV, contador, número de blocos, START e status.
A memória transporta plaintext e ciphertext. Essa separação permite que
um SCLK parado entre consultas conviva com a operação no domínio
`sys_clk`. Os dois meios conservam suas interfaces da arquitetura.

### 3. Quanto cabe na RAM? Onde fica o último bloco?

São 1.024 palavras de 32 bits, ou 4.096 bytes. Cada bloco AES ocupa quatro
palavras, então cabem 256 blocos. O bloco 255 ocupa os endereços 1.020 a
1.023. O endereço usa dez bits e a contagem de blocos concluídos usa nove
bits para representar 256.

### 4. Como um bloco é montado a partir das quatro palavras?

Para o bloco B, o endereço `4*B` contém os bits `[127:96]`. Os endereços
seguintes contêm `[95:64]`, `[63:32]` e `[31:0]`. Se o bloco começar com
`6bc1bee2`, essa é a primeira palavra escrita, observável pela porta de
memória. O engine desloca 32 bits e incorpora cada palavra recebida.

### 5. O que significa RAM single-port na prática?

Uma única porta recebe um endereço, um dado de escrita e um comando em
cada borda ativa. Mesmo com duas origens de tráfego, cada acesso vem de
um único proprietário. A segunda origem aguarda a transferência de posse.

### 6. Quando um dado lido fica disponível?

Pela decisão provisória D25, o endereço de leitura é amostrado na borda N.
A RAM atualiza sua saída registrada após essa borda. No engine, o estado
`READ_CAPTURE` usa o valor na borda N+1. Se a porta estiver desabilitada
ou fizer uma escrita, a saída de leitura retém o valor anterior.

### 7. O que acontece com a RAM durante reset?

O reset interrompe o controle e bloqueia acessos. A RAM conserva as
palavras que já foram escritas. O conteúdo anterior à primeira escrita
é indefinido e o mestre deve inicializar a região que pretende processar.
O testbench integrado confere a retenção pelos pinos de memória.

### 8. Por que a saída externa pode indicar zero enquanto o AES tem a posse?

É o valor que o seletor devolve ao lado externo quando sua passagem de
clock está fechada. Serve para separar o tráfego das duas origens no
modelo funcional. A leitura válida deve ocorrer depois da devolução da
RAM e de uma nova borda em `mem_clk`. O comportamento final ainda é P18.

## Clocks, reset e posse

### 9. Qual é a função da PLL mock?

Ela gera `sys_clk` a partir da referência de `clk`. Os códigos de
`PLL_DIV_SEL` 00, 01, 10 e 11 representam divisores 1, 2, 4 e 8.
Com referência de 500 ps, os períodos medidos no testbench são 500,
1.000, 2.000 e 4.000 ps.

### 10. O que LOCKED representa no modelo?

Depois de habilitada, a PLL passa por um intervalo de aquisição em que
LOCKED fica em zero e a saída fica bloqueada. Com a semente padrão,
o primeiro lock ocorre cinco períodos de referência após iniciar a
aquisição. D27 usa uma espera de quatro a onze períodos no modelo.

### 11. Por que usar uma semente para a espera de lock?

O LFSR varia a espera de uma aquisição para outra. Uma semente conhecida
faz a sequência se repetir a partir do reset global, o que permite
reproduzir testes de desabilitação, mudança de divisor e reset antes de
LOCKED.

### 12. Como o mock evita cortar um pulso na metade?

No divisor 1, a habilitação acompanha o pedido apenas enquanto a referência
está baixa. Nos divisores 2, 4 e 8, cada subida já carrega o número de
períodos de referência que manterá o pulso alto. Se houver desabilitação,
reset ou relock, um pulso em andamento termina com a largura prevista.
Encerrá-lo requer que a referência continue rodando.

### 13. O que acontece se mudar o divisor com a PLL habilitada?

LOCKED cai na descida de referência que detecta a mudança. O pulso
anterior, se estiver alto, termina. O novo divisor passa por outra
aquisição antes de liberar o clock. No top, a alteração aplicada também
espera o fechamento da passagem do AES para a RAM.

### 14. Em que ordem o AES sai do reset?

O reset global reinicia os controladores. O banco em `clk` inicializa
com a PLL solicitada em divisor 1. Após LOCKED, `sys_clk` começa a rodar
e o sincronizador local libera o engine depois de duas subidas. A asserção
de reset pode manter o engine parado mesmo sem uma borda de `sys_clk`.

### 15. O que distingue uma solicitação de uma posse efetiva?

`MEM_SEL_AES` é o pedido gravado pelo mestre. A concessão efetiva depende
de o controlador fechar a passagem anterior, receber a confirmação em
`clk`, abrir a passagem nova e receber a confirmação desse segundo passo.
Entre pedido e concessão, o START pode ser recusado com ERROR.

### 16. Como o controlador impede que os dois clocks cheguem juntos à RAM?

Cada pedido de abertura cruza dois flip-flops no domínio de destino.
Durante a troca normal, a passagem muda na descida do próprio clock.
O controlador aguarda a confirmação de fechamento antes de abrir o lado
oposto. Isso deixa um intervalo em que ambas as passagens estão fechadas.
No reset global, as duas são fechadas imediatamente e os acessos bloqueados.

### 17. Como saber se o mestre externo está ocioso?

A interface pública não tem `idle` nem `ready`. `mem_i_wr_en=0`
seleciona uma leitura, portanto esse nível sozinho não serve como
confirmação de ociosidade. Sob D26, o mestre encerra suas transações antes
de solicitar a posse do AES, mantém as escritas desativadas e continua
fornecendo `mem_clk` durante o handoff. P19 deve fechar esse contrato.

### 18. O que ocorre se `mem_clk` parar no meio da troca?

O lado externo só pode confirmar o fechamento depois das bordas
necessárias no próprio domínio. O controlador aguarda, o AES continua
sem concessão, e um START nesse intervalo produz ERROR. Quando o clock
externo volta, a troca pode progredir e um novo START pode ser aceito.

### 19. O host pode tomar a RAM de volta enquanto o engine escreve?

O banco registra a solicitação, mas o top mantém a concessão do AES
durante a operação. O teste longo escreve uma solicitação de devolução
e tenta escrever um valor externo na RAM enquanto BUSY. A conferência
posterior pelos pinos verifica que nenhuma palavra processada foi
substituída pela tentativa.

## Engine e modos

### 20. O que o engine reaproveita da Semana 4?

Ele usa `minisoc_aes_core` como primitiva de bloco único, com as rodadas
iterativas e a expansão de chaves já verificadas. O engine agrega a
montagem dos blocos, a transformação de modo, as escritas na RAM e a
publicação de status. A primitiva mantém sua latência local de 21 ciclos.

### 21. Quais estados o engine percorre?

| Estado | Ação observável |
|---|---|
| `IDLE` | Valida e captura um snapshot quando a interface pode aceitá-lo |
| `READ_REQUEST` | Aplica o endereço e solicita uma leitura |
| `READ_CAPTURE` | Captura a palavra e seleciona a próxima ou segue para o AES |
| `CORE_START` | Dispara o núcleo uma vez, quando ele está livre |
| `CORE_WAIT` | Aguarda DONE local e monta o resultado do modo |
| `WRITE_BACK` | Escreve uma palavra por borda nos endereços originais |
| `REPORT_STATUS` | Retém o progresso ou a conclusão até o handshake |

### 22. Quando `BLOCKS_DONE` aumenta?

O incremento ocorre na quarta escrita, quando `word_q` vale 3.
Um resultado pronto no núcleo ainda não está de volta à RAM. Por isso
os estados de leitura e cálculo deixam a contagem inalterada.

### 23. Por que validar `NUM_BLOCKS` antes de reduzir sua largura?

`NUM_BLOCKS=513` se transforma em 1 quando truncado para nove bits.
Testar a faixa 1 a 256 sobre os 32 bits originais evita aceitar essa
configuração por engano. O total válido só é reduzido depois da checagem.

### 24. Como ECB funciona neste engine?

O bloco vai direto ao núcleo, com o sentido selecionado por DECRYPT.
O resultado ocupa o mesmo endereço de origem. Como cada bloco é
independente, o testbench pode repetir quatro vetores conhecidos para
conferir as posições de uma operação de 255 ou 256 blocos.

### 25. Como CBC cifra o primeiro e o segundo bloco?

O primeiro plaintext entra em XOR com o IV antes do AES encrypt.
O ciphertext obtido passa a ser o estado de encadeamento Q.
No segundo bloco, o XOR do plaintext é com esse ciphertext, o que
permite que um teste de dois blocos detecte erros de atualização de Q.

### 26. Por que CBC decrypt guarda o ciphertext antes da escrita?

Para decifrar, o AES inverse recebe o ciphertext atual. Sua saída entra
em XOR com Q para produzir plaintext. Quando a RAM é sobrescrita pelo
plaintext, o ciphertext original continua necessário para Q no bloco
seguinte. O engine o mantém em `input_block_q` antes de atualizar a RAM.

### 27. Como CTR gera o fluxo de chaves?

`counter_block = IV XOR {64'b0, counter64}`. O AES encrypt cifra esse
bloco e o engine realiza XOR da saída com os dados de entrada. A
cifragem e a decifragem usam a mesma primitiva forward, pois aplicar o
mesmo XOR duas vezes recupera a entrada.

### 28. Quando o contador muda, e o que ocorre no overflow?

Em D28, o primeiro bloco usa o contador inicial. O incremento de 64 bits
ocorre após a quarta escrita de cada bloco. Ele propaga carry entre LO e
HI e segue módulo `2^64`. Começar em `fffffffffffffffe` exercita os
valores final, zero e seguinte em uma mesma operação de quatro blocos.
Instante e overflow seguem provisórios em P16.

### 29. Como o teste CTR se distingue do teste ECB/CBC?

ECB e CBC usam vetores conhecidos do NIST. Para CTR, o arquivo de vetores
é gerado por PowerShell com a primitiva AES do .NET em ECB sobre a
entrada `IV XOR {64'b0, counter64}`, seguida do XOR com o plaintext
no gerador. Assim o esperado vem de uma implementação independente
com a construção específica do projeto.

### 30. Como os modos ainda pendentes aparecem para o mestre?

Nesta versão, o engine aceita ECB, CBC e CTR. PCBC, CFB e OFB retornam
ERROR, assim como os códigos reservados rejeitados pelo banco. Nenhum
acesso de dados precisa ocorrer para essa rejeição. O comportamento de
CFB e OFB/CTR relevante às próximas etapas está em P15 a P17.

### 31. Qual latência devo citar na defesa?

Diga primeiro quais bordas a medição usa. Os 21 ciclos da primitiva vão
do START local à produção do resultado. O testbench integrado mede
outra janela, da aceitação da configuração pelo engine até o envio do
status terminal à mailbox. Ela inclui acesso à RAM, controle e espera de
status. A leitura de DONE pelo mestre acrescenta a passagem pelo CDC e
o tempo do polling SPI. Consulte os valores medidos no relatório.

## SPI, CDC e encerramento

### 32. Que protocolo SPI o testbench integrado usa?

Mode 0, com 40 bits e bit mais significativo primeiro. O mestre escreve
em um frame e lê com uma solicitação seguida do NOP. O retorno D22 tem
oito zeros seguidos por 32 bits de dados. Após reset, o mestre prepara o
receptor com bordas de SCLK e CS alto. Formato, preparação e detalhes de
espaçamento continuam em P14, P21 e P22.

### 33. O que há no snapshot de configuração?

Em 356 bits, da parte mais alta para a mais baixa, há KEY (128), IV
(128), COUNTER (64), NUM_BLOCKS (32), MODE (3) e DECRYPT (1).
O banco prepara a configuração em `clk` e a mailbox a entrega em
`sys_clk`. Depois da captura, escrever outra chave afeta a operação
seguinte.

### 34. Por que não sincronizar cada bit do snapshot separadamente?

Bits distintos poderiam ser observados em ciclos diferentes. No
handshake adotado, a origem congela o vetor na borda em que muda o
pedido e o mantém até a confirmação. O destino sincroniza o pedido,
espera um ciclo de guarda, captura o conjunto e confirma quando consome.
No circuito físico, atraso e skew do barramento ainda exigem restrições.

### 35. O que inclui o snapshot de status?

São nove bits de `BLOCKS_DONE` e três flags. Da parte alta para a baixa
o vetor é `{BLOCKS_DONE, ERROR, DONE, BUSY}`. O engine publica progresso
após escrever o bloco e mantém o vetor estável enquanto a interface de
status estiver sem `ready`. O DONE visto por SPI fica retido no banco.

### 36. Por que esperar o ACK terminal antes de desabilitar a PLL?

O banco pode já ter consumido DONE enquanto a confirmação ainda está
voltando ao domínio `sys_clk`. Parar esse clock de imediato pode
interromper a volta do ACK. O top espera a mailbox voltar a READY no
lado AES e sincroniza um toggle de confirmação em `clk`. Só então
libera a reserva da operação.

### 37. Por que o engine e a mailbox têm resets diferentes?

O reset local do engine depende de LOCKED. Assim o engine ocioso volta ao
estado inicial durante relock. Os toggles da mailbox dependem do reset
global nas duas pontas. Zerar apenas um toggle localmente poderia
parecer uma nova solicitação do outro lado ou apagar a confirmação
de uma transação já consumida.

### 38. Qual é a política se START chegar cedo ou durante BUSY?

Sem lock, concessão efetiva ou divisor aplicado, o top consome o pedido
sem enviá-lo ao engine e devolve ERROR para limpar BUSY. Durante BUSY,
o próprio banco recusa outro START. A política de concorrência é
provisória e está descrita em D29 e P25.

### 39. O que muda se o host escrever SYSTEM_CONTROL durante BUSY?

O valor pedido fica legível no banco. O valor aplicado e a posse efetiva
ficam reservados até a confirmação terminal. Depois, o top fecha a
passagem do AES antes de alterar o clock. Essa ordem evita entregar o
comando final da RAM à origem errada e mantém o clock da mailbox até
seu ACK.

### 40. O reset desfaz um bloco escrito em parte?

O reset preserva as escritas concluídas. Se chegar após a primeira
escrita, a primeira palavra pode conter o resultado enquanto as outras
três ainda contêm a entrada. O testbench injeta reset nessa janela e lê
o bloco pelos pinos.
Também injeta reset durante leitura e cálculo para verificar status limpo
e retenção das palavras que ainda não sofreram escrita. Esse caso é P26.

## Evidência e próximos passos

### 41. Como o testbench integrado comprova o fluxo ponta a ponta?

O estímulo serializa comandos nos pinos SPI, carrega e relê os dados
pela interface MEMORY DATA e compara cada palavra com um vetor esperado.
Observações de sinais internos marcam o corte preciso de reset e a
janela de latência. O conteúdo da RAM sempre é conferido pela porta
pública. Há watchdog para detectar um handshake que deixou de progredir.

### 42. Como provar que o verificador detecta uma falha?

Um exemplo é substituir a passagem de clock sensível à fase baixa
por um enable combinacional em uma cópia do PLL mock. A versão compila,
mas, ao desabilitar durante um pulso alto, o verificador acusa a largura
truncada. A simulação do RTL de entrega verifica a largura de todos os
pulsos da campanha.

### 43. O que foi feito para reduzir atividade?

Um único núcleo iterativo atende todos os blocos. O engine aciona a
porta da RAM apenas nos estados de leitura e escrita, e o controle
atualiza os registros de dados conforme a fase. A passagem de clock da
origem sem posse fica fechada no modelo de ownership. Economia física
de potência depende da biblioteca, da atividade real e de análise após
implementação.

### 44. O que falta antes de chamar a integração de definitiva?

P14 a P27 continuam no registro de pendências. Os pontos com impacto
direto nesta entrega incluem temporização do SPI, política do contador,
contrato de leitura e ociosidade externa, células de clock, relock,
status, concorrência e recuperação após reset. Lint e síntese genérica
ajudam a checar o RTL. Fechamento a 2 GHz, STA, CDC/RDC, MTBF, potência e
aprovação pelo instrutor requerem evidência própria.
[Lista de pendências](../spec/pendencias.md).
