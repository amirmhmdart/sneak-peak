Add-Type -AssemblyName System.Runtime.WindowsRuntime
Add-Type -AssemblyName System.Drawing
$null = [Windows.Data.Pdf.PdfDocument, Windows.Data.Pdf, ContentType=WindowsRuntime]
$null = [Windows.Data.Pdf.PdfPageRenderOptions, Windows.Data.Pdf, ContentType=WindowsRuntime]
$null = [Windows.Storage.Streams.InMemoryRandomAccessStream, Windows.Storage.Streams, ContentType=WindowsRuntime]
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1
}
$asOperation = $asTask | Where-Object {
    $_.IsGenericMethodDefinition -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
}
$asAction = $asTask | Where-Object {
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction'
}

function Wait-Operation($Operation, [type]$ResultType) {
    $task = $asOperation.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
    $task.GetAwaiter().GetResult()
}

function Read-BigEndian($Reader, [int]$Count) {
    $bytes = $Reader.ReadBytes($Count)
    if ($bytes.Length -ne $Count) { throw 'Unexpected end of PSD.' }
    [array]::Reverse($bytes)
    if ($Count -eq 2) { return [BitConverter]::ToUInt16($bytes, 0) }
    [BitConverter]::ToUInt32($bytes, 0)
}

function Get-PsdThumbnail([string]$Path) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        $stream = $reader.BaseStream
        if ([Text.Encoding]::ASCII.GetString($reader.ReadBytes(4)) -ne '8BPS') {
            throw 'Invalid Photoshop signature.'
        }
        $stream.Position = 26
        $stream.Position += [long](Read-BigEndian $reader 4) + 4
        $resourceLength = Read-BigEndian $reader 4
        $resourceEnd = $stream.Position + $resourceLength
        if ($resourceEnd -gt $stream.Length) { throw 'Invalid image resources length.' }
        while ($stream.Position + 12 -le $resourceEnd) {
            if ([Text.Encoding]::ASCII.GetString($reader.ReadBytes(4)) -ne '8BIM') {
                throw 'Invalid image resource signature.'
            }
            $id = Read-BigEndian $reader 2
            $nameLength = 1 + [int]$reader.ReadByte()
            $stream.Position += $nameLength - 1 + ($nameLength % 2)
            $size = Read-BigEndian $reader 4
            $next = $stream.Position + $size + ($size % 2)
            if ($next -gt $resourceEnd) { throw 'Invalid image resource length.' }
            if ($id -eq 1036 -and $size -ge 28) {
                $format = Read-BigEndian $reader 4
                $stream.Position += 16
                $jpegSize = Read-BigEndian $reader 4
                $stream.Position += 4
                if ($format -eq 1 -and $jpegSize -le ($size - 28) -and $jpegSize -le 16MB) {
                    return ,$reader.ReadBytes([int]$jpegSize)
                }
            }
            $stream.Position = $next
        }
        throw 'No supported embedded JPEG thumbnail.'
    } finally {
        $reader.Dispose()
    }
}

function Save-PdfThumbnail([string]$Path, [string]$Destination, [uint32]$Edge = 480, [uint32]$PageIndex = 0, $PageCount) {
    $inputStream = [IO.File]::OpenRead($Path)
    try {
        $randomAccess = [System.IO.WindowsRuntimeStreamExtensions]::AsRandomAccessStream($inputStream)
        $pdf = Wait-Operation ([Windows.Data.Pdf.PdfDocument]::LoadFromStreamAsync($randomAccess)) ([Windows.Data.Pdf.PdfDocument])
        if ($PageCount) { $PageCount.Value = $pdf.PageCount }
        $page = $pdf.GetPage($PageIndex)
        $buffer = [Windows.Storage.Streams.InMemoryRandomAccessStream]::new()
        try {
            $options = [Windows.Data.Pdf.PdfPageRenderOptions]::new()
            if ($page.Size.Width -ge $page.Size.Height) { $options.DestinationWidth = $Edge }
            else { $options.DestinationHeight = $Edge }
            $null = $asAction.Invoke($null, @($page.RenderToStreamAsync($buffer, $options))).GetAwaiter().GetResult()
            $buffer.Seek(0)
            $source = [System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($buffer)
            try {
                $image = [Drawing.Image]::FromStream($source)
                try { $image.Save($Destination, [Drawing.Imaging.ImageFormat]::Png) }
                finally { $image.Dispose() }
            } finally { $source.Dispose() }
        } finally {
            $buffer.Dispose()
            $page.Dispose()
        }
    } finally {
        $inputStream.Dispose()
    }
}

