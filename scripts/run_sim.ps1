param(
    [Parameter(Mandatory = $true)]
    [string]$TopTb,

    [Parameter(Mandatory = $true)]
    [string[]]$Sources,

    [string]$VivadoBin = "C:\Xilinx\Vivado\2024.1\bin",
    [switch]$Wave
)

$ErrorActionPreference = "Stop"

$xvlog = Join-Path $VivadoBin "xvlog.bat"
$xelab = Join-Path $VivadoBin "xelab.bat"
$xsim  = Join-Path $VivadoBin "xsim.bat"

if (-not (Test-Path $xvlog)) {
    Write-Error "Vivado xvlog not found at $xvlog. Pass -VivadoBin to override."
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$workDir = Join-Path $repoRoot "sim\work"
New-Item -ItemType Directory -Force -Path $workDir | Out-Null

$absSources = $Sources | ForEach-Object {
    if ([System.IO.Path]::IsPathRooted($_)) { $_ } else { Join-Path $repoRoot $_ }
}

Push-Location $workDir
try {
    Write-Host "=== [1/3] Compiling SystemVerilog with xvlog ===" -ForegroundColor Cyan
    & $xvlog --sv @absSources
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    Write-Host "=== [2/3] Elaborating $TopTb with xelab ===" -ForegroundColor Cyan
    $snapshot = "${TopTb}_sim"
    & $xelab -debug typical $TopTb -s $snapshot
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    Write-Host "=== [3/3] Running simulation with xsim ===" -ForegroundColor Cyan
    if ($Wave) {
        & $xsim $snapshot -runall -wdb "${TopTb}.wdb"
    } else {
        & $xsim $snapshot -runall
    }
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
finally {
    Pop-Location
}
