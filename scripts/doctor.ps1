param(
  [switch]$SkipDev,
  [int]$Port = 3000
)

$ErrorActionPreference = "Stop"

function Assert-Command {
  param(
    [Parameter(Mandatory=$true)][string]$Name,
    [Parameter(Mandatory=$true)][string]$InstallHint
  )

  $cmd = Get-Command $Name -ErrorAction SilentlyContinue
  if (-not $cmd) {
    Write-Host "ERROR: Missing required command: $Name" -ForegroundColor Red
    Write-Host $InstallHint
    exit 1
  }
}

function Try-Run {
  param(
    [Parameter(Mandatory=$true)][string]$CommandLine
  )

  Write-Host "> $CommandLine" -ForegroundColor Cyan
  Invoke-Expression $CommandLine
}

Write-Host "Doctor: checking prerequisites..." -ForegroundColor Cyan

Assert-Command -Name "node" -InstallHint "Install Node.js (LTS) from https://nodejs.org/"

$nodeVersion = (node -v)
Write-Host "OK: node: $nodeVersion" -ForegroundColor Green

# Prefer pnpm if available; otherwise fall back to npx (no admin/global install required)
$Pnpm = "pnpm"
$pnpmCmd = Get-Command pnpm -ErrorAction SilentlyContinue
if (-not $pnpmCmd) {
  $corepackCmd = Get-Command corepack -ErrorAction SilentlyContinue
  if ($corepackCmd) {
    Write-Host "INFO: pnpm not found; trying Corepack activation..." -ForegroundColor Yellow
    try {
      Try-Run "corepack prepare pnpm@9.12.3 --activate"
    } catch {
      Write-Host "WARN: Corepack activation failed (often due to permissions). Will use npx pnpm instead." -ForegroundColor Yellow
    }
  }

  $pnpmCmdAfter = Get-Command pnpm -ErrorAction SilentlyContinue
  if (-not $pnpmCmdAfter) {
    $Pnpm = "npx -y pnpm@9.12.3"
    Write-Host "INFO: Using pnpm via npx: $Pnpm" -ForegroundColor Yellow
  }
}

$pnpmVersion = (Invoke-Expression "$Pnpm -v")
Write-Host "OK: pnpm: $pnpmVersion" -ForegroundColor Green

# Optional: Vercel CLI (only needed if you want to pull env from Vercel)
$vercelCmd = Get-Command vercel -ErrorAction SilentlyContinue
if (-not $vercelCmd) {
  Write-Host "WARN: vercel CLI not found (optional). If you want to pull env vars from Vercel: npm i -g vercel" -ForegroundColor Yellow
}

# Ensure env file exists
$envLocalPath = Join-Path $PSScriptRoot "..\\.env.local"
$envExamplePath = Join-Path $PSScriptRoot "..\\.env.example"
if (-not (Test-Path $envLocalPath)) {
  if (Test-Path $envExamplePath) {
    Copy-Item $envExamplePath $envLocalPath
    Write-Host "OK: Created .env.local from .env.example" -ForegroundColor Green
  } else {
    New-Item -ItemType File -Path $envLocalPath | Out-Null
    Write-Host "OK: Created empty .env.local" -ForegroundColor Green
  }
}

# Install dependencies
Write-Host "Installing dependencies..." -ForegroundColor Cyan
Try-Run "$Pnpm install"

# Run migrations only when POSTGRES_URL looks valid
$shouldMigrate = $false
try {
  if (Test-Path $envLocalPath) {
    $envContent = Get-Content -Path $envLocalPath -ErrorAction Stop
    $pgLine = $envContent | Where-Object { $_ -match '^\s*POSTGRES_URL\s*=' } | Select-Object -First 1
    if ($pgLine) {
      $pgValue = ($pgLine -replace '^\s*POSTGRES_URL\s*=\s*', '').Trim()
      if ($pgValue -and $pgValue -ne '****' -and $pgValue -notmatch '^\*+$') {
        $shouldMigrate = $true
      }
    }
  }
} catch {
  $shouldMigrate = $false
}

if ($shouldMigrate) {
  Write-Host "Running database migrations (POSTGRES_URL detected)..." -ForegroundColor Cyan
  Try-Run "$Pnpm db:migrate"
} else {
  Write-Host "Skipping migrations (POSTGRES_URL not configured in .env.local)." -ForegroundColor Yellow
}

# Start dev server
$ifSkip = $SkipDev -eq $true
if ($ifSkip) {
  Write-Host "Doctor setup completed (SkipDev enabled)." -ForegroundColor Green
  exit 0
}

$nextLockPath = Join-Path $PSScriptRoot "..\\.next\\dev\\lock"
if (Test-Path $nextLockPath) {
  Write-Host "WARN: A Next.js dev server appears to already be running (lock file exists at .next\\dev\\lock)." -ForegroundColor Yellow
  Write-Host "Close the other dev server terminal (or stop the process), then run Doctor again if you want to restart." -ForegroundColor Yellow
  exit 0
}

Write-Host "Starting dev server..." -ForegroundColor Cyan
Try-Run "$Pnpm dev -- --port $Port"
