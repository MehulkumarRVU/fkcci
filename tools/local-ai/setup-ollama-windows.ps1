# Set up Ollama on a Windows PC so the PocketCoach phone app can get AI coaching tips from it
# over the home Wi-Fi (no cloud, no key). Run in an elevated PowerShell (for the firewall rule):
#
#   powershell -ExecutionPolicy Bypass -File tools\local-ai\setup-ollama-windows.ps1
#   ... -DryRun                       # show what would happen, change nothing
#   ... -Model gemma4:e2b-it-qat      # pick another model
#
# Security: Ollama has no login. Listening on the network lets any device on the same Wi-Fi
# use it. The firewall rule is limited to the Private network profile (home networks);
# keep public Wi-Fi set to Public.
param(
    [string]$Model = "",
    [switch]$DryRun
)
$ErrorActionPreference = "Stop"
$Port = 11434

function Run([string]$What, [scriptblock]$Do) {
    Write-Host "+ $What"
    if (-not $DryRun) { & $Do }
}

# Default model: E4B on an NVIDIA GPU with 8 GB+ VRAM, otherwise E2B.
if (-not $Model) {
    $Model = "gemma4:e2b-it-qat"
    $smi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
    if ($smi) {
        $mb = (& nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits | Select-Object -First 1)
        if ([int]$mb -ge 7500) { $Model = "gemma4:e4b-it-qat" }
    }
}

if (-not (Get-Command ollama -ErrorAction SilentlyContinue)) {
    Run "winget install --id Ollama.Ollama -e" { winget install --id Ollama.Ollama -e --accept-package-agreements --accept-source-agreements }
    $env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User")
}

# Listen on all interfaces (stored for the user, so the Ollama app picks it up on restart).
Run "setx OLLAMA_HOST 0.0.0.0:$Port" { setx OLLAMA_HOST "0.0.0.0:$Port" | Out-Null; $env:OLLAMA_HOST = "0.0.0.0:$Port" }

$rule = "Ollama for PocketCoach (LAN)"
if (-not (Get-NetFirewallRule -DisplayName $rule -ErrorAction SilentlyContinue)) {
    Run "New-NetFirewallRule '$rule' TCP $Port inbound, Private profile" {
        New-NetFirewallRule -DisplayName $rule -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow -Profile Private | Out-Null
    }
}

Run "restart Ollama" {
    Get-Process ollama*, "ollama app" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
    $app = Join-Path $env:LOCALAPPDATA "Programs\Ollama\ollama app.exe"
    if (Test-Path $app) { Start-Process $app } else { Start-Process ollama -ArgumentList "serve" -WindowStyle Hidden }
    for ($i = 0; $i -lt 30; $i++) {
        try { Invoke-RestMethod "http://127.0.0.1:$Port/api/version" -TimeoutSec 2 | Out-Null; break } catch { Start-Sleep -Seconds 1 }
    }
}

Run "ollama pull $Model" { ollama pull $Model }

$ip = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.InterfaceAlias -notmatch "Loopback|vEthernet|Tailscale" -and $_.PrefixOrigin -ne "WellKnown" } |
    Select-Object -First 1 -ExpandProperty IPAddress)
if (-not $ip) { $ip = "<this PC IP>" }

Write-Host ""
Write-Host "Done. In the PocketCoach app: Settings > AI coach > Ollama (your computer)"
Write-Host "  Computer's address: $ip"
Write-Host "  Model:              $Model"
Write-Host "Then tap Save and Test. The phone must be on the same Wi-Fi, and this network must be"
Write-Host "set to Private in Windows Settings > Network."
