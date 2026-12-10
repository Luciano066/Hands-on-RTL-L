"""Prove partitions from original RTL and the preserved integrated Verilog."""

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


GATE = Path("reports/synthesis/semana_07/minisoc_generic.v")
REPORT = Path("reports/review_week07")
BLACKBOX = "scripts/w07_pll_blackbox.sv"
ROUND = {
    "state_i": 128, "round_key_i": 128, "decrypt_i": 1,
    "phase_i": 2, "state_o": 128,
}
AES_SOURCES = (
    "rtl/minisoc_aes/aes_transforms_pkg.sv rtl/minisoc_aes/minisoc_aes_dp.sv"
)
CORE_SOURCES = AES_SOURCES + (
    " rtl/minisoc_aes/minisoc_aes_key_exp.sv rtl/minisoc_aes/minisoc_aes_core.sv"
)
CORE_FEEDBACK = ("state_q", "phase_q", "done_o", "data_o", "round_q", "decrypt_q")
CORE_INPUTS = ("start_i", "decrypt_i", "data_i", "keys_done", "keys_busy", "keys_valid",
               "round_result", *CORE_FEEDBACK)


def yosys(work, name, commands):
    script = work / f"{name}.ys"
    script.write_text(commands, encoding="utf-8")
    with (REPORT / f"{name}.log").open("wb") as out:
        status = subprocess.run(["yosys", "-Q", "-T", "-s", str(script)], stdout=out,
                                stderr=subprocess.STDOUT, check=False)
    log = (REPORT / f"{name}.log").read_text(encoding="utf-8", errors="replace")
    return status.returncode, log


def json_path(work, name):
    return '"' + (work / name).as_posix() + '"'


def require(result):
    code, log = result
    if code:
        raise RuntimeError(log[-1600:])


def cut_round(top):
    # Keep precisely the cells reached backwards from state_o. Stop at the
    # declared inputs, even when the integrated design drives those bits.
    # Synthesis shares the decoder and its complement with the AES core.
    # Cut at the upstream phase_q register to include that decoder in GATE.
    pins = {
        name: {"direction": "output" if name == "state_o" else "input",
               "bits": top["netnames"]["engine.core.phase_q" if name == "phase_i"
                                       else "engine.core.datapath." + name]["bits"]}
        for name in ROUND
    }
    for name, pin in pins.items():
        if len(pin["bits"]) != ROUND[name] or not all(isinstance(b, int) for b in pin["bits"]):
            raise ValueError(f"Invalid datapath boundary: {name}")
    return cut_comb(top, pins)


def cut_comb(top, pins):
    inputs = [b for pin in pins.values() if pin["direction"] == "input" for b in pin["bits"]]
    if len(set(inputs)) != len(inputs):
        raise ValueError("Cut inputs alias one another")
    drivers = {}
    for name, cell in top["cells"].items():
        for port, bits in cell["connections"].items():
            if cell["port_directions"][port] == "output":
                for bit in bits:
                    if isinstance(bit, int):
                        drivers.setdefault(bit, []).append(name)
    stop = set(inputs) | {"0", "1", "x"}
    kept = {}
    pending = [(bit, name) for name, pin in pins.items() if pin["direction"] == "output"
               for bit in pin["bits"]]
    while pending:
        bit, via = pending.pop()
        if bit in stop:
            continue
        names = drivers.get(bit, [])
        if len(names) != 1:
            raise ValueError(f"Expected exactly one driver for cone bit {bit}: {names}")
        name = names[0]
        if name in kept:
            continue
        cell = top["cells"][name]
        if any(stop.intersection(bits) - {"0", "1", "x"}
               for port, bits in cell["connections"].items()
               if cell["port_directions"][port] == "output"):
            raise ValueError(f"Retained cell also drives a cut input: {name}")
        if cell["type"] == "$mem_v2":
            p = cell["parameters"]
            if (int(p["WR_PORTS"], 2) != 0 or int(p["RD_CLK_ENABLE"], 2) != 0
                    or set(p["INIT"]) - {"0", "1"}):
                raise ValueError(f"Datapath contains an incomplete or non-combinational ROM: {name}")
        elif cell["type"] not in {"$and", "$or", "$xor", "$xnor", "$not", "$mux", "$pmux",
                                  "$add", "$sub", "$logic_and", "$logic_or", "$reduce_bool",
                                  "$logic_not", "$eq", "$ne", "$reduce_or", "$reduce_and",
                                  "$_AND_", "$_OR_", "$_XOR_", "$_XNOR_", "$_NOT_", "$_MUX_"}:
            aliases = [wire for wire, info in top["netnames"].items()
                       if bit in info["bits"] and not info.get("hide_name")]
            raise ValueError(f"Unexpected sequential or unsupported cell: {name} ({cell['type']}), "
                             f"bit {bit} ({aliases}), reached through {via}")
        kept[name] = cell
        for port, bits in cell["connections"].items():
            if cell["port_directions"][port] == "input":
                # A disabled async ROM clock/reset pin may be emitted as X.
                if cell["type"] == "$mem_v2" and port in {"RD_CLK", "RD_ARST", "RD_SRST"}:
                    if port == "RD_CLK" or all(b == "0" for b in bits):
                        continue
                pending.extend((b, via + f" <- {name}/{port}") for b in bits)
    return {"ports": pins, "cells": kept,
            "netnames": {name: {"hide_name": 0, "bits": pin["bits"], "attributes": {}}
                         for name, pin in pins.items()}}


def core_transition(top, prefix):
    nets = top["netnames"]

    def wire(name):
        return nets[prefix + name]["bits"]

    clock, reset = wire("clk"), wire("rst_n")
    registers = {}
    for cell in top["cells"].values():
        if cell["type"] not in {"$adff", "$aldff"}:
            continue
        c, p = cell["connections"], cell["parameters"]
        aload = cell["type"] == "$aldff"
        reset_port = "ALOAD" if aload else "ARST"
        reset_value = c["AD"] if aload else list(reversed(p["ARST_VALUE"]))
        for i, bit in enumerate(c["Q"]):
            registers[bit] = (c["CLK"], c[reset_port], int(p["CLK_POLARITY"], 2),
                              int(p[reset_port + "_POLARITY"], 2), reset_value[i], c["D"][i])
    pins = {name: {"direction": "input", "bits": wire(name)} for name in CORE_INPUTS}
    resets = {}
    for name in CORE_FEEDBACK:
        next_bits, reset_bits = [], []
        for bit in wire(name):
            if bit not in registers:
                cells = [(k, v["type"]) for k, v in top["cells"].items()
                         if any(bit in bits and v["port_directions"][p] == "output"
                                for p, bits in v["connections"].items())]
                raise ValueError(f"{prefix}{name} bit {bit} not driven by an async FF: {cells}")
            clk, rst, rising, high_reset, value, next_bit = registers[bit]
            if (clk, rst, rising, high_reset) != (clock, reset, 1, 0):
                raise ValueError(f"Unexpected clock/reset on {prefix}{name}")
            next_bits.append(next_bit)
            reset_bits.append(value)
        resets[name] = "".join(map(str, reversed(reset_bits)))
        pins[name + "_next"] = {"direction": "output", "bits": next_bits}
    for name in ("busy_o", "key_start"):
        pins[name] = {"direction": "output", "bits": wire(name)}
    return cut_comb(top, pins), resets


def save_partition(work, name, mod):
    (work / f"{name}.json").write_text(json.dumps({"modules": {name: mod}}))


def verdict(rc, log):
    if "no model found: SUCCESS" in log and rc == 0:
        return "PASS"
    if "TIMEOUT" in log or "timed out" in log.lower():
        return "UNKNOWN"
    if "model found: FAIL" in log:
        return "FAIL"
    return "INCONCLUSIVE"


def prove_core(work, gate, timeout):
    require(yosys(work, "core_gold_read", f"""plugin -i slang
read_slang --top minisoc_aes_core {CORE_SOURCES}
hierarchy -check -top minisoc_aes_core
proc
opt_clean
memory_collect
write_json {json_path(work, "core_gold_source.json")}
"""))
    gold = json.loads((work / "core_gold_source.json").read_text())["modules"]["minisoc_aes_core"]
    gold_cut, gold_reset = core_transition(gold, "")
    gate_cut, gate_reset = core_transition(gate, "engine.core.")
    if gold_reset != gate_reset or any(set(value) - {"0", "1"} for value in gold_reset.values()):
        raise ValueError(f"Different async reset maps: {gold_reset}, {gate_reset}")
    print("core_transition: six banks share posedge clock and identical active-low async reset", flush=True)
    save_partition(work, "gold_core", gold_cut)
    save_partition(work, "gate_core", gate_cut)
    rc, log = yosys(work, "core_transition", f"""read_json {json_path(work, "gold_core.json")}
read_json {json_path(work, "gate_core.json")}
miter -equiv -flatten gold_core gate_core core_miter
hierarchy -check -top core_miter
opt
select -module core_miter
sat -timeout {timeout} -verify -enable_undef -set-def-inputs -prove trigger 0 -show-inputs -show-outputs -dump_vcd {REPORT.as_posix()}/trace_core_transition.vcd
""")
    return f"core_transition: {verdict(rc, log)} (Yosys exit {rc}); matched async reset values {gold_reset}"


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--timeout", type=int, default=30, help="SAT limit per direction in seconds")
    ap.add_argument("--core-only", action="store_true", help="rerun only the core transition proof")
    args = ap.parse_args()
    REPORT.mkdir(exist_ok=True, parents=True)
    with TemporaryDirectory(prefix="w07_formal_") as tmp:
        work = Path(tmp)
        full = json_path(work, "gate_top.json")
        require(yosys(work, "gate_read", f"""read_verilog -lib {BLACKBOX}
read_verilog {GATE.as_posix()}
hierarchy -check -top minisoc_top
proc
opt_clean
memory_collect
write_json {full}
"""))
        top = json.loads((work / "gate_top.json").read_text())["modules"]["minisoc_top"]
        cone = cut_round(top)
        (work / "gate_round.json").write_text(json.dumps({"modules": {"gate": cone}}))
        inventory = [f"GATE: SHA256 {hashlib.sha256(GATE.read_bytes()).hexdigest()} {GATE}",
                     f"GATE datapath cut: engine.core.datapath, ports {ROUND}",
                     f"GATE datapath cells: {dict(Counter(c['type'] for c in cone['cells'].values()))}",
                     f"GOLD datapath: original files {AES_SOURCES}"]
        print("\n".join(inventory), flush=True)
        rows = inventory.copy()
        for mode, bit in ([] if args.core_only else [("cipher", 0), ("decipher", 1)]):
            source = Path(f"trace_round_{mode}.vcd").as_posix()
            rc, log = yosys(work, f"round_{mode}", f"""plugin -i slang
read_slang --top w07_round_gold {AES_SOURCES} formal/week07/round_gold.sv
hierarchy -check -top w07_round_gold
proc
memory
rename w07_round_gold gold
read_json {json_path(work, "gate_round.json")}
memory
opt
miter -equiv -flatten gold gate round_miter
hierarchy -check -top round_miter
opt
select -module round_miter
sat -timeout {args.timeout} -verify -enable_undef -set-def-inputs -set in_decrypt_i {bit} -prove trigger 0 -show-inputs -show-outputs -dump_vcd {REPORT.as_posix()}/{source}
""")
            status = verdict(rc, log)
            line = f"round_{mode}: {status} (Yosys exit {rc})"
            print(line, flush=True)
            rows.append(line)
        try:
            line = prove_core(work, top, args.timeout)
        except (ValueError, KeyError, RuntimeError) as exc:
            line = f"core_transition: INCONCLUSIVE (preparation stopped: {exc})"
        print(line, flush=True)
        rows.append(line)
        summary = "core_only.txt" if args.core_only else "partitions.txt"
        (REPORT / summary).write_text("\n".join(rows) + "\n", encoding="utf-8")
        return all(": PASS" in result for result in rows[len(inventory):])


if __name__ == "__main__":
    sys.exit(0 if main() else 1)
