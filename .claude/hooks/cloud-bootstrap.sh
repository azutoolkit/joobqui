#!/usr/bin/env bash
# SessionStart hook: makes the token-saving tools available in a fresh (ephemeral) cloud container.
#   - installs RTK (rtk-ai/rtk) into ~/.local/bin, pinned and checksum-verified
#   - puts ~/.local/bin on PATH for this session (CLAUDE_ENV_FILE)
#   - warms the npx/uvx caches of the MCP servers in .mcp.json, in the background
# Safe to run by hand and to re-run: every step is skipped when already done, and no step fails the session.
set -uo pipefail

RTK_VERSION="v1.1.0"
RTK_ASSET="rtk-x86_64-unknown-linux-musl.tar.gz"
RTK_SHA256="9454ad1b9489daa57ab0a9f4ebe2faaf4dc82b8a0f26c9e5135151abd7c9378d"
BIN_DIR="$HOME/.local/bin"
LOG="${XDG_CACHE_HOME:-$HOME/.cache}/claude-cloud-bootstrap.log"
mkdir -p "$BIN_DIR" "$(dirname "$LOG")"

say() { echo "[cloud-bootstrap] $*" >&2; }

# 1. PATH, for this shell and for every later Bash call of the session.
case ":$PATH:" in *":$BIN_DIR:"*) ;; *) export PATH="$BIN_DIR:$PATH" ;; esac
if [ -n "${CLAUDE_ENV_FILE:-}" ] && ! grep -qs "$BIN_DIR" "$CLAUDE_ENV_FILE"; then
  echo "export PATH=\"$BIN_DIR:\$PATH\"" >>"$CLAUDE_ENV_FILE"
fi

# 2. RTK (Linux x86_64 only; other platforms keep the native fallbacks).
install_rtk() {
  [ "$(uname -s)-$(uname -m)" = "Linux-x86_64" ] || { say "rtk: not Linux x86_64, skipped"; return 0; }
  if command -v rtk >/dev/null 2>&1 && rtk --version 2>/dev/null | grep -q "${RTK_VERSION#v}"; then
    return 0
  fi
  local tmp; tmp="$(mktemp -d)"
  if curl -fsSL --max-time 60 -o "$tmp/rtk.tgz" \
      "https://github.com/rtk-ai/rtk/releases/download/${RTK_VERSION}/${RTK_ASSET}" &&
     echo "${RTK_SHA256}  $tmp/rtk.tgz" | sha256sum -c --quiet - &&
     tar -xzf "$tmp/rtk.tgz" -C "$tmp" rtk &&
     install -m 0755 "$tmp/rtk" "$BIN_DIR/rtk"; then
    say "rtk: installed $(rtk --version 2>/dev/null)"
  else
    say "rtk: download or checksum failed; commands run unrewritten (native fallbacks)"
  fi
  rm -rf "$tmp"
}
install_rtk

# 3. Warm the MCP runners' caches so the first MCP start is fast (detached: never delays the session).
warm() {
  if command -v npx >/dev/null 2>&1; then
    npm cache add context-mode@1.0.169 >/dev/null 2>&1
  fi
  if command -v uvx >/dev/null 2>&1; then
    uvx code-review-graph@2.3.9 --version >/dev/null 2>&1
    HEADROOM_TELEMETRY=off uvx --from 'headroom-ai[mcp]==0.42.0' headroom --help >/dev/null 2>&1
  fi
}
( warm >>"$LOG" 2>&1 & ) >/dev/null 2>&1

exit 0
