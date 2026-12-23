# Builds the VoltSim 3D renderer library on Windows (needs Rust: https://rustup.rs).
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
cargo build --release
Write-Host "Built: $PSScriptRoot\target\release\volt_render.dll"
