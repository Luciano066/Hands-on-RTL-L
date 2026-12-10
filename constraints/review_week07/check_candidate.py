"""Exercise the candidate in Tcl. STA pin/arcs and timing require the mapped design."""

from pathlib import Path
from tkinter import Tcl, TclError


SDC = Path(__file__).with_name("minisoc_week07_candidate.sdc")
PORTS = ("clk", "spi_sclk", "mem_clk")
PINS = ("pll/sys_clk", "mux/Z", "gate_mem/EN", "gate_aes/EN")
EXPECTED_EDGES = {2: (2, 4, 6), 4: (2, 6, 10), 8: (2, 10, 18)}


def setup(div, owner):
    tcl = Tcl()
    commands = []
    clocks = set()

    def record(command):
        def captured(*args):
            commands.append((command, *args))
            if command in {"create_clock", "create_generated_clock"}:
                clocks.add(args[args.index("-name") + 1])
        tcl.createcommand(command, captured)

    for command in ("set_cmd_units", "create_clock", "create_generated_clock",
                    "set_case_analysis", "puts"):
        record(command)
    tcl.createcommand("get_ports", lambda quiet, name: (name,) if name in PORTS else ())
    tcl.createcommand("get_pins", lambda quiet, name: (name,) if name in PINS else ())
    tcl.createcommand("get_clocks", lambda quiet, name: (name,) if name in clocks else ())
    tcl.createcommand("get_full_name", lambda name: name)
    for var, value in zip(
        ("PLL_DIV", "RAM_OWNER", "PLL_CLK_PIN", "RAM_CLK_PIN", "MEM_GATE_PIN", "AES_GATE_PIN"),
        (div, owner, *PINS),
    ):
        tcl.setvar(var, value)
    return tcl, commands


def source(tcl):
    tcl.call("source", str(SDC))


def check_mode(div, owner):
    tcl, commands = setup(div, owner)
    source(tcl)
    assert commands[0] == ("set_cmd_units", "-time", "ns"), commands
    assert commands[1:4] == [
        ("create_clock", "-name", port, "-period", period, "-waveform", waveform, port)
        for port, period, waveform in zip(PORTS, ("0.500", "40.000", "5.000"),
                                          ("0 0.25", "0 20.0", "0 2.5"))
    ], commands
    assert commands[4][:7] == (
        "create_generated_clock", "-name", "sys_clk", "-source", "clk", "-master_clock", "clk",
    ), commands
    if div == 1:
        assert commands[4][7:] == ("-divide_by", "1", PINS[0]), commands
        sys_period_ps, sys_phase_ps = 500, 0
        pll = "gated -divide_by 1"
    else:
        edges = tuple(map(int, commands[4][8].split()))
        assert commands[4][7::2] == ("-edges", PINS[0]) and edges == EXPECTED_EDGES[div], commands
        rise, fall, next_rise = (250 * (edge - 1) for edge in edges)
        sys_period_ps, sys_phase_ps = next_rise - rise, rise
        assert sys_period_ps == 500 * div and fall - rise == sys_period_ps / 2
        pll = f"falling reference edges {edges}"
    mem_mode = owner == "MEM"
    assert commands[5:7] == [
        ("set_case_analysis", "1" if mem_mode else "0", PINS[2]),
        ("set_case_analysis", "0" if mem_mode else "1", PINS[3]),
    ], commands
    assert commands[7] == (
        "create_generated_clock", "-name", "ram_clk", "-source", "mem_clk" if mem_mode else PINS[0],
        "-master_clock", "mem_clk" if mem_mode else "sys_clk", "-divide_by", "1", PINS[1],
    ), commands
    assert len(commands) == 9 and commands[8][:2] == ("puts", "stderr"), commands
    ram_period_ps, ram_phase_ps = (5000, 0) if mem_mode else (sys_period_ps, sys_phase_ps)
    print(f"PASS /{div} {owner}: {pll}; sys_clk T={sys_period_ps}ps phase={sys_phase_ps}ps; "
          f"ram_clk T={ram_period_ps}ps phase={ram_phase_ps}ps")


def check_error(tcl, commands, message):
    before = len(commands)
    try:
        source(tcl)
    except TclError as exc:
        assert message in str(exc), str(exc)
        assert len(commands) == before, commands
    else:
        raise AssertionError("Expected SDC to reject scenario: " + message)
    print("PASS validation error: " + message)


if __name__ == "__main__":
    print("Tcl", Tcl().call("info", "patchlevel"), "(structural mock)")
    for divisor in (1, 2, 4, 8):
        for ram_owner in ("MEM", "AES"):
            check_mode(divisor, ram_owner)
    for var, value, message in (
        ("PLL_DIV", 3, "expected PLL_DIV"),
        ("RAM_OWNER", "BOTH", "expected PLL_DIV"),
        ("RAM_CLK_PIN", "", "set RAM_CLK_PIN"),
        ("AES_GATE_PIN", "bad/EN", "one exact mapped pin"),
        ("AES_GATE_PIN", PINS[2], "pins must be distinct"),
    ):
        interp, calls = setup(2, "AES")
        interp.setvar(var, value)
        check_error(interp, calls, message)
    interp, calls = setup(2, "AES")
    source(interp)
    check_error(interp, calls, "clock clk already exists")
