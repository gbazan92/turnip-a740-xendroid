# TurnipA740-XenDroid

Custom Mesa Turnip Vulkan driver patch queue and GitHub Actions AdrenoTools builder targeting the **Qualcomm Adreno 740 (Snapdragon 8 Gen 2 / QCS8550)** on **XenDroid+** (Xbox 360 emulation).

## Architecture

Instead of maintaining a multi-gigabyte monolithic Mesa mirror, this repository pins an upstream Mesa commit in [mesa.env](mesa.env) and tracks focused, reviewable patches in [`patches/`](patches/README.md). Every build fetches the pinned Mesa commit, applies the active series in `patches/series`, cross-compiles `libvulkan_freedreno.so` for `aarch64` Android (KGSL), and packages an AdrenoTools-compatible `.zip`.

## Repository Layout

```text
.
├── .github/workflows/
│   └── build-turnip.yml   # GitHub Actions cross-build & optional release
├── patches/
│   ├── README.md          # Patch conventions and A/B benchmark requirements
│   └── series             # Ordered list of active patches applied on top of MESA_REF
├── scripts/
│   └── build_turnip.sh    # Local/CI Meson + Android NDK cross-compile & packaging script
└── mesa.env               # Pinned Mesa repository, commit SHA, NDK target SDK, and naming
```

## Building via GitHub Actions

1. Push changes to `patches/**` or `mesa.env`, or trigger **Build Turnip (Adreno 740)** manually via `workflow_dispatch`.
2. Optional `workflow_dispatch` inputs:
   - `mesa_ref`: override the commit/branch in `mesa.env`
   - `build_tag`: suffix added to the packaged driver name and `.zip`
   - `create_release`: publish a GitHub Release with the `.zip` and `SHA256SUMS.txt`
3. Download the `.zip` artifact or release asset and import it directly in XenDroid+ (**Drivers -> Install**).

## Companion Study Repository

All AYN Thor telemetry, `xe.log` bottleneck analysis, and A/B Wolverine stockade-gate benchmarks live in `turnip-a740-xendroid-study`.
