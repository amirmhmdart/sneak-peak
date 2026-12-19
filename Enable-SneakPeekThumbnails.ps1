param([switch]$Disable, [switch]$IfRegisteredHere, [switch]$Status, [switch]$Repair, [string]$RefreshFolder)

$ErrorActionPreference = 'Stop'
$appId = '{C9E77EB5-36F3-4EE5-9053-42C497E3644D}'
$previousIds = '{55650637-B1C1-408D-976C-E39ADEB6BCD7}', '{FFDDF253-03AC-4CF6-9E8D-74A4C6A680D5}', '{018479DA-26B2-43C8-806B-4C956684C324}', '{3083D11A-4DC4-4576-9E02-E94319853C47}', '{3A77AA97-6592-43BA-A101-36FB50E79C78}', '{44C2E25C-3A6A-4C13-AF03-69EB562B2FCA}', '{89B203A9-0ECD-4BF3-AB99-F6C08AF0277B}', '{30862935-E919-4776-BA30-233D2C94E8B4}', '{F508AC3F-118E-48F5-904E-C68E4824A766}', '{FB047398-A54F-47D0-8A9B-ACD711B292F8}', '{CD16F833-4B8A-42D2-8C4B-098971CB01CF}'
$thumbnailId = '{E357FCCD-A995-4576-B01F-234630154E96}'
$providers = @{
    '.psd' = @{ Id = '{419B4F41-2ADA-468F-B52A-749B97D55040}'; Class = 'PsdThumbnail' }
    '.psb' = @{ Id = '{793323E0-5221-446A-8A7E-CBB54C9C16AD}'; Class = 'PsbThumbnail' }
    '.pdf' = @{ Id = '{7D36CB42-046E-4260-B75B-21B41194D0A4}'; Class = 'PdfFileThumbnail' }
    '.ai'  = @{ Id = '{C16D2D88-BB74-485A-A662-BF3E1804A205}'; Class = 'IllustratorThumbnail' }
}
$previousIds += @($providers.Values | ForEach-Object Id)
$classId = '{F2CB7029-1389-4AD7-AC34-E313C0565F27}'
foreach ($provider in $providers.Values) {
    $provider.Id = $classId
    $provider.Class = 'SneakPeekThumbnail'
}
$ownedIds = @($classId) + $previousIds
$legacyAssemblyPath = Join-Path $PSScriptRoot 'shell\v6\SneakPeekNativeOverlay.dll'
$previousAssemblyPath = Join-Path $PSScriptRoot 'shell\v7\SneakPeekNativeOverlay-0.3.1.dll'
$priorAssemblyPath = Join-Path $PSScriptRoot 'shell\v8\SneakPeekNativeOverlay-0.3.2.dll'
$v9AssemblyPath = Join-Path $PSScriptRoot 'shell\v9\SneakPeekNativeOverlay-0.4.0.dll'
$versionedAssemblyPath = Join-Path $PSScriptRoot 'shell\v10\SneakPeekNativeOverlay-0.4.1.dll'
$assemblyPath = if (Test-Path -LiteralPath $versionedAssemblyPath -PathType Leaf) { $versionedAssemblyPath }
else { $legacyAssemblyPath }
$assemblyUri = [uri]::new($assemblyPath)
$codeBase = $assemblyUri.GetComponents([UriComponents]::AbsoluteUri, [UriFormat]::SafeUnescaped)
$overlayPath = "$assemblyPath,0"
$explorerSettings = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
if ($Status) {
    # Read-only. Ready and Message keep their old meaning; Checks lists each part for the Health page.
    $registeredExtensions = @(foreach ($extension in $providers.Keys) {
        $key = [Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey("$extension\ShellEx\$thumbnailId")
        if ($key) {
            try { if ($key.GetValue('') -eq $classId) { $extension } }
            finally { $key.Dispose() }
        }
    })
    $missing = @($providers.Keys | Where-Object { $_ -notin $registeredExtensions } | Sort-Object)
    $formatsReady = -not $missing.Count

    $registration = Get-ItemProperty -LiteralPath "Registry::HKEY_CLASSES_ROOT\CLSID\$classId\InprocServer32" -ErrorAction SilentlyContinue
    $registeredUri = $null
    $providerFound = [uri]::TryCreate($registration.CodeBase, [UriKind]::Absolute, [ref]$registeredUri) -and
        $registeredUri.IsFile -and (Test-Path -LiteralPath $registeredUri.LocalPath -PathType Leaf)
    $providerLoads = $false
    if ($providerFound) {
        try {
            $instance = [Activator]::CreateInstance([type]::GetTypeFromCLSID([guid]$classId))
            if ([Runtime.InteropServices.Marshal]::IsComObject($instance)) {
                $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($instance)
            }
            $providerLoads = $true
        } catch { }
    }
    $iconsOnly = (Get-ItemProperty -LiteralPath $explorerSettings -Name IconsOnly -ErrorAction SilentlyContinue).IconsOnly -eq 1

    $checks = @(
        [pscustomobject]@{
            Name = 'Windows thumbnail setting'; Ok = -not $iconsOnly
            Detail = if ($iconsOnly) { 'Explorer is set to always show icons, never thumbnails.' } else { 'Explorer shows thumbnails.' }
        }
        [pscustomobject]@{
            Name = 'Thumbnail provider'; Ok = $providerFound -and $providerLoads
            Detail = if (-not $providerFound) { 'Explorer cannot find the thumbnail provider.' }
                elseif (-not $providerLoads) { 'Windows could not load the thumbnail provider.' }
                else { 'Registered and loading correctly.' }
        }
        [pscustomobject]@{
            Name = 'Supported formats'; Ok = $formatsReady
            Detail = if ($formatsReady) { 'PSD, PSB, PDF and AI' } else { 'Not registered for ' + ($missing -join ', ') }
        }
    )

    $message = if (-not $formatsReady) { 'Explorer integration is disabled or incomplete.' }
        elseif (-not $providerFound) { 'Explorer cannot find the thumbnail provider.' }
        else {
            $problems = @()
            if ($iconsOnly) { $problems += 'Explorer is set to show icons only.' }
            if (-not $providerLoads) { $problems += 'Windows could not load the thumbnail provider.' }
            if ($problems.Count) { $problems -join ' ' } else { 'Explorer thumbnails are enabled.' }
        }
    $ready = $formatsReady -and $providerFound -and $providerLoads -and -not $iconsOnly
    return [pscustomobject]@{ Ready = $ready; Message = $message; Checks = $checks }
}
$classes = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\Classes')
if ($Disable -and $IfRegisteredHere) {
    $registered = $classes.OpenSubKey("CLSID\$classId\InprocServer32")
    $registeredLocation = $null
    if ($registered) {
        try { $registeredLocation = $registered.GetValue('CodeBase') }
        finally { $registered.Dispose() }
    }
    $registeredUri = $null
    if (-not [uri]::TryCreate($registeredLocation, [UriKind]::Absolute, [ref]$registeredUri) -or
        -not $registeredUri.IsFile -or $registeredUri.LocalPath -notin $versionedAssemblyPath,$priorAssemblyPath,$previousAssemblyPath,$legacyAssemblyPath) {
        $classes.Dispose()
        return
    }
}

function Set-Registration([string]$Path, [string]$Name, [string]$Value) {
    $key = $classes.CreateSubKey($Path)
    try { $key.SetValue($Name, $Value) }
    finally { $key.Dispose() }
}

function Get-Registration([Microsoft.Win32.RegistryKey]$Root, [string]$Path) {
    $key = $Root.OpenSubKey($Path)
    if ($key) {
        try { $key.GetValue('') }
        finally { $key.Dispose() }
    }
}

function Set-PhotoshopOverlay {
    foreach ($extension in '.psd', '.psb') {
        $choiceKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$extension\UserChoice"
        $choice = (Get-ItemProperty -LiteralPath $choiceKey -ErrorAction SilentlyContinue).ProgId
        $fallback = Get-Registration ([Microsoft.Win32.Registry]::ClassesRoot) $extension
        foreach ($association in @($extension, $choice, $fallback) | Where-Object { $_ } | Select-Object -Unique) {
            $merged = [Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey($association)
            $current = $null
            if ($merged) {
                try { $current = $merged.GetValue('TypeOverlay', $null) }
                finally { $merged.Dispose() }
            }
            if ($Disable) {
                $key = $classes.OpenSubKey($association, $true)
                if ($key) {
                    try {
                        if ($key.GetValue('TypeOverlay') -in "$versionedAssemblyPath,0","$v9AssemblyPath,0","$priorAssemblyPath,0","$previousAssemblyPath,0","$legacyAssemblyPath,0") {
                            $key.DeleteValue('TypeOverlay')
                        }
                    } finally { $key.Dispose() }
                }
            } elseif ($null -eq $current -or $current -like '*\shell\v6\SneakPeekNativeOverlay.dll,0' -or
                $current -like '*\shell\v7\SneakPeekNativeOverlay-0.3.1.dll,0' -or
                $current -like '*\shell\v8\SneakPeekNativeOverlay-0.3.2.dll,0' -or
                $current -like '*\shell\v9\SneakPeekNativeOverlay-0.4.0.dll,0' -or
                $current -like '*\shell\v10\SneakPeekNativeOverlay-0.4.1.dll,0') {
                Set-Registration $association 'TypeOverlay' $overlayPath
            }
        }
    }
}

try {
    if ($Disable) {
        foreach ($extension in $providers.Keys) {
            $path = "$extension\ShellEx\$thumbnailId"
            if ((Get-Registration $classes $path) -in $ownedIds) {
                $key = $classes.OpenSubKey($path, $true)
                try { $key.DeleteValue('', $false) }
                finally { $key.Dispose() }
                $classes.DeleteSubKey($path, $false)
            }
        }
        foreach ($provider in $providers.Values) {
            $classes.DeleteSubKeyTree("CLSID\$($provider.Id)", $false)
        }
        $classes.DeleteSubKeyTree("AppID\$appId", $false)
    } else {
        foreach ($extension in $providers.Keys) {
            $path = "$extension\ShellEx\$thumbnailId"
            $existing = Get-Registration ([Microsoft.Win32.Registry]::ClassesRoot) $path
            if ($existing -and $existing -notin $ownedIds) {
                throw "Another thumbnail provider is registered for $extension."
            }
        }
        $assemblyName = [Reflection.AssemblyName]::GetAssemblyName($assemblyPath)
        Set-Registration "AppID\$appId" '' 'Sneak Peek Thumbnail Provider'
        Set-Registration "AppID\$appId" 'DllSurrogate' ''
        foreach ($extension in $providers.Keys) {
            $provider = $providers[$extension]
            $classId = $provider.Id
            $server = "CLSID\$classId\InprocServer32"
            Set-Registration "CLSID\$classId" '' "Sneak Peek $extension Thumbnail Provider"
            Set-Registration "CLSID\$classId" 'AppID' $appId
            Set-Registration $server '' 'mscoree.dll'
            Set-Registration $server 'ThreadingModel' 'Both'
            foreach ($key in $server, "$server\1.0.0.0") {
                Set-Registration $key 'Class' $provider.Class
                Set-Registration $key 'Assembly' $assemblyName.FullName
                Set-Registration $key 'RuntimeVersion' 'v4.0.30319'
                Set-Registration $key 'CodeBase' $codeBase
            }
            Set-Registration "$extension\ShellEx\$thumbnailId" '' $classId
        }
    }
    foreach ($id in $previousIds) {
        $classes.DeleteSubKeyTree("CLSID\$id", $false)
        $classes.DeleteSubKeyTree("AppID\$id", $false)
    }
    Set-PhotoshopOverlay
} finally { $classes.Dispose() }

# Thumbnail hosts keep the previous provider loaded after an update. Close the ones holding it; Windows starts new ones on demand.
$session = (Get-Process -Id $PID).SessionId
Get-CimInstance Win32_Process -Filter "Name='dllhost.exe' AND SessionId=$session" -ErrorAction SilentlyContinue | ForEach-Object {
    $ownHost = $_.CommandLine -like "*$appId*"
    $sharedHost = $_.CommandLine -like '*{AB8902B4-09CA-4BB6-B78D-A8F59079A8D5}*' -and
        @((Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue).Modules | Where-Object ModuleName -eq 'clr.dll').Count
    if ($ownHost -or $sharedHost) { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

if (-not ('SneakPeekShellChange' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SneakPeekShellChange
{
    [DllImport("shell32.dll")]
    public static extern void SHChangeNotify(uint eventId, uint flags, IntPtr first, IntPtr second);

    public static void RefreshFile(string path)
    {
        IntPtr name = Marshal.StringToHGlobalUni(path);
        try { SHChangeNotify(0x00002000, 0x1005, name, IntPtr.Zero); }
        finally { Marshal.FreeHGlobal(name); }
    }
}
'@
}
if ($Repair -and -not $Disable -and (Get-ItemProperty -LiteralPath $explorerSettings -Name IconsOnly -ErrorAction SilentlyContinue).IconsOnly -eq 1) {
    Set-ItemProperty -LiteralPath $explorerSettings -Name IconsOnly -Value 0
    [SneakPeekShellChange]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
}
[SneakPeekShellChange]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
if ($RefreshFolder) {
    Get-ChildItem -LiteralPath $RefreshFolder -File -Recurse |
        Where-Object { $providers.ContainsKey($_.Extension) } |
        ForEach-Object { [SneakPeekShellChange]::RefreshFile($_.FullName) }
}
if ($Disable) { 'Sneak Peak thumbnails disabled.' }
else { 'Sneak Peak thumbnails enabled for PSD, PSB, PDF, and PDF-compatible AI.' }
