# Sneak Peak — PSD, AI & PDF Thumbnails for Windows

![Sneak Peak — PSD, AI & PDF thumbnails for Windows](sneak-peak-cover.jpg)

**[Download for Windows 11 (64-bit)](https://github.com/amirmhmdart/sneak-peak/releases/latest/download/SneakPeak-Setup.exe)** · [Latest release](https://github.com/amirmhmdart/sneak-peak/releases/latest) · [Supported formats](#supported-formats) · [Design concepts](#product-design-concepts)

Sneak Peak is a Windows 11 File Explorer thumbnail extension and quick preview viewer for Adobe Photoshop (PSD and PSB), PDF, and PDF-compatible Adobe Illustrator (AI) files. Identify each design by its app icon in the lower-right corner, or open a larger preview in the standalone viewer.

## Install on Windows 11

1. Run the setup and choose an installation folder. The default is `%LOCALAPPDATA%\Programs\Sneak Peak`.
2. Keep **Show thumbnails in File Explorer** selected to enable Explorer previews. A desktop shortcut is optional.
3. Open **Sneak Peak** from the Start Menu. Choose a folder and press **Space** on a file to preview it.

To uninstall, go to **Settings → Apps → Installed apps → Sneak Peak → Uninstall**.

## Supported formats

| Format | File Explorer | Standalone viewer |
| --- | --- | --- |
| PSD | Embedded thumbnail or supported flattened RGB composite | Full composite for supported PSDs, with embedded thumbnail as a fallback |
| PSB | Embedded thumbnail or supported flattened RGB composite | Embedded thumbnail |
| PDF | First-page thumbnail | First-page preview |
| AI | First-page thumbnail from PDF-compatible Illustrator files | First-page preview from PDF-compatible Illustrator files |

The viewer opens the selected file with **Space**. Use **← / →** to switch files and **Esc** to close the preview.

## Product design concepts

These mockups show the proposed visual direction for the installer and viewer. The downloadable release uses the standard Windows setup wizard and the current viewer.

### Installer concept

![Proposed Sneak Peak installer with an option to enable File Explorer thumbnails](setup-concept.jpg)

### Viewer concept

![Proposed Sneak Peak viewer with a thumbnail list and a large creative-file preview](viewer-concept.jpg)

## Run the viewer from source

Use **Windows PowerShell 5.1 (64-bit)** on Windows 11. Run the following from the repository folder:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build-SneakPeak.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\SneakPeek.ps1
```

Choose a folder to browse files. Select **Enable Explorer thumbnails** to register the handler for your Windows account. If another thumbnail provider is registered for a supported extension, setup reports the conflict.

For removal, run the following from the same folder:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Enable-SneakPeekThumbnails.ps1 -Disable
```

## Technical notes

The prototype uses PowerShell and WPF for the viewer, C# for the Windows thumbnail handler, and the Windows PDF renderer for PDF and compatible Illustrator files. The overlay is drawn by File Explorer using the registered file association.
