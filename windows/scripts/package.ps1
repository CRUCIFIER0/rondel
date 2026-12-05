<#
.SYNOPSIS
  Builds a ready-to-run Rondel for Windows: dist\Rondel\ and dist\Rondel-Windows-x64.zip

.DESCRIPTION
  1. Publishes the app self-contained (no .NET install needed on the target PC).
  2. Downloads the engines it bundles from their official sources:
       ffmpeg + ffprobe  — gyan.dev "release essentials" build (GPL)
       pandoc            — github.com/jgm/pandoc releases (GPL)
  3. Downloads the optional on-device AI models (skip with -NoModels):
       u2netp.onnx        — background removal (Apache-2.0, ~5 MB)
       ultraface.onnx     — face detection (MIT, ~1 MB)
       ggml-base.en.bin   — Whisper speech recognition (MIT, ~142 MB)

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File windows\scripts\package.ps1
#>
param([switch]$NoModels)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is much faster without the progress bar

$root   = Resolve-Path "$PSScriptRoot\.."
$dist   = Join-Path $root 'dist'
$app    = Join-Path $dist 'Rondel'
$tools  = Join-Path $app 'tools'
$models = Join-Path $tools 'models'
$cache  = Join-Path $root 'build\downloads'
New-Item -ItemType Directory -Force -Path $dist, $cache | Out-Null
if (Test-Path $app) { Remove-Item -Recurse -Force $app }

Write-Host '==> Publishing Rondel (self-contained, win-x64)'
dotnet publish "$root\src\Rondel.App" -c Release -r win-x64 --self-contained -o $app | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'dotnet publish failed' }

# Whisper ships native libraries for every OS; keep only Windows x64.
Get-ChildItem "$app\runtimes" -Directory | Where-Object { $_.Name -ne 'win-x64' } | Remove-Item -Recurse -Force
Get-ChildItem $app -Include *.pdb, *.lib, *.metal -Recurse | Remove-Item -Force
New-Item -ItemType Directory -Force -Path $tools, $models | Out-Null

function Get-Cached($url, $name) {
    $path = Join-Path $cache $name
    if (-not (Test-Path $path)) { Write-Host "    downloading $name"; Invoke-WebRequest -Uri $url -OutFile $path }
    return $path
}

Write-Host '==> ffmpeg'
$zip = Get-Cached 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip' 'ffmpeg.zip'
$tmp = Join-Path $cache 'ffmpeg'; if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
Expand-Archive $zip -DestinationPath $tmp
Get-ChildItem $tmp -Recurse -Include ffmpeg.exe, ffprobe.exe | Copy-Item -Destination $tools
Get-ChildItem $tmp -Recurse -Include LICENSE* | Select-Object -First 1 | Copy-Item -Destination "$tools\FFMPEG-LICENSE.txt"

Write-Host '==> pandoc'
$release = Invoke-RestMethod 'https://api.github.com/repos/jgm/pandoc/releases/latest'
$asset = $release.assets | Where-Object { $_.name -like '*windows-x86_64.zip' } | Select-Object -First 1
$zip = Get-Cached $asset.browser_download_url $asset.name
$tmp = Join-Path $cache 'pandoc'; if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
Expand-Archive $zip -DestinationPath $tmp
Get-ChildItem $tmp -Recurse -Include pandoc.exe | Copy-Item -Destination $tools
Get-ChildItem $tmp -Recurse -Include COPYING* | Select-Object -First 1 | Copy-Item -Destination "$tools\PANDOC-LICENSE.txt"

if (-not $NoModels) {
    Write-Host '==> On-device AI models'
    Copy-Item (Get-Cached 'https://github.com/danielgatis/rembg/releases/download/v0.0.0/u2netp.onnx' 'u2netp.onnx') "$models\u2netp.onnx"
    Copy-Item (Get-Cached 'https://github.com/Linzaer/Ultra-Light-Fast-Generic-Face-Detector-1MB/raw/master/models/onnx/version-RFB-320.onnx' 'ultraface.onnx') "$models\ultraface.onnx"
    Copy-Item (Get-Cached 'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin' 'ggml-base.en.bin') "$models\ggml-base.en.bin"
}

Write-Host '==> Zipping'
$out = Join-Path $dist 'Rondel-Windows-x64.zip'
if (Test-Path $out) { Remove-Item $out }
Compress-Archive -Path $app -DestinationPath $out -CompressionLevel Optimal
$size = '{0:N0} MB' -f ((Get-Item $out).Length / 1MB)
Write-Host "Done: $out ($size)"
Write-Host 'Unzip anywhere and run Rondel\Rondel.exe — it lives in the system tray.'
