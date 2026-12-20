#!/usr/bin/env bash
# Shared build logic for both RTLPlayground upstreams.
# The upstream source is checked out fresh by the workflow into $SRC_DIR;
# this repo only carries workflows, config and patches.
#
# Required env:
#   SOURCE_NAME    jzhou | firmware   (used in artifact/release names)
#   SRC_DIR        upstream checkout directory
#   CONFIG_FILE    startup config embedded into the image (CONFIG=...)
#   PATCH_DIR      directory of *.patch applied to the upstream tree (may be empty)
# Optional env:
#   INPUT_MACHINES comma/space separated machines to build
#   MACHINES_FILE  fallback machine list, one per line: MACHINE [MAKE_ARGS...]
#   EXTRA_MAKE_ARGS extra make args appended for every machine
#   MAKE_INSTALLER true|false, also build the OEM web-upgrade installer image
#   DIST_DIR       output directory (default: dist)
set -euo pipefail

: "${SOURCE_NAME:?}" "${SRC_DIR:?}" "${CONFIG_FILE:?}" "${PATCH_DIR:?}"
DIST_DIR="${DIST_DIR:-dist}"
MAKE_INSTALLER="${MAKE_INSTALLER:-true}"

git config --global --add safe.directory '*' || true
SRC_DIR="$(cd "$SRC_DIR" && pwd)"
CONFIG_FILE="$(cd "$(dirname "$CONFIG_FILE")" && pwd)/$(basename "$CONFIG_FILE")"
mkdir -p "$DIST_DIR"
DIST_DIR="$(cd "$DIST_DIR" && pwd)"

# --- apply local patches (fail loudly if one no longer applies) -------------
shopt -s nullglob
patches=("$PATCH_DIR"/*.patch)
if [ "${#patches[@]}" -gt 0 ]; then
  for p in "${patches[@]}"; do
    echo "Applying patch: $p"
    git -C "$SRC_DIR" apply --check "$(cd "$(dirname "$p")" && pwd)/$(basename "$p")"
    git -C "$SRC_DIR" apply "$(cd "$(dirname "$p")" && pwd)/$(basename "$p")"
  done
  # Commit so the firmware version string does not get a -dirty suffix.
  git -C "$SRC_DIR" config user.name "rtlplayground-build"
  git -C "$SRC_DIR" config user.email "build@localhost"
  git -C "$SRC_DIR" add -A
  git -C "$SRC_DIR" commit -q -m "local patches from rtlplayground-build"
fi

UPSTREAM_SHA="$(git -C "$SRC_DIR" rev-parse HEAD)"
UPSTREAM_SHORT="$(git -C "$SRC_DIR" rev-parse --short HEAD)"
echo "Upstream commit: $UPSTREAM_SHA"

# --- patched SDCC toolchain (cached by the workflow) -------------------------
# Same prefix formula as installer/Makefile and the upstream Makefile.
SDCC_PREFIX="$SRC_DIR/toolchain/sdcc-$(cat "$SRC_DIR"/sdcc/* | cksum | cut -d' ' -f1)"
if [ ! -x "$SDCC_PREFIX/bin/sdcc" ]; then
  echo "Building patched SDCC into $SDCC_PREFIX"
  sh "$SRC_DIR/sdcc/build.sh" "$SDCC_PREFIX"
fi
export PATH="$SDCC_PREFIX/bin:$PATH"
sdcc --version | head -1

# --- machine list -------------------------------------------------------------
declare -a ENTRIES=()
if [ -n "${INPUT_MACHINES:-}" ]; then
  # shellcheck disable=SC2206
  ENTRIES=(${INPUT_MACHINES//,/ })
elif [ -n "${MACHINES_FILE:-}" ]; then
  while IFS= read -r line; do
    line="${line%%#*}"
    line="$(echo "$line" | xargs || true)"
    [ -n "$line" ] && ENTRIES+=("$line")
  done < "$MACHINES_FILE"
fi
if [ "${#ENTRIES[@]}" -eq 0 ]; then
  echo "ERROR: no machines to build (INPUT_MACHINES / MACHINES_FILE empty)" >&2
  exit 1
fi
echo "Machines: ${ENTRIES[*]}"

# --- build each machine --------------------------------------------------------
{
  echo "source: $SOURCE_NAME"
  echo "upstream_commit: $UPSTREAM_SHA"
  echo "config: $(basename "$CONFIG_FILE")"
  echo "machines:"
} > "$DIST_DIR/BUILD-INFO-$SOURCE_NAME.txt"

for entry in "${ENTRIES[@]}"; do
  # entry = "MACHINE [MAKE_ARGS...]", e.g. "PCB_K0402W_V1 FLASH_NO_DIO=1"
  read -r machine extra <<< "$entry"
  echo "=== Building $machine $extra ${EXTRA_MAKE_ARGS:-} ==="
  # shellcheck disable=SC2086
  make -C "$SRC_DIR" CI=1 MACHINE="$machine" CONFIG="$CONFIG_FILE" $extra ${EXTRA_MAKE_ARGS:-}

  bin="$(ls "$SRC_DIR/output/$machine"/rtlplayground-*.bin)"
  cp "$bin" "$DIST_DIR/$SOURCE_NAME-$(basename "$bin")"
  echo "  - $machine $extra" >> "$DIST_DIR/BUILD-INFO-$SOURCE_NAME.txt"

  if [ "$MAKE_INSTALLER" = "true" ]; then
    # installer wraps ../output/rtlplayground.bin (symlink to the image above)
    rm -f "$SRC_DIR/installer/output/rtlplayground_oem_upgrade.bin"
    make -C "$SRC_DIR/installer"
    cp "$SRC_DIR/installer/output/rtlplayground_oem_upgrade.bin" \
       "$DIST_DIR/$SOURCE_NAME-rtlplayground-oem-upgrade-$UPSTREAM_SHORT-$machine.bin"
  fi
done

(cd "$DIST_DIR" && sha256sum ./*.bin > "SHA256SUMS-$SOURCE_NAME.txt")
ls -lh "$DIST_DIR"
