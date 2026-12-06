# qm-context.ps1 - context-size hook for the first mate. Never blocks: always exits 0.
# Hook input (JSON) comes on stdin. Wire it to UserPromptSubmit and PostToolBatch (see install-handoff.ps1).
#   default mode: reads the tail of transcript_path, finds the newest main-chain assistant usage
#     (input + cache_creation + cache_read tokens), divides by the context window and prints, once per
#     threshold crossing, one JSON line with hookSpecificOutput.additionalContext. Prints nothing below 30%.
#     On a new 30% crossing it also starts qm-handoff.ps1 refresh detached (hidden, not awaited; -HandoffScript overrides it for tests).
#   -Session: SessionStart hint. If .firstmate/HANDOFF.md exists, prints one plain-text line (stdout is
#     added as context for SessionStart). Never prints file contents.
# Window source, first match wins: "Context window: <n>" line in <project>/.firstmate/crew.md, -Window, 1000000.
# Output is ASCII only (PS 5.1 stdout uses the OEM code page).
param([int]$Window = 0, [switch]$Session, [string]$Project = '', [string]$HandoffScript = '')
$ErrorActionPreference = 'Stop'
try {
    $raw = [Console]::In.ReadToEnd()
    $in = $null
    if ($raw -and $raw.Trim()) { try { $in = $raw | ConvertFrom-Json } catch { $in = $null } }
    if (-not $Project -and $in -and $in.cwd) { $Project = [string]$in.cwd }
    if (-not $Project) { $Project = (Get-Location).Path }
    $fm = Join-Path $Project '.firstmate'

    if ($Session) {
        if (Test-Path -LiteralPath (Join-Path $fm 'HANDOFF.md') -PathType Leaf) {
            Write-Output 'Quartermaster: read VISION.md if present, then .firstmate/HANDOFF.md, before anything else. Do not read other .firstmate files yet.'
        }
        exit 0
    }

    if (-not $in -or -not $in.transcript_path -or -not (Test-Path -LiteralPath $fm -PathType Container)) { exit 0 }
    $tp = [string]$in.transcript_path
    if (-not (Test-Path -LiteralPath $tp -PathType Leaf)) { exit 0 }

    # window
    $win = 0
    $crew = Join-Path $fm 'crew.md'
    if (Test-Path -LiteralPath $crew -PathType Leaf) {
        $m = Select-String -LiteralPath $crew -Pattern '^\s*Context window:\s*([0-9][0-9_,]*)' | Select-Object -First 1
        if ($m) { $win = [int](($m.Matches[0].Groups[1].Value) -replace '[_,]', '') }
    }
    if ($win -le 0) { $win = $Window }
    if ($win -le 0) { $win = 1000000 }

    # newest main-chain assistant usage in the tail
    $lines = @(Get-Content -LiteralPath $tp -Tail 200 -ErrorAction Stop)
    $tokens = -1
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        $l = $lines[$i]
        if (-not $l -or $l.IndexOf('"usage"') -lt 0) { continue }
        try { $e = $l | ConvertFrom-Json } catch { continue }
        if ($e.isSidechain -eq $true) { continue }
        if ($e.type -ne 'assistant' -or -not $e.message -or -not $e.message.usage) { continue }
        $u = $e.message.usage
        $tokens = [long]$u.input_tokens + [long]$u.cache_creation_input_tokens + [long]$u.cache_read_input_tokens
        break
    }
    if ($tokens -lt 0) { exit 0 }

    $pct = [int][math]::Floor(100.0 * $tokens / $win)
    $level = 0
    if ($pct -ge 35) { $level = 35 } elseif ($pct -ge 30) { $level = 30 }

    # throttle: warn once per crossing; state = last level warned
    $stateFile = Join-Path $fm '.ctx-state'
    $last = 0
    if (Test-Path -LiteralPath $stateFile -PathType Leaf) {
        try { $last = [int]((Get-Content -LiteralPath $stateFile -TotalCount 1 -ErrorAction Stop) -replace '\D', '') } catch { $last = 0 }
    }
    if ($level -ne $last) { try { Set-Content -LiteralPath $stateFile -Value $level -Encoding ASCII } catch { } }
    if ($level -le $last -or $level -eq 0) { exit 0 }

    if ($level -ge 35) { $msg = 'Context 35%+: HANDOFF.md must be current; compact now (or the auto-compact will)' }
    else {
        $msg = "Context ${pct}%: refresh .firstmate/HANDOFF.md now"
        if (Test-Path -LiteralPath (Join-Path $fm 'HANDOFF.md') -PathType Leaf) {
            # detached: the hook timeout is 5 s and .ctx-state is already written; a failure must never block
            try {
                $hs = $HandoffScript; if (-not $hs) { $hs = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'qm-handoff.ps1' }
                $null = Start-Process -FilePath powershell -WindowStyle Hidden -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"' + $hs + '"'),'refresh','-Project',('"' + $Project + '"'))
                $msg += '. Mechanical sections refreshing; update Decisions / Next steps by hand.'
            } catch { }
        }
    }
    $ev = 'UserPromptSubmit'
    if ($in.hook_event_name) { $ev = [string]$in.hook_event_name }
    $out = @{ hookSpecificOutput = @{ hookEventName = $ev; additionalContext = $msg } }
    Write-Output ($out | ConvertTo-Json -Depth 5 -Compress)
} catch { }
exit 0
