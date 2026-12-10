# Baseline genérico — síntese integrada

Base RTL `6b39d70`, Yosys 0.69+154 com Slang. Relatório completo em
[synthesis.log](synthesis.log), netlist em [minisoc_generic.v](minisoc_generic.v)
e representação [minisoc_generic.il](minisoc_generic.il). O PLL foi
substituído somente na síntese por uma caixa-preta com a mesma interface.

| Métrica | Resultado |
|---|---:|
| Células RTL genéricas | 887 |
| `$adff` / `$adffe` | 38 / 63 células vetoriais |
| `$mem_v2` | 38 objetos de memória |
| `$mux` / `$pmux` / `$bmux` / `$bwmux` | 205 / 12 / 1 / 1 |
| `$xor` | 199 |
| Instâncias de PLL em caixa-preta | 1 |
| Área física, lógica, memória e PLL em µm² | Indisponível |
| Atraso, slack, WNS, TNS, fmax e dez caminhos críticos | Indisponíveis |
| Potência dinâmica e estática | Indisponíveis |

O relatório coarse é coletado antes de `memory_map`, `techmap` e ABC. A contagem inclui
operações e registradores vetoriais, além de memórias usadas pelas tabelas
AES e pelo banco de chaves. Não é contagem de portas ou de flip-flops de um
bit. O Verilog exportado passa depois por `techmap`, preservando memórias, e
foi elaborado pelo Icarus com o stub da PLL. A RAM não possui área atribuída. O check verificou zero problemas
e a seleção não encontrou latches inferidos no circuito incluído.

Não foram realizadas STA, mapeamento físico, extração de fanout ou análise
de potência. Falta biblioteca Liberty caracterizada para os corners, modelo
de PLL, macro SRAM e seus modelos, restrições externas e ferramentas de STA
e potência compatíveis. O SDC é um template para revisão, não uma evidência
de cobertura de timing. O PLL e o circuito de seleção de clock precisam de
implementação e caracterização específicas para a tecnologia escolhida.
