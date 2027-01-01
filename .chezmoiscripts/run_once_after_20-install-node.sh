#!/bin/bash
# Node versions via nvm (nvm itself comes from the Brewfile).
set -euo pipefail

export NVM_DIR="$HOME/.nvm"
mkdir -p "$NVM_DIR"
set +u  # nvm.sh references unset variables
. /opt/homebrew/opt/nvm/nvm.sh

for v in 18 20 22 24; do
  nvm ls "$v" >/dev/null 2>&1 || nvm install "$v"
done
nvm alias default 20
