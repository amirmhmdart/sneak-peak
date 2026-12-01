param(
    [Parameter(Mandatory)][string]$Folder,
    [string]$OutputFolder
)

$ErrorActionPreference = 'Stop'
if (-not $OutputFolder) { $OutputFolder = Join-Path $PSScriptRoot 'preview-samples' }
. (Join-Path $PSScriptRoot 'DesignPreviews.ps1')

$outputPath = (New-Item -ItemType Directory -Path $OutputFolder -Force).FullName
Get-ChildItem -LiteralPath $Folder -File -Recurse |
    Where-Object Extension -in '.psd', '.psb', '.pdf', '.ai' |
    ForEach-Object {
        $timer = [Diagnostics.Stopwatch]::StartNew()
        $destination = Join-Path $outputPath ($_.Name + '.png')
        $status = 'OK'
        $dimensions = ''
        try {
            if ($_.Extension -in '.psd', '.psb') {
                $bytes = Get-PsdThumbnail $_.FullName
                $memory = [IO.MemoryStream]::new($bytes)
                try {
                    $image = [Drawing.Image]::FromStream($memory)
                    try { $image.Save($destination, [Drawing.Imaging.ImageFormat]::Png) }
                    finally { $image.Dispose() }
                } finally { $memory.Dispose() }
            } else {
                Save-PdfThumbnail $_.FullName $destination
            }
            $image = [Drawing.Image]::FromFile($destination)
            try { $dimensions = '{0}x{1}' -f $image.Width, $image.Height }
            finally { $image.Dispose() }
        } catch {
            $status = $_.Exception.GetBaseException().Message
        }
        [pscustomobject]@{
            File = $_.Name
            SizeMB = [math]::Round($_.Length / 1MB, 2)
            Preview = $dimensions
            Milliseconds = $timer.ElapsedMilliseconds
            Status = $status
        }
    }
