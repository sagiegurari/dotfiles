#!/bin/bash
# Codespaces dotfiles: Rust toolchain + cargo-make for all repos
set -e

if ! command -v cargo > /dev/null 2>&1; then
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
fi
export PATH="$HOME/.cargo/bin:$PATH"

# Make cargo available in future shells (bash and zsh)
for rc in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile"; do
  touch "$rc"
  grep -q '.cargo/bin' "$rc" || echo 'export PATH="$HOME/.cargo/bin:$PATH"' >> "$rc"
done

rustup toolchain install stable beta nightly
rustup default stable

if ! command -v cargo-make > /dev/null 2>&1; then
  # From git until the next crates.io release fixes the yanked zip dependency
  cargo install --git https://github.com/sagiegurari/cargo-make cargo-make
fi

echo "Rust setup done: $(cargo --version), $(cargo make --version)"

# md-inc (used by cargo-make readme-include-files) does not compile on
# current rustc (lexical-core); build it with an older toolchain.
if ! command -v md-inc > /dev/null 2>&1; then
  rustup toolchain install 1.85.0 --profile minimal
  cargo +1.85.0 install md-inc
fi

# redis-server for simple_redis tests during publish flow
if ! command -v redis-server > /dev/null 2>&1; then
  sudo apt-get update -qq && sudo apt-get install -y -qq redis-server || true
fi
