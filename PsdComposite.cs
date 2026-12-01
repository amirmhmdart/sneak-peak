using System;
using System.IO;

public static class PsdComposite
{
    public static byte[] Read(string path, out int width, out int height)
    {
        using (var stream = File.OpenRead(path))
            return Read(stream, out width, out height);
    }

    public static byte[] Read(Stream stream, out int width, out int height)
    {
        using (var reader = new BinaryReader(stream, System.Text.Encoding.ASCII, true))
        {
            if (Read32(reader) != 0x38425053)
                throw new InvalidDataException("Unsupported Photoshop format.");
            int version = Read16(reader);
            if (version != 1 && version != 2)
                throw new InvalidDataException("Unsupported Photoshop version.");
            reader.BaseStream.Position = 12;
            int channels = Read16(reader);
            height = checked((int)Read32(reader));
            width = checked((int)Read32(reader));
            int depth = Read16(reader);
            int mode = Read16(reader);
            if (channels != 3 || depth != 8 || mode != 3 ||
                width < 1 || height < 1 || (long)width * height > 25000000)
                throw new InvalidDataException("Unsupported PSD composite.");

            for (int section = 0; section < 3; section++)
            {
                long length = section == 2 && version == 2
                    ? checked((long)(((ulong)Read32(reader) << 32) | Read32(reader)))
                    : Read32(reader);
                if (length > stream.Length - stream.Position) throw new EndOfStreamException();
                stream.Seek(length, SeekOrigin.Current);
            }

            int compression = Read16(reader);
            int[] rowSizes = null;
            if (compression == 1)
            {
                rowSizes = new int[channels * height];
                for (int i = 0; i < rowSizes.Length; i++)
                    rowSizes[i] = version == 2 ? checked((int)Read32(reader)) : Read16(reader);
            }
            else if (compression != 0)
            {
                throw new InvalidDataException("Unsupported PSD compression.");
            }

            var pixels = new byte[width * height * 3];
            var row = new byte[width];
            for (int channel = 0; channel < channels; channel++)
            {
                for (int y = 0; y < height; y++)
                {
                    if (rowSizes != null)
                    {
                        int size = rowSizes[channel * height + y];
                        if (size > width * 4 + 1024) throw new InvalidDataException("Invalid PSD row length.");
                        byte[] packed = reader.ReadBytes(size);
                        if (packed.Length != size) throw new EndOfStreamException();
                        DecodeRow(packed, row);
                    }
                    else
                    {
                        int filled = 0;
                        while (filled < width)
                        {
                            int read = reader.Read(row, filled, width - filled);
                            if (read == 0) throw new EndOfStreamException();
                            filled += read;
                        }
                    }
                    int offset = y * width * 3 + channel;
                    for (int x = 0; x < width; x++)
                        pixels[offset + x * 3] = row[x];
                }
            }
            return pixels;
        }
    }

    private static void DecodeRow(byte[] packed, byte[] row)
    {
        int source = 0;
        int target = 0;
        while (source < packed.Length)
        {
            int control = unchecked((sbyte)packed[source++]);
            if (control == -128) continue;
            int count = control >= 0 ? control + 1 : 1 - control;
            int inputCount = control >= 0 ? count : 1;
            if (target + count > row.Length || source + inputCount > packed.Length)
                throw new InvalidDataException("Invalid PSD compressed row.");
            if (control >= 0)
                Buffer.BlockCopy(packed, source, row, target, count);
            else
                for (int i = 0; i < count; i++) row[target + i] = packed[source];
            source += inputCount;
            target += count;
        }
        if (target != row.Length) throw new InvalidDataException("Incomplete PSD row.");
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
