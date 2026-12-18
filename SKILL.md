---
name: gemlatch-antigravity-offload
description: >-
  Set up, operate, and monitor on-demand GemLatch delegation from Antigravity / T3 Code
  to Gemini Web on Windows (via official Custom MCP App + ngrok/Cloudflare Tunnel + dedicated Chrome CDP 9229).
  Supports default-off quota fallback, fresh chat per task with project tagging, and side-by-side Antigravity vs. GemLatch usage inspection.
---

# GemLatch On-Demand Offload Skill (Antigravity / T3 Code on Windows)

Use this skill when the user wants to:
1. Configure **GemLatch** (`DicSeek/gemlatch`) on Windows as an **on-demand quota fallback** for Antigravity / T3 Code.
2. Toggle Antigravity offload mode (`on` / `off` / `status`) so Antigravity runs locally by default and only offloads heavy tasks when quota is running low.
3. Dispatch a read-only (`recon`) or implementation (`build`) task to Gemini Web with a **fresh chat per task** (`-Mode new`) and automatic `[Project: <dir>]` tagging.
4. Inspect side-by-side **Antigravity usage** (from T3 Code's local usage cache) and **GemLatch offload stats + live Gemini Web CDP / rate-limit status**.

---

## Architecture & Operating Modes

GemLatch connects your personal **Gemini Web** subscription (`gemini.google.com`, via Google's official `</> Developer Mode` Streamable HTTP MCP) as a local tool gateway — completely separate from Antigravity / API billing quotas.

| Mode | When to Use | How to Trigger | Behavior |
| --- | --- | --- | --- |
| **Normal (Default)** | Antigravity quota is healthy | `gemlatch-mode.ps1 off` | Antigravity handles all tasks locally; no automatic delegation. |
| **On-Demand Offload** | Antigravity quota is running low | `gemlatch-mode.ps1 on` or user explicitly asks to offload | Heavy tasks (`>= 3` tool calls: codebase recon, multi-file refactors, batch tests) route through `gemlatch-t3.ps1` to Gemini Web. |
| **Direct Web Fallback** | Antigravity quota is completely exhausted (0 quota) | Open dedicated Chrome and use `@gemlatch` directly in Gemini Web | Zero dependency on Antigravity; switch workspace via `gemlatch workspace set <dir> --port 3006`. |

---

## Prerequisites (Google Developer Mode Requirements)

All 4 conditions are required for `</> Developer Mode` to appear in Gemini Web:
1. **Language**: Google Account & Gemini UI set to **`English (United States)`** (`myaccount.google.com/language`), then hard-refresh Gemini.
2. **Region & Age**: US IP address, account age 18+.
3. **Account Type**: Personal Google account (not Workspace Enterprise/Education).
4. **Activity**: **Gemini Apps Activity** enabled (`myactivity.google.com/product/gemini`).

Additional local requirements:
- `gemlatch.exe` (v0.7.1 or later) in `%USERPROFILE%\.local\bin\`. After upgrading, refresh and re-save the Custom MCP App schema in Gemini Developer Mode to pick up the `get_pending_task` approval fix. See the [v0.7.1 release notes](https://github.com/DicSeek/gemlatch/pull/40).
- Public trusted HTTPS tunnel (`ngrok` with a free static domain, or `cloudflared` Named Tunnel).
- Dedicated Chromium browser (Chrome or Edge) launched with `--remote-debugging-port=9229 --user-data-dir="%USERPROFILE%\.gemlatch-chrome-profile"`.

---

## Setup Procedure

1. **Install helper scripts and Antigravity rule**:
   ```powershell
   .\scripts\install.ps1
   ```
   This copies `gemlatch-t3.ps1`, `gemlatch-mode.ps1`, and `gemlatch-usage.ps1` to `%USERPROFILE%\.local\bin\`, installs `rules\gemlatch-delegation.md` to `%USERPROFILE%\.gemini\config\rules\`, and optionally creates a `GemLatch Chrome` desktop shortcut.

2. **Initialize external config outside all code repositories** (`%USERPROFILE%\.config\gemlatch\`):
   - Place `allowlist.toml` (for your primary language) in `%USERPROFILE%\.config\gemlatch\allowlist.toml`.
   - Save your static ngrok domain hostname (hostname only, no `https://`) in `%USERPROFILE%\.config\gemlatch\ngrok-domain.txt`.
   - Authenticate ngrok: `ngrok config add-authtoken <YOUR_TOKEN>` (collect via secret prompt, never paste in chat logs).

3. **Launch dedicated Chrome (`9229`), gateway (`3006`), and tunnel (`4040`)**:
   - Open the `GemLatch Chrome` shortcut and sign into your personal Google account (confirm English US UI).
   - Register a Custom MCP App at `https://gemini.google.com/devmode`:
     - **Server URL**: `https://<your-domain>/mcp/<43-char-secret-key>`
     - **Name**: `gemlatch`
     - **Transport**: `Streamable HTTP`
     - **Client ID / Client Secret**: leave **blank**
   - Verify Gemini discovers the tools enabled by the gateway, then run:
     ```powershell
     gemlatch doctor --port 3006 --cdp-port 9229
     ```
     Confirm all 8 checks pass (`gateway`, `tunnel`, `delegate_mode`, `cdp_connection`, `gemini_tab`, `gemini_language`, `gemini_login`, `gemini_input`).

---

## Daily Operation

### Toggle On-Demand Offload
```powershell
gemlatch-mode.ps1 status
gemlatch-mode.ps1 on     # Enable offload when Antigravity quota is low
gemlatch-mode.ps1 off    # Restore default local Antigravity behavior
```

### Dispatch a Task (Always Fresh Chat per Task)
Use `gemlatch-t3.ps1` with `-Mode new` for every new task so Gemini Web chat contexts never mix. Only use `-Mode continue` for rework rounds on the exact same subtask.
```powershell
$taskFile = [IO.Path]::GetTempFileName()
try {
    [IO.File]::WriteAllText($taskFile, "Recon task specification...", (New-Object System.Text.UTF8Encoding($false)))
    & "$env:USERPROFILE\.local\bin\gemlatch-t3.ps1" `
        -TaskFile $taskFile `
        -TargetDir (Get-Location).Path `
        -Mode new `
        -Template recon `
        -Mention 'gemlatch' `
        -CdpPort 9229
} finally {
    Remove-Item -LiteralPath $taskFile -ErrorAction SilentlyContinue
}
```
What `gemlatch-t3.ps1` handles automatically:
- Auto-starts detached gateway (`3006`) and ngrok (`4040`) if stopped. A new gateway starts with delegation, shell execution, unrestricted filesystem access, and image reading enabled. An existing listener keeps its current settings.
- Hot-switches gateway workspace to `-TargetDir`.
- Prepends `[Project: <folder-name>]` to the prompt for visual organization in Gemini Web.
- Appends telemetry to `%USERPROFILE%\.config\gemlatch\usage-log.jsonl` and indexes `chat_url` by project in `%USERPROFILE%\.config\gemlatch\project-chats.json`.

### Check Antigravity vs. GemLatch Usage & Rate-Limit Status
```powershell
gemlatch-usage.ps1
gemlatch-usage.ps1 -Json
```
- Reads Antigravity token totals from T3 Code's local cache (`%USERPROFILE%\.t3\userdata\usage-summary-cache-v1.json`).
- Summarizes GemLatch offloaded tasks, MCP calls, and per-project counts from `usage-log.jsonl`.
- Probes CDP `9229` live to report `logged_in`, `web_model`, `rate_limited`, and `retry_after_sec`.

---

## Security Red Lines

- **Never** commit or print `secret.key`, ngrok authtokens, Cloudflare credential JSONs, or full `https://<domain>/mcp/<key>` URLs.
- **Always** keep `allowlist.toml` and `secret.key` outside every target repository (`--root`).
- **Never** automate clicking Gemini tool confirmation cards. Gemini can prompt for both read and write tools. Treat `Always allow`, when offered, as a permission preference. Follow Gemini's manual confirmation prompts for writes. See [Gemini custom app permissions](https://support.google.com/gemini/answer/17209137?hl=en).
- Rotate `secret.key` immediately if the full MCP URL is ever exposed: stop `gemlatch`, delete `secret.key`, restart gateway, and update the Server URL in Gemini Developer Mode.
