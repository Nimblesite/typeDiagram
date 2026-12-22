#!/usr/bin/env bash
# Installs everything typeDiagram needs and runs no check. The dev container,
# Claude Code cloud (CLOUD-SETUP.md and .claude/settings.json), Google
# Antigravity Remote Agents (.agents/environment.json), and Codex Cloud all run
# it, so it is safe to run again.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
export DEBIAN_FRONTEND=noninteractive

NODE_MAJOR=22
NODE_VERSION=22.24.0
CARGO_BIN="${CARGO_HOME:-$HOME/.cargo}/bin"
export PATH="$CARGO_BIN:$PATH"

as_root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; }

install_node() {
  local arch=x64 tmp
  case "$(node --version 2>/dev/null || true)" in "v${NODE_MAJOR}."*) return ;; esac
  [ "$(uname -m)" = x86_64 ] || arch=arm64
  tmp="$(mktemp -d)"
  curl -fsSL --retry 3 "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${arch}.tar.xz" -o "$tmp/node.tar.xz"
  as_root tar -xJf "$tmp/node.tar.xz" -C /usr/local --strip-components=1 --no-same-owner
  rm -rf "$tmp"
}

install_rust() {
  if ! command -v rustup >/dev/null; then
    curl -fsSL --retry 3 https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal --default-toolchain stable
  fi
  rustup toolchain install stable --profile minimal --component clippy,rustfmt
  rustup default stable
}

install_npm_deps() {
  local stamp="node_modules/.setup-lock.sha256" current
  current="$(sha256sum package-lock.json | awk '{print $1}')"
  if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$current" ]; then
    return
  fi
  npm ci
  printf '%s\n' "$current" > "$stamp"
}

install_playwright() {
  local cache_dir="${PLAYWRIGHT_BROWSERS_PATH:-$HOME/.cache/ms-playwright}"
  if [ -d "$cache_dir" ] && find "$cache_dir" -maxdepth 2 -name 'chromium-*' | grep -q .; then
    return
  fi
  npx --workspace=@typediagram/web playwright install chromium --with-deps
}

if [ "$(uname -s)" = Linux ]; then
  if ! command -v make >/dev/null || ! command -v curl >/dev/null || ! command -v xz >/dev/null; then
    as_root apt-get update
    as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y \
      -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
      build-essential ca-certificates curl make xz-utils
  fi
  install_node & pid_node=$!
  install_rust & pid_rust=$!
  failed=0
  wait "$pid_node" || failed=1
  wait "$pid_rust" || failed=1
  [ "$failed" = 0 ] || exit 1
else
  install_rust
fi

install_npm_deps
if [ "$(uname -s)" = Linux ]; then
  install_playwright
fi

# A cloud session may not inherit this script's PATH, so link tools onto /usr/local/bin.
for tool in rustup cargo rustc rustfmt cargo-fmt cargo-clippy clippy-driver node npm npx; do
  command -v "$tool" >/dev/null || continue
  target="$(command -v "$tool")"
  [ "$target" = "/usr/local/bin/$tool" ] && continue
  as_root ln -sf "$target" "/usr/local/bin/$tool"
done
