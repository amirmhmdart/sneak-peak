param(
    [Parameter(Mandatory)][string]$Folder,
    [string]$Provider,
    [uint32]$Edge = 256
)
if (-not $Provider) { $Provider = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'shell\v10\SneakPeekNativeOverlay-0.4.1.dll' }
# Calls the thumbnail provider in-process the way Explorer does (IStream in, HBITMAP out),
# without registering anything. Exits 1 if any PSD, PSB, PDF or AI file fails.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Runtime.InteropServices.ComTypes;
public static class SneakShellIo {
  [DllImport("shlwapi.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
  public static extern void SHCreateStreamOnFileEx(string file, uint mode, uint attr, bool create, IntPtr template, out IStream stream);
  [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr h);
}
'@
$type = [Reflection.Assembly]::LoadFile((Resolve-Path $Provider).ProviderPath).GetType('SneakPeekThumbnail')
$failed = 0
foreach ($file in Get-ChildItem -LiteralPath $Folder -File | Where-Object Extension -in '.psd', '.psb', '.pdf', '.ai') {
    $stream = $null
    [SneakShellIo]::SHCreateStreamOnFileEx($file.FullName, 0, 0, $false, [IntPtr]::Zero, [ref]$stream)
    $instance = [Activator]::CreateInstance($type)
    $type.GetMethod('Initialize').Invoke($instance, @($stream, [uint32]0))
    $arguments = @($Edge, [IntPtr]::Zero, [uint32]0)
    try {
        $null = $type.GetMethod('GetThumbnail').Invoke($instance, $arguments)
        $bitmap = [Drawing.Image]::FromHbitmap($arguments[1])
        [pscustomobject]@{ File = $file.Name; Result = 'OK'; Size = "$($bitmap.Width)x$($bitmap.Height)" }
        $bitmap.Dispose(); $null = [SneakShellIo]::DeleteObject($arguments[1])
    } catch {
        $failed++
        $reason = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        [pscustomobject]@{ File = $file.Name; Result = 'FAILED'; Size = $reason }
    } finally {
        $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($stream)
    }
}
if ($failed) { exit 1 }
