# AY8910-verilator

A clean-room AY-3-8910 / YM2149 compatible PSG core in Verilog, with a
Verilator harness that renders VGM files to WAV.

This is an original implementation written from the published
datasheet behaviour of the chip. It is **not** derived from decap
analysis and does not claim cycle-level equivalence with real silicon;
it is a behavioural compatible core, in the same category as other
compatible PSG implementations. The DAC level tables follow published
hardware measurements (the AY-3-8910 table pairs adjacent envelope
steps; the YM2149 table is the smoother one) and are selected from the
VGM header chip-type flag or `--ay` / `--ym`.

Implemented behaviour:

- 3 tone channels, 12-bit period, f = clock / (16 * TP)
- Noise generator, 17-bit LFSR (taps at bits 0 and 3),
  one shift every 16 * NP clocks
- Envelope generator, 16-bit period, 32 steps per cycle,
  all 16 CONT/ATT/ALT/HOLD shapes; writing R13 restarts the shape
- Per-channel tone/noise mixer gates and 32-entry level DAC
- Register write masks as on the real chip

## Build

```sh
./build.sh        # produces build/obj_dir/psg_sim
```

## Run

```sh
build/obj_dir/psg_sim INPUT.vgm --output OUT.wav [--ay|--ym]
```

The chip clock and chip type come from the VGM header (AY8910 clock
field at 0x74). Output is 44.1 kHz 16-bit mono WAV; the harness
averages the core output over each output sample's chip cycles.

## Validation

`tests/make_probes.py` generates probe VGMs (single tone, level
steps, noise, envelope shapes). Renders were compared against libvgm
(vgm2wav, emu2149 core):

- Tone frequency and fixed-volume level ratios match the reference
  (level ratios follow the AY table exactly).
- Noise autocorrelation profile matches the reference.
- Envelope cycle period matches (0.2929 s measured on both for
  EP = 0x0800, shape 8).
- On a PSG-only test stream, short-time spectrum correlation with
  the reference render is 0.99.

Known differences from emu2149: tone phase after reset, and the
TP <= 1 corner (this core produces the datasheet square wave where
emu2149 holds the output high).
