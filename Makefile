# Requer GNU Make e um shell POSIX (Linux ou ambiente OSS CAD Suite).
SHELL := sh
.DEFAULT_GOAL := smoke

VERILATOR ?= verilator
IVERILOG ?= iverilog
VVP ?= vvp
YOSYS ?= yosys
RTL := rtl/smoke_top.sv
TB := tb/tb_smoke_top.sv
AES_PKG := rtl/minisoc_aes/aes_transforms_pkg.sv
AES_TRANSFORMS_RTL := $(AES_PKG) rtl/minisoc_aes/minisoc_aes_sbox.sv rtl/minisoc_aes/minisoc_aes_sub_bytes.sv rtl/minisoc_aes/minisoc_aes_shift_rows.sv
AES_DP_RTL := $(AES_PKG) rtl/minisoc_aes/minisoc_aes_dp.sv
AES_KEY_RTL := $(AES_PKG) rtl/minisoc_aes/minisoc_aes_key_exp.sv
AES_CORE_RTL := $(AES_DP_RTL) rtl/minisoc_aes/minisoc_aes_key_exp.sv rtl/minisoc_aes/minisoc_aes_core_ctrl.sv rtl/minisoc_aes/minisoc_aes_core.sv

.PHONY: smoke lint compile sim check-tools versions clean test-aes regression synth-aes check-synth-tools

# Cadeia explicita: tambem preserva a ordem com make -j.
smoke: sim
	@echo "Semana 1: fluxo minimo concluido com sucesso."

sim: compile
	$(VVP) build/smoke.vvp

compile: lint | build
	$(IVERILOG) -g2012 -Wall -s tb_smoke_top -o build/smoke.vvp $(RTL) $(TB)

lint: check-tools
	$(VERILATOR) --lint-only -Wall --top-module smoke_top $(RTL)

build:
	mkdir -p build

check-tools:
	@for tool in "$(VERILATOR)" "$(IVERILOG)" "$(VVP)"; do \
		command -v "$$tool" >/dev/null 2>&1 || { \
			echo "ERRO: dependencia ausente: $$tool. Consulte README.md." >&2; exit 1; }; \
	done

versions: check-tools
	$(MAKE) --version
	$(VERILATOR) --version
	$(IVERILOG) -V
	$(VVP) -V

# Uma receita compartilhada por suite; package sempre antes do consumidor.
define AES_TEST
.PHONY: test-aes-$(1) sim-aes-$(1) compile-aes-$(1) lint-aes-$(1)
test-aes-$(1): sim-aes-$(1)
sim-aes-$(1): compile-aes-$(1)
	$(VVP) build/aes_$(1).vvp
compile-aes-$(1): lint-aes-$(1) | build
	$(IVERILOG) -g2012 -Wall -s $(2)_tb -o build/aes_$(1).vvp $(3) tb/$(2)_tb.sv
lint-aes-$(1): check-tools
	$(VERILATOR) --lint-only -Wall --top-module $(2) $(3)
endef
$(eval $(call AES_TEST,dp,minisoc_aes_dp,$(AES_DP_RTL)))
$(eval $(call AES_TEST,key,minisoc_aes_key_exp,$(AES_KEY_RTL)))
$(eval $(call AES_TEST,core,minisoc_aes_core,$(AES_CORE_RTL)))

.PHONY: test-aes-transforms sim-aes-transforms compile-aes-transforms lint-aes-transforms
test-aes-transforms: sim-aes-transforms
sim-aes-transforms: compile-aes-transforms
	$(VVP) build/aes_transforms.vvp
compile-aes-transforms: lint-aes-transforms | build
	$(IVERILOG) -g2012 -Wall -s minisoc_aes_transforms_tb -o build/aes_transforms.vvp $(AES_TRANSFORMS_RTL) tb/minisoc_aes_transforms_tb.sv
lint-aes-transforms: check-tools
	$(VERILATOR) --lint-only -Wall --top-module minisoc_aes_sbox $(AES_PKG) rtl/minisoc_aes/minisoc_aes_sbox.sv
	$(VERILATOR) --lint-only -Wall --top-module minisoc_aes_sub_bytes $(AES_PKG) rtl/minisoc_aes/minisoc_aes_sub_bytes.sv
	$(VERILATOR) --lint-only -Wall --top-module minisoc_aes_shift_rows $(AES_PKG) rtl/minisoc_aes/minisoc_aes_shift_rows.sv

test-aes: test-aes-transforms test-aes-dp test-aes-key test-aes-core
regression-aes: smoke test-aes
regression-week05: regression-aes test-spi test-spi-cdc
regression: regression-week05 test-week06

SPI_COMMON := rtl/minisoc_spi/minisoc_reset_sync.sv rtl/minisoc_spi/minisoc_cdc_mailbox.sv
SPI_RTL := $(SPI_COMMON) rtl/minisoc_spi/minisoc_spi_rx.sv rtl/minisoc_spi/minisoc_spi.sv
SPI_CDC_RTL := $(SPI_COMMON) rtl/minisoc_spi/minisoc_aes_cdc.sv
.PHONY: regression-aes lint-spi lint-spi-cdc test-spi test-spi-cdc synth-spi
lint-spi: check-tools
	$(VERILATOR) --lint-only -Wall --top-module minisoc_spi $(SPI_RTL)
lint-spi-cdc: check-tools
	$(VERILATOR) --lint-only -Wall --top-module minisoc_aes_cdc $(SPI_CDC_RTL)
test-spi: lint-spi | build
	$(IVERILOG) -g2012 -Wall -s minisoc_spi_tb -o build/spi.vvp $(SPI_RTL) tb/minisoc_spi_tb.sv
	$(VVP) build/spi.vvp
test-spi-cdc: lint-spi-cdc | build
	$(IVERILOG) -g2012 -Wall -s minisoc_spi_cdc_tb -o build/spi_cdc.vvp $(SPI_CDC_RTL) tb/minisoc_spi_cdc_tb.sv
	$(VVP) build/spi_cdc.vvp
synth-spi: check-synth-tools | build
	$(YOSYS) -m slang -Q -T -l build/spi_synth.log -s scripts/synth_spi.ys
	$(YOSYS) -m slang -Q -T -l build/spi_cdc_synth.log -s scripts/synth_spi_cdc.ys

# Yosys/slang opcional; nao e dependencia de smoke/test-aes.
check-synth-tools:
	@command -v "$(YOSYS)" >/dev/null 2>&1 || { echo "ERRO: dependencia ausente: $(YOSYS)." >&2; exit 1; }

define AES_SYNTH
.PHONY: synth-aes-$(1)
synth-aes-$(1): check-synth-tools | build
	$(YOSYS) -m slang -Q -T -l build/aes_$(1)_synth.log -s scripts/synth_aes_$(1).ys
endef
$(foreach unit,dp key core,$(eval $(call AES_SYNTH,$(unit))))
synth-aes: synth-aes-dp synth-aes-key synth-aes-core

MEMORY_RTL := rtl/minisoc_mem/minisoc_memory.sv
OWNERSHIP_RTL := rtl/minisoc_spi/minisoc_reset_sync.sv rtl/minisoc_mem/minisoc_clock_gate.sv rtl/minisoc_mem/minisoc_mem_owner.sv
PLL_RTL := rtl/minisoc_pll/minisoc_pll_mock.sv
AES_ENGINE_RTL := $(AES_CORE_RTL) rtl/minisoc_aes/minisoc_aes_engine_ctrl.sv rtl/minisoc_aes/minisoc_aes_top.sv
MINISOC_RTL := $(sort $(SPI_RTL) $(SPI_CDC_RTL) $(OWNERSHIP_RTL) $(MEMORY_RTL) $(PLL_RTL)) $(AES_ENGINE_RTL) rtl/minisoc_top.sv

.PHONY: list-minisoc-rtl regression-vcs regression-vcs-all synth-synopsys sta-synopsys eco-synopsys equiv-synopsys equiv-diag-synopsys equiv-summary timing-summary wave wave-top demo demo-w08 demo-w08-antes demo-w08-depois demo-w08-compara demo-w09 demo-check
.PHONY: fluxo sintese eco sta equiv equiv-sintese diag-rtl diag-netlist resumo resumo-equiv resumo-rtl resumo-netlist
list-minisoc-rtl:
	@printf '%s\n' $(MINISOC_RTL)

regression-vcs:
	bash scripts/run_vcs.sh regression

regression-vcs-all:
	bash scripts/run_vcs.sh all

# Forma de onda: make wave SUITE=top [MODO=verdi|dve|fsdb|vcd]
SUITE ?= top
MODO ?= verdi
wave:
	bash scripts/wave_vcs.sh $(SUITE) $(MODO)

wave-top:
	bash scripts/wave_vcs.sh top $(MODO)

# Demonstracao: make demo [ETAPA=interfaces|modelo|regressao|lint]
ETAPA ?= tudo
demo:
	bash scripts/demo.sh $(ETAPA)

# Semana 8: make demo-w08 [ETAPA=sdc|caixas|sintese|area|timing|potencia|formal|netlist]
#   [PACOTE=.../semana_08 | SYNTH_DIR=.../synth.* ou eco.*]
# Sem PACOTE nem SYNTH_DIR, usa o que houver em build/ deste clone.
PACOTE ?=
demo-w08:
	bash scripts/demo_w08.sh $(ETAPA) $(or $(PACOTE),$(SYNTH_DIR))

# Atalhos: a demo da Semana 8 sobre o pacote da entrega (antes do plano de
# correcao) ou sobre a rodada mais recente deste clone (depois).
demo-w08-antes:
	bash scripts/demo_w08.sh $(ETAPA) antes
demo-w08-depois:
	bash scripts/demo_w08.sh $(ETAPA) depois

# Semana 8 antes x depois do plano de correcao, lado a lado:
#   make demo-w08-compara [ANTES=.../semana_08 | .../synth.*] [DEPOIS=.../eco.*]
# Sem ANTES, usa o pacote da entrega ou os numeros do relatorio da Semana 8.
ANTES ?=
DEPOIS ?=
demo-w08-compara:
	bash scripts/demo_w08_compara.sh "$(ANTES)" "$(or $(DEPOIS),$(SYNTH_DIR))"

# Semana 9: make demo-w09 [ETAPA=fluxo|caixas|resultado|naolidos|diagnostico] [SYNTH_DIR=.../eco.*]
demo-w09:
	bash scripts/demo_w09.sh $(ETAPA) $(SYNTH_DIR)

# Antes da apresentacao: ambiente, ferramentas e dados de cada demonstracao.
demo-check:
	bash scripts/demo_check.sh $(SYNTH_DIR)

synth-synopsys:
	bash scripts/run_synopsys.sh synth

sta-synopsys:
	bash scripts/run_synopsys.sh sta "$(SYNTH_DIR)"

# ECO de DRC no PrimeTime (D-CP-ECO): cria SYNTH_DIR/eco.*, que serve de
# SYNTH_DIR para sta-synopsys, equiv-synopsys e timing-summary.
eco-synopsys:
	bash scripts/run_synopsys.sh eco "$(SYNTH_DIR)"

equiv-synopsys:
	bash scripts/run_synopsys.sh equiv "$(SYNTH_DIR)"

# Semana 9: exercicio de diagnostico do Formality. MUTACAO=rtl muda uma
# entrada da S-box numa copia do RTL; MUTACAO=netlist troca AND2 por OR2
# numa copia da netlist. O Formality precisa apontar a diferenca.
equiv-diag-synopsys:
	bash scripts/run_synopsys.sh equiv-diag "$(SYNTH_DIR)" "$(MUTACAO)"

# Resumo de uma rodada do Formality (equiv.* ou diag_*.*).
equiv-summary:
	bash scripts/equiv_summary.sh "$(EQUIV_DIR)"

# Resumo de uma rodada (DC, PT nos 8 cenarios, Formality) contra o baseline W08.
timing-summary:
	bash scripts/timing_summary.sh "$(SYNTH_DIR)"

# Atalhos do fluxo Synopsys. Sem SYNTH_DIR, cada um usa a rodada mais
# recente: a ultima sintese ou, se ela ja passou pelo ECO, o ultimo eco.*.
#   make fluxo        tudo em sequencia (sintese, eco, sta, equivalencias, diagnosticos)
#   make sintese | eco | sta | equiv | equiv-sintese | diag-rtl | diag-netlist
#   make resumo | resumo-equiv | resumo-rtl | resumo-netlist
# O sta inclui os relatorios por familia (syn/pt_w08_reports.tcl); para
# rodar sem eles: make sta MINISOC_PT_EXTRA=
fluxo:
	bash scripts/run_synopsys.sh synth
	bash scripts/run_synopsys.sh eco sintese
	MINISOC_PT_EXTRA="$${MINISOC_PT_EXTRA-syn/pt_w08_reports.tcl}" bash scripts/run_synopsys.sh sta ""
	bash scripts/run_synopsys.sh equiv ""
	bash scripts/run_synopsys.sh equiv sintese
	bash scripts/run_synopsys.sh equiv-diag "" rtl
	bash scripts/run_synopsys.sh equiv-diag "" netlist
	bash scripts/timing_summary.sh
sintese:
	bash scripts/run_synopsys.sh synth
eco:
	bash scripts/run_synopsys.sh eco "$(SYNTH_DIR)"
sta:
	MINISOC_PT_EXTRA="$${MINISOC_PT_EXTRA-syn/pt_w08_reports.tcl}" bash scripts/run_synopsys.sh sta "$(SYNTH_DIR)"
equiv:
	bash scripts/run_synopsys.sh equiv "$(SYNTH_DIR)"
equiv-sintese:
	bash scripts/run_synopsys.sh equiv sintese
diag-rtl:
	bash scripts/run_synopsys.sh equiv-diag "$(SYNTH_DIR)" rtl
diag-netlist:
	bash scripts/run_synopsys.sh equiv-diag "$(SYNTH_DIR)" netlist
resumo:
	bash scripts/timing_summary.sh "$(SYNTH_DIR)"
resumo-equiv:
	bash scripts/equiv_summary.sh "$(or $(EQUIV_DIR),equiv)"
resumo-rtl:
	bash scripts/equiv_summary.sh rtl
resumo-netlist:
	bash scripts/equiv_summary.sh netlist

define WEEK06_TEST
.PHONY: test-$(1) lint-$(1)
test-$(1): lint-$(1) | build
	$(IVERILOG) -g2012 -Wall -s $(2)_tb -o build/$(1).vvp $(3) $(4) tb/$(2)_tb.sv
	$(VVP) build/$(1).vvp
lint-$(1): check-tools
	$(VERILATOR) --lint-only -Wall --top-module $(2) $(3)
endef
$(eval $(call WEEK06_TEST,memory,minisoc_memory,$(MEMORY_RTL)))
$(eval $(call WEEK06_TEST,pll,minisoc_pll_mock,$(PLL_RTL)))
$(eval $(call WEEK06_TEST,ownership,minisoc_mem_owner,$(OWNERSHIP_RTL),$(MEMORY_RTL)))
$(eval $(call WEEK06_TEST,aes-engine,minisoc_aes_top,$(AES_ENGINE_RTL)))
$(eval $(call WEEK06_TEST,minisoc-top,minisoc_top,$(MINISOC_RTL)))

.PHONY: regression-week05 test-week06 synth-week06
test-week06: test-memory test-pll test-ownership test-aes-engine test-minisoc-top

# The PLL mock and full top are simulation models. Synthesize the digital blocks in isolation.
synth-week06: check-synth-tools | build
	$(YOSYS) -m slang -Q -T -l build/memory_synth.log -s scripts/synth_memory.ys
	$(YOSYS) -m slang -Q -T -l build/ownership_synth.log -s scripts/synth_ownership.ys
	$(YOSYS) -m slang -Q -T -l build/aes_engine_synth.log -s scripts/synth_aes_engine.ys

.PHONY: synth-week07
synth-week07: check-synth-tools
	mkdir -p reports/synthesis/semana_07
	$(YOSYS) -m slang -Q -T -l reports/synthesis/semana_07/synthesis.log -s scripts/synth_week07.ys

# Remove somente artefatos conhecidos; nunca faz exclusao recursiva.
# Nao execute clean e smoke como alvos concorrentes; use comandos separados.
clean:
	rm -f build/smoke.vvp build/aes_transforms.vvp build/aes_dp.vvp build/aes_key.vvp build/aes_core.vvp
	rm -f build/spi.vvp build/spi_cdc.vvp
	rm -f build/memory.vvp build/pll.vvp build/ownership.vvp build/aes-engine.vvp build/minisoc-top.vvp
