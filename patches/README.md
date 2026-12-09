# Patch Queue Conventions

Every patch stored in this directory must be:

1. **Focused & Single-Purpose:** Named `NNNN-short-topic.patch` (e.g., `0001-tu-autotune-xenia-edram.patch`), generated cleanly against the pinned `MESA_REF` in [../mesa.env](../mesa.env).
2. **Hypothesis-Driven:** Grounded in measured profiling data from `turnip-a740-xendroid-study` (never speculative flags or blind reverts).
3. **A/B Verified:** Measured on the AYN Thor (Adreno 740 @ 680 MHz) in XenDroid+ (`X-Men Origins: Wolverine`, stockade gate scene) for FPS, latency (`p50`/`p90`), GPU busy/clocks, peak thermals, and visual parity before merging into `series`.

## Applying Order

`patches/series` lists active patch filenames relative to `patches/`, one per line. Blank lines and `#` comments are ignored.
