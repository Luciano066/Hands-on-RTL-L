# Verificação formal da Semana 7

Execute na raiz com o toolchain do projeto no PATH. Os scripts usam arquivos
temporários para a elaboração e as partições. Os logs saem em
`reports/review_week07/`. Um contraexemplo de SAT, se houver, sai em
`trace_*.vcd` no mesmo diretório.

```powershell
rtk proxy powershell -NoProfile -ExecutionPolicy Bypass -Command '. ./scripts/activate_tools.ps1; python -B formal/week07/partitions.py; exit $LASTEXITCODE'
rtk proxy powershell -NoProfile -ExecutionPolicy Bypass -Command '. ./scripts/activate_tools.ps1; python -B formal/week07/prepare_system.py; exit $LASTEXITCODE'
rtk proxy powershell -NoProfile -ExecutionPolicy Bypass -Command '. ./scripts/activate_tools.ps1; sby --prefix build/w07_review_properties_new formal/week07/properties.sby; exit $LASTEXITCODE'
```

Use um prefixo novo para repetir o SBY. O `logfile.txt` de cada tarefa e o log
do motor ficam no diretório do job. Nos testes desta revisão, as tarefas
`owner` e `mailbox` usaram PDR com clocks amostrados independentes e
reset comum inicial. As saídas adicionais dos monitores são expostas pelo
Yosys a partir dos módulos originais, sem modificar os arquivos em `rtl/`.

`prepare_system.py` verifica a assinatura dos dois lados, elabora a
comparação da fronteira da PLL e prova a porta RAM por seu modelo de
transição. O código de saída reflete a preparação e a prova da porta RAM.
A equivalência do top permanece `NOT RUN`.

[Escopo e resultados](../../docs/reports/semana_07_review_02.md)
