#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
crate="$root/rust/arch-remote"
manifest="$crate/Cargo.toml"
case "${CARGO_TARGET_DIR:-}" in
    "") export CARGO_TARGET_DIR="$crate/target" ;;
    /*) ;;
    *) export CARGO_TARGET_DIR="$PWD/$CARGO_TARGET_DIR" ;;
esac

cargo fmt --check --manifest-path "$manifest"
cargo clippy --locked --manifest-path "$manifest" -- -D warnings
cargo test --locked --manifest-path "$manifest"
cargo build --locked --manifest-path "$manifest"
binary="$CARGO_TARGET_DIR/debug/nyvorel-arch-remote"
for test in "$crate"/tests/*_parity.py; do
    python3 "$test" "$binary"
done
python3 "$crate/tests/parity.py" "$binary"
python3 "$crate/tests/full_native_runtime.py" "$binary"
