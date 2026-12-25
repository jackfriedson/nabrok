#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BLOOD="${BLOOD:-$(command -v blood || echo "$HOME/.blood/bin/blood")}"
MISE="${MISE:-$(command -v mise || echo "$HOME/.local/bin/mise")}"

if [[ ! -x "$BLOOD" ]]; then
  echo "error: blood compiler not found (checked PATH and $HOME/.blood/bin/blood)" >&2
  exit 1
fi

if [[ ! -f "$REPO_ROOT/oracle/pants/src/rust/Cargo.toml" ]]; then
  echo "error: oracle/pants submodule is not initialized. Run: git submodule update --init" >&2
  exit 1
fi

OUT_DIR="$REPO_ROOT/build/ffi_bridge"
mkdir -p "$OUT_DIR"

echo "Building pkg/ffi_bridge staticlib and C header..."
(
  cd "$REPO_ROOT"
  "$BLOOD" build ffi_bridge \
    --emit staticlib \
    --emit-header "$OUT_DIR/nabrok_ffi.h" \
    -o "$OUT_DIR/libnabrok_ffi.a"
)

if [[ ! -s "$OUT_DIR/libnabrok_ffi.a" ]] || [[ ! -s "$OUT_DIR/nabrok_ffi.h" ]]; then
  echo "error: expected non-empty staticlib and header in $OUT_DIR" >&2
  exit 1
fi

export NABROK_FFI_LIB_DIR="$OUT_DIR"
export CARGO_NET_GIT_FETCH_WITH_CLI=true

echo "Running oracle/pants hashing shadow tests against $NABROK_FFI_LIB_DIR/libnabrok_ffi.a..."
if [[ -x "$MISE" ]]; then
  (
    cd "$REPO_ROOT"
    "$MISE" exec -- cargo test \
      --manifest-path "$REPO_ROOT/oracle/pants/src/rust/Cargo.toml" \
      -p hashing \
      --features nabrok-shadow \
      -- --nocapture
  )
else
  cargo test \
    --manifest-path "$REPO_ROOT/oracle/pants/src/rust/Cargo.toml" \
    -p hashing \
    --features nabrok-shadow \
    -- --nocapture
fi
