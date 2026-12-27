# JTAG TAP Controller with Boundary Scan and Memory BIST Access

A synthesizable Verilog JTAG port in the style of IEEE 1149.1. Over four wires plus reset it identifies a chip, drives and samples its pins, finds broken wiring between two chips, and starts a memory self-test and reads back where the memory failed.

**Result in simulation:** all 32 TAP state transitions checked, 20 of 20 board wiring faults detected, and all 256 stuck memory cells found and located through JTAG, at three TCK speeds.

## Architecture

```mermaid
flowchart LR
    TDI --> IR[Instruction register<br/>4 bits]
    TDI --> BSR[Boundary scan<br/>8 cells]
    TDI --> ID[IDCODE<br/>32 bits]
    TDI --> BY[BYPASS<br/>1 bit]
    TDI --> BA[BIST access<br/>18 bits]
    TMS --> TAP[16-state<br/>TAP controller]
    TAP -. capture, shift, update .-> IR & BSR & ID & BY & BA
    IR --> MX{TDO mux}
    BSR --> MX
    ID --> MX
    BY --> MX
    BA --> MX
    MX --> TDO
    BSR <--> PINS[Chip pins]
    BA <-- toggle handshake --> MB[March C- MBIST]
    MB <--> RAM[(SRAM)]
```

| File | Purpose |
|---|---|
| `rtl/jtag_tap.v` | TAP controller, instruction register, IDCODE, BYPASS, TDO |
| `rtl/boundary_scan.v` | Capture, shift and update cells for the pins |
| `rtl/bist_access.v` | Data register that starts the MBIST and returns its result across clock domains |
| `rtl/jtag_chip.v` | Example chip that joins everything |
| `rtl/mbist/` | March C- controller from [sram-mbist-controller](https://github.com/ranjanmohit521/sram-mbist-controller) |
| `tb/board.v` | Two chips on one JTAG chain, with breakable wiring and memory |
| `tb/tb_jtag.v` | Self-checking tests |

### TAP controller

```mermaid
stateDiagram-v2
    [*] --> Reset
    Reset --> Idle: 0
    Idle --> SelectDR: 1
    SelectDR --> CaptureDR: 0
    SelectDR --> SelectIR: 1
    CaptureDR --> ShiftDR: 0
    CaptureDR --> Exit1DR: 1
    ShiftDR --> Exit1DR: 1
    Exit1DR --> PauseDR: 0
    Exit1DR --> UpdateDR: 1
    PauseDR --> Exit2DR: 1
    Exit2DR --> ShiftDR: 0
    Exit2DR --> UpdateDR: 1
    UpdateDR --> Idle: 0
    UpdateDR --> SelectDR: 1
    SelectIR --> CaptureIR: 0
    SelectIR --> Reset: 1
```

The number is TMS at the rising edge of TCK. The IR column has the same shape as the DR column, and states that loop on themselves are not drawn. Five ones on TMS reach Reset from anywhere.

### Instructions

| Opcode | Instruction | Register | Bits |
|---|---|---|---|
| `0000` | EXTEST | Boundary scan, drives the pins | 8 |
| `0001` | SAMPLE/PRELOAD | Boundary scan, pins untouched | 8 |
| `0010` | IDCODE (selected by reset) | Identification | 32 |
| `1000` | BIST | Memory self-test access | 18 |
| `1111` and all others | BYPASS | Bypass | 1 |

BIST register, bit 0 out first: `busy`, `done`, `fail`, address (4), failing bits (8), March element (3). Shifting a 1 into bit 0 starts a test.

## Design decisions

**Two clock edges.** Shift registers move on rising TCK, while TDO and the update latches change on falling TCK. That leaves half a clock of margin between chained chips.

**Steady pins.** A second latch holds each output while new data shifts through, so pins change only in Update-DR.

**Crossing clock domains.** TCK and the memory clock are unrelated. A request toggle crosses to the memory clock and returns as an acknowledge when the test has finished. The wide result is read only after that, when it is no longer changing, so only two single-bit signals need synchronizers.

**Reset.** A JTAG reset does not disturb a memory test that is already running.

## Verification

The testbench works through the JTAG port and the chip pins; only the state-machine check looks inside the design. It makes 2.29 million checks in a few seconds.

| Test | Result |
|---|---|
| TAP state machine, 20,000 random steps against a separate reference model | 32/32 transitions |
| Reset by five TMS ones, from each state | 16/16 states |
| IDCODE after reset, after TRST, and with a pause mid-shift | Pass |
| Opcode decode, by measuring the selected register's length | 16/16 opcodes |
| SAMPLE, PRELOAD and EXTEST; pins steady while shifting | 16/16 patterns |
| Wiring faults between the chips: stuck-0, stuck-1, AND and OR shorts | 20/20 detected |
| Stuck memory cells, address and bit read back over JTAG, at three TCK speeds | 256/256 at each speed |
| JTAG reset during a memory test, and a second start while busy | Pass |

To check the tests themselves, 13 bugs were put into the JTAG logic one at a time, such as a wrong state transition, TDO on the wrong edge, and pins that move while shifting. All 13 were caught.

A 14th bug, in the address diagnosis of the reused MBIST block, was not caught here. Stuck cells are always found in a March element that reads and then writes the same address, where the wrong register holds the same value.

## Size

Yosys synthesis for Xilinx 7-series, JTAG logic of the example chip without the MBIST engine: **106 LUTs and 97 flip-flops**, no latches.

## Limits

- It follows the main IEEE 1149.1 rules but has not been checked against the full standard, and there is no BSDL file.
- The IDCODE values are placeholders, not a registered manufacturer code.
- An open wire is modelled as stuck at 1, as with a pull-up.
- Simulated and synthesized only. It has not been run on an FPGA or with a real JTAG adapter, and simulation does not model metastability.

## Run it

```bash
make test     # needs Verilator 5
make synth    # needs Yosys
```

Results above are from Verilator 5.54 and Yosys 0.72.

Built with AI assistance.

## Reference

IEEE Std 1149.1-2013, *IEEE Standard for Test Access Port and Boundary-Scan Architecture*.
