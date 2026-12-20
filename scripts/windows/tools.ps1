# Puts the development tools on PATH for the current PowerShell session. Dot-source it: . .\scripts\windows\tools.ps1
# Tools root: $env:VELA_TOOLS_ROOT when set, otherwise C:\dev-tools (layout of the original development PC):
#   <root>\node  <root>\git  <root>\flutter  <root>\java  <root>\android  <root>\gradle  <root>\pub-cache
# Folders that do not exist are skipped, so tools installed the normal way (already on PATH, with
# JAVA_HOME / ANDROID_HOME set system-wide) keep working. See docs/ai/SETUP_NEW_COMPUTER.md.
$ErrorActionPreference='Stop'
$velaTools = if ($env:VELA_TOOLS_ROOT) { $env:VELA_TOOLS_ROOT } else { 'C:\dev-tools' }
if (Test-Path -LiteralPath "$velaTools\java\bin") { $env:JAVA_HOME = "$velaTools\java" }
if (Test-Path -LiteralPath "$velaTools\android") { $env:ANDROID_HOME = "$velaTools\android" }
if ($env:ANDROID_HOME) { $env:ANDROID_SDK_ROOT = $env:ANDROID_HOME }
if (Test-Path -LiteralPath "$velaTools\gradle") { $env:GRADLE_USER_HOME = "$velaTools\gradle" }
if (Test-Path -LiteralPath "$velaTools\pub-cache") { $env:PUB_CACHE = "$velaTools\pub-cache" }
$velaPath = @("$velaTools\node", "$velaTools\git\cmd", "$velaTools\flutter\bin")
if ($env:JAVA_HOME) { $velaPath += "$env:JAVA_HOME\bin" }
if ($env:ANDROID_HOME) { $velaPath += @("$env:ANDROID_HOME\platform-tools", "$env:ANDROID_HOME\cmdline-tools\latest\bin") }
$env:PATH = (@($velaPath | Where-Object { Test-Path -LiteralPath $_ }) + @($env:PATH)) -join ';'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$env:CI = 'true'
Remove-Variable velaTools, velaPath
