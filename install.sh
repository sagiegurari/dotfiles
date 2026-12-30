#!/bin/bash
# Codespaces dotfiles: install only what the workspace repo type needs,
# so unrelated repos do not pay for every toolchain on startup.
# NOTE (mode): keep this file executable (git mode 100755). Editing it in
# the GitHub web editor preserves the existing mode; if it is ever
# recreated, restore the executable bit or Codespaces may not run it.
# Deliberately no `set -e`: one failing optional section (especially VS
# Code extensions) must not abort the rest. Failures are logged as WARN.
set -uo pipefail

log() { echo "[dotfiles] $*"; }
warn() { echo "[dotfiles] WARN: $*" >&2; }

# --- Detect workspace -------------------------------------------------------
# Dotfiles are cloned to ~/dotfiles and this script's cwd is not reliable;
# the checked-out repo lives under /workspaces/<repo> in Codespaces.
WORKSPACE=""
if [ -n "${CODESPACE_VSCODE_FOLDER:-}" ] && [ -d "$CODESPACE_VSCODE_FOLDER" ]; then
  WORKSPACE="$CODESPACE_VSCODE_FOLDER"
elif [ -d /workspaces ]; then
  for dir in /workspaces/*/; do
    if [ -d "$dir" ]; then
      WORKSPACE="${dir%/}"
      break
    fi
  done
fi
if [ -z "$WORKSPACE" ]; then
  WORKSPACE="$(pwd)"
fi
log "workspace: $WORKSPACE (cwd: $(pwd))"

# --- Detect repo type -------------------------------------------------------
has_root() { [ -e "$WORKSPACE/$1" ]; }
has_root_glob() { compgen -G "$WORKSPACE/$1" > /dev/null 2>&1; }
# Bounded search for markers that may live below the root, skipping heavy dirs.
has_file_named() {
  find "$WORKSPACE" -maxdepth 4 \
    \( -name .git -o -name node_modules -o -name target \) -prune -o \
    -type f -name "$1" -print -quit 2>/dev/null | grep -q .
}

IS_RUST=0; IS_JAVA=0; IS_R=0; IS_NODE=0; IS_C=0; NEED_REDIS=0
if has_root Cargo.toml; then IS_RUST=1; fi
if has_root pom.xml || has_root_glob 'build.gradle*' || has_file_named '*.java'; then IS_JAVA=1; fi
if has_root DESCRIPTION || has_root_glob '*.Rproj' || has_file_named '*.Rproj'; then IS_R=1; fi
if has_root package.json; then IS_NODE=1; fi
if has_root CMakeLists.txt; then IS_C=1; fi

case "$(basename "$WORKSPACE")" in
  simple_redis|multiple-redis) NEED_REDIS=1 ;;
esac
if [ "$NEED_REDIS" -eq 0 ]; then
  for manifest in Cargo.toml package.json pom.xml build.gradle build.gradle.kts; do
    if [ -f "$WORKSPACE/$manifest" ] && grep -qi redis "$WORKSPACE/$manifest"; then
      NEED_REDIS=1
      break
    fi
  done
fi

TYPES=""
[ "$IS_RUST" -eq 1 ] && TYPES="$TYPES rust"
[ "$IS_JAVA" -eq 1 ] && TYPES="$TYPES java"
[ "$IS_R" -eq 1 ] && TYPES="$TYPES r"
[ "$IS_NODE" -eq 1 ] && TYPES="$TYPES node"
[ "$IS_C" -eq 1 ] && TYPES="$TYPES c"
[ "$NEED_REDIS" -eq 1 ] && TYPES="$TYPES redis"
if [ -z "$TYPES" ]; then
  log "detected types: none (unknown/no workspace) - basics only, skipping heavy installs"
else
  log "detected types:$TYPES"
fi

# --- Shared helpers ---------------------------------------------------------
APT_UPDATED=0
apt_install() {
  if [ "$APT_UPDATED" -eq 0 ]; then
    sudo apt-get update -qq || return 1
    APT_UPDATED=1
  fi
  sudo apt-get install -y -qq "$@"
}

ubuntu_codename() {
  local codename
  codename="$(awk -F= '/^VERSION_CODENAME=/{gsub(/"/, "", $2); print $2}' /etc/os-release 2>/dev/null)"
  if [ -z "$codename" ] && command -v lsb_release > /dev/null 2>&1; then
    codename="$(lsb_release -cs 2>/dev/null || true)"
  fi
  printf '%s' "$codename"
}

# add_rc_line <grep-pattern> <line>
add_rc_line() {
  local rc
  for rc in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile"; do
    touch "$rc" 2>/dev/null || continue
    grep -q "$1" "$rc" 2>/dev/null || echo "$2" >> "$rc"
  done
}

# Extensions are always non-fatal and skipped without the code CLI.
install_extensions() {
  command -v code > /dev/null 2>&1 || return 0
  local extension
  for extension in "$@"; do
    code --install-extension "$extension" > /dev/null 2>&1 || true
  done
}

# --- Basics (every repo, including unknown) ---------------------------------
mkdir -p "$HOME/.local/bin" 2>/dev/null || true
add_rc_line '.local/bin' 'export PATH="$HOME/.local/bin:$PATH"'

# --- Rust (Cargo.toml only) -------------------------------------------------
# Stable only: beta/nightly were the biggest startup cost and are not
# needed day to day; install on demand with `rustup toolchain install beta`.
if [ "$IS_RUST" -eq 1 ]; then
  if ! command -v cargo > /dev/null 2>&1; then
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain stable || warn "rustup install failed"
  fi
  export PATH="$HOME/.cargo/bin:$PATH"
  add_rc_line '.cargo/bin' 'export PATH="$HOME/.cargo/bin:$PATH"'

  if command -v rustup > /dev/null 2>&1; then
    if ! rustup toolchain list 2>/dev/null | grep -q '^stable'; then
      rustup toolchain install stable --profile minimal || warn "stable toolchain install failed"
    fi
    rustup default 2>/dev/null | grep -q '^stable' || rustup default stable || true
    installed_components="$(rustup component list --toolchain stable --installed 2>/dev/null || true)"
    if ! printf '%s\n' "$installed_components" | grep -q '^clippy' || ! printf '%s\n' "$installed_components" | grep -q '^rustfmt'; then
      rustup component add --toolchain stable clippy rustfmt || warn "clippy/rustfmt install failed"
    fi
  fi

  # From crates.io (not a git build) for speed.
  if ! command -v cargo-make > /dev/null 2>&1 && command -v cargo > /dev/null 2>&1; then
    cargo install cargo-make || warn "cargo-make install failed"
  fi

  # md-inc (used by cargo-make readme-include-files) does not compile on
  # current rustc (lexical-core); build it with an older toolchain.
  if ! command -v md-inc > /dev/null 2>&1; then
    if command -v rustup > /dev/null 2>&1; then
      rustup toolchain install 1.85.0 --profile minimal && cargo +1.85.0 install md-inc || warn "md-inc install failed"
    else
      warn "md-inc skipped: rustup not available"
    fi
  fi
  log "Rust setup done: $(cargo --version 2>/dev/null || echo 'cargo missing'), $(cargo make --version 2>/dev/null || echo 'cargo-make missing')"
  install_extensions rust-lang.rust-analyzer tamasfe.even-better-toml
fi

# --- Redis (only when the repo mentions it) ---------------------------------
if [ "$NEED_REDIS" -eq 1 ] && ! command -v redis-server > /dev/null 2>&1; then
  apt_install redis-server || warn "redis-server install failed"
fi

# --- Java (pom.xml / build.gradle* / *.java only) ---------------------------
# Temurin 21 + Maven by default; also install 17 only when the build files
# ask for Java 17, instead of always installing two JDKs.
if [ "$IS_JAVA" -eq 1 ]; then
  NEED_JAVA17=0
  for build_file in pom.xml build.gradle build.gradle.kts; do
    if [ -f "$WORKSPACE/$build_file" ] && grep -Eq '(java\.version|maven\.compiler\.[a-z]+|<release>|sourceCompatibility|targetCompatibility|languageVersion|JavaLanguageVersion\.of)[^0-9]*17([^0-9]|$)' "$WORKSPACE/$build_file"; then
      NEED_JAVA17=1
      break
    fi
  done
  log "Java: Temurin 21 default, Java 17 also needed: $NEED_JAVA17"

  java_missing=0
  dpkg -s temurin-21-jdk > /dev/null 2>&1 || java_missing=1
  command -v mvn > /dev/null 2>&1 || java_missing=1
  if [ "$NEED_JAVA17" -eq 1 ]; then
    dpkg -s temurin-17-jdk > /dev/null 2>&1 || java_missing=1
  fi

  if [ "$java_missing" -eq 1 ]; then
    apt_install wget apt-transport-https gpg || warn "Java prerequisites install failed"
    wget -qO - https://packages.adoptium.net/artifactory/api/gpg/key/public | gpg --dearmor --yes | sudo tee /etc/apt/trusted.gpg.d/adoptium.gpg > /dev/null || warn "Adoptium key install failed"
    echo "deb https://packages.adoptium.net/artifactory/deb $(ubuntu_codename) main" | sudo tee /etc/apt/sources.list.d/adoptium.list > /dev/null
    APT_UPDATED=0
    if [ "$NEED_JAVA17" -eq 1 ]; then
      apt_install temurin-17-jdk temurin-21-jdk maven || warn "Java/Maven install failed"
    else
      apt_install temurin-21-jdk maven || warn "Java/Maven install failed"
    fi
  fi

  # Default to Temurin 21; 17 (when installed) stays under /usr/lib/jvm/temurin-17-jdk-*
  JAVA_HOME="$(ls -d /usr/lib/jvm/temurin-21-jdk-* 2>/dev/null | head -n 1)"
  if [ -n "$JAVA_HOME" ]; then
    sudo update-java-alternatives --set "$(basename "$JAVA_HOME")" > /dev/null 2>&1 || true
    export JAVA_HOME
    add_rc_line '^export JAVA_HOME=' "export JAVA_HOME=\"$JAVA_HOME\""
  fi
  log "Java setup done: $(java -version 2>&1 | head -n 1), $(mvn --version 2>/dev/null | head -n 1)"
  # Extension Pack for Java includes Maven for Java, Language Support,
  # Debugger, Test Runner and Project Manager.
  install_extensions vscjava.vscode-java-pack vscjava.vscode-maven
fi

# --- R (DESCRIPTION / *.Rproj only) -----------------------------------------
if [ "$IS_R" -eq 1 ]; then
  R_CODENAME="$(ubuntu_codename)"
  # Posit Package Manager serves prebuilt Linux binaries (much faster than
  # compiling from CRAN source); fall back to CRAN elsewhere / on failure.
  case "$R_CODENAME" in
    jammy|noble) R_REPO="https://packagemanager.posit.co/cran/__linux__/${R_CODENAME}/latest" ;;
    *) R_REPO="https://cloud.r-project.org" ;;
  esac
  log "R: codename '${R_CODENAME}', package repo $R_REPO"

  # Latest CRAN R (>= 4.5 where available) plus R CMD check / devtools, incl. heavy texlive-* (PDF manual, incl. texlive-fonts-extra for inconsolata.sty) + tidy (HTML) for --as-cran (R repos only)
  # system dependencies. Skipped when R is already present (idempotent reruns).
  if ! command -v Rscript > /dev/null 2>&1 && command -v apt-get > /dev/null 2>&1; then
    apt_install --no-install-recommends ca-certificates curl gnupg lsb-release software-properties-common || warn "R prerequisites install failed"
    case "$R_CODENAME" in
      jammy|noble)
        curl -fsSL https://cloud.r-project.org/bin/linux/ubuntu/marutter_pubkey.asc | sudo gpg --dearmor --yes -o /usr/share/keyrings/cran-archive-keyring.gpg || warn "CRAN key install failed"
        echo "deb [signed-by=/usr/share/keyrings/cran-archive-keyring.gpg] https://cloud.r-project.org/bin/linux/ubuntu ${R_CODENAME}-cran40/" | sudo tee /etc/apt/sources.list.d/cran-r.list > /dev/null
        APT_UPDATED=0
        ;;
      *)
        log "Unsupported Ubuntu codename '${R_CODENAME}' for CRAN apt repo; using distro R packages"
        ;;
    esac
    apt_install --no-install-recommends r-base r-base-dev build-essential libcurl4-openssl-dev libssl-dev libxml2-dev libfontconfig1-dev libharfbuzz-dev libfribidi-dev libfreetype6-dev libpng-dev libtiff5-dev libjpeg-dev libuv1-dev pandoc texlive-latex-recommended texlive-fonts-recommended texlive-latex-extra texlive-fonts-extra tidy || warn "R install failed"
  fi

  # R packages in the user library (only missing ones are installed).
  # `Rscript -` reads the heredoc from stdin (plain `Rscript` prints usage).
  if command -v Rscript > /dev/null 2>&1; then
    R_REPO="$R_REPO" Rscript - <<'RSCRIPT' || warn "R package install failed"
lib <- Sys.getenv("R_LIBS_USER")
if (!nzchar(lib)) {
  lib <- file.path(Sys.getenv("HOME"), "R", "library")
}
dir.create(lib, recursive = TRUE, showWarnings = FALSE)
.libPaths(c(lib, .libPaths()))
# Required for Posit Package Manager to serve Linux binaries.
options(HTTPUserAgent = sprintf("R/%s R (%s)", getRversion(), paste(getRversion(), R.version["platform"], R.version["arch"], R.version["os"])))
packages <- c("devtools", "rcmdcheck", "testthat", "roxygen2", "knitr", "rmarkdown", "lintr", "styler", "covr", "pkgdown", "formatR", "Rd2md")
missing <- setdiff(packages, rownames(installed.packages(lib.loc = lib)))
repo <- Sys.getenv("R_REPO", "https://cloud.r-project.org")
if (length(missing) > 0) {
  install.packages(missing, lib = lib, repos = repo, Ncpus = max(1L, parallel::detectCores()))
}
still_missing <- setdiff(packages, rownames(installed.packages(lib.loc = lib)))
if (length(still_missing) > 0 && repo != "https://cloud.r-project.org") {
  install.packages(still_missing, lib = lib, repos = "https://cloud.r-project.org", Ncpus = max(1L, parallel::detectCores()))
  still_missing <- setdiff(packages, rownames(installed.packages(lib.loc = lib)))
}
if (length(still_missing) > 0) {
  warning("R packages not installed: ", paste(still_missing, collapse = ", "))
}
RSCRIPT
    log "R setup done: $(R --version 2>/dev/null | head -n 1)"
  fi
  install_extensions REditorSupport.r RDebugger.r-debugger
fi

# --- Node (package.json only): runtime comes from the image -----------------
if [ "$IS_NODE" -eq 1 ]; then
  log "Node setup: using image runtime ($(node --version 2>/dev/null || echo 'node not found')), extensions only"
  install_extensions dbaeumer.vscode-eslint esbenp.prettier-vscode
fi

# --- C/C++ (CMakeLists.txt only) --------------------------------------------
if [ "$IS_C" -eq 1 ]; then
  c_missing=0
  for tool in cmake ninja clang-format cppcheck; do
    command -v "$tool" > /dev/null 2>&1 || c_missing=1
  done
  if [ "$c_missing" -eq 1 ]; then
    apt_install cmake ninja-build clang-format cppcheck || warn "C/C++ tools install failed"
  fi
  log "C setup done: $(cmake --version 2>/dev/null | head -n 1)"
  install_extensions ms-vscode.cpptools ms-vscode.cmake-tools
fi

log "dotfiles setup done (types:${TYPES:- none})"
exit 0
