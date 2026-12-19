<p align="center">
  <img src="docs/images/hero.png" alt="Sneak Peak: a Windows 11 folder where every PSD, AI and PDF file shows its artwork" width="100%">
</p>

<p align="center">
  <a href="https://github.com/amirmhmdart/sneak-peak/releases/latest"><img alt="Download for Windows 11" src="https://img.shields.io/badge/Download-Windows%2011-B7FF00?style=for-the-badge&labelColor=141A08"></a>
  <a href="https://github.com/amirmhmdart/sneak-peak/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/amirmhmdart/sneak-peak?style=for-the-badge&labelColor=1C1C22&color=2A2A30&label=Version"></a>
  <img alt="Formats" src="https://img.shields.io/badge/PSD%20%C2%B7%20PSB%20%C2%B7%20AI%20%C2%B7%20PDF-2A2A30?style=for-the-badge&labelColor=1C1C22">
</p>

<p align="center">
  <b>Stop opening Photoshop just to find the right file.</b><br>
  Sneak Peak draws real artwork thumbnails for Photoshop, Illustrator and PDF files in File Explorer,<br>
  and gives you a fast visual browser for whole folders of design work.
</p>

---

## Thumbnails where you already work

Same folder, same files. Windows shows a generic icon for most creative files, so you open them one by one to find the right design. Sneak Peak puts the artwork itself on the file, with a small app badge for its type. There is nothing new to open: just use your folders as usual.

<p align="center">
  <img src="docs/images/explorer.png" alt="The same Windows folder twice: generic file icons without Sneak Peak, and artwork thumbnails with it" width="100%">
</p>

- Works in every Explorer view, from medium icons to extra large, and in Open and Save dialogs.
- Uses the preview that Photoshop embeds. For PSDs saved without one, Sneak Peak reads the flattened image instead.
- Renders the first page of PDFs and PDF-compatible Illustrator files with the Windows PDF engine.
- Installs for your Windows account only. No administrator rights needed.

## A studio for your design files

Sneak Peak is also an app, for when you want a closer look. Open a folder and every design inside it, subfolders included, is ready to browse. Press <kbd>Space</kbd> to look at one up close.

<p align="center">
  <img src="docs/images/studio.png" alt="Sneak Peak Studio view previewing a festival poster PSD with a filmstrip of files on the left" width="100%">
</p>

- **Large, sharp previews**, with zoom up to 800%, fit to window, and actual size.
- **Multi-page PDFs**: step through pages with <kbd>PgUp</kbd> and <kbd>PgDn</kbd>.
- **Full screen** with <kbd>F11</kbd>, for presenting work to a client.
- **Ambient glow**: the window picks up the colours of the artwork you are viewing.

## See the whole folder at once

<p align="center">
  <img src="docs/images/gallery.png" alt="Sneak Peak Gallery view with a folder list, type filters and a grid of design thumbnails" width="100%">
</p>

- **Instant search** across file names as you type.
- **Filter by type** (Photos, Photoshop, PDF, Illustrator), with live counts.
- **Folder sidebar** to jump into any subfolder.
- **Sort** by name, date, size or type, and **resize** thumbnails with a slider.
- Built for big libraries: tested on 6,000+ files, with thumbnails loaded only for what is on screen.

## The details, when you need them

<p align="center">
  <img src="docs/images/details.png" alt="Details panel showing name, type, dimensions, file size, modified date and folder of the selected PSD" width="100%">
</p>

Press <kbd>I</kbd> for dimensions, page count, file size and location. From there you can open the file in its app, show it in File Explorer, or copy its path.

## Settings that stay out of the way

<p align="center">
  <img src="docs/images/quick-and-health.png" alt="Quick settings drawer next to the Explorer Health page, which shows an example Windows folder and three passing checks" width="100%">
</p>

**Quick settings** keeps the everyday switches one click away. **Explorer Health** checks that thumbnails are working, and **Repair Explorer** registers them again if something is missing. **Refresh folder** asks Explorer to redraw a folder's thumbnails.

## Supported formats

| Format | File Explorer thumbnail | Sneak Peak preview |
| --- | --- | --- |
| **PSD**, Photoshop | Embedded preview or flattened RGB image | Full-resolution flattened image |
| **PSB**, Photoshop Large Document | Embedded preview or flattened RGB image | Embedded preview |
| **AI**, Illustrator (PDF-compatible) | First page | Every page |
| **PDF** | First page | Every page |
| JPG, PNG, GIF, BMP, TIFF, WebP | Handled by Windows | Full resolution, with EXIF rotation |

> Illustrator files must be saved with **Create PDF Compatible File** turned on, which is Illustrator's default.

## Keyboard shortcuts

| Keys | Action | Keys | Action |
| --- | --- | --- | --- |
| <kbd>Space</kbd> | Switch between Gallery and Studio | <kbd>+</kbd> <kbd>-</kbd> | Zoom in and out |
| <kbd>←</kbd> <kbd>→</kbd> <kbd>↑</kbd> <kbd>↓</kbd> | Move through files | <kbd>0</kbd> / <kbd>1</kbd> | Fit, or actual size |
| <kbd>Enter</kbd> | Open in the default app | <kbd>I</kbd> | Show file details |
| <kbd>Ctrl</kbd>+<kbd>F</kbd> | Search | <kbd>PgUp</kbd> <kbd>PgDn</kbd> | Previous or next PDF page |
| <kbd>Ctrl</kbd>+<kbd>O</kbd> | Choose a folder | <kbd>F11</kbd> | Full screen preview |
| <kbd>Esc</kbd> | Back to Gallery | | |

## Install

1. Download **SneakPeak-Setup-0.4.1.exe** from the [latest release](https://github.com/amirmhmdart/sneak-peak/releases/latest).
2. Run it. Leave **Show PSD, PSB, PDF and compatible AI thumbnails in File Explorer** selected.
3. Open any folder in File Explorer with a view that shows thumbnails, such as Large icons.

Requires Windows 11 (64-bit). The installer is not code-signed yet, so Windows SmartScreen may ask you to confirm: choose **More info**, then **Run anyway**.

Run the same installer again to update, repair, or reset Sneak Peak. To remove it, go to **Settings → Apps → Installed apps → Sneak Peak → Uninstall**. Uninstalling also removes the File Explorer integration.

**Privacy.** Sneak Peak works entirely on your PC. It connects to the internet only when you click **Check for updates**, which reads this repository's latest release.

## What's new in 0.4.1

- **Explorer Health** now shows an example of what your Windows folders look like with Sneak Peak.
- **Fixed:** after an update, File Explorer could keep using the previous version's thumbnail provider until its background process closed.
- **Fixed:** the folder button in the title bar was cut off for longer folder names.

### 0.4.0

- **Redesigned app** with a dark glass interface, a Studio view and a Gallery view.
- **Folder sidebar, type filters, sorting and a thumbnail size slider.**
- **Details panel, multi-page PDF navigation, full screen and zoom up to 800%.**
- **Explorer Health page** that checks the Windows setting, the provider and every format, with a button to repair the registration.
- **Faster on large folders**: scanning runs in the background, and only on-screen thumbnails are loaded. Memory use has a fixed limit.
- **Fixed:** File Explorer showed no thumbnail for PSD files saved without an embedded preview.
- **Fixed:** garbled characters such as `â€”` in the interface.

## Build from source

Use **Windows PowerShell 5.1 (64-bit)** on Windows 11. No other tools are needed for the app and the thumbnail provider.

```powershell
# Build the File Explorer thumbnail provider into shell\v10
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build-SneakPeak.ps1

# Run the app
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\SneakPeek.ps1

# Check the provider against a folder of PSD, AI and PDF files without registering it
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Test-ThumbnailProvider.ps1 -Folder "C:\Path\To\Designs"
```

To turn on Explorer thumbnails from source, run `.\Enable-SneakPeekThumbnails.ps1`. Add `-Disable` to remove them, or `-Status` to check them.

To build the installer, install [Inno Setup 6](https://jrsoftware.org/isinfo.php), then run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\installer\Build-Installer.ps1 -InnoCompiler "C:\Program Files (x86)\Inno Setup 6\ISCC.exe"
```

### How it fits together

| Part | Files |
| --- | --- |
| App: WPF window hosted by PowerShell, plus a C# engine compiled and cached on first run | `SneakPeek.ps1`, `SneakPeakWindow.xaml` |
| File Explorer thumbnail provider (C#, `IThumbnailProvider`) | `SneakPeekThumbnail.cs`, `PdfThumbnail.cs`, `PsdComposite.cs` |
| Explorer registration, repair and status, for the current user only | `Enable-SneakPeekThumbnails.ps1` |
| Installer and launcher | `installer\`, `SneakPeakLauncher.cs` |

<sub>The Windows folder images are illustrations. The artwork was made for this README, and every brand shown in it is fictional.</sub>
