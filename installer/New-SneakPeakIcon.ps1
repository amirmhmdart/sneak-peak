param([Parameter(Mandatory)][string]$OutputPath)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationCore, WindowsBase
$lime = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(183, 255, 0))
$card = [Windows.Media.Geometry]::Parse(
    'F0 M83,62 H220 Q236,62 236,78 V210 L184,158 Q179,153 174,158 L142,189 L120,168 Q115,163 110,168 L66,211 V79 Q66,62 83,62 Z M90,112 Q141,54 212,112 Q147,171 90,112 Z M133,112 A17,17 0 1 0 167,112 A17,17 0 1 0 133,112 Z')
$back = [Windows.Media.Geometry]::Parse(
    'M20,44 Q20,22 42,22 H169 Q190,22 192,39 H44 Q37,39 37,47 V176 Q20,173 20,157 Z M43,66 Q43,43 65,43 H197 Q216,43 218,59 H68 Q60,59 60,70 V196 Q43,193 43,177 Z')
$frames = foreach ($size in 16,24,32,48,64,128,256) {
    $visual = [Windows.Media.DrawingVisual]::new()
    $drawing = $visual.RenderOpen()
    try {
        $scale = $size / 256.0
        $drawing.PushTransform([Windows.Media.ScaleTransform]::new($scale,$scale))
        $drawing.DrawGeometry($lime,$null,$back)
        $drawing.DrawGeometry($lime,$null,$card)
        $drawing.Pop()
    } finally { $drawing.Close() }
    $bitmap = [Windows.Media.Imaging.RenderTargetBitmap]::new($size,$size,96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($visual)
    $encoder = [Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $memory = [IO.MemoryStream]::new()
    try {
        $encoder.Save($memory)
        @{ Size = $size; Bytes = $memory.ToArray() }
    } finally { $memory.Dispose() }
}
$writer = [IO.BinaryWriter]::new([IO.File]::Create($OutputPath))
try {
    $writer.Write([uint16]0)
    $writer.Write([uint16]1)
    $writer.Write([uint16]$frames.Count)
    $offset = 6 + 16 * $frames.Count
    foreach ($frame in $frames) {
        $edge = [byte]($frame.Size % 256)
        $writer.Write([byte[]]($edge,$edge,0,0))
        $writer.Write([uint16]1)
        $writer.Write([uint16]32)
        $writer.Write([uint32]$frame.Bytes.Length)
        $writer.Write([uint32]$offset)
        $offset += $frame.Bytes.Length
    }
    foreach ($frame in $frames) { $writer.Write([byte[]]$frame.Bytes) }
} finally { $writer.Dispose() }
