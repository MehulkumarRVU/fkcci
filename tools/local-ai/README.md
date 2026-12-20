# Local AI coach (Ollama on your Mac or Windows PC)

The PocketCoach phone app can write coaching tips after a session using a model running on
your own computer instead of a cloud service: no key, no account, nothing leaves your home
network. Only session numbers are sent (scores, issue counts, joint-angle ranges), never video.

## Set up

| Computer | Run | Default model |
|---|---|---|
| Mac | `bash tools/local-ai/setup-ollama-mac.sh` | `gemma4:e2b-it-qat` (4.3 GB) |
| Windows | `powershell -ExecutionPolicy Bypass -File tools\local-ai\setup-ollama-windows.ps1` (as admin) | `gemma4:e4b-it-qat` (6.1 GB) on an NVIDIA GPU with 8 GB+, else E2B |

Add `--dry-run` / `-DryRun` to see what would change first. Each script installs Ollama if
missing, makes it listen on the network (`OLLAMA_HOST=0.0.0.0:11434`; on Windows also a
firewall rule for the Private profile), pulls the model and prints the address to enter in
the app: **Settings > AI coach > Ollama (your computer)**.

Override the model with `MODEL=...` (Mac) or `-Model ...` (Windows). Other models that suit
a laptop: `qwen3:1.7b`, `qwen3-vl:2b-instruct`, `gemma4:e4b-it-qat`, `phi4-mini`.

## Security
Ollama has no login: on a shared or public Wi-Fi anyone could use it. Use a home network
you trust; on Windows keep public networks set to *Public* (the firewall rule only opens
port 11434 on *Private*). To undo: Mac `launchctl unsetenv OLLAMA_HOST`; Windows
`setx OLLAMA_HOST ""` and remove the firewall rule "Ollama for PocketCoach (LAN)".

## Measured on a MacBook (M4 Pro, 24 GB), coach prompt, model already loaded
- `qwen3-vl:2b-instruct`: 0.4 s per reply (2.1 s cold).
- `qwen3-vl:4b-instruct`: 1.1 s per reply (4.0 s cold).

Small models misread joint angles unless told what they mean; the app sends `angle_notes`
with every summary for that reason.
