# Cenários de temporização da Semana 7

Carregue uma netlist mapeada e a Liberty correspondente antes de ler o SDC.
Abra uma sessão de STA por combinação de `PLL_DIV` (1, 2, 4 ou 8) e
`RAM_OWNER` (`MEM` ou `AES`).

| Variável Tcl | Objeto no projeto mapeado |
| --- | --- |
| `PLL_CLK_PIN` | Pino de saída do clock gerado pela PLL |
| `RAM_CLK_PIN` | Pino de saída do mux de clocks, a montante da RAM |
| `MEM_GATE_PIN` | Pino que habilita a passagem de MEM para a RAM |
| `AES_GATE_PIN` | Pino que habilita a passagem de AES para a RAM |

Use nomes completos, com enables ativos em alto. O candidato pressupõe dois
pinos independentes de habilitação. Se a tecnologia usar mux de seleção única
ou polaridade diferente, revise os casos de análise conforme a célula escolhida.
Confirme os arcos de clock ativos e os endpoints nos dois cenários. A relação
de fase é nominal em lock. Os atrasos de I/O e as margens de clock precisam
dos dados da interface e da tecnologia.

O comando abaixo exercita o candidato em Tcl com objetos simulados.

```powershell
rtk proxy python -B constraints/review_week07/check_candidate.py
```

[Relatório da Etapa 2](../../docs/reports/semana_07_review_02.md)
