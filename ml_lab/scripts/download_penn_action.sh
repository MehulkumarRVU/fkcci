#!/usr/bin/env bash
# Penn Action (2,326 clips, 15 actions, 13 annotated joints). Academic dataset from UPenn:
# check its terms before any commercial use. ~3.2 GB download, ~3.5 GB extracted.
set -euo pipefail
dst="$(dirname "$0")/../../dataset/external"
mkdir -p "$dst" && cd "$dst"
[ -f Penn_Action.tar.gz ] || curl -fL -C - -o Penn_Action.tar.gz https://www.cis.upenn.edu/~kostas/Penn_Action.tar.gz
[ -d penn_action ] || { tar -xzf Penn_Action.tar.gz && mv Penn_Action penn_action; }
