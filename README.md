# gemlatch-antigravity-skill

An agent skill and Windows PowerShell toolkit for pairing **[GemLatch](https://github.com/DicSeek/gemlatch)** with **Antigravity / T3 Code** as an **on-demand quota fallback** to Gemini Web (via Google's official `</> Developer Mode` Streamable HTTP MCP).

## Features

- **Default-Off Quota Fallback (`gemlatch-mode.ps1`)**: Antigravity handles all work locally when quota is healthy. Flip `gemlatch-mode.ps1 on` (or ask in chat) only when Antigravity quota runs low.
- **Clean Context Isolation (`gemlatch-t3.ps1`)**: Always starts a **fresh Gemini Web chat (`-Mode new`)** per task so unrelated tasks never pollute context, while prepending `[Project: <folder-name>]` for clean visual grouping and indexing chat URLs in `project-chats.json`.
- **Auto-Healing Local Tunnel & Gateway**: Automatically checks and starts detached local `gemlatch` (`127.0.0.1:3006`) and `ngrok` (`127.0.0.1:4040`) processes before dispatching.
- **Usage & Rate-Limit Overview (`gemlatch-usage.ps1`)**: Displays Antigravity token usage (from T3 Code's local cache) side-by-side with GemLatch offloaded task counts, MCP tool calls, and live Gemini Web CDP `rate_limited` / `retry_after_sec` status.
- **Zero-Antigravity Fallback**: Even if Antigravity hits 0 quota and cannot issue tool calls, you can open the dedicated Chrome window and use `@gemlatch` directly in Gemini Web.

## Repository Structure

```text
gemlatch-antigravity-skill/
├── SKILL.md                     # Agent skill definition & runbook (Antigravity / compatible harnesses)
├── README.md                    # Overview & quickstart
├── LICENSE                      # MIT License
├── rules/
│   └── gemlatch-delegation.md   # On-demand Antigravity delegation rule template
└── scripts/
    ├── install.ps1              # One-click Windows installer (scripts + rule + optional Chrome shortcut)
    ├── gemlatch-t3.ps1          # Wrapper around dispatch-delegate.ps1 (auto-heal, project tag, telemetry)
    ├── gemlatch-mode.ps1        # Toggle offload mode: on | off | status
    └── gemlatch-usage.ps1       # Antigravity + GemLatch usage & live CDP status overview
```

## Quick Start (Windows)

### 1. Prerequisites
- Install `gemlatch.exe` (v0.6.7+ from [DicSeek/gemlatch Releases](https://github.com/DicSeek/gemlatch/releases)) and `examples\dispatch-delegate.ps1` into `%USERPROFILE%\.local\bin\`.
- Install `ngrok.exe` (or Cloudflare Named Tunnel) and configure your authtoken (`ngrok config add-authtoken <token>`).
- Place your language allowlist at `%USERPROFILE%\.config\gemlatch\allowlist.toml` (outside all code repositories).
- Save your static ngrok hostname (e.g. `your-domain.ngrok-free.dev`, without `https://`) in `%USERPROFILE%\.config\gemlatch\ngrok-domain.txt`.
- Ensure your personal Google account meets Google's Gemini `</> Developer Mode` requirements (`English (United States)` UI, US IP, 18+, personal account, Gemini Apps Activity enabled).

### 2. Install the Skill & Scripts
```powershell
# Clone or download this repo, then run:
.\scripts\install.ps1

# Optional: also create a "GemLatch Chrome" Desktop shortcut (CDP port 9229 + isolated profile)
.\scripts\install.ps1 -CreateDesktopShortcut
```

To install as an Antigravity skill globally, copy or symlink this repository into `%USERPROFILE%\.gemini\config\skills\gemlatch-antigravity-offload\`.

### 3. Daily Commands
```powershell
# Check Antigravity usage + GemLatch offload stats + live Gemini Web status
gemlatch-usage.ps1

# Toggle on-demand offload when Antigravity quota is low
gemlatch-mode.ps1 on
gemlatch-mode.ps1 off
gemlatch-mode.ps1 status
```

## Security Notes

- Never commit `secret.key`, ngrok authtokens, or full `https://<domain>/mcp/<key>` URLs.
- Keep `allowlist.toml` and `secret.key` outside every target repository (`--root`).
- Never bypass Google's native `Allow / Deny` confirmation cards for write operations.
