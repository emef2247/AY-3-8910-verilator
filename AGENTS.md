# AGENTS.md — AY8910-verilator

- Purpose: render AY-3-8910/YM2149 (PSG) VGM files to WAV with an
  original Verilog core under Verilator. The RTL generates the sound;
  the C++ harness only decodes VGM, drives clocks/writes, and captures
  output (cycle-averaged per output sample).
- The core is a clean-room behavioural implementation from published
  datasheet behaviour. Do not import code from emulator cores; factual
  parameters (period formulas, LFSR taps, measured DAC levels) are the
  reference, implementations stay original.
- Build: `./build.sh` → `build/obj_dir/psg_sim`.
- Validate changes with `tests/make_probes.py` probes against libvgm
  vgm2wav renders (frequency, level ratios, noise autocorrelation,
  envelope period) before claiming behaviour.
