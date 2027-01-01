#!/bin/bash
# bun and omp. ~/.zshrc already has the bun PATH and completion lines.
set -euo pipefail

export BUN_INSTALL="$HOME/.bun"
bun="$BUN_INSTALL/bin/bun"

if [ ! -x "$bun" ]; then
  # SHELL=/bin/sh stops the installer from appending to the managed ~/.zshrc.
  curl -fsSL https://bun.sh/install | SHELL=/bin/sh bash
  IS_BUN_AUTO_UPDATE=true SHELL=zsh "$bun" completions >/dev/null 2>&1 || true
fi

[ -x "$BUN_INSTALL/bin/omp" ] || "$bun" add -g @oh-my-pi/pi-coding-agent
