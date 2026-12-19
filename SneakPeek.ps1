param(
    [string]$Folder,
    [switch]$SmokeTest,
    [switch]$Startup,
    [string]$InstalledExecutable,
    [string]$Version = '0.4.1',
    [string]$UiSnapshotDirectory
)

# Keep this file ASCII-only. Windows PowerShell 5.1 reads BOM-less scripts with the
# ANSI code page, which is what turned dashes and bullets into mojibake before.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms

#region Engine (compiled once, cached per source hash)
$engineSource = @'
using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Windows.Data.Pdf;
using IRandomAccessStream = Windows.Storage.Streams.IRandomAccessStream;
using InMemoryRandomAccessStream = Windows.Storage.Streams.InMemoryRandomAccessStream;

public sealed class SneakPeakFile : INotifyPropertyChanged
{
    public string Name { get; set; }
    public string FullName { get; set; }
    public string Folder { get; set; }
    public string Type { get; set; }
    public string Kind { get; set; }
    public string Badge { get; set; }
    public long Length { get; set; }
    public DateTime Modified { get; set; }
    private ImageSource thumbnail;
    public ImageSource Thumbnail
    {
        get { return thumbnail; }
        set
        {
            if (ReferenceEquals(thumbnail, value)) return;
            thumbnail = value;
            var handler = PropertyChanged;
            if (handler != null) handler(this, new PropertyChangedEventArgs("Thumbnail"));
        }
    }
    public event PropertyChangedEventHandler PropertyChanged;

    public static string KindOf(string type)
    {
        switch (type)
        {
            case "PSD": case "PSB": return "Photoshop";
            case "PDF": return "PDF";
            case "AI": return "Illustrator";
            default: return "Photo";
        }
    }
}

public sealed class SneakFolder
{
    public string Label { get; set; }
    public string Path { get; set; }
    public bool RootOnly { get; set; }
    public int Count { get; set; }
    public string Glyph { get; set; }
}

public sealed class SneakScanResult
{
    public string Root;
    public List<SneakPeakFile> Files;
    public List<SneakFolder> Folders;
    public int Errors;
}

public static class SneakScanner
{
    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)]
    private static extern int StrCmpLogicalW(string a, string b);

    public static int Natural(string a, string b) { return StrCmpLogicalW(a ?? "", b ?? ""); }

    public static Task<SneakScanResult> ScanAsync(string root, string[] extensions, bool recurse)
    {
        return Task.Run(() => Scan(root, extensions, recurse));
    }

    public static SneakScanResult Scan(string root, string[] extensions, bool recurse)
    {
        var allowed = new HashSet<string>(extensions, StringComparer.OrdinalIgnoreCase);
        var files = new List<SneakPeakFile>();
        int errors = 0;
        // Track each file's top-level folder while walking, so 8.3 short paths in the root
        // (which .NET expands in child names) never throw off string prefixes.
        var pending = new Stack<KeyValuePair<DirectoryInfo, string>>();
        var rootInfo = new DirectoryInfo(root);
        pending.Push(new KeyValuePair<DirectoryInfo, string>(rootInfo, null));
        string rootName = null;
        var counts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        var topPaths = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        int rootCount = 0;
        while (pending.Count > 0)
        {
            var current = pending.Pop();
            var directory = current.Key;
            string top = current.Value;
            try
            {
                foreach (var entry in directory.EnumerateFileSystemInfos())
                {
                    if (top == null && rootName == null) rootName = System.IO.Path.GetDirectoryName(entry.FullName);
                    var attributes = entry.Attributes;
                    if ((attributes & FileAttributes.Directory) != 0)
                    {
                        if (recurse && (attributes & (FileAttributes.ReparsePoint | FileAttributes.Hidden | FileAttributes.System)) == 0)
                        {
                            string childTop = top ?? entry.Name;
                            if (top == null) topPaths[entry.Name] = entry.FullName;
                            pending.Push(new KeyValuePair<DirectoryInfo, string>((DirectoryInfo)entry, childTop));
                        }
                        continue;
                    }
                    if (!allowed.Contains(entry.Extension)) continue;
                    var info = (FileInfo)entry;
                    string type = info.Extension.TrimStart('.').ToUpperInvariant();
                    if (type == "JPEG" || type == "JFIF") type = "JPG";
                    if (type == "TIFF") type = "TIF";
                    string kind = SneakPeakFile.KindOf(type);
                    files.Add(new SneakPeakFile
                    {
                        Name = info.Name, FullName = info.FullName, Folder = info.DirectoryName,
                        Type = type, Kind = kind, Badge = kind == "Photo" ? "" : type,
                        Length = info.Length, Modified = info.LastWriteTime
                    });
                    if (top == null) rootCount++;
                    else { int value; counts.TryGetValue(top, out value); counts[top] = value + 1; }
                }
            }
            catch (UnauthorizedAccessException) { errors++; }
            catch (IOException) { errors++; }
            catch (System.Security.SecurityException) { errors++; }
        }
        files.Sort((a, b) => StrCmpLogicalW(a.FullName, b.FullName));

        if (rootName == null) rootName = rootInfo.FullName.TrimEnd('\\');
        var folders = new List<SneakFolder>();
        folders.Add(new SneakFolder { Label = "All files", Path = null, Count = files.Count, Glyph = "\uE8B9" });
        if (counts.Count > 0 && rootCount > 0)
            folders.Add(new SneakFolder { Label = "This folder", Path = rootName, RootOnly = true, Count = rootCount, Glyph = "\uE8B7" });
        foreach (var name in counts.Keys.OrderBy(k => k, Comparer<string>.Create(Natural)))
            folders.Add(new SneakFolder { Label = name, Path = topPaths[name], Count = counts[name], Glyph = "\uE8B7" });
        return new SneakScanResult { Root = rootName, Files = files, Folders = folders, Errors = errors };
    }
}

public static class SneakFilter
{
    private static bool Matches(SneakPeakFile file, string[] tokens, string folderPrefix, string rootFolder)
    {
        if (rootFolder != null)
        {
            if (!string.Equals(file.Folder, rootFolder, StringComparison.OrdinalIgnoreCase)) return false;
        }
        else if (folderPrefix != null && !file.FullName.StartsWith(folderPrefix, StringComparison.OrdinalIgnoreCase)) return false;
        foreach (var token in tokens)
            if (file.Name.IndexOf(token, StringComparison.OrdinalIgnoreCase) < 0) return false;
        return true;
    }

    private static string[] Tokens(string query)
    {
        return (query ?? "").Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
    }

    public static List<SneakPeakFile> Apply(IList<SneakPeakFile> all, string query, string kind, string folder, bool rootOnly, string sort)
    {
        var result = new List<SneakPeakFile>();
        if (all == null) return result;
        var tokens = Tokens(query);
        if (string.IsNullOrEmpty(folder)) { folder = null; rootOnly = false; }
        string prefix = folder == null ? null : folder.TrimEnd('\\') + "\\";
        string rootFolder = rootOnly ? folder.TrimEnd('\\') : null;
        bool anyKind = string.IsNullOrEmpty(kind) || kind == "All";
        foreach (var file in all)
            if ((anyKind || file.Kind == kind) && Matches(file, tokens, prefix, rootFolder)) result.Add(file);
        IEnumerable<SneakPeakFile> ordered = null;
        switch (sort)
        {
            case "Newest first": ordered = result.OrderByDescending(f => f.Modified); break;
            case "Oldest first": ordered = result.OrderBy(f => f.Modified); break;
            case "Largest first": ordered = result.OrderByDescending(f => f.Length); break;
            case "Type": ordered = result.OrderBy(f => f.Kind).ThenBy(f => f.Type); break;
        }
        return ordered == null ? result : ordered.ToList();
    }

    public static int[] CountKinds(IList<SneakPeakFile> all, string query, string folder, bool rootOnly)
    {
        var counts = new int[5];
        if (all == null) return counts;
        var tokens = Tokens(query);
        if (string.IsNullOrEmpty(folder)) { folder = null; rootOnly = false; }
        string prefix = folder == null ? null : folder.TrimEnd('\\') + "\\";
        string rootFolder = rootOnly ? folder.TrimEnd('\\') : null;
        foreach (var file in all)
        {
            if (!Matches(file, tokens, prefix, rootFolder)) continue;
            counts[0]++;
            switch (file.Kind)
            {
                case "Photo": counts[1]++; break;
                case "Photoshop": counts[2]++; break;
                case "PDF": counts[3]++; break;
                case "Illustrator": counts[4]++; break;
            }
        }
        return counts;
    }
}

public sealed class SneakImage
{
    public BitmapSource Bitmap;
    public int NativeWidth;
    public int NativeHeight;
    public int PageCount;
    public int Page;
    public bool IsFull;
    public string Note;
    public string Error;
    public string Path;
    public long Id;
}

public static class SneakImaging
{
    private static double Scale(double width, double height, double boxWidth, double boxHeight, bool fill)
    {
        double sx = boxWidth / width, sy = boxHeight / height;
        return fill ? Math.Max(sx, sy) : Math.Min(sx, sy);
    }

    private static FileStream Open(string path)
    {
        return new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 16);
    }

    public static string Describe(Exception error, string type)
    {
        while (error is AggregateException && error.InnerException != null) error = error.InnerException;
        while (error is System.Reflection.TargetInvocationException && error.InnerException != null) error = error.InnerException;
        if (error is NotSupportedException || error is FileFormatException ||
            (error is COMException && (uint)((COMException)error).ErrorCode == 0x88982F50))
        {
            if (type == "HEIC" || type == "HEIF" || type == "AVIF")
                return "Windows needs the HEIF and AV1 image extensions from the Microsoft Store to open " + type + " files.";
            if (type == "WEBP") return "Windows needs the WebP image extension from the Microsoft Store to open WebP files.";
            return "Windows could not decode this " + type + " file.";
        }
        if (error is FileNotFoundException || error is DirectoryNotFoundException) return "This file was moved or deleted.";
        if ((type == "PDF" || type == "AI") && !(error is InvalidDataException) && !(error is UnauthorizedAccessException))
            return "Windows could not open this " + type + " file. It may be damaged or password protected.";
        if (error is UnauthorizedAccessException) return "Windows did not allow Sneak Peak to read this file.";
        return error.Message;
    }

    // boxWidth/boxHeight are device pixels. 0 means full resolution.
    public static SneakImage Load(string path, string type, int boxWidth, int boxHeight, bool fill, int page)
    {
        switch (type)
        {
            case "PSD": case "PSB": return LoadPhotoshop(path, boxWidth, boxHeight, fill);
            case "PDF": case "AI": return LoadPdf(path, type, boxWidth, boxHeight, fill, page);
            default: return LoadPhoto(path, boxWidth, boxHeight, fill);
        }
    }

    private static int Orientation(BitmapFrame frame)
    {
        try
        {
            var metadata = frame.Metadata as BitmapMetadata;
            if (metadata == null) return 1;
            object value = metadata.GetQuery("System.Photo.Orientation");
            if (value is ushort) return (ushort)value;
        }
        catch { }
        return 1;
    }

    private static BitmapSource Orient(BitmapSource source, int orientation)
    {
        if (orientation <= 1 || orientation > 8) return source;
        var group = new TransformGroup();
        if (orientation == 2 || orientation == 4 || orientation == 5 || orientation == 7) group.Children.Add(new ScaleTransform(-1, 1));
        int angle = 0;
        switch (orientation) { case 3: case 4: angle = 180; break; case 5: case 6: angle = 90; break; case 7: case 8: angle = 270; break; }
        if (orientation == 4) { group.Children.Clear(); group.Children.Add(new ScaleTransform(1, -1)); angle = 0; }
        if (angle != 0) group.Children.Add(new RotateTransform(angle));
        var result = new TransformedBitmap(source, group);
        result.Freeze();
        return result;
    }

    private static SneakImage LoadPhoto(string path, int boxWidth, int boxHeight, bool fill)
    {
        using (var stream = Open(path))
        {
            var decoder = BitmapDecoder.Create(stream, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
            var frame = decoder.Frames[0];
            int width = frame.PixelWidth, height = frame.PixelHeight;
            int orientation = Orientation(frame);
            bool swap = orientation >= 5 && orientation <= 8;
            int shownWidth = swap ? height : width, shownHeight = swap ? width : height;
            stream.Position = 0;
            var bitmap = new BitmapImage();
            bitmap.BeginInit();
            bitmap.CacheOption = BitmapCacheOption.OnLoad;
            bitmap.StreamSource = stream;
            bool full = true;
            if (boxWidth > 0 && boxHeight > 0)
            {
                double scale = Scale(shownWidth, shownHeight, boxWidth, boxHeight, fill);
                if (scale < 1)
                {
                    full = false;
                    if (swap) bitmap.DecodePixelHeight = Math.Max(1, (int)Math.Round(height * scale));
                    else bitmap.DecodePixelWidth = Math.Max(1, (int)Math.Round(width * scale));
                }
            }
            bitmap.EndInit();
            bitmap.Freeze();
            return new SneakImage
            {
                Bitmap = Orient(bitmap, orientation), NativeWidth = shownWidth, NativeHeight = shownHeight,
                IsFull = full
            };
        }
    }

    public static byte[] ReadPhotoshopThumbnail(string path)
    {
        using (var stream = Open(path))
        using (var reader = new BinaryReader(stream))
        {
            if (Read32(reader) != 0x38425053) return null;
            stream.Position = 26;
            uint colorLength = Read32(reader);
            stream.Seek(colorLength, SeekOrigin.Current);
            uint resourceLength = Read32(reader);
            long end = stream.Position + resourceLength;
            if (end > stream.Length) return null;
            while (stream.Position + 12 <= end)
            {
                if (Read32(reader) != 0x3842494D) return null;
                int id = Read16(reader);
                int nameLength = reader.ReadByte() + 1;
                stream.Seek(nameLength - 1 + (nameLength & 1), SeekOrigin.Current);
                uint size = Read32(reader);
                long next = stream.Position + size + (size & 1);
                if (next > end) return null;
                if (id == 1036 && size >= 28 && Read32(reader) == 1)
                {
                    stream.Seek(16, SeekOrigin.Current);
                    uint jpegSize = Read32(reader);
                    stream.Seek(4, SeekOrigin.Current);
                    if (jpegSize > size - 28 || jpegSize > 16 * 1024 * 1024) return null;
                    return reader.ReadBytes((int)jpegSize);
                }
                stream.Position = next;
            }
            return null;
        }
    }

    private static int Read16(BinaryReader reader) { return (reader.ReadByte() << 8) | reader.ReadByte(); }
    private static uint Read32(BinaryReader reader) { return ((uint)Read16(reader) << 16) | (uint)Read16(reader); }

    private static int[] PhotoshopSize(string path)
    {
        using (var stream = Open(path))
        using (var reader = new BinaryReader(stream))
        {
            stream.Position = 14;
            int height = (int)Read32(reader);
            int width = (int)Read32(reader);
            return new[] { width, height };
        }
    }

    private static byte[] Downscale(byte[] source, int width, int height, int targetWidth, int targetHeight)
    {
        var target = new byte[targetWidth * targetHeight * 3];
        for (int y = 0; y < targetHeight; y++)
        {
            int y0 = (int)((long)y * height / targetHeight);
            int y1 = Math.Max(y0 + 1, (int)((long)(y + 1) * height / targetHeight));
            for (int x = 0; x < targetWidth; x++)
            {
                int x0 = (int)((long)x * width / targetWidth);
                int x1 = Math.Max(x0 + 1, (int)((long)(x + 1) * width / targetWidth));
                long r = 0, g = 0, b = 0, n = 0;
                for (int sy = y0; sy < y1; sy++)
                {
                    int row = sy * width * 3;
                    for (int sx = x0; sx < x1; sx++)
                    {
                        int p = row + sx * 3;
                        r += source[p]; g += source[p + 1]; b += source[p + 2]; n++;
                    }
                }
                int d = (y * targetWidth + x) * 3;
                target[d] = (byte)(r / n); target[d + 1] = (byte)(g / n); target[d + 2] = (byte)(b / n);
            }
        }
        return target;
    }

    private static BitmapSource Composite(string path, int boxWidth, int boxHeight, bool fill, out bool full)
    {
        int width, height;
        byte[] pixels = PsdComposite.Read(path, out width, out height);
        full = true;
        if (boxWidth > 0 && boxHeight > 0)
        {
            double scale = Scale(width, height, boxWidth, boxHeight, fill);
            if (scale < 1)
            {
                int targetWidth = Math.Max(1, (int)Math.Round(width * scale));
                int targetHeight = Math.Max(1, (int)Math.Round(height * scale));
                pixels = Downscale(pixels, width, height, targetWidth, targetHeight);
                width = targetWidth; height = targetHeight; full = false;
            }
        }
        var bitmap = BitmapSource.Create(width, height, 96, 96, PixelFormats.Rgb24, null, pixels, width * 3);
        bitmap.Freeze();
        return bitmap;
    }

    private static BitmapSource Jpeg(byte[] bytes)
    {
        var bitmap = new BitmapImage();
        bitmap.BeginInit();
        bitmap.CacheOption = BitmapCacheOption.OnLoad;
        bitmap.StreamSource = new MemoryStream(bytes);
        bitmap.EndInit();
        bitmap.Freeze();
        return bitmap;
    }

    private static SneakImage LoadPhotoshop(string path, int boxWidth, int boxHeight, bool fill)
    {
        int[] size = PhotoshopSize(path);
        var result = new SneakImage { NativeWidth = size[0], NativeHeight = size[1] };
        byte[] embedded = null;
        bool thumbnailMode = fill && boxWidth > 0;
        if (thumbnailMode)
        {
            embedded = ReadPhotoshopThumbnail(path);
            if (embedded != null)
            {
                var small = Jpeg(embedded);
                if (Math.Max(small.PixelWidth, small.PixelHeight) * 2 >= Math.Max(boxWidth, boxHeight) ||
                    new FileInfo(path).Length > 400L * 1024 * 1024)
                {
                    result.Bitmap = small;
                    return result;
                }
            }
        }
        string compositeError = null;
        try
        {
            bool full;
            result.Bitmap = Composite(path, boxWidth, boxHeight, fill, out full);
            result.IsFull = full;
            return result;
        }
        catch (Exception error) { compositeError = error.Message; }
        if (embedded == null) embedded = ReadPhotoshopThumbnail(path);
        if (embedded == null)
            throw new InvalidDataException("This Photoshop file has no flattened image or embedded preview Sneak Peak can read. Save it with Maximize Compatibility turned on.");
        result.Bitmap = Jpeg(embedded);
        result.Note = "Embedded preview";
        return result;
    }

    // The WinRT adapters are bound by reflection, like PdfThumbnail.cs in the Explorer provider,
    // because csc cannot match the split .winmd files against System.Runtime.WindowsRuntime.
    private static readonly System.Reflection.MethodInfo[] TaskAdapters =
        typeof(WindowsRuntimeSystemExtensions).GetMethods().Where(m => m.Name == "AsTask" && m.GetParameters().Length == 1).ToArray();
    private static readonly System.Reflection.MethodInfo AdaptOperation =
        TaskAdapters.Single(m => m.IsGenericMethodDefinition && m.GetParameters()[0].ParameterType.Name == "IAsyncOperation`1");
    private static readonly System.Reflection.MethodInfo AdaptAction =
        TaskAdapters.Single(m => m.GetParameters()[0].ParameterType.Name == "IAsyncAction");
    private static readonly System.Reflection.MethodInfo AdaptInput =
        typeof(WindowsRuntimeStreamExtensions).GetMethod("AsRandomAccessStream");
    private static readonly System.Reflection.MethodInfo AdaptOutput =
        typeof(WindowsRuntimeStreamExtensions).GetMethods().First(m => m.Name == "AsStreamForRead" && m.GetParameters().Length == 1);

    private static SneakImage LoadPdf(string path, string type, int boxWidth, int boxHeight, bool fill, int page)
    {
        using (var stream = Open(path))
        {
            var signature = new byte[5];
            int read = stream.Read(signature, 0, 5);
            if (read < 4 || signature[0] != '%' || signature[1] != 'P' || signature[2] != 'D' || signature[3] != 'F')
            {
                if (type == "AI") throw new InvalidDataException("This Illustrator file was saved without PDF compatibility, so there is no preview inside it. Re-save it in Illustrator with Create PDF Compatible File turned on.");
                throw new InvalidDataException("This file is not a readable PDF.");
            }
            stream.Position = 0;
            var input = (IRandomAccessStream)AdaptInput.Invoke(null, new object[] { stream });
            var document = ((Task<PdfDocument>)AdaptOperation.MakeGenericMethod(typeof(PdfDocument))
                .Invoke(null, new object[] { PdfDocument.LoadFromStreamAsync(input) })).GetAwaiter().GetResult();
            int count = (int)document.PageCount;
            if (count == 0) throw new InvalidDataException("This PDF has no pages.");
            page = Math.Max(0, Math.Min(page, count - 1));
            using (var pdfPage = document.GetPage((uint)page))
            using (var output = new InMemoryRandomAccessStream())
            {
                double width = Math.Max(1, pdfPage.Size.Width), height = Math.Max(1, pdfPage.Size.Height);
                double scale;
                if (boxWidth > 0 && boxHeight > 0) scale = Scale(width, height, boxWidth, boxHeight, fill);
                else scale = Math.Min(2.0, 8000.0 / Math.Max(width, height));
                var options = new PdfPageRenderOptions();
                options.DestinationWidth = (uint)Math.Max(1, Math.Round(width * scale));
                options.DestinationHeight = (uint)Math.Max(1, Math.Round(height * scale));
                ((Task)AdaptAction.Invoke(null, new object[] { pdfPage.RenderToStreamAsync(output, options) })).GetAwaiter().GetResult();
                output.Seek(0);
                var copy = new MemoryStream();
                using (var rendered = (Stream)AdaptOutput.Invoke(null, new object[] { output })) rendered.CopyTo(copy);
                copy.Position = 0;
                var bitmap = new BitmapImage();
                bitmap.BeginInit();
                bitmap.CacheOption = BitmapCacheOption.OnLoad;
                bitmap.StreamSource = copy;
                bitmap.EndInit();
                bitmap.Freeze();
                return new SneakImage
                {
                    Bitmap = bitmap, PageCount = count, Page = page, IsFull = boxWidth <= 0,
                    NativeWidth = (int)Math.Round(width * 2), NativeHeight = (int)Math.Round(height * 2)
                };
            }
        }
    }
}

// Loads thumbnails on background threads, visible tiles first, and keeps memory bounded.
public sealed class SneakThumbnailer : IDisposable
{
    private readonly Dispatcher dispatcher;
    private readonly object gate = new object();
    private readonly List<SneakPeakFile> pending = new List<SneakPeakFile>();
    private readonly HashSet<SneakPeakFile> wanted = new HashSet<SneakPeakFile>();
    private readonly HashSet<SneakPeakFile> busy = new HashSet<SneakPeakFile>();
    private readonly HashSet<SneakPeakFile> failed = new HashSet<SneakPeakFile>();
    private readonly LinkedList<SneakPeakFile> loaded = new LinkedList<SneakPeakFile>();
    private readonly Dictionary<SneakPeakFile, LinkedListNode<SneakPeakFile>> nodes = new Dictionary<SneakPeakFile, LinkedListNode<SneakPeakFile>>();
    private readonly List<Thread> threads = new List<Thread>();
    private int cursor;
    private int generation;
    private volatile bool disposed;

    public int Capacity { get; set; }
    public int BoxWidth { get; set; }
    public int BoxHeight { get; set; }
    public int LoadedCount { get { return loaded.Count; } }
    public int FailedCount { get { lock (gate) return failed.Count; } }
    public int PendingCount { get { lock (gate) return Math.Max(0, pending.Count - cursor) + busy.Count; } }
    public event EventHandler Ready;

    public SneakThumbnailer(Dispatcher dispatcher, int workers)
    {
        this.dispatcher = dispatcher;
        Capacity = 900; BoxWidth = 320; BoxHeight = 232;
        for (int i = 0; i < Math.Max(1, workers); i++)
        {
            var thread = new Thread(Work) { IsBackground = true, Name = "Sneak Peak thumbnails " + i, Priority = ThreadPriority.BelowNormal };
            thread.SetApartmentState(ApartmentState.MTA);
            thread.Start();
            threads.Add(thread);
        }
    }

    // Called on the UI thread with the current list and the visible index range.
    public void Request(IList<SneakPeakFile> items, int first, int last, int ahead)
    {
        lock (gate)
        {
            pending.Clear();
            cursor = 0;
            wanted.Clear();
            generation++;
            if (items != null && items.Count > 0)
            {
                int count = items.Count;
                first = Math.Max(0, Math.Min(first, count - 1));
                last = Math.Max(first, Math.Min(last, count - 1));
                for (int i = first; i <= last; i++) Want(items[i]);
                for (int i = last + 1; i <= Math.Min(count - 1, last + ahead); i++) Want(items[i]);
                for (int i = first - 1; i >= Math.Max(0, first - ahead / 2); i--) Want(items[i]);
            }
            Monitor.PulseAll(gate);
        }
        Trim();
    }

    private void Want(SneakPeakFile file)
    {
        wanted.Add(file);
        if (file.Thumbnail == null && !failed.Contains(file) && !busy.Contains(file)) pending.Add(file);
    }

    public void Prefer(SneakPeakFile file)
    {
        if (file == null) return;
        lock (gate)
        {
            wanted.Add(file);
            if (file.Thumbnail == null && !failed.Contains(file) && !busy.Contains(file))
            {
                pending.Insert(cursor, file);
                Monitor.PulseAll(gate);
            }
        }
    }

    private void Work()
    {
        while (!disposed)
        {
            SneakPeakFile file;
            int width, height;
            lock (gate)
            {
                while (!disposed && cursor >= pending.Count) Monitor.Wait(gate);
                if (disposed) return;
                file = pending[cursor++];
                if (busy.Contains(file)) continue;
                busy.Add(file);
                width = BoxWidth; height = BoxHeight;
            }
            BitmapSource bitmap = null;
            try { bitmap = SneakImaging.Load(file.FullName, file.Type, width, height, true, 0).Bitmap; }
            catch { }
            var done = file;
            var image = bitmap;
            dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() => Complete(done, image)));
        }
    }

    private void Complete(SneakPeakFile file, BitmapSource bitmap)
    {
        lock (gate)
        {
            busy.Remove(file);
            if (bitmap == null) { failed.Add(file); return; }
        }
        file.Thumbnail = bitmap;
        LinkedListNode<SneakPeakFile> node;
        if (nodes.TryGetValue(file, out node)) loaded.Remove(node);
        nodes[file] = loaded.AddLast(file);
        Trim();
        var handler = Ready;
        if (handler != null) handler(file, EventArgs.Empty);
    }

    private void Trim()
    {
        if (loaded.Count <= Capacity) return;
        lock (gate)
        {
            var node = loaded.First;
            while (node != null && loaded.Count > Capacity)
            {
                var next = node.Next;
                if (!wanted.Contains(node.Value))
                {
                    node.Value.Thumbnail = null;
                    nodes.Remove(node.Value);
                    loaded.Remove(node);
                }
                node = next;
            }
        }
    }

    public void Clear()
    {
        lock (gate)
        {
            pending.Clear(); cursor = 0; wanted.Clear(); failed.Clear(); generation++;
            foreach (var file in loaded) file.Thumbnail = null;
            loaded.Clear(); nodes.Clear();
        }
    }

    public void Dispose()
    {
        disposed = true;
        lock (gate) Monitor.PulseAll(gate);
    }
}

// Loads one full preview at a time. Newer requests replace queued ones.
public sealed class SneakPreviewLoader
{
    private readonly Dispatcher dispatcher;
    private readonly object gate = new object();
    private long latest;
    private Tuple<long, string, string, int, int, int> next;
    private bool running;
    public event EventHandler Completed;

    public SneakPreviewLoader(Dispatcher dispatcher) { this.dispatcher = dispatcher; }

    public long Request(SneakPeakFile file, int boxWidth, int boxHeight, int page)
    {
        long id = Interlocked.Increment(ref latest);
        lock (gate)
        {
            next = Tuple.Create(id, file.FullName, file.Type, boxWidth, boxHeight, page);
            if (running) return id;
            running = true;
        }
        Task.Run(() => Run());
        return id;
    }

    public void Cancel() { Interlocked.Increment(ref latest); lock (gate) next = null; }

    public SneakImage LoadNow(SneakPeakFile file, int boxWidth, int boxHeight, int page)
    {
        try { return SneakImaging.Load(file.FullName, file.Type, boxWidth, boxHeight, false, page); }
        catch (Exception error) { return new SneakImage { Error = SneakImaging.Describe(error, file.Type) }; }
    }

    private void Run()
    {
        while (true)
        {
            Tuple<long, string, string, int, int, int> job;
            lock (gate)
            {
                job = next;
                next = null;
                if (job == null) { running = false; return; }
            }
            if (job.Item1 != Interlocked.Read(ref latest)) continue;
            SneakImage result;
            try { result = SneakImaging.Load(job.Item2, job.Item3, job.Item4, job.Item5, false, job.Item6); }
            catch (Exception error) { result = new SneakImage { Error = SneakImaging.Describe(error, job.Item3) }; }
            result.Id = job.Item1;
            result.Path = job.Item2;
            result.Page = Math.Max(result.Page, 0);
            if (result.Error == null && job.Item4 <= 0) result.IsFull = true;
            var finished = result;
            dispatcher.BeginInvoke(DispatcherPriority.Normal, new Action(() =>
            {
                if (finished.Id != Interlocked.Read(ref latest)) return;
                var handler = Completed;
                if (handler != null) handler(finished, EventArgs.Empty);
            }));
        }
    }
}

// A virtualizing grid: only the rows on screen (plus one above and below) get containers.
public class SneakTilePanel : VirtualizingPanel, IScrollInfo
{
    public static readonly DependencyProperty ItemWidthProperty = DependencyProperty.Register("ItemWidth", typeof(double), typeof(SneakTilePanel),
        new FrameworkPropertyMetadata(190.0, FrameworkPropertyMetadataOptions.AffectsMeasure));
    public static readonly DependencyProperty HeightRatioProperty = DependencyProperty.Register("HeightRatio", typeof(double), typeof(SneakTilePanel),
        new FrameworkPropertyMetadata(0.72, FrameworkPropertyMetadataOptions.AffectsMeasure));
    public static readonly DependencyProperty ExtraHeightProperty = DependencyProperty.Register("ExtraHeight", typeof(double), typeof(SneakTilePanel),
        new FrameworkPropertyMetadata(30.0, FrameworkPropertyMetadataOptions.AffectsMeasure));

    public double ItemWidth { get { return (double)GetValue(ItemWidthProperty); } set { SetValue(ItemWidthProperty, value); } }
    public double HeightRatio { get { return (double)GetValue(HeightRatioProperty); } set { SetValue(HeightRatioProperty, value); } }
    public double ExtraHeight { get { return (double)GetValue(ExtraHeightProperty); } set { SetValue(ExtraHeightProperty, value); } }

    private int columns = 1;
    private double cellWidth = 1, cellHeight = 1, inset;
    private Size extent, viewport;
    private Point offset;
    private int first = -1, last = -1;
    private bool rangeQueued;

    public int Columns { get { return columns; } }
    public int FirstVisible { get { return first; } }
    public int LastVisible { get { return last; } }
    public int RowsPerPage { get { return Math.Max(1, (int)Math.Floor(viewport.Height / Math.Max(1, cellHeight))); } }
    public event EventHandler RangeChanged;

    private int ItemCount()
    {
        var owner = ItemsControl.GetItemsOwner(this);
        return owner == null ? 0 : owner.Items.Count;
    }

    protected override Size MeasureOverride(Size available)
    {
        var children = InternalChildren;
        var generator = ItemContainerGenerator;
        int count = ItemCount();
        double width = double.IsInfinity(available.Width) ? ItemWidth : available.Width;
        double height = double.IsInfinity(available.Height) ? 600 : available.Height;
        columns = Math.Max(1, (int)Math.Floor(width / Math.Max(40, ItemWidth)));
        cellWidth = Math.Max(1, Math.Floor(width / columns));
        inset = Math.Max(0, Math.Floor((width - cellWidth * columns) / 2));
        cellHeight = Math.Max(16, Math.Round(cellWidth * HeightRatio + ExtraHeight));
        int rows = (count + columns - 1) / columns;
        UpdateScroll(new Size(width, height), new Size(width, rows * cellHeight));

        int newFirst = -1, newLast = -1;
        if (count > 0)
        {
            int firstRow = (int)Math.Floor(offset.Y / cellHeight);
            int lastRow = Math.Max(firstRow, (int)Math.Ceiling((offset.Y + viewport.Height) / cellHeight) - 1);
            newFirst = Math.Min(count - 1, firstRow * columns);
            newLast = Math.Min(count - 1, (lastRow + 1) * columns - 1);
            int realizeFirst = Math.Max(0, newFirst - columns);
            int realizeLast = Math.Min(count - 1, newLast + columns);
            GeneratorPosition start = generator.GeneratorPositionFromIndex(realizeFirst);
            int childIndex = start.Offset == 0 ? start.Index : start.Index + 1;
            using (generator.StartAt(start, GeneratorDirection.Forward, true))
            {
                for (int i = realizeFirst; i <= realizeLast; i++, childIndex++)
                {
                    bool isNew;
                    var child = generator.GenerateNext(out isNew) as UIElement;
                    if (child == null) break;
                    if (isNew)
                    {
                        if (childIndex >= children.Count) AddInternalChild(child);
                        else InsertInternalChild(childIndex, child);
                        generator.PrepareItemContainer(child);
                    }
                    child.Measure(new Size(cellWidth, cellHeight));
                }
            }
            CleanUp(realizeFirst, realizeLast);
        }
        else if (children.Count > 0)
        {
            CleanUp(0, -1);
        }

        if (newFirst != first || newLast != last)
        {
            first = newFirst; last = newLast;
            if (!rangeQueued)
            {
                rangeQueued = true;
                Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() =>
                {
                    rangeQueued = false;
                    var handler = RangeChanged;
                    if (handler != null) handler(this, EventArgs.Empty);
                }));
            }
        }
        return new Size(width, height);
    }

    private void CleanUp(int minimum, int maximum)
    {
        var children = InternalChildren;
        var generator = ItemContainerGenerator;
        for (int i = children.Count - 1; i >= 0; i--)
        {
            var position = new GeneratorPosition(i, 0);
            int index = generator.IndexFromGeneratorPosition(position);
            if (index < minimum || index > maximum)
            {
                generator.Remove(position, 1);
                RemoveInternalChildRange(i, 1);
            }
        }
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        var generator = ItemContainerGenerator;
        for (int i = 0; i < InternalChildren.Count; i++)
        {
            var child = InternalChildren[i];
            int index = generator.IndexFromGeneratorPosition(new GeneratorPosition(i, 0));
            if (index < 0) continue;
            int row = index / columns, column = index % columns;
            child.Arrange(new Rect(inset + column * cellWidth, row * cellHeight - offset.Y, cellWidth, cellHeight));
        }
        return finalSize;
    }

    protected override void OnItemsChanged(object sender, ItemsChangedEventArgs args)
    {
        switch (args.Action)
        {
            case NotifyCollectionChangedAction.Remove:
            case NotifyCollectionChangedAction.Replace:
            case NotifyCollectionChangedAction.Move:
                RemoveInternalChildRange(args.Position.Index, args.ItemUICount);
                break;
        }
        base.OnItemsChanged(sender, args);
    }

    protected override void BringIndexIntoView(int index) { EnsureVisible(index); }

    public void EnsureVisible(int index)
    {
        if (index < 0) return;
        double top = (index / columns) * cellHeight;
        if (top < offset.Y) SetVerticalOffset(top);
        else if (top + cellHeight > offset.Y + viewport.Height) SetVerticalOffset(top + cellHeight - viewport.Height);
    }

    private void UpdateScroll(Size newViewport, Size newExtent)
    {
        bool changed = newViewport != viewport || newExtent != extent;
        viewport = newViewport;
        extent = newExtent;
        double maximum = Math.Max(0, extent.Height - viewport.Height);
        if (offset.Y > maximum) { offset.Y = maximum; changed = true; }
        if (changed && ScrollOwner != null) ScrollOwner.InvalidateScrollInfo();
    }

    public bool CanHorizontallyScroll { get; set; }
    public bool CanVerticallyScroll { get; set; }
    public double ExtentWidth { get { return extent.Width; } }
    public double ExtentHeight { get { return extent.Height; } }
    public double ViewportWidth { get { return viewport.Width; } }
    public double ViewportHeight { get { return viewport.Height; } }
    public double HorizontalOffset { get { return 0; } }
    public double VerticalOffset { get { return offset.Y; } }
    public ScrollViewer ScrollOwner { get; set; }
    public void LineUp() { SetVerticalOffset(offset.Y - 48); }
    public void LineDown() { SetVerticalOffset(offset.Y + 48); }
    public void LineLeft() { }
    public void LineRight() { }
    public void PageUp() { SetVerticalOffset(offset.Y - viewport.Height); }
    public void PageDown() { SetVerticalOffset(offset.Y + viewport.Height); }
    public void PageLeft() { }
    public void PageRight() { }
    public void MouseWheelUp() { SetVerticalOffset(offset.Y - Math.Max(60, cellHeight * 0.6)); }
    public void MouseWheelDown() { SetVerticalOffset(offset.Y + Math.Max(60, cellHeight * 0.6)); }
    public void MouseWheelLeft() { }
    public void MouseWheelRight() { }
    public void SetHorizontalOffset(double value) { }
    public void SetVerticalOffset(double value)
    {
        double maximum = Math.Max(0, extent.Height - viewport.Height);
        if (double.IsNaN(value)) value = 0;
        value = Math.Max(0, Math.Min(value, maximum));
        if (value == offset.Y) return;
        offset.Y = value;
        if (ScrollOwner != null) ScrollOwner.InvalidateScrollInfo();
        InvalidateMeasure();
    }
    public Rect MakeVisible(Visual visual, Rect rectangle)
    {
        var generator = ItemContainerGenerator;
        for (int i = 0; i < InternalChildren.Count; i++)
        {
            var child = InternalChildren[i];
            if (child == visual || child.IsAncestorOf(visual))
            {
                EnsureVisible(generator.IndexFromGeneratorPosition(new GeneratorPosition(i, 0)));
                break;
            }
        }
        return rectangle;
    }
}

public static class SneakUi
{
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

    public static void StyleWindow(IntPtr hwnd)
    {
        int on = 1, round = 2, dark = 0x00120F0D;
        try { DwmSetWindowAttribute(hwnd, 20, ref on, 4); } catch { }
        try { DwmSetWindowAttribute(hwnd, 33, ref round, 4); } catch { }
        try { DwmSetWindowAttribute(hwnd, 35, ref dark, 4); } catch { }
    }

    public static void WhenDone(Task task, Dispatcher dispatcher, Action<object> callback)
    {
        task.ContinueWith(t => dispatcher.BeginInvoke(DispatcherPriority.Normal, callback, t));
    }

    public static T FindChild<T>(DependencyObject root) where T : DependencyObject
    {
        if (root == null) return null;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            var match = child as T ?? FindChild<T>(child);
            if (match != null) return match;
        }
        return null;
    }

    public static SneakTilePanel FindPanel(DependencyObject root) { return FindChild<SneakTilePanel>(root); }
    public static ScrollViewer FindScroll(DependencyObject root) { return FindChild<ScrollViewer>(root); }

    public static string Size(long bytes)
    {
        if (bytes < 1024) return bytes + " B";
        string[] units = { "KB", "MB", "GB", "TB" };
        double value = bytes;
        int unit = -1;
        do { value /= 1024; unit++; } while (value >= 1024 && unit < units.Length - 1);
        return value.ToString(value >= 100 ? "0" : "0.0") + " " + units[unit];
    }
}
'@

$psdSource = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PsdComposite.cs'))
$psdSource = [Text.RegularExpressions.Regex]::Replace($psdSource, '(?m)^\s*using\s+[\w\.]+\s*;\s*$', '')
$fullSource = $engineSource + "`n" + $psdSource
$frameworkDirectory = [Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()
$winMetadata = Join-Path $env:WINDIR 'System32\WinMetadata'
$references = @(
    [Windows.Window].Assembly.Location, [Windows.Media.Visual].Assembly.Location,
    [Windows.DependencyObject].Assembly.Location, [System.Xaml.XamlReader].Assembly.Location,
    (Join-Path $frameworkDirectory 'System.Runtime.dll'),
    (Join-Path $frameworkDirectory 'System.Runtime.WindowsRuntime.dll'),
    (Join-Path $frameworkDirectory 'System.Runtime.InteropServices.WindowsRuntime.dll'),
    (Join-Path $frameworkDirectory 'System.Core.dll'),
    (Join-Path $frameworkDirectory 'System.dll'),
    (Join-Path $winMetadata 'Windows.Foundation.winmd'),
    (Join-Path $winMetadata 'Windows.Data.winmd'),
    (Join-Path $winMetadata 'Windows.Storage.winmd')
)
$sha = [Security.Cryptography.SHA256]::Create()
$engineHash = -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($fullSource))[0..7] | ForEach-Object { $_.ToString('x2') })
$sha.Dispose()
$engineFolder = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Sneak Peak\engine'
$enginePath = Join-Path $engineFolder "SneakPeakEngine-$engineHash.dll"
if (-not ('SneakTilePanel' -as [type])) {
    $loadedEngine = $false
    if ([IO.File]::Exists($enginePath)) {
        try { $null = [Reflection.Assembly]::LoadFrom($enginePath); $loadedEngine = $true }
        catch { Write-Verbose "Cached engine unusable: $_" }
    }
    if (-not $loadedEngine) {
        # Add-Type tries to load every reference, which fails for .winmd files, so call the compiler directly.
        $null = [IO.Directory]::CreateDirectory($engineFolder)
        Get-ChildItem -LiteralPath $engineFolder -Filter 'SneakPeakEngine-*' -ErrorAction SilentlyContinue |
            Where-Object Name -ne ([IO.Path]::GetFileName($enginePath)) |
            ForEach-Object { try { $_.Delete() } catch { } }
        $building = Join-Path $engineFolder "SneakPeakEngine-$engineHash.$PID.tmp"
        $compiler = [Microsoft.CSharp.CSharpCodeProvider]::new()
        try {
            $options = [CodeDom.Compiler.CompilerParameters]::new()
            $options.GenerateInMemory = $false
            $options.OutputAssembly = $building
            $options.CompilerOptions = '/optimize+'
            foreach ($reference in $references) { $null = $options.ReferencedAssemblies.Add($reference) }
            $compiled = $compiler.CompileAssemblyFromSource($options, $fullSource)
            $problems = @($compiled.Errors | Where-Object { -not $_.IsWarning })
            if ($problems.Count) { throw ('Sneak Peak could not build its engine: ' + (($problems | Select-Object -First 5 | ForEach-Object { "line $($_.Line): $($_.ErrorText)" }) -join '; ')) }
        } finally { $compiler.Dispose() }
        try { [IO.File]::Move($building, $enginePath) } catch { $enginePath = $building }
        $null = [Reflection.Assembly]::LoadFrom($enginePath)
    }
}
#endregion

#region Window and state
[xml]$layout = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'SneakPeakWindow.xaml'))
$window = [Windows.Markup.XamlReader]::Load([System.Xml.XmlNodeReader]::new($layout))
function UI([string]$Name) { $window.FindName($Name) }

$bullet = [string][char]0x2022
$times = [string][char]0x00D7
$files = UI 'Files'
$artwork = UI 'Artwork'
$ambient = UI 'AmbientArtwork'
$previewScroll = UI 'PreviewScroll'
$searchBox = UI 'Search'
$thumbSlider = UI 'ThumbnailSize'
$explorerSetup = Join-Path $PSScriptRoot 'Enable-SneakPeekThumbnails.ps1'
$dataFolder = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Sneak Peak'
$recentFile = Join-Path $dataFolder 'last-folder.txt'
$preferencesFile = Join-Path $dataFolder 'preferences.json'
$photoFormats = '.jpg', '.jpeg', '.jfif', '.png', '.bmp', '.gif', '.tif', '.tiff', '.webp', '.heic', '.heif', '.avif', '.jxr', '.wdp'
$designFormats = '.psd', '.psb', '.ai', '.pdf'
$extensions = [string[]]($designFormats + $photoFormats)
$startupKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$startupValue = 'Sneak Peak'
$projectUrl = 'https://github.com/amirmhmdart/sneak-peak'

$preferences = [ordered]@{
    Minimized = $false; OpenRecent = $true; Solid = $false; Subfolders = $true
    ThumbSize = 190; Sort = 'Name'; ShowInfo = $false
}
try {
    if ([IO.File]::Exists($preferencesFile)) {
        $saved = [IO.File]::ReadAllText($preferencesFile) | ConvertFrom-Json
        foreach ($key in @($preferences.Keys)) {
            $value = $saved.$key
            if ($null -eq $value) { continue }
            if ($preferences[$key] -is [bool] -and $value -is [bool]) { $preferences[$key] = $value }
            elseif ($preferences[$key] -is [int] -and ($value -is [int] -or $value -is [long] -or $value -is [double])) { $preferences[$key] = [int]$value }
            elseif ($preferences[$key] -is [string] -and $value -is [string]) { $preferences[$key] = $value }
        }
    }
} catch { Write-Verbose "Couldn't load preferences: $_" }

$mode = 'Gallery'
$activeFolder = $null
$allFiles = [Collections.Generic.List[SneakPeakFile]]::new()
$viewFiles = [Collections.Generic.List[SneakPeakFile]]::new()
$folderFilter = $null
$rootOnly = $false
$kindFilter = 'All'
$scanId = 0
$scanErrors = 0
$loadingFolders = $false
$pageIndex = 0
$pageCount = 0
$zoom = 0.0
$previewPath = $null
$previewImage = $null
$fullscreen = $false
$panel = $null
$pan = @{ Active = $false; Start = $null; H = 0.0; V = 0.0 }
$updateState = @{ Client = $null; Request = $null; Url = $null }
$glassBrush = $window.Resources['Glass']
$solidBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#F21B1E22')
$zoomSteps = 0.1, 0.25, 0.33, 0.5, 0.67, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0

$workerCount = [Math]::Max(2, [Math]::Min(4, [Environment]::ProcessorCount - 1))
$thumbs = [SneakThumbnailer]::new($window.Dispatcher, $workerCount)
$previewLoader = [SneakPreviewLoader]::new($window.Dispatcher)

$panelTemplate = [Windows.Controls.ItemsPanelTemplate]::new([Windows.FrameworkElementFactory]::new([SneakTilePanel]))
$files.ItemsPanel = $panelTemplate
$files.ItemsSource = $viewFiles

$searchTimer = [Windows.Threading.DispatcherTimer]::new()
$searchTimer.Interval = [TimeSpan]::FromMilliseconds(160)
$statusTimer = [Windows.Threading.DispatcherTimer]::new()
$statusTimer.Interval = [TimeSpan]::FromMilliseconds(400)

function Get-Dpi {
    $source = [Windows.PresentationSource]::FromVisual($window)
    if ($source -and $source.CompositionTarget) { return $source.CompositionTarget.TransformToDevice.M11 }
    1.0
}

function Start-Spin($Transform) {
    $animation = [Windows.Media.Animation.DoubleAnimation]::new(0, 360, [Windows.Duration]::new([TimeSpan]::FromSeconds(1.1)))
    $animation.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
    $Transform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $animation)
}
function Stop-Spin($Transform) { $Transform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $null) }
#endregion

#region Library
function Get-Panel {
    if (-not $script:panel) {
        $script:panel = [SneakUi]::FindPanel($files)
        if ($script:panel) { $script:panel.add_RangeChanged({ Request-Thumbnails }) }
    }
    $script:panel
}

function Set-PanelMode {
    $tiles = Get-Panel
    if (-not $tiles) { return }
    if ($mode -eq 'Studio') {
        $tiles.ItemWidth = 10000
        $tiles.HeightRatio = 0.74
        $tiles.ExtraHeight = 0
    } else {
        $tiles.ItemWidth = $thumbSlider.Value
        $tiles.HeightRatio = 0.72
        $tiles.ExtraHeight = 30
    }
}

function Update-ThumbnailBox {
    $dpi = Get-Dpi
    $edge = [Math]::Min(480, [Math]::Max(220, [int]([Math]::Max(190, $thumbSlider.Value) * $dpi * 1.05)))
    $thumbs.BoxWidth = $edge
    $thumbs.BoxHeight = [int]($edge * 0.72)
}

function Request-Thumbnails {
    $tiles = Get-Panel
    if (-not $viewFiles.Count) { $thumbs.Request($null, 0, 0, 0); return }
    if ($tiles -and $tiles.LastVisible -ge 0) {
        $ahead = [Math]::Max(24, $tiles.Columns * ($tiles.RowsPerPage + 1) * 2)
        $thumbs.Request($viewFiles, $tiles.FirstVisible, $tiles.LastVisible, $ahead)
    } else {
        $thumbs.Request($viewFiles, 0, [Math]::Min($viewFiles.Count - 1, 40), 80)
    }
    if ($files.SelectedItem) { $thumbs.Prefer($files.SelectedItem) }
    $statusTimer.Start()
}

function Update-Status {
    $left = if (-not $activeFolder) { '' }
    elseif ($viewFiles.Count -eq $allFiles.Count) { '{0:N0} files' -f $allFiles.Count }
    else { '{0:N0} of {1:N0} files' -f $viewFiles.Count, $allFiles.Count }
    (UI 'StatusLeft').Text = $left
    $pending = $thumbs.PendingCount
    $right = @()
    if ($pending) { $right += "Loading $pending thumbnails" }
    if ($mode -eq 'Studio' -and $previewImage -and $previewImage.NativeWidth) {
        $right += '{0} {1} {2}' -f $previewImage.NativeWidth, $times, $previewImage.NativeHeight
    }
    if ($scanErrors) { $right += "$scanErrors folders could not be read" }
    (UI 'StatusRight').Text = $right -join "   $bullet   "
    (UI 'CacheStatus').Text = '{0:N0} thumbnails in memory' -f $thumbs.LoadedCount
    if (-not $pending) { $statusTimer.Stop() }
}
$statusTimer.Add_Tick({ Update-Status })

function Update-EmptyState {
    $empty = UI 'EmptyState'
    $browse = UI 'BrowseEmpty'
    if ($viewFiles.Count) { $empty.Visibility = 'Collapsed'; return }
    $empty.Visibility = 'Visible'
    if (-not $activeFolder) {
        (UI 'EmptyGlyph').Text = [string][char]0xE8B7
        (UI 'EmptyTitle').Text = 'Drop a folder here'
        (UI 'EmptyText').Text = 'Photos, PSD, PSB, PDF and AI files'
        $browse.Visibility = 'Visible'
    } elseif ((UI 'ScanBanner').Visibility -eq 'Visible') {
        $empty.Visibility = 'Collapsed'
    } elseif ($allFiles.Count) {
        (UI 'EmptyGlyph').Text = [string][char]0xE721
        (UI 'EmptyTitle').Text = 'Nothing matches'
        (UI 'EmptyText').Text = 'Try another search, type or folder.'
        $browse.Visibility = 'Collapsed'
    } else {
        (UI 'EmptyGlyph').Text = [string][char]0xE8B7
        (UI 'EmptyTitle').Text = 'No photos or design files here'
        (UI 'EmptyText').Text = if ($scanErrors) { 'Windows could not read one or more folders.' } else { 'Choose another folder, or turn on Include subfolders.' }
        $browse.Visibility = 'Visible'
    }
    if ($mode -eq 'Studio') { $browse.Visibility = 'Collapsed'; (UI 'EmptyText').Text = '' }
}

function Update-View([switch]$KeepScroll) {
    $selected = $files.SelectedItem
    $query = $searchBox.Text.Trim()
    $sort = (UI 'SortOrder').SelectedItem.Content
    $list = [SneakFilter]::Apply($allFiles, $query, $kindFilter, $folderFilter, $rootOnly, $sort)
    $script:viewFiles = $list
    $files.ItemsSource = $list
    $counts = [SneakFilter]::CountKinds($allFiles, $query, $folderFilter, $rootOnly)
    $labels = 'All', 'Photos', 'Photoshop', 'PDF', 'Illustrator'
    $chips = 'ChipAll', 'ChipPhotos', 'ChipPhotoshop', 'ChipPdf', 'ChipIllustrator'
    for ($i = 0; $i -lt 5; $i++) {
        $chip = UI $chips[$i]
        $chip.Content = if ($activeFolder) { '{0}  {1:N0}' -f $labels[$i], $counts[$i] } else { $labels[$i] }
        $chip.Visibility = if ($i -eq 0 -or $counts[$i] -or $chip.IsChecked) { 'Visible' } else { 'Collapsed' }
    }
    if ($list.Count) {
        $index = if ($selected) { $list.IndexOf($selected) } else { -1 }
        if ($index -lt 0) { $index = 0 }
        $files.SelectedIndex = $index
        if (-not $KeepScroll) {
            $tiles = Get-Panel
            if ($tiles -and $index -eq 0) { $tiles.SetVerticalOffset(0) }
            $files.ScrollIntoView($files.SelectedItem)
        }
    }
    Update-EmptyState
    Request-Thumbnails
    Update-Status
    if ($mode -eq 'Studio' -and -not $list.Count) { Show-Preview }
}

function Set-Folder([string]$Path) {
    if (-not $Path -or -not [IO.Directory]::Exists($Path)) { return }
    $Path = [IO.Path]::GetFullPath($Path)
    $script:activeFolder = $Path
    $script:scanId++
    $id = $scanId
    $leaf = [IO.Path]::GetFileName($Path.TrimEnd('\'))
    (UI 'FolderLabel').Text = if ($leaf) { $leaf } else { $Path }
    (UI 'FolderButton').ToolTip = "$Path  (Ctrl+O to change)"
    $thumbs.Clear()
    $previewLoader.Cancel()
    $script:allFiles = [Collections.Generic.List[SneakPeakFile]]::new()
    $script:folderFilter = $null
    $script:rootOnly = $false
    $script:scanErrors = 0
    $script:previewPath = $null
    $files.ItemsSource = $null
    $script:viewFiles = [Collections.Generic.List[SneakPeakFile]]::new()
    (UI 'ScanText').Text = "Reading $leaf..."
    (UI 'ScanBanner').Visibility = 'Visible'
    Start-Spin (UI 'ScanSpin')
    Update-EmptyState
    $task = [SneakScanner]::ScanAsync($Path, $extensions, [bool]$preferences.Subfolders)
    $script:scanTask = $task
    [SneakUi]::WhenDone($task, $window.Dispatcher, [Action[object]]{ param($finished) Complete-Scan $finished })
    if (-not $SmokeTest) {
        try {
            $null = [IO.Directory]::CreateDirectory($dataFolder)
            [IO.File]::WriteAllText($recentFile, $Path)
        } catch { Write-Verbose "Couldn't remember the folder: $_" }
    }
}

function Complete-Scan($Task) {
    if ($Task -ne $scanTask) { return }
    Stop-Spin (UI 'ScanSpin')
    (UI 'ScanBanner').Visibility = 'Collapsed'
    if ($Task.IsFaulted) {
        $script:allFiles = [Collections.Generic.List[SneakPeakFile]]::new()
        $script:scanErrors = 1
        (UI 'FolderList').ItemsSource = $null
    } else {
        $result = $Task.Result
        $script:activeFolder = $result.Root
        $script:allFiles = $result.Files
        $script:scanErrors = $result.Errors
        $script:loadingFolders = $true
        try {
            $list = UI 'FolderList'
            $list.ItemsSource = $result.Folders
            $list.SelectedIndex = 0
            (UI 'FolderCount').Text = if ($result.Folders.Count -gt 1) { '{0}' -f ($result.Folders.Count - 1) } else { '' }
        } finally { $script:loadingFolders = $false }
    }
    $files.SelectedIndex = -1
    Update-View
    if ($pendingSelection) {
        $match = $viewFiles | Where-Object FullName -eq $pendingSelection | Select-Object -First 1
        $script:pendingSelection = $null
        if ($match) { $files.SelectedItem = $match; $files.ScrollIntoView($match) }
    }
    Update-Layout
    if ($mode -eq 'Studio') { Show-Preview }
}
#endregion

#region Studio preview
function Get-PreviewBox {
    $dpi = Get-Dpi
    $width = [Math]::Max(200, $previewScroll.ActualWidth)
    $height = [Math]::Max(200, $previewScroll.ActualHeight)
    @([int]([Math]::Min(3840, $width * $dpi)), [int]([Math]::Min(3840, $height * $dpi)))
}

function Update-PreviewControls {
    $file = $files.SelectedItem
    $hasImage = [bool]$artwork.Source
    (UI 'PreviewControls').Visibility = if ($file) { 'Visible' } else { 'Collapsed' }
    (UI 'StudioEmpty').Visibility = if (-not $activeFolder) { 'Visible' } else { 'Collapsed' }
    (UI 'PreviewTitleChip').Visibility = if ($file) { 'Visible' } else { 'Collapsed' }
    $index = $files.SelectedIndex
    (UI 'PreviousPage').IsEnabled = ($pageIndex -gt 0) -or ($index -gt 0)
    (UI 'NextPage').IsEnabled = ($pageIndex + 1 -lt $pageCount) -or ($index -ge 0 -and $index + 1 -lt $files.Items.Count)
    (UI 'PageReadout').Text = if ($file) { '{0} / {1}' -f ($index + 1), $files.Items.Count } else { '' }
    (UI 'PreviewBadge').Text = if ($file) {
        if ($pageCount -gt 1) { '{0}  {1}/{2}' -f $file.Type, ($pageIndex + 1), $pageCount } else { $file.Type }
    } else { '' }
    foreach ($name in 'ZoomOut', 'ZoomIn', 'Fit', 'ActualSize', 'ZoomLabel') { (UI $name).IsEnabled = $hasImage }
    (UI 'OpenExternal').IsEnabled = [bool]$file
    (UI 'ToggleInfo').Tag = if ($preferences.ShowInfo) { 'Active' } else { $null }
}

function Get-FitScale {
    if (-not $previewImage -or -not $previewImage.NativeWidth) { return 1.0 }
    $dpi = Get-Dpi
    $w = $previewImage.NativeWidth / $dpi
    $h = $previewImage.NativeHeight / $dpi
    [Math]::Min(1.0 * $previewScroll.ActualWidth / $w, 1.0 * $previewScroll.ActualHeight / $h)
}

function Set-Zoom([double]$Scale) {
    $script:zoom = $Scale
    $previewScroll.HorizontalScrollBarVisibility = if ($Scale) { 'Auto' } else { 'Disabled' }
    $previewScroll.VerticalScrollBarVisibility = $previewScroll.HorizontalScrollBarVisibility
    $label = UI 'ZoomLabel'
    if ($Scale -and $previewImage -and $previewImage.NativeWidth) {
        $dpi = Get-Dpi
        $artwork.Width = $previewImage.NativeWidth * $Scale / $dpi
        $artwork.Height = $previewImage.NativeHeight * $Scale / $dpi
        $label.Content = '{0:0}%' -f ($Scale * 100)
        $previewScroll.Cursor = [Windows.Input.Cursors]::SizeAll
        if (-not $previewImage.IsFull -and $Scale * $previewImage.NativeWidth -gt $previewImage.Bitmap.PixelWidth * 1.05) {
            $file = $files.SelectedItem
            if ($file) { (UI 'PreviewLoading').Visibility = 'Visible'; $null = $previewLoader.Request($file, 0, 0, $pageIndex) }
        }
    } else {
        $artwork.Width = [double]::NaN
        $artwork.Height = [double]::NaN
        $label.Content = 'Fit'
        $previewScroll.Cursor = $null
    }
}

function Step-Zoom([int]$Direction) {
    if (-not $previewImage) { return }
    $current = if ($zoom) { $zoom } else { Get-FitScale }
    $next = if ($Direction -gt 0) { $zoomSteps | Where-Object { $_ -gt $current * 1.01 } | Select-Object -First 1 }
    else { $zoomSteps | Where-Object { $_ -lt $current * 0.99 } | Select-Object -Last 1 }
    if ($next) { Set-Zoom $next }
}

function Update-Info {
    $panelInfo = UI 'InfoPanel'
    $panelInfo.Visibility = if ($mode -eq 'Studio' -and $preferences.ShowInfo) { 'Visible' } else { 'Collapsed' }
    $file = $files.SelectedItem
    if (-not $file) { (UI 'InfoList').ItemsSource = $null; return }
    $rows = [Collections.Generic.List[object]]::new()
    $rows.Add([pscustomobject]@{ Label = 'Name'; Value = $file.Name })
    $kind = if ($file.Kind -eq 'Photo') { "$($file.Type) image" } else { "$($file.Kind) ($($file.Type))" }
    $rows.Add([pscustomobject]@{ Label = 'Type'; Value = $kind })
    if ($previewImage -and $previewImage.Path -eq $file.FullName -and $previewImage.NativeWidth) {
        $unit = if ($file.Type -in 'PDF', 'AI') { ' (at 2x)' } else { ' px' }
        $rows.Add([pscustomobject]@{ Label = 'Dimensions'; Value = ('{0:N0} {1} {2:N0}{3}' -f $previewImage.NativeWidth, $times, $previewImage.NativeHeight, $unit) })
        if ($previewImage.PageCount) { $rows.Add([pscustomobject]@{ Label = 'Pages'; Value = $previewImage.PageCount }) }
        if ($previewImage.Note) { $rows.Add([pscustomobject]@{ Label = 'Preview'; Value = $previewImage.Note }) }
    }
    $rows.Add([pscustomobject]@{ Label = 'File size'; Value = [SneakUi]::Size($file.Length) })
    $rows.Add([pscustomobject]@{ Label = 'Modified'; Value = $file.Modified.ToString('d MMM yyyy, HH:mm') })
    $relative = if ($activeFolder -and $file.Folder.StartsWith($activeFolder, [StringComparison]::OrdinalIgnoreCase)) {
        $rest = $file.Folder.Substring($activeFolder.TrimEnd('\').Length).TrimStart('\')
        if ($rest) { $rest } else { '(top folder)' }
    } else { $file.Folder }
    $rows.Add([pscustomobject]@{ Label = 'Folder'; Value = $relative })
    (UI 'InfoList').ItemsSource = $rows
}

function Set-Ambient($Source) {
    if ($preferences.Solid) { return }
    if ($Source) { $ambient.Source = $Source }
}

function Show-Preview {
    $file = $files.SelectedItem
    if (-not $file) {
        $artwork.Source = $null
        (UI 'PreviewTitle').Text = ''
        (UI 'PreviewError').Text = if ($activeFolder -and (UI 'ScanBanner').Visibility -ne 'Visible') { 'No file selected' } else { '' }
        (UI 'PreviewLoading').Visibility = 'Collapsed'
        $script:pageCount = 0; $script:pageIndex = 0
        $script:previewPath = $null; $script:previewImage = $null
        Update-PreviewControls; Update-Info; Update-Status
        return
    }
    if ($file.FullName -ne $previewPath) {
        $script:previewPath = $file.FullName
        $script:pageIndex = 0
        $script:pageCount = 0
        $script:previewImage = $null
        Set-Zoom 0
        $artwork.Source = $file.Thumbnail
        if (-not $file.Thumbnail) { $thumbs.Prefer($file) }
    }
    (UI 'PreviewTitle').Text = $file.Name
    (UI 'PreviewError').Text = ''
    Set-Ambient $file.Thumbnail
    $box = Get-PreviewBox
    if ($zoom) { $box = 0, 0 }
    (UI 'PreviewLoading').Visibility = 'Visible'
    if ($SmokeTest) {
        Complete-Preview ($previewLoader.LoadNow($file, $box[0], $box[1], $pageIndex)) $file.FullName
    } else {
        $null = $previewLoader.Request($file, $box[0], $box[1], $pageIndex)
    }
    Update-PreviewControls
    Update-Info
}

function Complete-Preview($Result, [string]$ForPath) {
    if (-not $ForPath) { $ForPath = $Result.Path }
    if ($ForPath -ne $previewPath) { return }
    (UI 'PreviewLoading').Visibility = 'Collapsed'
    if ($Result.Error) {
        if (-not $artwork.Source) { (UI 'PreviewError').Text = $Result.Error }
        else { (UI 'PreviewError').Text = '' ; (UI 'StatusRight').Text = $Result.Error }
        $script:previewImage = $null
    } else {
        $Result.Path = $ForPath
        $script:previewImage = $Result
        $script:pageCount = $Result.PageCount
        $artwork.Source = $Result.Bitmap
        (UI 'PreviewError').Text = ''
        if (-not $files.SelectedItem.Thumbnail) { Set-Ambient $Result.Bitmap }
        Set-Zoom $zoom
    }
    Update-PreviewControls
    Update-Info
    Update-Status
}
$previewLoader.add_Completed({ param($result, $eventArgs) Complete-Preview $result $null })

function Select-Index([int]$Index) {
    if (-not $files.Items.Count) { return }
    $Index = [Math]::Max(0, [Math]::Min($files.Items.Count - 1, $Index))
    $files.SelectedIndex = $Index
    $files.ScrollIntoView($files.SelectedItem)
}

function Step-Preview([int]$Direction) {
    if ($Direction -gt 0 -and $pageIndex + 1 -lt $pageCount) { $script:pageIndex++; Show-Preview; return }
    if ($Direction -lt 0 -and $pageIndex -gt 0) { $script:pageIndex--; Show-Preview; return }
    Select-Index ($files.SelectedIndex + $Direction)
}
#endregion

#region Pages and layout
function Update-Layout {
    $library = UI 'Library'
    $filePanel = UI 'FilePanel'
    $hasFolders = (UI 'FolderList').Items.Count -gt 2
    if ($mode -eq 'Studio') {
        [Windows.Controls.Grid]::SetColumn($filePanel, 0)
        [Windows.Controls.Grid]::SetRow($filePanel, 0)
        [Windows.Controls.Grid]::SetRowSpan($filePanel, 2)
        $filePanel.Width = 132
        $filePanel.Visibility = if ($fullscreen) { 'Collapsed' } else { 'Visible' }
        (UI 'FolderPanel').Visibility = 'Collapsed'
        (UI 'GalleryToolbar').Visibility = 'Collapsed'
        (UI 'Preview').Visibility = 'Visible'
        (UI 'Preview').Margin = if ($fullscreen) { [Windows.Thickness]::new(0) } else { [Windows.Thickness]::new(10, 0, 0, 0) }
        $files.ItemTemplate = $window.Resources['FilmTile']
    } else {
        [Windows.Controls.Grid]::SetColumn($filePanel, 1)
        [Windows.Controls.Grid]::SetRow($filePanel, 1)
        [Windows.Controls.Grid]::SetRowSpan($filePanel, 1)
        $filePanel.Width = [double]::NaN
        $filePanel.Visibility = 'Visible'
        (UI 'FolderPanel').Visibility = if ($hasFolders) { 'Visible' } else { 'Collapsed' }
        (UI 'GalleryToolbar').Visibility = 'Visible'
        (UI 'Preview').Visibility = 'Collapsed'
        $files.ItemTemplate = $window.Resources['GalleryTile']
    }
    Set-PanelMode
    Update-Info
    Update-EmptyState
}

function Show-Page([string]$Page) {
    $browsing = $Page -in 'Studio', 'Gallery'
    if ($browsing) { $script:mode = $Page }
    (UI 'QuickDrawer').Visibility = 'Collapsed'
    (UI 'Library').Visibility = if ($browsing) { 'Visible' } else { 'Collapsed' }
    (UI 'ManagePage').Visibility = if ($browsing) { 'Collapsed' } else { 'Visible' }
    (UI 'StudioNav').IsChecked = $browsing -and $Page -eq 'Studio'
    (UI 'GalleryNav').IsChecked = $browsing -and $Page -eq 'Gallery'
    (UI 'SearchBox').Visibility = if ($browsing) { 'Visible' } else { 'Hidden' }
    if ($browsing) {
        Update-Layout
        $selected = $files.SelectedItem
        if ($Page -eq 'Studio') {
            (UI 'StatusHints').Text = "Arrows  Browse     +/-  Zoom     0  Fit     1  Actual size     I  Info     Esc  Gallery"
            $window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Loaded, [Action]{ Show-Preview }) | Out-Null
        } else {
            (UI 'StatusHints').Text = "Space  Preview     Arrows  Move     Ctrl+F  Search     Ctrl+O  Folder"
            $previewLoader.Cancel()
            if ($selected) { Set-Ambient $selected.Thumbnail }
        }
        if ($selected) {
            $window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Loaded, [Action]{ if ($files.SelectedItem) { $files.ScrollIntoView($files.SelectedItem) } }) | Out-Null
        }
        $window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{ Request-Thumbnails }) | Out-Null
    } else {
        (UI 'StatusHints').Text = ''
        foreach ($entry in @{ Settings = 'SettingsPage'; Health = 'HealthPage'; About = 'AboutPage' }.GetEnumerator()) {
            (UI $entry.Value).Visibility = if ($entry.Key -eq $Page) { 'Visible' } else { 'Collapsed' }
        }
        (UI "$($Page)Nav").IsChecked = $true
        if ($Page -eq 'Health') { Update-ExplorerStatus }
        if ($Page -eq 'Settings') { Update-Status }
    }
}

function Set-Fullscreen([bool]$On) {
    if ($On -eq $fullscreen) { return }
    $script:fullscreen = $On
    $chrome = [Windows.Shell.WindowChrome]::GetWindowChrome($window)
    if ($On) {
        if ($mode -ne 'Studio') { Show-Page Studio }
        $script:restoreState = $window.WindowState
        $chrome.CaptionHeight = 0
        (UI 'TitleBar').Visibility = 'Collapsed'
        (UI 'StatusBar').Visibility = 'Collapsed'
        (UI 'AppLayout').Margin = [Windows.Thickness]::new(0)
        $window.ResizeMode = 'NoResize'
        $window.WindowState = 'Normal'
        $window.WindowState = 'Maximized'
    } else {
        $chrome.CaptionHeight = 58
        (UI 'TitleBar').Visibility = 'Visible'
        (UI 'StatusBar').Visibility = 'Visible'
        (UI 'AppLayout').Margin = [Windows.Thickness]::new(12, 0, 12, 6)
        $window.ResizeMode = 'CanResize'
        $window.WindowState = if ($restoreState -eq 'Maximized') { 'Maximized' } else { 'Normal' }
    }
    Update-Layout
    $window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Loaded, [Action]{ if ($mode -eq 'Studio') { Show-Preview } }) | Out-Null
}

function Set-Surface {
    $window.Resources['Glass'] = if ($preferences.Solid) { $solidBrush } else { $glassBrush }
    $ambient.Visibility = if ($preferences.Solid) { 'Collapsed' } else { 'Visible' }
}
#endregion

#region Explorer health
function Update-ExplorerStatus {
    $label = UI 'ExplorerStatus'
    $label.Text = 'Checking...'
    (UI 'HealthChecks').ItemsSource = $null
    $window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{
        $label = UI 'ExplorerStatus'
        $badge = UI 'HealthBadge'
        $glyph = UI 'HealthGlyph'
        try {
            $status = & $explorerSetup -Status
            $checks = @($status.Checks)
            if (-not $checks.Count) {
                $checks = @([pscustomobject]@{ Name = 'Explorer integration'; Ok = [bool]$status.Ready; Detail = $status.Message })
            }
            (UI 'HealthChecks').ItemsSource = @($checks | ForEach-Object {
                [pscustomobject]@{
                    Name = $_.Name; Detail = $_.Detail
                    State = if ($_.Ok) { 'OK' } else { 'Needs repair' }
                    Glyph = if ($_.Ok) { [string][char]0xE73E } else { [string][char]0xE7BA }
                    StateColor = if ($_.Ok) { '#B7FF00' } else { '#FFB86B' }
                }
            })
            $label.Text = if ($status.Ready) { 'Thumbnails ready' } else { $status.Message }
            $badge.Background = if ($status.Ready) { '#B7FF00' } else { '#FFB86B' }
            $glyph.Text = if ($status.Ready) { [string][char]0xE73E } else { [string][char]0xE7BA }
            (UI 'EnableExplorer').IsEnabled = -not $status.Ready
            (UI 'RefreshFolder').IsEnabled = [bool]($status.Ready -and $activeFolder)
            (UI 'HealthNote').Text = if ($activeFolder) { "Refresh folder asks Explorer to redraw thumbnails in $activeFolder." } else { 'Open a folder to refresh its thumbnails in Explorer.' }
        } catch {
            $label.Text = 'Could not check Explorer'
            (UI 'HealthNote').Text = $_.Exception.GetBaseException().Message
            $badge.Background = '#FFB86B'
            $glyph.Text = [string][char]0xE7BA
            (UI 'EnableExplorer').IsEnabled = $true
        }
    }) | Out-Null
}
#endregion

#region Preferences
$startBox = UI 'StartWithWindows'
$minimizeBox = UI 'StartMinimized'
$recentBox = UI 'OpenRecent'
$solidBox = UI 'SolidStyle'
$subfolderBox = UI 'IncludeSubfolders'
$startCommand = if ($InstalledExecutable) { '"{0}" --startup' -f $InstalledExecutable }

function Save-Preferences {
    if ($SmokeTest) { return }
    try {
        $null = [IO.Directory]::CreateDirectory($dataFolder)
        [IO.File]::WriteAllText($preferencesFile, ([pscustomobject]$preferences | ConvertTo-Json -Compress))
    } catch { Write-Verbose "Couldn't save preferences: $_" }
}

function Sync-PreferenceControls {
    $minimizeBox.IsChecked = $preferences.Minimized
    $recentBox.IsChecked = $preferences.OpenRecent
    $solidBox.IsChecked = $preferences.Solid
    $subfolderBox.IsChecked = $preferences.Subfolders
    (UI 'QuickSolid').IsChecked = $preferences.Solid
    (UI 'QuickRecent').IsChecked = $preferences.OpenRecent
    (UI 'QuickSubfolders').IsChecked = $preferences.Subfolders
}

function Set-Preference([string]$Name, $Value) {
    $changed = $preferences[$Name] -ne $Value
    $preferences[$Name] = $Value
    Sync-PreferenceControls
    if ($Name -eq 'Solid') { Set-Surface }
    if ($Name -eq 'Subfolders' -and $changed -and $activeFolder) { Set-Folder $activeFolder }
    Save-Preferences
}

$startBox.IsEnabled = [bool]$startCommand
$startBox.IsChecked = [bool]($startCommand -and
    (Get-ItemProperty -LiteralPath $startupKey -Name $startupValue -ErrorAction SilentlyContinue).$startupValue -eq $startCommand)
$minimizeBox.IsEnabled = [bool]$startBox.IsChecked
Sync-PreferenceControls
$thumbSlider.Value = [Math]::Max($thumbSlider.Minimum, [Math]::Min($thumbSlider.Maximum, $preferences.ThumbSize))
foreach ($item in (UI 'SortOrder').Items) { if ($item.Content -eq $preferences.Sort) { $item.IsSelected = $true } }
# On narrow windows, give the title bar's spare width to the folder button instead of centring the tabs.
(UI 'TitleBar').Add_SizeChanged({
    $narrow = (UI 'TitleBar').ActualWidth -lt 1180
    (UI 'TitleBar').ColumnDefinitions[0].Width = if ($narrow) { [Windows.GridLength]::Auto } else { [Windows.GridLength]::new(1, 'Star') }
})
(UI 'VersionLabel').Text = "Version $Version"
$explorerPreviewPath = Join-Path $PSScriptRoot 'ExplorerPreview.png'
if (Test-Path -LiteralPath $explorerPreviewPath) {
    try {
        $explorerImage = [Windows.Media.Imaging.BitmapImage]::new()
        $explorerImage.BeginInit()
        $explorerImage.CacheOption = 'OnLoad'
        $explorerImage.UriSource = [uri]::new($explorerPreviewPath)
        $explorerImage.EndInit()
        $explorerImage.Freeze()
        $explorerBrush = [Windows.Media.ImageBrush]::new($explorerImage)
        $explorerBrush.Stretch = 'UniformToFill'
        (UI 'ExplorerPreview').Background = $explorerBrush
        (UI 'ExplorerPreview').Visibility = 'Visible'
    } catch { }
}
if (-not $UiSnapshotDirectory) { Set-Surface }

$startBox.Add_Click({
    try {
        if ($startBox.IsChecked) {
            if (-not (Test-Path -LiteralPath $startupKey)) { $null = New-Item -Path $startupKey }
            Set-ItemProperty -LiteralPath $startupKey -Name $startupValue -Value $startCommand
        } else {
            Remove-ItemProperty -LiteralPath $startupKey -Name $startupValue -ErrorAction Stop
        }
        $minimizeBox.IsEnabled = [bool]$startBox.IsChecked
    } catch {
        $startBox.IsChecked = -not $startBox.IsChecked
        $null = [Windows.MessageBox]::Show($window, $_.Exception.GetBaseException().Message, 'Sneak Peak')
    }
})
$minimizeBox.Add_Click({ Set-Preference Minimized ([bool]$minimizeBox.IsChecked) })
$recentBox.Add_Click({ Set-Preference OpenRecent ([bool]$recentBox.IsChecked) })
$solidBox.Add_Click({ Set-Preference Solid ([bool]$solidBox.IsChecked) })
$subfolderBox.Add_Click({ Set-Preference Subfolders ([bool]$subfolderBox.IsChecked) })
(UI 'QuickSolid').Add_Click({ Set-Preference Solid ([bool](UI 'QuickSolid').IsChecked) })
(UI 'QuickRecent').Add_Click({ Set-Preference OpenRecent ([bool](UI 'QuickRecent').IsChecked) })
(UI 'QuickSubfolders').Add_Click({ Set-Preference Subfolders ([bool](UI 'QuickSubfolders').IsChecked) })
(UI 'ClearCache').Add_Click({
    $thumbs.Clear()
    [GC]::Collect()
    Request-Thumbnails
    Update-Status
})

$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{63DAE199-2207-47C1-9A8B-F440EA760C26}_is1'
$installed = Get-ItemProperty -LiteralPath $uninstallKey -ErrorAction SilentlyContinue
$uninstaller = $null
if ($InstalledExecutable -and $installed.InstallLocation -and $installed.UninstallString -match '^"([^"]+)"$') {
    $candidate = $Matches[1]
    $appFolder = [IO.Path]::GetDirectoryName($InstalledExecutable)
    if ($installed.InstallLocation.TrimEnd('\') -eq $appFolder -and
        [IO.Path]::GetDirectoryName($candidate) -eq $appFolder -and
        [IO.Path]::GetFileName($candidate) -match '^unins\d+\.exe$' -and [IO.File]::Exists($candidate)) {
        $uninstaller = $candidate
    }
}
(UI 'Uninstall').IsEnabled = [bool]$uninstaller
(UI 'Uninstall').Add_Click({
    try {
        $null = Start-Process -FilePath $uninstaller -PassThru
        $window.Close()
    } catch { $null = [Windows.MessageBox]::Show($window, $_.Exception.GetBaseException().Message, 'Sneak Peak') }
})

$updateTimer = [Windows.Threading.DispatcherTimer]::new()
$updateTimer.Interval = [TimeSpan]::FromMilliseconds(150)
$updateTimer.Add_Tick({
    if (-not $updateState.Request.IsCompleted) { return }
    $updateTimer.Stop()
    try {
        $release = $updateState.Request.GetAwaiter().GetResult() | ConvertFrom-Json
        $remoteVersion = [version]$release.tag_name.TrimStart('v')
        if ($remoteVersion -gt [version]$Version) {
            $updateState.Url = "$projectUrl/releases/tag/" + $release.tag_name
            (UI 'UpdateStatus').Text = "Version $remoteVersion is available."
            (UI 'DownloadUpdate').Visibility = 'Visible'
        } else { (UI 'UpdateStatus').Text = "You have the newest release ($Version)." }
    } catch { (UI 'UpdateStatus').Text = 'Could not reach GitHub. Try again later.' }
    finally {
        $updateState.Client.Dispose()
        $updateState.Client = $updateState.Request = $null
        (UI 'CheckUpdates').IsEnabled = $true
    }
})
(UI 'CheckUpdates').Add_Click({
    (UI 'CheckUpdates').IsEnabled = $false
    (UI 'DownloadUpdate').Visibility = 'Collapsed'
    (UI 'UpdateStatus').Text = 'Checking GitHub...'
    try {
        $updateState.Client = [Net.WebClient]::new()
        $updateState.Client.Headers['User-Agent'] = 'SneakPeak'
        $updateState.Request = $updateState.Client.DownloadStringTaskAsync([uri]'https://api.github.com/repos/amirmhmdart/sneak-peak/releases/latest')
        $updateTimer.Start()
    } catch {
        if ($updateState.Client) { $updateState.Client.Dispose() }
        (UI 'UpdateStatus').Text = 'Could not reach GitHub. Try again later.'
        (UI 'CheckUpdates').IsEnabled = $true
    }
})
(UI 'DownloadUpdate').Add_Click({ if ($updateState.Url) { Start-Process $updateState.Url } })
(UI 'OpenProject').Add_Click({ Start-Process $projectUrl })

(UI 'ShortcutList').ItemsSource = @(
    @('Space', 'Switch between Gallery and Studio'), @('Arrows', 'Move through files'),
    @('Enter', 'Open the file in its default app'), @('Ctrl+F', 'Search'), @('Ctrl+O', 'Choose a folder'),
    @('+  -', 'Zoom in and out'), @('0  1', 'Fit, or actual size'), @('I', 'Show file details'),
    @('PgUp  PgDn', 'Previous or next PDF page'), @('F11', 'Full screen preview'), @('Esc', 'Back to Gallery')
) | ForEach-Object { [pscustomobject]@{ Keys = $_[0]; Action = $_[1] } }
#endregion

#region Events
$browseFolder = {
    $picker = [Windows.Forms.FolderBrowserDialog]::new()
    try {
        $picker.Description = 'Choose a folder of photos or design files'
        if ($activeFolder) { $picker.SelectedPath = $activeFolder }
        if ($picker.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) {
            Set-Folder $picker.SelectedPath
            $null = $files.Focus()
        }
    } finally { $picker.Dispose() }
}
foreach ($name in 'FolderButton', 'BrowseEmpty', 'BrowseStudio') { (UI $name).Add_Click($browseFolder) }

(UI 'MinimizeWindow').Add_Click({ [Windows.SystemCommands]::MinimizeWindow($window) })
(UI 'MaximizeWindow').Add_Click({
    if ($window.WindowState -eq 'Maximized') { [Windows.SystemCommands]::RestoreWindow($window) }
    else { [Windows.SystemCommands]::MaximizeWindow($window) }
})
(UI 'CloseWindow').Add_Click({ $window.Close() })
$window.Add_StateChanged({
    $maximized = $window.WindowState -eq 'Maximized'
    (UI 'MaximizeWindow').Content = [string][char]$(if ($maximized) { 0xE923 } else { 0xE922 })
    (UI 'Root').Margin = if ($maximized -and -not $fullscreen) { [Windows.Thickness]::new(7) } else { [Windows.Thickness]::new(0) }
})
(UI 'QuickSettings').Add_Click({
    $drawer = UI 'QuickDrawer'
    $drawer.Visibility = if ($drawer.Visibility -eq 'Visible') { 'Collapsed' } else { 'Visible' }
    (UI 'QuickSettings').Tag = if ($drawer.Visibility -eq 'Visible') { 'Active' } else { $null }
})
(UI 'CloseDrawer').Add_Click({ (UI 'QuickDrawer').Visibility = 'Collapsed'; (UI 'QuickSettings').Tag = $null })
(UI 'OpenSettings').Add_Click({ Show-Page Settings })
(UI 'OpenHealth').Add_Click({ Show-Page Health })
(UI 'OpenAbout').Add_Click({ Show-Page About })
(UI 'StudioNav').Add_Click({ Show-Page Studio })
(UI 'GalleryNav').Add_Click({ Show-Page Gallery })
(UI 'SettingsNav').Add_Click({ Show-Page Settings })
(UI 'HealthNav').Add_Click({ Show-Page Health })
(UI 'AboutNav').Add_Click({ Show-Page About })

(UI 'EnableExplorer').Add_Click({
    try {
        $null = & $explorerSetup -Repair -RefreshFolder $activeFolder
        Update-ExplorerStatus
    } catch {
        $null = [Windows.MessageBox]::Show($window, $_.Exception.GetBaseException().Message, 'Sneak Peak')
    }
})
(UI 'RefreshFolder').Add_Click({
    if (-not $activeFolder) { return }
    try {
        $null = & $explorerSetup -Repair -RefreshFolder $activeFolder
        (UI 'HealthNote').Text = 'Explorer was asked to redraw thumbnails in this folder.'
    } catch { (UI 'HealthNote').Text = $_.Exception.GetBaseException().Message }
})
(UI 'RecheckHealth').Add_Click({ Update-ExplorerStatus })

$searchBox.Add_TextChanged({
    (UI 'ClearSearch').Visibility = if ($searchBox.Text) { 'Visible' } else { 'Collapsed' }
    $searchTimer.Stop(); $searchTimer.Start()
})
$searchTimer.Add_Tick({ $searchTimer.Stop(); Update-View })
(UI 'ClearSearch').Add_Click({ $searchBox.Clear(); $null = $searchBox.Focus() })
foreach ($chipName in 'ChipAll', 'ChipPhotos', 'ChipPhotoshop', 'ChipPdf', 'ChipIllustrator') {
    (UI $chipName).Add_Checked({
        param($sender, $eventArgs)
        $script:kindFilter = $sender.Tag
        if ($activeFolder) { Update-View }
    })
}
(UI 'SortOrder').Add_SelectionChanged({
    $preferences.Sort = (UI 'SortOrder').SelectedItem.Content
    if ($activeFolder) { Update-View; Save-Preferences }
})
$thumbSlider.Add_ValueChanged({
    $preferences.ThumbSize = [int]$thumbSlider.Value
    if ($mode -eq 'Gallery') { Set-PanelMode }
    Update-ThumbnailBox
})
$thumbSlider.Add_LostMouseCapture({ Save-Preferences })
(UI 'FolderList').Add_SelectionChanged({
    if ($loadingFolders) { return }
    $item = (UI 'FolderList').SelectedItem
    $script:folderFilter = if ($item) { $item.Path } else { $null }
    $script:rootOnly = [bool]($item -and $item.RootOnly)
    Update-View
})

$files.Add_SelectionChanged({
    $selected = $files.SelectedItem
    if ($mode -eq 'Studio') { Show-Preview }
    elseif ($selected) { Set-Ambient $selected.Thumbnail }
})
$thumbs.add_Ready({
    param($file, $eventArgs)
    if ($file -eq $files.SelectedItem) {
        Set-Ambient $file.Thumbnail
        if ($mode -eq 'Studio' -and -not $artwork.Source) { $artwork.Source = $file.Thumbnail }
    }
    $statusTimer.Start()
})
$files.Add_MouseDoubleClick({
    param($sender, $eventArgs)
    $source = $eventArgs.OriginalSource
    if ($source -is [Windows.FrameworkElement] -and $source.DataContext -is [SneakPeakFile]) {
        if ($mode -eq 'Gallery') { Show-Page Studio } else { Invoke-Item -LiteralPath $source.DataContext.FullName }
    }
})

(UI 'PreviousPage').Add_Click({ Step-Preview -1 })
(UI 'NextPage').Add_Click({ Step-Preview 1 })
(UI 'Fit').Add_Click({ Set-Zoom 0 })
(UI 'ActualSize').Add_Click({ Set-Zoom 1 })
(UI 'ZoomLabel').Add_Click({ if ($zoom) { Set-Zoom 0 } else { Set-Zoom 1 } })
(UI 'ZoomOut').Add_Click({ Step-Zoom -1 })
(UI 'ZoomIn').Add_Click({ Step-Zoom 1 })
(UI 'BackToGallery').Add_Click({ Set-Fullscreen $false; Show-Page Gallery })
$toggleInfo = {
    $preferences.ShowInfo = -not $preferences.ShowInfo
    Update-Info; Update-PreviewControls; Save-Preferences
    $window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Loaded, [Action]{ if (-not $zoom) { Show-Preview } }) | Out-Null
}
(UI 'ToggleInfo').Add_Click($toggleInfo)
(UI 'CloseInfo').Add_Click($toggleInfo)

function Invoke-FileAction([string]$Action) {
    $file = $files.SelectedItem
    if (-not $file) { return }
    try {
        switch ($Action) {
            'Open' { Invoke-Item -LiteralPath $file.FullName }
            'Reveal' { Start-Process explorer.exe -ArgumentList ('/select,"{0}"' -f $file.FullName) }
            'Copy' { [Windows.Clipboard]::SetText($file.FullName); (UI 'StatusRight').Text = 'Path copied' }
        }
    } catch { (UI 'StatusRight').Text = $_.Exception.GetBaseException().Message }
}
(UI 'OpenExternal').Add_Click({ Invoke-FileAction Open })
(UI 'InfoReveal').Add_Click({ Invoke-FileAction Reveal })
(UI 'InfoCopy').Add_Click({ Invoke-FileAction Copy })
(UI 'MenuPreview').Add_Click({ Show-Page Studio })
(UI 'MenuOpen').Add_Click({ Invoke-FileAction Open })
(UI 'MenuReveal').Add_Click({ Invoke-FileAction Reveal })
(UI 'MenuCopyPath').Add_Click({ Invoke-FileAction Copy })
$files.Add_PreviewMouseRightButtonDown({
    param($sender, $eventArgs)
    $element = $eventArgs.OriginalSource
    while ($element -and -not ($element -is [Windows.Controls.ListBoxItem])) { $element = [Windows.Media.VisualTreeHelper]::GetParent($element) }
    if ($element) { $element.IsSelected = $true }
})

$previewScroll.Add_PreviewMouseWheel({
    param($sender, $eventArgs)
    if ([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control -or -not $zoom) {
        $eventArgs.Handled = $true
        if ([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control) { Step-Zoom ([Math]::Sign($eventArgs.Delta)) }
        else { Step-Preview $(if ($eventArgs.Delta -lt 0) { 1 } else { -1 }) }
    }
})
$previewScroll.Add_PreviewMouseLeftButtonDown({
    param($sender, $eventArgs)
    if ($eventArgs.ClickCount -eq 2) { if ($zoom) { Set-Zoom 0 } else { Set-Zoom 1 }; $eventArgs.Handled = $true; return }
    if (-not $zoom) { return }
    $pan.Active = $true
    $pan.Start = $eventArgs.GetPosition($previewScroll)
    $pan.H = $previewScroll.HorizontalOffset
    $pan.V = $previewScroll.VerticalOffset
    $null = $previewScroll.CaptureMouse()
    $eventArgs.Handled = $true
})
$previewScroll.Add_PreviewMouseMove({
    param($sender, $eventArgs)
    if (-not $pan.Active) { return }
    $point = $eventArgs.GetPosition($previewScroll)
    $previewScroll.ScrollToHorizontalOffset($pan.H - ($point.X - $pan.Start.X))
    $previewScroll.ScrollToVerticalOffset($pan.V - ($point.Y - $pan.Start.Y))
})
$previewScroll.Add_PreviewMouseLeftButtonUp({ if ($pan.Active) { $pan.Active = $false; $previewScroll.ReleaseMouseCapture() } })
$previewScroll.Add_SizeChanged({ if ($mode -eq 'Studio' -and -not $zoom) { Set-Zoom 0 } })

$window.AllowDrop = $true
$window.Add_Drop({
    param($sender, $eventArgs)
    if (-not $eventArgs.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { return }
    $target = @($eventArgs.Data.GetData([Windows.DataFormats]::FileDrop))[0]
    if ([IO.Directory]::Exists($target)) {
        Set-Folder $target
        $null = $files.Focus()
    } elseif ([IO.Path]::GetExtension($target) -in $extensions -and [IO.File]::Exists($target)) {
        $script:pendingSelection = $target
        $searchBox.Clear()
        (UI 'ChipAll').IsChecked = $true
        Set-Folder ([IO.Path]::GetDirectoryName($target))
        Show-Page Studio
    }
})

function Test-TextFocus { [Windows.Input.Keyboard]::FocusedElement -is [Windows.Controls.TextBox] }

$window.Add_PreviewKeyDown({
    param($sender, $eventArgs)
    $key = $eventArgs.Key
    $ctrl = [Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control
    $inText = Test-TextFocus
    $handled = $true
    if ($ctrl -and $key -eq 'F') { $null = $searchBox.Focus(); $searchBox.SelectAll() }
    elseif ($ctrl -and $key -eq 'O') { & $browseFolder }
    elseif ($key -eq 'F11') { Set-Fullscreen (-not $fullscreen) }
    elseif ($key -eq 'Escape') {
        if ((UI 'QuickDrawer').Visibility -eq 'Visible') { (UI 'QuickDrawer').Visibility = 'Collapsed'; (UI 'QuickSettings').Tag = $null }
        elseif ($inText) { if ($searchBox.Text) { $searchBox.Clear() } else { $null = $files.Focus() } }
        elseif ($fullscreen) { Set-Fullscreen $false }
        elseif ($mode -ne 'Gallery' -or (UI 'ManagePage').Visibility -eq 'Visible') { Show-Page Gallery; $null = $files.Focus() }
        else { $handled = $false }
    }
    elseif ($inText) {
        if ($key -in 'Down', 'Return') { $null = $files.Focus() } else { $handled = $false }
    }
    elseif ((UI 'ManagePage').Visibility -eq 'Visible') { $handled = $false }
    elseif ($key -eq 'Space') { if (-not $eventArgs.IsRepeat) { Show-Page $(if ($mode -eq 'Studio') { 'Gallery' } else { 'Studio' }) } }
    elseif ($key -eq 'Return') { if ($mode -eq 'Gallery') { Show-Page Studio } else { Invoke-FileAction Open } }
    elseif ($key -eq 'Home') { Select-Index 0 }
    elseif ($key -eq 'End') { Select-Index ($files.Items.Count - 1) }
    elseif ($mode -eq 'Studio') {
        switch -Regex ($key.ToString()) {
            '^(Left|Up)$' { Step-Preview -1; break }
            '^(Right|Down)$' { Step-Preview 1; break }
            '^(Prior|PageUp)$' { if ($pageIndex -gt 0) { $script:pageIndex--; Show-Preview }; break }
            '^(Next|PageDown)$' { if ($pageIndex + 1 -lt $pageCount) { $script:pageIndex++; Show-Preview }; break }
            '^(OemPlus|Add)$' { Step-Zoom 1; break }
            '^(OemMinus|Subtract)$' { Step-Zoom -1; break }
            '^(D0|NumPad0)$' { Set-Zoom 0; break }
            '^(D1|NumPad1)$' { Set-Zoom 1; break }
            '^I$' { & $toggleInfo; break }
            default { $handled = $false }
        }
    } else {
        $tiles = Get-Panel
        $columns = if ($tiles) { [Math]::Max(1, $tiles.Columns) } else { 1 }
        $pageSize = if ($tiles) { $columns * $tiles.RowsPerPage } else { 12 }
        $index = [Math]::Max(0, $files.SelectedIndex)
        switch -Regex ($key.ToString()) {
            '^Left$' { Select-Index ($index - 1) }
            '^Right$' { Select-Index ($index + 1) }
            '^Up$' { Select-Index ($index - $columns) }
            '^Down$' { Select-Index ($index + $columns) }
            '^(Prior|PageUp)$' { Select-Index ($index - $pageSize) }
            '^(Next|PageDown)$' { Select-Index ($index + $pageSize) }
            default { $handled = $false }
        }
    }
    if ($handled) { $eventArgs.Handled = $true }
})
#endregion

#region Startup
$brandIcon = Join-Path $PSScriptRoot 'SneakPeak.ico'
if (Test-Path -LiteralPath $brandIcon -PathType Leaf) {
    $decoder = [Windows.Media.Imaging.IconBitmapDecoder]::new(
        [uri]::new($brandIcon), [Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
        [Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
    $window.Icon = $decoder.Frames | Sort-Object PixelWidth -Descending | Select-Object -First 1
} else {
    $visual = [Windows.Media.DrawingVisual]::new()
    $context = $visual.RenderOpen()
    $context.PushTransform([Windows.Media.ScaleTransform]::new(0.25, 0.25))
    $lime = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(183, 255, 0))
    $context.DrawGeometry($lime, $null, $window.Resources['LogoBack'])
    $context.DrawGeometry($lime, $null, $window.Resources['LogoCard'])
    $context.Close()
    $iconBitmap = [Windows.Media.Imaging.RenderTargetBitmap]::new(64, 64, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $iconBitmap.Render($visual)
    $window.Icon = $iconBitmap
}
$window.Add_SourceInitialized({ [SneakUi]::StyleWindow(([Windows.Interop.WindowInteropHelper]::new($window)).Handle) })
$window.Add_Loaded({
    Get-Panel | Out-Null
    Update-ThumbnailBox
    Set-PanelMode
    Request-Thumbnails
    $null = $files.Focus()
})
$window.Add_Closing({ Save-Preferences })
$window.Add_Closed({
    $thumbs.Dispose()
    $previewLoader.Cancel()
    $updateTimer.Stop()
    if ($updateState.Client) { $updateState.Client.Dispose() }
})

if (-not $Folder -and -not $SmokeTest -and $preferences.OpenRecent -and [IO.File]::Exists($recentFile)) {
    try { $Folder = [IO.File]::ReadAllText($recentFile).Trim() }
    catch { Write-Verbose "Couldn't restore the last folder: $_" }
}
$pendingSelection = $null
Show-Page Gallery
if ($Folder -and [IO.Directory]::Exists($Folder)) { Set-Folder $Folder }
if ($Startup -and $preferences.Minimized) { $window.WindowState = 'Minimized' }
#endregion

#region Smoke test (also used to render UI snapshots)
function Wait-Dispatcher([scriptblock]$Until, [int]$TimeoutMs = 20000) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $frame = [Windows.Threading.DispatcherFrame]::new()
        $null = $window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Windows.Threading.DispatcherOperationCallback]{ param($f) $f.Continue = $false; $null }, $frame)
        [Windows.Threading.Dispatcher]::PushFrame($frame)
        if (& $Until) { return $true }
        Start-Sleep -Milliseconds 15
    } while ($clock.ElapsedMilliseconds -lt $TimeoutMs)
    $false
}

function Save-Snapshot([string]$Name, [int]$Width = 1280, [int]$Height = 800) {
    $visual = $window.Content
    $visual.Measure([Windows.Size]::new($Width, $Height))
    $visual.Arrange([Windows.Rect]::new(0, 0, $Width, $Height))
    $visual.UpdateLayout()
    $null = Wait-Dispatcher { $true } 500
    $visual.UpdateLayout()
    $scale = 1.0
    if ($env:SNEAKPEAK_SNAPSHOT_SCALE) { $scale = [double]::Parse($env:SNEAKPEAK_SNAPSHOT_SCALE, [Globalization.CultureInfo]::InvariantCulture) }
    $bitmap = [Windows.Media.Imaging.RenderTargetBitmap]::new([int]($Width * $scale), [int]($Height * $scale), 96 * $scale, 96 * $scale, [Windows.Media.PixelFormats]::Pbgra32)
    $background = [Windows.Media.DrawingVisual]::new()
    $context = $background.RenderOpen()
    $context.DrawRectangle($window.Background, $null, [Windows.Rect]::new(0, 0, $Width, $Height))
    $context.Close()
    $bitmap.Render($background)
    $bitmap.Render($visual)
    $encoder = [Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream = [IO.File]::Create((Join-Path $UiSnapshotDirectory "$Name.png"))
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
}

if ($SmokeTest) {
    if (([Windows.Interop.WindowInteropHelper]::new($window)).EnsureHandle() -eq [IntPtr]::Zero) {
        throw 'The window could not initialize with custom chrome.'
    }
    $window.Width = 1280; $window.Height = 800
    $content = $window.Content
    $content.Measure([Windows.Size]::new(1280, 800)); $content.Arrange([Windows.Rect]::new(0, 0, 1280, 800)); $content.UpdateLayout()
    if ($Folder) {
        if (-not (Wait-Dispatcher { $scanTask.IsCompleted -and (UI 'ScanBanner').Visibility -ne 'Visible' })) { throw 'Folder scan timed out.' }
    }
    if ($files.Items.Count -eq 0) { throw 'No supported test files found.' }
    $content.UpdateLayout()
    $null = Get-Panel
    if (-not $panel) { throw 'The virtualizing tile panel was not created.' }
    Update-ThumbnailBox; Set-PanelMode; $content.UpdateLayout(); Request-Thumbnails
    foreach ($page in 'Settings', 'Health', 'About', 'Gallery', 'Studio', 'Gallery') { Show-Page $page }
    $searchBox.Text = 'sneak-peak-no-matching-test-file'
    Update-View
    if ($files.Items.Count -ne 0) { throw 'Search did not filter the gallery.' }
    $searchBox.Clear(); Update-View
    $content.UpdateLayout()
    $visibleCount = [Math]::Min($files.Items.Count, $panel.LastVisible + 1)
    if (-not (Wait-Dispatcher { $thumbs.PendingCount -eq 0 } 60000)) { throw 'Thumbnails timed out.' }
    $missing = @($files.Items | Select-Object -First $visibleCount | Where-Object { -not $_.Thumbnail })
    [pscustomobject]@{ Check = 'Gallery'; Files = $files.Items.Count; Visible = $visibleCount; Columns = $panel.Columns; MissingThumbnails = ($missing.Name -join ', ') }
    if ($UiSnapshotDirectory) {
        $null = [IO.Directory]::CreateDirectory($UiSnapshotDirectory)
        Update-Status
        Save-Snapshot 'Gallery'
        Save-Snapshot 'Gallery-Narrow' 900 580
    }
    Show-Page Studio
    $content.UpdateLayout()
    $types = @{}
    for ($index = 0; $index -lt $files.Items.Count; $index++) {
        $file = $files.Items[$index]
        if ($types.ContainsKey($file.Type) -and -not $UiSnapshotDirectory) { continue }
        $types[$file.Type] = $true
        $files.SelectedIndex = $index
        Show-Preview
        if (-not $artwork.Source) { throw "$($file.Name): $((UI 'PreviewError').Text)" }
        if ($pageCount -gt 1) {
            $script:pageIndex = 1
            Show-Preview
            if (-not $artwork.Source -or $pageIndex -ne 1) { throw 'Second page failed.' }
            $script:pageIndex = 0
        }
        [pscustomobject]@{ Check = 'Preview'; File = $file.Name; Width = $artwork.Source.PixelWidth; Height = $artwork.Source.PixelHeight; Native = "$($previewImage.NativeWidth)x$($previewImage.NativeHeight)"; Pages = $pageCount }
    }
    if ($UiSnapshotDirectory) {
        $files.SelectedIndex = 0
        if ($env:SNEAKPEAK_SNAPSHOT_FILE) {
            for ($index = 0; $index -lt $files.Items.Count; $index++) {
                if ($files.Items[$index].Name -eq $env:SNEAKPEAK_SNAPSHOT_FILE) { $files.SelectedIndex = $index; $files.ScrollIntoView($files.Items[$index]); break }
            }
        }
        $preferences.ShowInfo = $false
        Show-Preview; Update-Status; Save-Snapshot 'Studio'
        (UI 'QuickDrawer').Visibility = 'Visible'; Save-Snapshot 'Studio-Drawer'; (UI 'QuickDrawer').Visibility = 'Collapsed'
        $preferences.ShowInfo = $true; Update-Info; Show-Preview; Save-Snapshot 'Studio-Info'; $preferences.ShowInfo = $false
        Show-Page Settings; Save-Snapshot 'Settings'
        Show-Page Health; $null = Wait-Dispatcher { (UI 'ExplorerStatus').Text -ne 'Checking...' } 15000; Save-Snapshot 'Health'
        Show-Page About; Save-Snapshot 'About'
        Show-Page Gallery; (UI 'ChipPhotoshop').IsChecked = $true; Save-Snapshot 'Gallery-Filter'; (UI 'ChipAll').IsChecked = $true
    }
    $thumbs.Dispose()
} else {
    $null = $window.ShowDialog()
}
#endregion
