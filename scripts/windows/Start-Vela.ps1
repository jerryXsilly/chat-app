param([switch]$Lan)
$RootDir = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location -LiteralPath $RootDir
. "$PSScriptRoot\tools.ps1"
Set-Location apps/backend
if (!(Test-Path node_modules/.bin/nest.cmd)) {
  npm.cmd ci --no-audit --no-fund
  if ($LASTEXITCODE) { throw 'npm install failed' }
}
npm.cmd run prisma:generate
if ($LASTEXITCODE) { throw 'Prisma generation failed' }
npm.cmd run build
if ($LASTEXITCODE) { throw 'Build failed' }
if ($Lan) { $env:HOST = '0.0.0.0' }
node.exe scripts/local.cjs
