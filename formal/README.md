# Verificação formal

A verificação formal de equivalência (RTL × netlist) roda no Formality, com
os scripts em `syn/`: veja [syn/README.md](../syn/README.md#equivalência-formality)
e o relatório da Semana 9.

As propriedades do RTL ficam como asserções SystemVerilog nos próprios
módulos e são checadas na simulação (VCS). Não há prova formal de
propriedades com ferramenta de model checking.
