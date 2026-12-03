using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Windows.Forms;

[assembly: AssemblyTitle("Sneak Peak")]
[assembly: AssemblyProduct("Sneak Peak")]
[assembly: AssemblyDescription("Preview creative files and enable Windows Explorer thumbnails")]
[assembly: AssemblyVersion("0.4.0.0")]

internal static class SneakPeakLauncher
{
    private static readonly string[] Files =
    {
        "SneakPeek.ps1",
        "SneakPeakWindow.xaml",
        "DesignPreviews.ps1",
        "PsdComposite.cs",
        "Enable-SneakPeekThumbnails.ps1",
        @"shell\v6\SneakPeekNativeOverlay.dll"
    };

    [STAThread]
    private static int Main(string[] arguments)
    {
        bool testing = arguments.Length > 0 && arguments[0] == "--smoke-test";
        bool startup = arguments.Length == 1 && arguments[0] == "--startup";
        try
        {
#if INSTALLED_BUILD
            string installPath = AppDomain.CurrentDomain.BaseDirectory;
#else
            string dataRoot = testing ? Path.GetTempPath() :
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string installPath = Path.Combine(dataRoot, "Sneak Peak", BuildId());
            foreach (string file in Files) Extract(file, installPath);
#endif

            bool changeExplorer = arguments.Length == 1 &&
                (arguments[0] == "--enable-explorer" || arguments[0] == "--disable-explorer");
            string script = changeExplorer ? "Enable-SneakPeekThumbnails.ps1" : "SneakPeek.ps1";
            string command = "-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File " +
                Quote(Path.Combine(installPath, script));
            if (testing) command += " -SmokeTest";
#if INSTALLED_BUILD
            if (!changeExplorer)
                command += " -InstalledExecutable " + Quote(typeof(SneakPeakLauncher).Assembly.Location);
#endif
            if (startup) command += " -Startup";
            if (changeExplorer)
            {
                if (arguments[0] == "--disable-explorer") command += " -Disable -IfRegisteredHere";
                else command += " -Repair";
            }
            else if (!startup && arguments.Length > (testing ? 1 : 0))
            {
                string folder = arguments[testing ? 1 : 0];
                if (!Directory.Exists(folder)) throw new DirectoryNotFoundException(folder);
                command += " -Folder " + Quote(Path.GetFullPath(folder));
            }

            var start = new ProcessStartInfo
            {
                FileName = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
                Arguments = command,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardError = true
            };
            using (var process = Process.Start(start))
            {
                string error = process.StandardError.ReadToEnd();
                process.WaitForExit();
                if (process.ExitCode != 0 && !testing)
                    MessageBox.Show(error, "Sneak Peak", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return process.ExitCode;
            }
        }
        catch (Exception error)
        {
            if (!testing)
                MessageBox.Show(error.Message, "Sneak Peak", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static string BuildId()
    {
        using (var hash = SHA256.Create())
        using (var payload = new MemoryStream())
        {
            foreach (string path in Files)
                using (var resource = OpenResource(path))
                    resource.CopyTo(payload);
            payload.Position = 0;
            return BitConverter.ToString(hash.ComputeHash(payload), 0, 8).Replace("-", "");
        }
    }

    private static Stream OpenResource(string path)
    {
        string name = path.Replace('\\', '/');
        Stream resource = typeof(SneakPeakLauncher).Assembly.GetManifestResourceStream(name);
        if (resource == null) throw new InvalidDataException("Missing embedded file " + name);
        return resource;
    }

    private static void Extract(string path, string installPath)
    {
        string destination = Path.Combine(installPath, path);
        if (File.Exists(destination)) return;
        Directory.CreateDirectory(Path.GetDirectoryName(destination));
        string temporary = destination + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var source = OpenResource(path))
            using (var output = new FileStream(temporary, FileMode.CreateNew))
                source.CopyTo(output);
            try { File.Move(temporary, destination); }
            catch (IOException)
            {
                if (!File.Exists(destination)) throw;
            }
        }
        finally { File.Delete(temporary); }
    }

    private static string Quote(string argument)
    {
        string escaped = Regex.Replace(argument, @"(\\*)""", "$1$1\\\"");
        escaped = Regex.Replace(escaped, @"(\\+)$", "$1$1");
        return "\"" + escaped + "\"";
    }
}
