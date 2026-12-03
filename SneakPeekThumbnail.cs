using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Reflection;

[assembly: ComVisible(false)]
[assembly: AssemblyVersion("1.0.0.0")]

[ComVisible(true), Guid("B824B49D-22AC-4161-AC8A-9916E8FA3F7F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IInitializeWithStream
{
    void Initialize(IStream stream, uint mode);
}

[ComVisible(true), Guid("E357FCCD-A995-4576-B01F-234630154E96"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IThumbnailProvider
{
    void GetThumbnail(uint edge, out IntPtr bitmap, out uint alpha);
}

[ComVisible(true), Guid("F2CB7029-1389-4AD7-AC34-E313C0565F27"), ClassInterface(ClassInterfaceType.None)]
public sealed class SneakPeekThumbnail : IInitializeWithStream, IThumbnailProvider
{
    private IStream source;
    public void Initialize(IStream stream, uint mode)
    {
        if (source != null) throw new InvalidOperationException();
        source = stream;
    }

    public void GetThumbnail(uint edge, out IntPtr bitmap, out uint alpha)
    {
        bitmap = IntPtr.Zero;
        alpha = 1;
        if (source == null || edge == 0) throw new ArgumentException();
        using (var input = new ShellStream(source))
        using (var image = ReadImage(input, Math.Min(edge, 1024u)))
        {
            double scale = Math.Min(edge, 1024u) / (double)Math.Max(image.Width, image.Height);
            int width = Math.Max(1, (int)Math.Round(image.Width * scale));
            int height = Math.Max(1, (int)Math.Round(image.Height * scale));
            using (var output = new Bitmap(width, height, PixelFormat.Format32bppRgb))
            {
                using (Graphics graphics = Graphics.FromImage(output))
                {
                    graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    graphics.DrawImage(image, 0, 0, width, height);
                }
                bitmap = output.GetHbitmap();
            }
        }
    }

    private static Bitmap ReadImage(Stream input, uint edge)
    {
        var signature = new byte[4];
        if (input.Read(signature, 0, signature.Length) != signature.Length)
            throw new InvalidDataException();
        input.Position = 0;
        if (signature[0] == '%' && signature[1] == 'P' && signature[2] == 'D' && signature[3] == 'F')
        {
            // Windows.Data.Pdf can read on a worker thread. Keep the Shell's IStream
            // on the calling apartment and hand the renderer a managed stream.
            long length = input.Length;
            if (length < 4 || length > 64 * 1024 * 1024) throw new InvalidDataException();
            using (var document = new MemoryStream((int)length))
            {
                input.CopyTo(document);
                document.Position = 0;
                using (var rendered = PdfThumbnail.Render(document, edge))
                using (var image = Image.FromStream(rendered, false, true))
                    return new Bitmap(image);
            }
        }
        try
        {
            using (var thumbnail = new MemoryStream(ReadPhotoshopThumbnail(input)))
            using (var image = Image.FromStream(thumbnail, false, true))
                return new Bitmap(image);
        }
        catch (InvalidDataException)
        {
            input.Position = 0;
            return ReadCompositeBitmap(input);
        }
    }

    private static Bitmap ReadCompositeBitmap(Stream input)
    {
        int width, height;
        var pixels = PsdComposite.Read(input, out width, out height);
        for (int index = 0; index < pixels.Length; index += 3)
        {
            byte red = pixels[index];
            pixels[index] = pixels[index + 2];
            pixels[index + 2] = red;
        }
        var bitmap = new Bitmap(width, height, PixelFormat.Format24bppRgb);
        try
        {
            var data = bitmap.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.WriteOnly, bitmap.PixelFormat);
            try
            {
                for (int row = 0; row < height; row++)
                    Marshal.Copy(pixels, row * width * 3, IntPtr.Add(data.Scan0, row * data.Stride), width * 3);
            }
            finally { bitmap.UnlockBits(data); }
            return bitmap;
        }
        catch
        {
            bitmap.Dispose();
            throw;
        }
    }

    private static byte[] ReadPhotoshopThumbnail(Stream stream)
    {
        // leaveOpen: the caller rewinds this stream to read the composite when no thumbnail is embedded.
        using (var reader = new BinaryReader(stream, System.Text.Encoding.ASCII, true))
        {
            if (Read32(reader) != 0x38425053) throw new InvalidDataException();
            int version = Read16(reader);
            if (version != 1 && version != 2) throw new InvalidDataException();
            stream.Position = 26;
            uint colorLength = Read32(reader);
            stream.Seek(colorLength, SeekOrigin.Current);
            uint resourceLength = Read32(reader);
            long end = stream.Position + resourceLength;
            if (end > stream.Length) throw new InvalidDataException();
            while (stream.Position + 12 <= end)
            {
                if (Read32(reader) != 0x3842494D) throw new InvalidDataException();
                int id = Read16(reader);
                int nameLength = reader.ReadByte() + 1;
                stream.Seek(nameLength - 1 + (nameLength & 1), SeekOrigin.Current);
                uint size = Read32(reader);
                long next = stream.Position + size + (size & 1);
                if (next > end) throw new InvalidDataException();
                if (id == 1036 && size >= 28 && Read32(reader) == 1)
                {
                    stream.Seek(16, SeekOrigin.Current);
                    uint jpegSize = Read32(reader);
                    stream.Seek(4, SeekOrigin.Current);
                    if (jpegSize > size - 28 || jpegSize > 16 * 1024 * 1024)
                        throw new InvalidDataException();
                    return reader.ReadBytes((int)jpegSize);
                }
                stream.Position = next;
            }
            throw new InvalidDataException("No embedded Photoshop thumbnail.");
        }
    }

    private static int Read16(BinaryReader reader)
    {
        return (reader.ReadByte() << 8) | reader.ReadByte();
    }

    private static uint Read32(BinaryReader reader)
    {
        return ((uint)Read16(reader) << 16) | (uint)Read16(reader);
    }
}

internal sealed class ShellStream : Stream
{
    private readonly IStream stream;
    private IntPtr result = Marshal.AllocHGlobal(sizeof(long));
    public ShellStream(IStream stream) { this.stream = stream; }
    public override bool CanRead { get { return true; } }
    public override bool CanSeek { get { return true; } }
    public override bool CanWrite { get { return false; } }
    public override long Length
    {
        get { System.Runtime.InteropServices.ComTypes.STATSTG stat; stream.Stat(out stat, 1); return stat.cbSize; }
    }
    public override long Position
    {
        get { return Seek(0, SeekOrigin.Current); }
        set { Seek(value, SeekOrigin.Begin); }
    }
    public override long Seek(long offset, SeekOrigin origin)
    {
        stream.Seek(offset, (int)origin, result);
        return Marshal.ReadInt64(result);
    }
    public override int Read(byte[] buffer, int offset, int count)
    {
        byte[] target = offset == 0 ? buffer : new byte[count];
        stream.Read(target, count, result);
        int read = Marshal.ReadInt32(result);
        if (offset != 0) Buffer.BlockCopy(target, 0, buffer, offset, read);
        return read;
    }
    public override void Flush() {}
    public override void SetLength(long value) { throw new NotSupportedException(); }
    public override void Write(byte[] buffer, int offset, int count) { throw new NotSupportedException(); }
    protected override void Dispose(bool disposing)
    {
        if (result != IntPtr.Zero) { Marshal.FreeHGlobal(result); result = IntPtr.Zero; }
        base.Dispose(disposing);
    }
}
