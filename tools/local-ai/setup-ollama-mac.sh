#!/usr/bin/env bash
# Set up Ollama on a Mac so the PocketCoach phone app can get AI coaching tips from it
# over the home Wi-Fi (no cloud, no key).
#
#   bash tools/local-ai/setup-ollama-mac.sh            # install/configure, pull the model
#   bash tools/local-ai/setup-ollama-mac.sh --dry-run  # show what would happen, change nothing
#   MODEL=gemma4:e4b-it-qat bash tools/local-ai/setup-ollama-mac.sh   # pick another model
#
# Security: Ollama has no login. Listening on the network lets any device on the same Wi-Fi
# use it. Run this on a home network you trust, not on public Wi-Fi.
set -euo pipefail

MODEL="${MODEL:-gemma4:e2b-it-qat}"   # 4.3 GB; e4b-it-qat (6.1 GB) for better tips with 16 GB+ RAM
PORT=11434
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1
run() { echo "+ $*"; [ "$DRY" = 1 ] || "$@"; }

if ! command -v ollama >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    run brew install ollama
  else
    echo "Install Ollama from https://ollama.com/download (or install Homebrew), then re-run." >&2
    exit 1
  fi
fi

# Listen on all interfaces, not just this Mac (OLLAMA_HOST). launchctl makes it stick for
# the Ollama app; brew services picks it up from the environment of the service.
run launchctl setenv OLLAMA_HOST "0.0.0.0:${PORT}"
if [ "$DRY" = 0 ]; then
  pkill -x ollama 2>/dev/null || true
  pkill -f "ollama serve" 2>/dev/null || true
  sleep 1
fi
if [ -d "/Applications/Ollama.app" ]; then
  run open -a Ollama
elif command -v brew >/dev/null 2>&1 && brew list ollama >/dev/null 2>&1; then
  run env OLLAMA_HOST="0.0.0.0:${PORT}" brew services restart ollama
else
  echo "+ OLLAMA_HOST=0.0.0.0:${PORT} nohup ollama serve &"
  [ "$DRY" = 1 ] || (OLLAMA_HOST="0.0.0.0:${PORT}" nohup ollama serve >/tmp/ollama-pocketcoach.log 2>&1 &)
fi

if [ "$DRY" = 0 ]; then
  for _ in $(seq 1 30); do curl -sf "http://127.0.0.1:${PORT}/api/version" >/dev/null && break; sleep 1; done
  curl -sf "http://127.0.0.1:${PORT}/api/version" >/dev/null || { echo "Ollama did not start." >&2; exit 1; }
fi
run ollama pull "$MODEL"

IP="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || echo '<this Mac IP>')"
cat <<EOF

Done. In the PocketCoach app: Settings > AI coach > Ollama (your computer)
  Computer's address: ${IP}
  Model:              ${MODEL}
Then tap Save and Test. The phone must be on the same Wi-Fi as this Mac.
macOS may ask once to allow incoming connections for Ollama: choose Allow.
EOF
