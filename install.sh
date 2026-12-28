#!/bin/bash
# Codespaces dotfiles: Rust toolchain + cargo-make for all repos
set -e

if ! command -v cargo &> /dev/null; then
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
fi
source "$HOME/.cargo/env"

rustup toolchain install stable beta nightly
rustup default stable

if ! command -v cargo-make &> /dev/null; then
  # From git until the next crates.io release fixes the yanked zip dependency
  cargo install --git https://github.com/sagiegurari/cargo-make
fi
