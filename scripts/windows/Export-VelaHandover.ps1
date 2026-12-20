<#
.SYNOPSIS
  Creates the sanitized, portable handover archive of the Vela project (source code + documentation only).
.DESCRIPTION
  Reads the project and writes ONE new file: <Destination>\Vela-Complete-Project-Handover-<Date>.zip
  (plus a matching .sha256 file). Inside the archive everything is under one top-level folder ("Vela").
  Nothing in the project is changed or deleted, and an existing archive is never overwritten.

  Excluded: dependencies and build outputs (node_modules, dist, build, .dart_tool, .gradle, ...), local
  server data (.vela - databases, uploaded files, generated secrets), real environment files (.env,
  .env.local - the *.example templates ARE included), signing keys/keystores, logs, other archives
  (including _original-backup-*.zip), IDE folders and machine-specific generated files
  (android/local.properties, GeneratedPluginRegistrant.*, ios/Flutter/Generated.xcconfig, ...).

  Before anything is written, every text file is scanned for private keys, tokens, generated secrets and
  this PC's user-profile path. The script stops (and names the file and rule, never the value) if
  anything is found.
.EXAMPLE
  .\scripts\windows\Export-VelaHandover.ps1                                  # archive next to project root
.EXAMPLE
  .\scripts\windows\Export-VelaHandover.ps1 -Destination D:\handover -Date 2026-12-20
.EXAMPLE
  .\scripts\windows\Export-VelaHandover.ps1 -ListOnly                        # show included/excluded files, write nothing
#>
param(
  [string]$Destination = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
  [string]$Date = (Get-Date -Format 'yyyy-MM-dd'),
  [string]$RootFolderName = 'Vela',
  [switch]$ListOnly
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path.TrimEnd('\')

# Folder names skipped wherever they occur.
$skipDirs = @('node_modules', '.dart_tool', 'build', 'dist', '.gradle', '.cxx', '.kotlin', '.idea', '.vela',
  '.logs', 'backups', 'coverage', 'ephemeral', 'Pods', '.symlinks', '.pub-cache', '.pub', '.git', '.vscode', '.claude',
  'tmp', 'temp')
# File-name patterns skipped wherever they occur (plus every .env* file that is not *.example).
$skipFiles = @('*.zip', '*.7z', '*.rar', '*.jks', '*.keystore', '*.p12', '*.pfx', '*.pem', '*.key', '*.crt',
  '*.cer', 'key.properties', 'local.properties', 'secrets.json', 'GeneratedPluginRegistrant.*',
  'Generated.xcconfig', 'flutter_export_environment.sh', '.flutter-plugins', '.flutter-plugins-dependencies',
  '*.log', '*.apk', '*.aab', '*.ipa', '*.db', '*.sqlite', '*.sqlite3', '*.tmp', '*.bak', '*.swp', '*.iml',
  '*.jsonl', '.DS_Store', 'Thumbs.db', 'desktop.ini')

function Test-SkippedFile([string]$fileName) {
  if ($fileName -like '.env*' -and $fileName -notlike '*.example') { return $true }
  foreach ($pattern in $skipFiles) { if ($fileName -like $pattern) { return $true } }
  return $false
}

function Get-RelativePath([string]$path) { $path.Substring($root.Length + 1) -replace '\\', '/' }

$files = New-Object System.Collections.Generic.List[string]
$emptyDirs = New-Object System.Collections.Generic.List[string]
$excluded = New-Object System.Collections.Generic.List[string]
function Add-HandoverTree([string]$dir) {
  $children = @(Get-ChildItem -LiteralPath $dir -Force)
  if ($children.Count -eq 0) { $emptyDirs.Add($dir); return }
  foreach ($child in $children) {
    if ($child.PSIsContainer) {
      if (($skipDirs -contains $child.Name) -or ($child.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        $excluded.Add((Get-RelativePath $child.FullName) + '/')
      } else {
        Add-HandoverTree $child.FullName
      }
    } elseif (Test-SkippedFile $child.Name) {
      $excluded.Add((Get-RelativePath $child.FullName))
    } else {
      $files.Add($child.FullName)
    }
  }
}
Add-HandoverTree $root

# Content scan: secrets and this PC's user-profile path must not leave the machine.
$rules = [ordered]@{
  'private key block'       = '-----BEGIN [A-Z ]*PRIVATE KEY-----'
  'generated Vela secret'   = '(JWT_ACCESS_SECRET|JWT_REFRESH_SECRET|OTP_HMAC_SECRET)["'']?\s*[:=]\s*["'']?[0-9a-fA-F]{32,}'
  'JSON web token'          = 'eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}'
  'AWS access key id'       = 'AKIA[0-9A-Z]{16}'
  'GitHub token'            = 'gh[pousr]_[A-Za-z0-9]{36}'
  'Slack token'             = 'xox[abposr]-[A-Za-z0-9-]{10,}'
}
$profileForms = @()
if ($env:USERPROFILE) {
  $p = $env:USERPROFILE.TrimEnd('\')
  $profileForms = @($p, ($p -replace '\\', '\\'), ($p -replace '\\', '/'))
}
$problems = New-Object System.Collections.Generic.List[string]
$warnings = New-Object System.Collections.Generic.List[string]
foreach ($file in $files) {
  $bytes = [IO.File]::ReadAllBytes($file)
  $probe = [Math]::Min($bytes.Length, 8000)
  if ($probe -gt 0 -and ([Array]::IndexOf($bytes, [byte]0, 0, $probe) -ge 0)) { continue }   # binary file
  $text = [Text.Encoding]::UTF8.GetString($bytes)
  $rel = Get-RelativePath $file
  foreach ($rule in $rules.GetEnumerator()) {
    if ([regex]::IsMatch($text, $rule.Value)) { $problems.Add("$rel : $($rule.Key)") }
  }
  foreach ($form in $profileForms) {
    if ($text.IndexOf($form, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $problems.Add("$rel : this PC's user-profile path"); break }
  }
  if ($env:USERNAME -and $env:USERNAME.Length -ge 5 -and $text.IndexOf($env:USERNAME, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
    $warnings.Add("$rel : contains the Windows user name (check it is not personal data)")
  }
}

$totalBytes = 0L
foreach ($file in $files) { $totalBytes += (Get-Item -LiteralPath $file).Length }
"Project root : $root"
"Included     : $($files.Count) files, $($emptyDirs.Count) empty folders, {0:N1} MB uncompressed" -f ($totalBytes / 1MB)
"Excluded     : $($excluded.Count) top-level matches (folders end with /)"
foreach ($w in $warnings) { "WARNING      : $w" }
if ($problems.Count) {
  foreach ($problem in $problems) { "BLOCKED      : $problem" }
  throw 'Sensitive content found - nothing was written. Remove it from the listed files (or exclude them) and run again.'
}
if ($ListOnly) {
  ''; 'INCLUDED:'; $files | ForEach-Object { '  ' + (Get-RelativePath $_) }
  $emptyDirs | ForEach-Object { '  ' + (Get-RelativePath $_) + '/   (empty folder)' }
  ''; 'EXCLUDED:'; $excluded | ForEach-Object { '  ' + $_ }
  return
}

if (-not (Test-Path -LiteralPath $Destination -PathType Container)) { throw "Destination folder not found: $Destination" }
$zipPath = Join-Path (Resolve-Path -LiteralPath $Destination).Path "Vela-Complete-Project-Handover-$Date.zip"
if (Test-Path -LiteralPath $zipPath) { throw "$zipPath already exists. Move or rename it first (this script never overwrites)." }
if (Test-Path -LiteralPath "$zipPath.sha256") { throw "$zipPath.sha256 already exists. Move or rename it first." }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::Open($zipPath, [System.IO.Compression.ZipArchiveMode]::Create)
try {
  foreach ($file in $files) {
    $entry = $RootFolderName + '/' + (Get-RelativePath $file)
    [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $file, $entry, [System.IO.Compression.CompressionLevel]::Optimal)
  }
  foreach ($dir in $emptyDirs) { [void]$zip.CreateEntry($RootFolderName + '/' + (Get-RelativePath $dir) + '/') }
} finally {
  $zip.Dispose()
}
$hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText("$zipPath.sha256", "$hash  $(Split-Path -Leaf $zipPath)`n")
"Archive      : $zipPath"
"Size         : {0:N1} MB" -f ((Get-Item -LiteralPath $zipPath).Length / 1MB)
"SHA-256      : $hash  (also written to $(Split-Path -Leaf $zipPath).sha256)"
