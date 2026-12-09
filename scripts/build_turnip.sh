#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

OVERRIDE_MESA_REF="${MESA_REF:-}"
OVERRIDE_PATCH_SERIES="${PATCH_SERIES:-}"
OVERRIDE_BUILD_TAG="${BUILD_TAG:-}"

# shellcheck source=../mesa.env
source "${REPO_ROOT}/mesa.env"

MESA_REF="${OVERRIDE_MESA_REF:-$MESA_REF}"
PATCH_SERIES="${OVERRIDE_PATCH_SERIES:-${REPO_ROOT}/patches/series}"
BUILD_TAG="${OVERRIDE_BUILD_TAG:-}"

WORKDIR="${REPO_ROOT}/workdir"
MESA_DIR="${WORKDIR}/mesa"
BUILD_DIR="${MESA_DIR}/build-android-aarch64"
PKG_DIR="${WORKDIR}/package"
DIST_DIR="${REPO_ROOT}/dist"

REQUIRED_TOOLS=(meson ninja patchelf unzip curl zip git python3)
for tool in "${REQUIRED_TOOLS[@]}"; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Error: Required tool '$tool' not found in PATH." >&2
    exit 1
  fi
done

NDK_ROOT="${ANDROID_NDK_LATEST_HOME:-${ANDROID_NDK_HOME:-}}"
if [[ -z "$NDK_ROOT" || ! -d "$NDK_ROOT" ]]; then
  echo "Error: Set ANDROID_NDK_LATEST_HOME or ANDROID_NDK_HOME to a valid Android NDK directory." >&2
  exit 1
fi

NDK_BIN="${NDK_ROOT}/toolchains/llvm/prebuilt/linux-x86_64/bin"
if [[ ! -x "${NDK_BIN}/aarch64-linux-android${SDK_VER}-clang++" ]]; then
  echo "Error: NDK toolchain binary not found at ${NDK_BIN}/aarch64-linux-android${SDK_VER}-clang++" >&2
  exit 1
fi

rm -rf "$WORKDIR" "$DIST_DIR"
mkdir -p "$WORKDIR" "$MESA_DIR" "$PKG_DIR" "$DIST_DIR"

echo "[1/5] Fetching Mesa ref '${MESA_REF}' from ${MESA_REPO}..."
git -C "$MESA_DIR" init -q
git -C "$MESA_DIR" remote add origin "$MESA_REPO"
if ! git -C "$MESA_DIR" fetch --depth=1 origin "$MESA_REF"; then
  echo "[fetch] Shallow fetch of '${MESA_REF}' failed; falling back to treeless fetch..."
  git -C "$MESA_DIR" fetch --filter=blob:none origin
fi
git -C "$MESA_DIR" checkout -q FETCH_HEAD || git -C "$MESA_DIR" checkout -q "$MESA_REF"

COMMIT_FULL="$(git -C "$MESA_DIR" rev-parse HEAD)"
COMMIT_SHORT="$(git -C "$MESA_DIR" rev-parse --short HEAD)"
MESA_VERSION="$(tr -d '[:space:]' < "${MESA_DIR}/VERSION")"
VULKAN_VERSION="$(python3 - "${MESA_DIR}/include/vulkan/vulkan_core.h" <<'PY'
import re, sys
txt = open(sys.argv[1], encoding="utf-8").read()
m_api = re.search(r"VK_HEADER_VERSION_COMPLETE\s+VK_MAKE_API_VERSION\(\s*\d+\s*,\s*(\d+)\s*,\s*(\d+)\s*,", txt)
m_pat = re.search(r"#define\s+VK_HEADER_VERSION\s+(\d+)", txt)
if m_api and m_pat:
    print(f"{m_api.group(1)}.{m_api.group(2)}.{m_pat.group(1)}")
else:
    print("1.4")
PY
)"
echo "[mesa] Commit: ${COMMIT_FULL} (${COMMIT_SHORT}), Mesa ${MESA_VERSION}, Vulkan ${VULKAN_VERSION}"

APPLIED_PATCHES=()
if [[ -f "$PATCH_SERIES" ]]; then
  echo "[2/5] Applying patch series from ${PATCH_SERIES}..."
  while IFS= read -r raw_line || [[ -n "$raw_line" ]]; do
    line="$(echo "$raw_line" | sed 's/#.*//' | xargs)"
    [[ -z "$line" ]] && continue
    patch_file="${REPO_ROOT}/patches/${line}"
    if [[ ! -f "$patch_file" ]]; then
      echo "Error: Patch file missing: ${patch_file}" >&2
      exit 1
    fi
    echo "  -> Applying ${line}"
    git -C "$MESA_DIR" apply --check "$patch_file"
    git -C "$MESA_DIR" apply "$patch_file"
    APPLIED_PATCHES+=("$line")
  done < "$PATCH_SERIES"
else
  echo "[2/5] No patch series file found; building clean upstream Mesa."
fi

echo "[3/5] Configuring Meson cross-file for Android aarch64 (SDK ${SDK_VER})..."
CC_WRAPPER=""
if command -v ccache >/dev/null 2>&1; then
  CC_WRAPPER="'ccache', "
fi

CROSS_FILE="${MESA_DIR}/android-aarch64.cross"
cat > "$CROSS_FILE" <<EOF
[binaries]
ar = '${NDK_BIN}/llvm-ar'
c = [${CC_WRAPPER}'${NDK_BIN}/aarch64-linux-android${SDK_VER}-clang']
cpp = [${CC_WRAPPER}'${NDK_BIN}/aarch64-linux-android${SDK_VER}-clang++', '-fno-exceptions', '-fno-unwind-tables', '-fno-asynchronous-unwind-tables', '--start-no-unused-arguments', '-static-libstdc++', '--end-no-unused-arguments']
c_ld = 'lld'
cpp_ld = 'lld'
strip = '${NDK_BIN}/llvm-strip'
pkgconfig = ['env', 'PKG_CONFIG_LIBDIR=NDKDIR/pkgconfig', '/usr/bin/pkg-config']

[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'armv8'
endian = 'little'
EOF

echo "[4/5] Building Turnip Vulkan driver (freedreno, kgsl, LTO)..."
meson setup "$BUILD_DIR" "$MESA_DIR" \
  --cross-file "$CROSS_FILE" \
  -Dbuildtype=release \
  -Dplatforms=android \
  -Dplatform-sdk-version="$SDK_VER" \
  -Dandroid-stub=true \
  -Dgallium-drivers= \
  -Dvulkan-drivers=freedreno \
  -Dvulkan-beta=true \
  -Dfreedreno-kmds=kgsl \
  -Db_lto=true \
  -Degl=disabled

ninja -C "$BUILD_DIR"

BUILT_SO="${BUILD_DIR}/src/freedreno/vulkan/libvulkan_freedreno.so"
if [[ ! -f "$BUILT_SO" ]]; then
  echo "Error: Build succeeded but ${BUILT_SO} was not generated." >&2
  exit 1
fi

echo "[5/5] Packaging AdrenoTools driver archive..."
cp "$BUILT_SO" "${PKG_DIR}/libvulkan_freedreno.so"
patchelf --set-soname libvulkan_freedreno.so "${PKG_DIR}/libvulkan_freedreno.so"
"${NDK_BIN}/llvm-strip" --strip-unneeded "${PKG_DIR}/libvulkan_freedreno.so"

TAG_SUFFIX=""
if [[ -n "$BUILD_TAG" ]]; then
  TAG_SUFFIX="-${BUILD_TAG}"
fi
ZIP_NAME="${DRIVER_NAME_PREFIX}-${COMMIT_SHORT}${TAG_SUFFIX}.zip"

python3 - "${PKG_DIR}/meta.json" "$DRIVER_NAME_PREFIX" "$COMMIT_SHORT" "$TAG_SUFFIX" "$MESA_VERSION" "$VULKAN_VERSION" "$MIN_API" "${APPLIED_PATCHES[*]:-none}" <<'PY'
import json, sys
out_path, prefix, commit_short, tag_suffix, mesa_ver, vk_ver, min_api, patches = sys.argv[1:]
name = f"{prefix} {commit_short}{tag_suffix}"
desc = f"Mesa {mesa_ver} ({commit_short}); patches: {patches}"
meta = {
    "schemaVersion": 1,
    "name": name,
    "description": desc,
    "author": "gbazan92",
    "packageVersion": "1",
    "vendor": "Mesa",
    "driverVersion": f"{mesa_ver}/vk{vk_ver}",
    "minApi": int(min_api),
    "libraryName": "libvulkan_freedreno.so",
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(meta, f, indent=2)
    f.write("\n")
PY

(cd "$PKG_DIR" && zip -9 -q "${DIST_DIR}/${ZIP_NAME}" meta.json libvulkan_freedreno.so)
(cd "$DIST_DIR" && sha256sum "$ZIP_NAME" > SHA256SUMS.txt)

echo "Built package: ${DIST_DIR}/${ZIP_NAME}"
cat "${DIST_DIR}/SHA256SUMS.txt"
