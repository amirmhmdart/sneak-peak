$ErrorActionPreference = 'Stop'
$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$metadata = Join-Path $env:WINDIR 'System32\WinMetadata'
$outputDirectory = Join-Path $PSScriptRoot 'shell\v6'
$null = New-Item -ItemType Directory -Path $outputDirectory -Force
$output = Join-Path $outputDirectory 'SneakPeekNativeOverlay.dll'
$icon = Join-Path $PSScriptRoot 'Photoshop.ico'
$sources = 'SneakPeekThumbnail.cs', 'PdfThumbnail.cs', 'PsdComposite.cs' |
    ForEach-Object { Join-Path $PSScriptRoot $_ }

& (Join-Path $framework 'csc.exe') /nologo /target:library "/out:$output" "/win32icon:$icon" `
    /r:System.Drawing.dll /r:System.Runtime.dll /r:System.Runtime.WindowsRuntime.dll `
    "/r:$metadata\Windows.Data.winmd" "/r:$metadata\Windows.Foundation.winmd" `
    "/r:$metadata\Windows.Storage.winmd" @sources
if ($LASTEXITCODE -ne 0) { throw "Thumbnail provider build failed with exit code $LASTEXITCODE." }
Write-Output $output
