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

# Java: Temurin 17 + 21 (21 default) and Maven
if ! dpkg -s temurin-17-jdk > /dev/null 2>&1 || ! dpkg -s temurin-21-jdk > /dev/null 2>&1 || ! command -v mvn > /dev/null 2>&1; then
  sudo apt-get update -qq
  sudo apt-get install -y -qq wget apt-transport-https gpg
  wget -qO - https://packages.adoptium.net/artifactory/api/gpg/key/public | gpg --dearmor | sudo tee /etc/apt/trusted.gpg.d/adoptium.gpg > /dev/null
  echo "deb https://packages.adoptium.net/artifactory/deb $(awk -F= '/^VERSION_CODENAME/{print$2}' /etc/os-release) main" | sudo tee /etc/apt/sources.list.d/adoptium.list > /dev/null
  sudo apt-get update -qq
  sudo apt-get install -y -qq temurin-17-jdk temurin-21-jdk maven
fi

# Default to Temurin 21; 17 remains under /usr/lib/jvm/temurin-17-jdk-*
JAVA_HOME="$(ls -d /usr/lib/jvm/temurin-21-jdk-* 2>/dev/null | head -n 1)"
if [ -n "$JAVA_HOME" ]; then
  sudo update-java-alternatives --set "$(basename "$JAVA_HOME")" > /dev/null 2>&1 || true
  export JAVA_HOME
  for rc in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile"; do
    touch "$rc"
    grep -q '^export JAVA_HOME=' "$rc" || echo "export JAVA_HOME=\"$JAVA_HOME\"" >> "$rc"
  done
fi
echo "Java setup done: $(java -version 2>&1 | head -n 1), $(mvn --version | head -n 1)"

# VS Code Java extensions (Extension Pack for Java includes Maven for Java,
# Language Support, Debugger, Test Runner and Project Manager)
if command -v code > /dev/null 2>&1; then
  for extension in vscjava.vscode-java-pack vscjava.vscode-maven; do
    code --install-extension "$extension" > /dev/null 2>&1 || true
  done
fi

# R: latest CRAN R (>= 4.5 where available) for R package development
# (e.g. scriptexec), including R CMD check / devtools system dependencies.
if command -v apt-get > /dev/null 2>&1; then
  sudo apt-get update -qq
  sudo apt-get install -y -qq --no-install-recommends ca-certificates curl gnupg lsb-release software-properties-common
  R_CODENAME="$(lsb_release -cs 2>/dev/null || true)"
  case "$R_CODENAME" in
    jammy|noble)
      curl -fsSL https://cloud.r-project.org/bin/linux/ubuntu/marutter_pubkey.asc | sudo gpg --dearmor --yes -o /usr/share/keyrings/cran-archive-keyring.gpg
      echo "deb [signed-by=/usr/share/keyrings/cran-archive-keyring.gpg] https://cloud.r-project.org/bin/linux/ubuntu ${R_CODENAME}-cran40/" | sudo tee /etc/apt/sources.list.d/cran-r.list > /dev/null
      ;;
    *)
      echo "Unsupported Ubuntu codename '${R_CODENAME}' for CRAN apt repo; using distro R packages"
      ;;
  esac
  sudo apt-get update -qq
  sudo apt-get install -y -qq --no-install-recommends r-base r-base-dev build-essential libcurl4-openssl-dev libssl-dev libxml2-dev libfontconfig1-dev libharfbuzz-dev libfribidi-dev libfreetype6-dev libpng-dev libtiff5-dev libjpeg-dev pandoc
fi

# R packages in the user library (only missing ones are installed).
if command -v Rscript > /dev/null 2>&1; then
  Rscript - <<'RSCRIPT'
lib <- Sys.getenv("R_LIBS_USER")
if (!nzchar(lib)) {
  lib <- file.path(Sys.getenv("HOME"), "R", "library")
}
dir.create(lib, recursive = TRUE, showWarnings = FALSE)
.libPaths(c(lib, .libPaths()))
packages <- c("devtools", "rcmdcheck", "testthat", "roxygen2", "knitr", "rmarkdown", "lintr", "styler", "covr", "pkgdown")
installed <- rownames(installed.packages(lib.loc = lib))
missing <- setdiff(packages, installed)
if (length(missing) > 0) {
  install.packages(missing, lib = lib, repos = "https://cloud.r-project.org", Ncpus = max(1L, parallel::detectCores()))
}
still_missing <- setdiff(packages, rownames(installed.packages(lib.loc = lib)))
if (length(still_missing) > 0) {
  warning("R packages not installed: ", paste(still_missing, collapse = ", "))
}
RSCRIPT
  echo "R setup done: $(R --version 2>/dev/null | head -n 1)"
fi

# VS Code R extensions (if the code CLI is available)
if command -v code > /dev/null 2>&1; then
  for extension in REditorSupport.r RDebugger.r-debugger; do
    code --install-extension "$extension" > /dev/null 2>&1 || true
  done
fi
