#!/bin/bash
# Rust toolchain. Runs before files are applied so the Brewfile's `cargo` entries find cargo.
# Projects pinning a nightly via rust-toolchain.toml get it installed by rustup on first use.
set -euo pipefail

if [ ! -x "$HOME/.cargo/bin/rustup" ]; then
  # --no-modify-path: the managed ~/.zshenv already sources ~/.cargo/env.
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --default-toolchain stable
fi

rustup="$HOME/.cargo/bin/rustup"
"$rustup" toolchain list | grep -q '^stable' || "$rustup" toolchain install stable --profile default
"$rustup" component add rust-src rust-analyzer --toolchain stable
