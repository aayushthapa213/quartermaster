<#
Installs the firstmate guard into a project:
  - copies common.ps1, protect.ps1 and vault.ps1 into <project>\.firstmate\guard\
  - creates <project>\.firstmate\crew.md from the skill template if it is missing
  - adds the PreToolUse hook to <project>\.claude\settings.json (keeps everything else there)
  - takes the first vault snapshot of the protected files

  powershell -NoProfile -ExecutionPolicy Bypass -File <skill>\guard\install.ps1 -Project <path>

Rerun it after moving the project (the hook uses an absolute path) or to update the scripts.
Because .claude\settings.json and the guard scripts are protected once installed, a rerun
inside a Claude session needs them unlocked first, or run it yourself in a terminal.
#>
param([string]$Project = (Get-Location).Path)
$ErrorActionPreference = 'Stop'

$Project = [IO.Path]::GetFullPath($Project)
$skill = Split-Path $PSScriptRoot
$fm = Join-Path $Project '.firstmate'
$guard = Join-Path $fm 'guard'
New-Item -ItemType Directory -Force $guard, (Join-Path $fm 'vault'), (Join-Path $Project '.claude') | Out-Null

foreach ($f in 'common.ps1', 'protect.ps1', 'vault.ps1') {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination (Join-Path $guard $f) -Force
}
Write-Output "guard scripts -> $guard"

$crew = Join-Path $fm 'crew.md'
if (-not (Test-Path -LiteralPath $crew)) {
    Copy-Item -LiteralPath (Join-Path $skill 'templates\crew.md') -Destination $crew
    Write-Output "crew.md created from template: fill in its Protected files list, then run vault.ps1 snapshot"
}

# Hook entry. Absolute path with forward slashes works whether Claude Code runs hooks in Git Bash or cmd.
$script = (Join-Path $guard 'protect.ps1') -replace '\\', '/'
$cmd = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$script`""
$settingsPath = Join-Path $Project '.claude\settings.json'
if (Test-Path -LiteralPath $settingsPath) {
    $text = [IO.File]::ReadAllText($settingsPath)
    $settings = if ($text.Trim()) { $text | ConvertFrom-Json } else { New-Object PSObject }
    Copy-Item -LiteralPath $settingsPath -Destination "$settingsPath.bak" -Force
} else { $settings = New-Object PSObject }

if (-not $settings.PSObject.Properties['hooks']) { $settings | Add-Member hooks (New-Object PSObject) }
if (-not $settings.hooks.PSObject.Properties['PreToolUse']) { $settings.hooks | Add-Member PreToolUse @() }

# drop any earlier firstmate guard entry, then add the current one
$kept = @($settings.hooks.PreToolUse | Where-Object {
    -not (@($_.hooks) | Where-Object { $_.command -like '*firstmate/guard/protect.ps1*' }) })
$entry = [PSCustomObject]@{
    matcher = 'Edit|Write|MultiEdit|NotebookEdit|Bash|PowerShell'
    hooks   = @([PSCustomObject]@{ type = 'command'; command = $cmd; timeout = 30 })
}
$settings.hooks.PreToolUse = @($kept + $entry)
$json = $settings | ConvertTo-Json -Depth 20
[IO.File]::WriteAllText($settingsPath, $json, (New-Object Text.UTF8Encoding $false))
Write-Output "hook added to $settingsPath"

& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $guard 'vault.ps1') snapshot
Write-Output "done. Restart Claude Code in the project (or open /hooks) so it loads the hook."
