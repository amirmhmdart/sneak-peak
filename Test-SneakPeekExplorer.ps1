param([Parameter(Mandatory)][string]$Folder, [switch]$CheckBadges, [switch]$Refresh, [string]$ExportFolder)

$ErrorActionPreference = 'Stop'
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Runtime.InteropServices;

public static class ExplorerThumbnailCheck
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Size { public int Width, Height; }

    [ComImport, Guid("BCC18B79-BA16-442F-80C4-8A59C30C463B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IImageFactory
    {
        void GetImage(Size size, int flags, out IntPtr bitmap);
    }

    [ComImport, Guid("F676C15D-596A-4CE2-8234-33996F445DB1"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IThumbnailCache
    {
        void GetThumbnail(IntPtr shellItem, uint edge, uint flags, out ISharedBitmap bitmap, IntPtr cacheFlags, IntPtr identifier);
    }

    [ComImport, Guid("091162A4-BC96-411F-AAE8-C5122CD03363"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ISharedBitmap
    {
        void GetSharedBitmap(out IntPtr bitmap);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    private static extern void SHCreateItemFromParsingName(string path, IntPtr context, ref Guid iid, out IImageFactory item);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false, EntryPoint = "SHCreateItemFromParsingName")]
    private static extern void CreateShellItem(string path, IntPtr context, ref Guid iid, out IntPtr item);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(IntPtr bitmap);

    public static string Refresh(string path, int badgeColor)
    {
        var cacheClass = new Guid("50EF4544-AC9F-4A8E-B21B-8A26180DB13F");
        var shellItemId = new Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE");
        var cache = (IThumbnailCache)Activator.CreateInstance(Type.GetTypeFromCLSID(cacheClass));
        try
        {
            IntPtr item;
            CreateShellItem(path, IntPtr.Zero, ref shellItemId, out item);
            try
            {
                ISharedBitmap shared;
                cache.GetThumbnail(item, 256, 4, out shared, IntPtr.Zero, IntPtr.Zero);
                try
                {
                    IntPtr bitmap;
                    shared.GetSharedBitmap(out bitmap);
                    return Describe(bitmap, badgeColor);
                }
                finally { Marshal.ReleaseComObject(shared); }
            }
            finally { Marshal.Release(item); }
        }
        finally { Marshal.ReleaseComObject(cache); }
    }

    public static string Check(string path, int badgeColor, string exportPath)
    {
        var iid = typeof(IImageFactory).GUID;
        IImageFactory item;
        SHCreateItemFromParsingName(path, IntPtr.Zero, ref iid, out item);
        try
        {
            IntPtr bitmap;
            item.GetImage(new Size { Width = 256, Height = 256 }, 8, out bitmap);
            try
            {
                if (!String.IsNullOrEmpty(exportPath))
                {
                    using (var image = Image.FromHbitmap(bitmap))
                        image.Save(exportPath, System.Drawing.Imaging.ImageFormat.Png);
                }
                return Describe(bitmap, badgeColor);
            }
            finally { DeleteObject(bitmap); }
        }
        finally { Marshal.ReleaseComObject(item); }
    }

    private static string Describe(IntPtr bitmap, int badgeColor)
    {
        using (var image = Image.FromHbitmap(bitmap))
        {
            string size = image.Width + "x" + image.Height;
            if (badgeColor == 0) return size;
            Color expected = Color.FromArgb(unchecked((int)0xff000000) | badgeColor);
            int matches = 0;
            for (int y = 0; y < Math.Min(image.Height, image.Width / 8); y++)
                for (int x = image.Width * 7 / 8; x < image.Width; x++)
                {
                    Color pixel = image.GetPixel(x, y);
                    if (Math.Abs(pixel.R - expected.R) <= 24 &&
                        Math.Abs(pixel.G - expected.G) <= 24 &&
                        Math.Abs(pixel.B - expected.B) <= 24) matches++;
                }
            return size + (matches >= 8 ? " badge verified" : " badge missing");
        }
    }
}
'@
if ($ExportFolder) { $ExportFolder = (New-Item -ItemType Directory -Path $ExportFolder -Force).FullName }
Get-ChildItem -LiteralPath $Folder -Recurse -File |
    Where-Object Extension -in '.psd', '.psb', '.pdf', '.ai' |
    ForEach-Object {
        $color = 0
        if ($CheckBadges) {
            $colors = @{ '.psd' = 0x07528E; '.psb' = 0x5736A2; '.pdf' = 0xA8242F; '.ai' = 0x9A480E }
            $color = $colors[$_.Extension]
        }
        try {
            $exportPath = if ($ExportFolder) { Join-Path $ExportFolder ($_.Name + '.png') }
            $result = if ($Refresh) { [ExplorerThumbnailCheck]::Refresh($_.FullName, $color) }
            else { [ExplorerThumbnailCheck]::Check($_.FullName, $color, $exportPath) }
        }
        catch { $result = $_.Exception.GetBaseException().Message }
        [pscustomobject]@{ File = $_.Name; Thumbnail = $result }
    }
