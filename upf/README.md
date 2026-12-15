# Intenção de potência

Não há UPF: o MiniSoC tem um único domínio de alimentação, sem power
gating, isolamento ou retenção. O clock da RAM passa por um gate de clock
por dono (célula ICG da biblioteca na síntese). A potência atual é a
estimativa do Design Compiler com atividade padrão; veja
[syn/README.md](../syn/README.md).
