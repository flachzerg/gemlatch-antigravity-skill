---
trigger: always_on
description: "On-demand GemLatch offload rule for Antigravity: run locally by default, offload heavy tasks to Gemini Web only when requested or when offload mode is enabled."
---
# GemLatch On-Demand Offload Rule (Antigravity)

## Trigger Conditions (Default OFF)

- **Default OFF**: When Antigravity quota is healthy, handle all tasks directly in the main agent. **Do not automatically delegate to Gemini Web.**
- **Offload only when either condition is true**:
  1. The user explicitly asks to offload / use Gemini Web / save Antigravity quota;
  2. The local flag file `%USERPROFILE%\.config\gemlatch\offload-enabled` exists (toggled via `gemlatch-mode.ps1 on` / `off`).
- When the user asks about Antigravity vs. GemLatch quota or offload stats, run `& "$env:USERPROFILE\.local\bin\gemlatch-usage.ps1"`.

## Task Routing When Offload Is Active

- Tasks requiring `<= 2` tool calls or key architectural decisions stay in the main agent.
- Heavy tasks (`>= 3` tool calls: codebase recon, multi-file edits, batch tests) delegate to Gemini Web:
  1. Start with `-Template recon` for read-only exploration to locate files, lines, and edge cases. Gemini can still ask for tool confirmation.
  2. Use `-Template build` for focused edits, batching changes into minimal `safe_patch` calls with server-side `-Acceptance` commands.

## Single-Turn Dispatch (Always Fresh Chat per Task)

- **Always use `-Mode new`** for new tasks (automatically tags prompts with `[Project: <folder-name>]` and logs telemetry to `usage-log.jsonl` + `project-chats.json`).
- Use `-Mode continue` only for rework rounds on the exact same subtask (max 2 rework rounds; take over locally if still failing).

```powershell
$taskFile = [IO.Path]::GetTempFileName()
try {
    $taskText = @'
Specify scope, constraints, and acceptance criteria.
'@
    [IO.File]::WriteAllText($taskFile, $taskText, (New-Object System.Text.UTF8Encoding($false)))
    & "$env:USERPROFILE\.local\bin\gemlatch-t3.ps1" -TaskFile $taskFile -TargetDir (Get-Location).Path -Mode new -Template recon -Mention 'gemlatch' -CdpPort 9229
    $dispatchExit = $LASTEXITCODE
} finally {
    Remove-Item -LiteralPath $taskFile -ErrorAction SilentlyContinue
}
exit $dispatchExit
```

## Exit Codes & Human Approval

| Exit Code | Status | Action |
| --- | --- | --- |
| `0` | `completed` | Inspect compact JSON summary and `report_path` as needed |
| `1` | `local_error` | Check arguments and local prerequisites |
| `2` | `failed` | Inspect `summary`, `blockers`, and acceptance output |
| `3` | `needs_input` | Ask the user to clarify requirements |
| `4` | `needs_human` | Ask the user to handle login, CAPTCHA, or Allow/Deny card |
| `5` | `timed_out` | Narrow task scope or increase timeout |
| `10` | `gateway_unreachable` | Ask the user to verify the local gateway (`3006`) |
| `12` | `cdp_unavailable` | Ask the user to launch the dedicated `GemLatch Chrome` shortcut (`9229`) and sign in |
| `13` | `gate_mismatch` | Verify Gemini Web UI mode and model selection |
| `15` | `rate_limited` | Wait `retry_after_sec` before retrying |

Never bypass Allow/Deny confirmation cards or auto-click Allow. Never print `secret.key` or full `/mcp/<key>` URLs.
