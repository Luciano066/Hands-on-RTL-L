# Arquitetura — MiniSoC AES

Contrato vigente: [arquitetura v1.1](arquitetura_v1.1.md), revisada em
29/10/2026 após a leitura do Block Guide v1.0.0. Os contratos internos
complementam a v1.1 com detalhes de implementação:

- [Core sequencial e expansão de chave](aes_core_semana_04.md) (Semana 4).
- [Periférico SPI e CDC, D21–D24](spi_semana_05.md) (Semana 5).
- [Integração: RAM, PLL, engine e top, D25–D29](integracao_semana_06.md) (Semana 6).
- [Decisões e supersessão da Semana 2](decisoes_semana_02.md).
- [Perguntas abertas](../spec/pendencias.md).

O RTL implementa a v1.1 com ECB, CBC e CTR: SPI, mailboxes CDC, PLL mock,
engine multibloco, RAM compartilhada e `minisoc_top`. As decisões de
implementação posteriores (D-W08-*, D-CP-*, D-W09-*) estão nos relatórios das
Semanas 8 e 9 e no [plano de correção](../reports/plano_correcao.md).

A [v1.0](arquitetura_v1.0.md), o [diagnóstico antigo](../reports/semana_02_diagnostico.md)
e o [pacote antigo de DV](../reports/semana_02_verificador.md) documentam a
proposta feita antes da especificação. Seus contratos de SPI, mapa e clocks
não valem para a implementação atual; a v1.0 foi preservada como histórico.
