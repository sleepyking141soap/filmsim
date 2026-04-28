param(
    [string]$CaseDir = "vectors/generated/1489774-20210424182908213-1752331467__classic_chrome__64x64_x0_y0",
    [string]$Actual = "sim/actual_rgb.mem",
    [string]$Snapshot = "filmsim_tb"
)

$ErrorActionPreference = "Stop"

function Require-Command {
    param([string]$Name)
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd) {
        return $cmd.Source
    }

    $candidates = Get-ChildItem "C:\Xilinx\Vivado\*\bin\$Name.bat" -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending
    if ($candidates.Count -gt 0) {
        return $candidates[0].FullName
    }

    throw "Cannot find '$Name'. Please install Vivado, run this script from a Vivado command shell, or add Vivado bin to PATH."
}

$Xvlog = Require-Command "xvlog"
$Xelab = Require-Command "xelab"
$Xsim = Require-Command "xsim"

if (-not (Test-Path $CaseDir)) {
    throw "Case directory does not exist: $CaseDir. Run scripts/export_test_vectors.py first."
}

New-Item -ItemType Directory -Force -Path (Split-Path $Actual -Parent) | Out-Null

$configPath = "sim/case_config.txt"
@(
    "CASE_DIR $CaseDir"
    "ACTUAL $Actual"
) | Set-Content -Encoding ASCII $configPath

Write-Host "Compiling RTL and testbench..."
& $Xvlog -sv rtl/film_sim_core.v tb/tb_film_sim_core.sv

Write-Host "Elaborating snapshot '$Snapshot'..."
& $Xelab tb_film_sim_core -debug typical -s $Snapshot

Write-Host "Running XSIM..."
& $Xsim $Snapshot -runall

Write-Host "RTL output written to $Actual"
Write-Host "Next compare with:"
Write-Host "python scripts/compare_output.py --metadata $CaseDir/metadata.json --actual $Actual"
