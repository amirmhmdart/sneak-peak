param([Parameter(Mandatory)][string]$InnoCompiler)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$stage = Join-Path $root 'release\installed-app'
$null = New-Item -ItemType Directory -Path $stage -Force
$icon = Join-Path $stage 'SneakPeak.ico'
& (Join-Path $PSScriptRoot 'New-SneakPeakIcon.ps1') -OutputPath $icon
$assets = 'SneakPeek.ps1','SneakPeakWindow.xaml','DesignPreviews.ps1','PsdComposite.cs','Enable-SneakPeekThumbnails.ps1','ExplorerPreview.png'
foreach ($asset in $assets) {
    $target = Join-Path $stage $asset
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force
    Copy-Item -LiteralPath (Join-Path $root $asset) -Destination $target
}
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$metadata = Join-Path $env:WINDIR 'System32\WinMetadata'
$provider = Join-Path $stage 'shell\v10\SneakPeekNativeOverlay-0.4.1.dll'
$null = New-Item -ItemType Directory -Path (Split-Path -Parent $provider) -Force
& $csc /nologo /target:library "/out:$provider" "/win32icon:$root\Photoshop.ico" `
    /r:System.Drawing.dll /r:System.Runtime.dll /r:System.Runtime.WindowsRuntime.dll `
    "/r:$metadata\Windows.Data.winmd" "/r:$metadata\Windows.Foundation.winmd" "/r:$metadata\Windows.Storage.winmd" `
    (Join-Path $root 'SneakPeekThumbnail.cs') (Join-Path $root 'PdfThumbnail.cs') (Join-Path $root 'PsdComposite.cs')
if ($LASTEXITCODE -ne 0) { throw "Thumbnail provider build failed with exit code $LASTEXITCODE." }
$program = Join-Path $stage 'SneakPeak.exe'
& $csc /nologo /target:winexe /platform:x64 /optimize+ /define:INSTALLED_BUILD "/win32icon:$icon" "/out:$program" /r:System.Windows.Forms.dll (Join-Path $root 'SneakPeakLauncher.cs')
if ($LASTEXITCODE -ne 0) { throw "Application build failed with exit code $LASTEXITCODE." }
$providerHash = (Get-FileHash -LiteralPath $provider -Algorithm SHA256).Hash
& $InnoCompiler "/DProviderHash=$providerHash" (Join-Path $PSScriptRoot 'SneakPeak.iss')
if ($LASTEXITCODE -ne 0) { throw "Installer build failed with exit code $LASTEXITCODE." }
