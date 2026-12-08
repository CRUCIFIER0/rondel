<p align="center">
  <img src="website/assets/icon-256.png" width="112" height="112" alt="Rondel icon">
</p>

<h1 align="center">Rondel</h1>

<p align="center">
  <b>Right-click. Pick a slice. Done.</b><br>
  Every file tool you need, in a ring around your cursor. For Mac and Windows.
</p>

<p align="center">
  <a href="https://rondel-app.vercel.app"><b>Website</b></a> ·
  <a href="https://4mjycexslzquaxbd.public.blob.vercel-storage.com/downloads/Rondel.dmg?download=1"><b>Download for macOS</b></a> ·
  <a href="https://4mjycexslzquaxbd.public.blob.vercel-storage.com/downloads/Rondel-Setup.exe?download=1"><b>Download for Windows</b></a>
</p>

<p align="center">
  <img src="docs/hero.png" alt="Rondel's ring open on a PDF, offering DOCX, Pages, PPTX, XLSX, JPG, PNG, EPUB, TXT and Markdown" width="860">
</p>

Hold a key and right-click any file in Finder or File Explorer. A glass ring of actions opens around your cursor. Pick a slice, and a new file appears next to the original: converted, compressed, trimmed, merged, redacted or summarized.

Everything runs on your computer. Nothing is uploaded, and there's no account.

## Three keys, three rings

The key you hold decides which ring opens. A plain right-click still shows the normal menu.

| | Mac | Windows | Opens |
|---|---|---|---|
| **Convert** | ⇧ Shift | Shift | Every format that file can become |
| **Tools** | ⌘ Command | Ctrl | Tools for that kind of file |
| **Any file** | ⌥ Option | Alt | Actions for any file or folder |

<table>
  <tr>
    <td><img src="docs/ring-convert.png" alt="Convert ring on a HEIC photo"></td>
    <td><img src="docs/ring-tools.png" alt="Tools ring on a video"></td>
    <td><img src="docs/ring-any.png" alt="Any-file ring on a folder"></td>
  </tr>
  <tr>
    <td align="center"><b>⇧ Convert</b><br>a HEIC photo</td>
    <td align="center"><b>⌘ Tools</b><br>a video</td>
    <td align="center"><b>⌥ Any file</b><br>a folder</td>
  </tr>
</table>

## What it does

| File type | Convert to | Tools |
|---|---|---|
| **Images**: JPG, PNG, HEIC, WEBP, AVIF, TIFF, BMP, GIF | PNG, JPG, WEBP, HEIC, AVIF, TIFF, BMP, PDF | Compress, resize, remove background, rotate, black & white, blur faces, copy text (OCR), strip metadata |
| **Video**: MP4, MOV, MKV, WEBM, AVI, WMV | MP4, MOV, MKV, WEBM, AVI, WMV, GIF, MP3 | Compress, trim, crop, speed, snapshot, split, mute, blur faces, strip metadata |
| **Audio**: MP3, M4A, WAV, FLAC, OGG, OPUS, AIFF, WMA | M4A, MP3, WAV, FLAC, OGG, OPUS, AIFF, WMA | Compress, normalize, trim, channels, waveform image, bleep, strip metadata |
| **PDF**, including scans | DOCX, Pages, PPTX, XLSX, JPG, PNG, EPUB, TXT, Markdown | Compress, merge, split, rotate, organize pages, protect, unlock, strip metadata |
| **Documents**: DOCX, DOC, RTF, ODT, Markdown, HTML, TXT | PDF, DOCX, Pages, Markdown, HTML, TXT, EPUB, PNG, JPG | Summarize |
| **Books**: EPUB | PDF, DOCX, Pages, TXT, Markdown, HTML | Summarize |
| **Slides**: PPTX, PPT, Keynote, ODP | PDF, JPG, PNG | |
| **Spreadsheets**: XLSX, XLS, ODS, CSV, TSV | ODS, CSV, TSV, PDF | |
| **Subtitles**: SRT, VTT | SRT, VTT, TXT | Summarize |
| **Archives**: ZIP, TAR, TAR.GZ, 7Z, RAR, GZ | ZIP, TAR, GZIP | Extract |
| **Any file or folder** | | Zip, rename a batch, share, copy path, SHA-256, convert a whole folder, flatten, find the largest files |

### And around the ring

- **Batches.** Select as many files as you like before you right-click. One bad file doesn't stop the rest, and you get a plain summary at the end.
- **Background jobs.** A small bubble shows progress where you clicked. Click it to cancel, and nothing half-finished is left behind.
- **Never overwrites.** Results are new files with clear names, like `photo (compressed).jpg`. They go next to the original, or into a folder you choose.
- **History.** Every action is listed: what ran, on which files, how long it took, how much space it saved, and why anything failed.
- **Summaries and transcripts.** Get the gist of a long PDF, a book or a subtitle file. Recordings are transcribed first, on your computer.
- **Organize PDF pages.** Drag thumbnails to reorder, rotate, duplicate or delete pages.
- **Sounds.** Soft clicks as you move between slices, with five sounds to choose from.
- **Shortcuts and Siri (Mac).** Convert Files, Process Files and Summarize File are ready-made actions for your automations.
- **Settings.** General, Output, Quality, Sounds, Permissions & Tools, History and About, in one window.

## Install

### Mac

Requires an Apple silicon Mac with macOS 26 or later.

1. [Download Rondel.dmg](https://4mjycexslzquaxbd.public.blob.vercel-storage.com/downloads/Rondel.dmg?download=1), open it, and drag Rondel to Applications.
2. Open Rondel. It lives in the menu bar, and the Welcome Guide walks you through the rest.
3. When asked, allow **Accessibility** (so Rondel can notice your right-click) and **Automation** for Finder (so it can see which files you selected). Speech Recognition is only needed for Bleep and for summarizing recordings.

> The app isn't notarized yet, so macOS may say it can't check the developer the first time you open it. Open **System Settings → Privacy & Security** and click **Open Anyway**.

### Windows

Requires 64-bit Windows 10 (version 2004) or Windows 11.

1. [Download Rondel-Setup.exe](https://4mjycexslzquaxbd.public.blob.vercel-storage.com/downloads/Rondel-Setup.exe?download=1) and run it. It installs for your account only, so no administrator prompt.
2. Rondel lives in the system tray. Hold Shift, Ctrl or Alt and right-click a file in File Explorer or on the desktop.

> The installer isn't code-signed yet, so SmartScreen may warn you. Click **More info**, then **Run anyway**.

More detail, including what differs from the Mac app, is in [windows/README.md](windows/README.md).

## Build from source

### Mac

You need Xcode 26 (Swift 6.2 or later). To bundle the media tools, you also need [Homebrew](https://brew.sh) with `ffmpeg`, `pandoc` and `webp` installed.

```bash
brew install ffmpeg pandoc webp
./build.sh                 # build, sign, install to ~/Applications and launch
./build.sh --no-run        # build only, into build/Rondel.app
./build.sh --no-tools      # faster dev build that uses Homebrew's tools instead of bundling them
scripts/make_dmg.sh        # package build/Rondel.app into build/Rondel.dmg
```

`build.sh` signs with your Apple Development identity if you have one. A stable identity keeps the Accessibility and Automation permissions valid across rebuilds.

### Windows

```powershell
powershell -ExecutionPolicy Bypass -File windows\scripts\package.ps1
```

You need the .NET 11 SDK. Every push to `windows/` also builds the app and `Rondel-Setup.exe` in [GitHub Actions](.github/workflows/windows.yml).

## Command line

Every action can run headless, which is handy for scripts and for testing:

```bash
Rondel.app/Contents/MacOS/Rondel --cli list                     # every command
Rondel.app/Contents/MacOS/Rondel --cli compress report.pdf
Rondel.app/Contents/MacOS/Rondel --cli video-trim --range 5 20 clip.mov
```

On Windows, the same commands work with `Rondel.exe --cli …`.

## Tests

`scripts/run_tests.py` creates sample files of every type, runs every action through the installed app, and checks each result for real: duration, size, codec, page count, extracted text and archive integrity. It writes a report to `TestRun/report.md`.

```bash
python3 scripts/run_tests.py                       # everything (130 checks)
python3 scripts/run_tests.py pdf video             # only some categories
python3 scripts/run_tests.py --speech              # include speech recognition tests
python3 scripts/run_tests.py --engine=windows-core # run the Windows engine on macOS
```

## Project layout

```
Sources/Rondel/      the Mac app (Swift, SwiftUI and AppKit)
  EventTap.swift       notices modifier + right-click in Finder
  RadialMenu.swift     the Liquid Glass ring
  Orbit.swift          which actions each ring offers
  *Worker.swift        PDF, image, media, document and spreadsheet engines
  Job.swift, Toast.swift, History.swift, SettingsWindow.swift, Intents.swift …
Resources/           Info.plist and the app icon
scripts/             build helpers, DMG packaging, icon generator, test suite
windows/             the Windows version (.NET: Core engine, CLI, WPF app, installer)
website/             rondel-app.vercel.app (static HTML, CSS and JS)
docs/                images for this README
```

## Privacy

Rondel never sends your files anywhere. Conversions, compression, OCR, face blurring, background removal and transcription all run locally. It works offline, has no account, and collects no analytics. It can also strip GPS and camera details from photos, videos, audio and PDFs before you share them.

## Credits

Video and audio are handled by [FFmpeg](https://ffmpeg.org) and documents by [pandoc](https://pandoc.org), both bundled unmodified under the GPL with their licences included. The Windows version also uses PDFium, ImageMagick (Magick.NET), PDFsharp, PdfPig, SharpCompress, ONNX Runtime and Whisper; see [windows/README.md](windows/README.md#licences). The website uses [DM Sans](https://fonts.google.com/specimen/DM+Sans) under the SIL Open Font License.

## Licence

Rondel's own code is released under the [MIT License](LICENSE). The bundled tools listed above keep their own licences.
