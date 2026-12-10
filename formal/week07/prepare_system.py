"""Prepare the comparison boundary and inventory RAM without proving the top."""

from collections import Counter
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

from partitions import (
    BLACKBOX, GATE, REPORT, cut_comb, json_path, require, save_partition, verdict, yosys,
)


GOLD = " ".join(
    ["rtl/minisoc_aes/aes_transforms_pkg.sv"]
    + [
        p.as_posix() for p in sorted(Path("rtl").glob("*/*.sv"))
        if p.parent.name != "minisoc_pll" and p.name != "aes_transforms_pkg.sv"
    ]
    + ["rtl/minisoc_top.sv"]
)
PUBLIC = {
    "clk": ("input", 1), "rst_n": ("input", 1), "spi_sclk": ("input", 1),
    "spi_cs_n": ("input", 1), "spi_mosi": ("input", 1), "spi_miso": ("output", 1),
    "mem_clk": ("input", 1), "mem_i_data": ("input", 32), "mem_i_wr_en": ("input", 1),
    "mem_i_addr": ("input", 10), "mem_o_data": ("output", 32),
}
PLL = {
    "pll.clk": ("output", 1), "pll.rst_n": ("output", 1), "pll.pll_enable_i": ("output", 1),
    "pll.pll_div_sel_i": ("output", 2), "pll.sys_clk": ("input", 1),
    "pll.locked_o": ("input", 1),
}


def ram_info(mod):
    arrays = [v for v in mod["cells"].values() if v["type"] == "$mem_v2"]
    rams = [v for v in arrays if int(v["parameters"]["SIZE"], 2) == 1024
            and int(v["parameters"]["WIDTH"], 2) == 32]
    if len(rams) != 1:
        raise ValueError(f"Expected one 1024 x 32 array, found {len(rams)}")
    p = rams[0]["parameters"]
    return rams[0], {
        "MEMID": p["MEMID"], "INIT bits": dict(Counter(p["INIT"])),
        **{name: int(p[name], 2) for name in (
            "SIZE", "WIDTH", "ABITS", "RD_PORTS", "WR_PORTS", "RD_CLK_ENABLE", "WR_CLK_ENABLE",
            "RD_CLK_POLARITY", "WR_CLK_POLARITY", "RD_TRANSPARENCY_MASK",
            "RD_COLLISION_X_MASK",
        )},
        "RD_INIT_VALUE": dict(Counter(p["RD_INIT_VALUE"])),
    }


def run(work, name, frontend):
    dest = json_path(work, f"system_{name}.json")
    require(yosys(work, f"system_{name}", f"""{frontend}
hierarchy -check -top minisoc_top
select -assert-count 1 minisoc_top/c:pll
expose -evert minisoc_top/c:pll
select -assert-none minisoc_top/t:minisoc_pll_mock
proc
opt -keepdc
memory_share
memory_dff
memory_collect
opt_clean
check -assert minisoc_top
write_json {dest}
"""))
    top = json.loads((work / f"system_{name}.json").read_text())["modules"]["minisoc_top"]
    got = {n: (p["direction"], len(p["bits"])) for n, p in top["ports"].items()}
    if got != PUBLIC | PLL:
        raise ValueError(f"{name}: boundary differs: {got}")
    for port in ("clk", "rst_n"):
        if top["ports"][port]["bits"] != top["ports"]["pll." + port]["bits"]:
            raise ValueError(f"{name}: reference {port} does not directly reach the PLL")
    return top


def ram_port_cut(top, cell, summary, name):
    nets = top["netnames"]
    c = cell["connections"]
    clock = nets["ram.clk"]["bits"]
    p = cell["parameters"]
    if (summary["RD_CLK_ENABLE"], summary["WR_CLK_ENABLE"],
            summary["RD_CLK_POLARITY"], summary["WR_CLK_POLARITY"]) != (1, 1, 1, 1):
        raise ValueError("Expected a single rising-edge RAM clock")
    if c["RD_CLK"] != clock or c["WR_CLK"] != clock:
        raise ValueError("RAM read and write clocks do not use the same boundary")
    if c["RD_ARST"] != ["0"] or c["RD_SRST"] != ["0"]:
        raise ValueError("Unexpected reset on read register")
    if set(p["INIT"]) != {"x"} or set(p["RD_INIT_VALUE"]) != {"x"}:
        raise ValueError("Unexpected initialized RAM array or output")
    inputs = {name: {"direction": "input", "bits": nets["ram." + name]["bits"]}
              for name in ("en_i", "wr_en_i", "addr_i", "data_i")}
    outputs = {port.lower(): {"direction": "output", "bits": c[port]}
               for port in ("RD_EN", "RD_ADDR", "WR_EN", "WR_ADDR", "WR_DATA")}
    if name == "gold":
        if c["RD_DATA"] != nets["ram.data_o"]["bits"]:
            raise ValueError("GOLD has additional logic after the registered read")
    else:
        # The Verilog backend emitted a separate read-collision mask FF.
        # Verify its transition and the actual GATE output mux with arbitrary
        # read_word. The mask is uninitialized before the first enabled read.
        mask = nets["_15415_"]
        candidates = [v for v in top["cells"].values()
                      if v["type"] == "$dffe" and v["connections"]["Q"] == mask["bits"]]
        if len(candidates) != 1 or "init" in mask["attributes"]:
            raise ValueError("Unexpected collision mask storage")
        f, fp = candidates[0]["connections"], candidates[0]["parameters"]
        if f["CLK"] != clock or int(fp["CLK_POLARITY"], 2) != 1 or int(fp["EN_POLARITY"], 2) != 1:
            raise ValueError("Unexpected collision mask clock/enable polarity")
        inputs.update(mask_q={"direction": "input", "bits": f["Q"]},
                      read_word={"direction": "input", "bits": c["RD_DATA"]})
        outputs.update(mask_en={"direction": "output", "bits": f["EN"]},
                       mask_d={"direction": "output", "bits": f["D"]},
                       visible_read={"direction": "output", "bits": nets["ram.data_o"]["bits"]})
    return cut_comb(top, inputs | outputs)


def prove_ram(work, top):
    params = {}
    for name, mod in top.items():
        cell, info = ram_info(mod)
        save_partition(work, f"{name}_ram_port", ram_port_cut(mod, cell, info, name))
        params[name] = {k: v for k, v in cell["parameters"].items() if k != "MEMID"}
    if params["gold"] != params["gate"]:
        raise ValueError("Memory parameters differ")
    rc, log = yosys(work, "ram_port", f"""read_json {json_path(work, "gold_ram_port.json")}
read_json {json_path(work, "gate_ram_port.json")}
read_verilog -sv formal/week07/ram_contract.sv
hierarchy -check -top w07_ram_contract
proc
flatten
opt
select -module w07_ram_contract
sat -timeout 30 -verify -enable_undef -set-def-inputs -prove bad 0 -show-inputs -show-outputs -dump_vcd {REPORT.as_posix()}/trace_ram_port.vcd
""")
    return (f"ram_port: {verdict(rc, log)} (Yosys exit {rc}); identical memory parameters; "
            "GATE read mask checked from the first enabled read")


def prepare_miter(work):
    # Elaboration only: no timing or initialization hypotheses are enforced
    # until the remaining sequential partitions are ready.
    require(yosys(work, "system_miter", f"""read_json {json_path(work, "system_gold.json")}
rename minisoc_top gold
design -stash gold
read_json {json_path(work, "system_gate.json")}
rename minisoc_top gate
design -copy-from gold gold
miter -equiv -make_outputs -flatten gold gate w07_system_miter
hierarchy -check -top w07_system_miter
check -assert
"""))


if __name__ == "__main__":
    out = ["Prepared boundary only; top equivalence NOT RUN.",
           "Common inputs: original public inputs, pll.sys_clk and pll.locked_o.",
           "Compare: spi_miso, mem_o_data, and pll.clk/rst_n/pll_enable_i/pll_div_sel_i."]
    with TemporaryDirectory(prefix="w07_system_") as tmp:
        work = Path(tmp)
        models = {}
        for name, front in (
            ("gold", f"plugin -i slang\nread_slang --top minisoc_top {BLACKBOX} {GOLD}"),
            ("gate", f"read_verilog -lib {BLACKBOX}\nread_verilog {GATE.as_posix()}"),
        ):
            top = run(work, name, front)
            models[name] = top
            _, info = ram_info(top)
            out.append(f"{name.upper()}: boundary verified; RAM {info}")
        prepare_miter(work)
        out.append("Shared PLL boundary: miter elaborated and check -assert completed.")
        try:
            out.append(prove_ram(work, models))
        except (ValueError, KeyError, RuntimeError) as exc:
            out.append(f"ram_port: INCONCLUSIVE (preparation stopped: {exc})")
    result = "\n".join(out) + "\n"
    print(result, end="")
    (REPORT / "system_boundary.txt").write_text(result, encoding="utf-8")
    sys.exit(0 if any(row.startswith("ram_port: PASS") for row in out) else 1)
