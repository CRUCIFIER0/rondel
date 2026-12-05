# Rondel for Windows

The Windows version of Rondel: hold a key, right-click any file in **File Explorer**, and a glass ring of actions opens around your cursor. Same actions, rings, settings and history as the Mac app.

| Hold | Right-click opens… |
|---|---|
| **Shift** | Convert: PNG, MP4, DOCX, PDF and more (⇧ on Mac) |
| **Ctrl** | Tools for that file type: compress, trim, organize… (⌘ on Mac) |
| **Alt** | Any file or folder: summarize, zip, rename, share, hash (⌥ on Mac) |

Everything runs on your PC. Files are never uploaded.

## Get it

**Easiest:** GitHub builds it for you. Open the repo's **Actions** tab, then **Windows build**, then the latest run. Under **Artifacts**, download **Rondel-Windows-x64**. Unzip it anywhere and run `Rondel.exe`. Rondel lives in the system tray (bottom-right).

**Build it yourself on Windows:**

1. Install the [.NET 11 SDK](https://dotnet.microsoft.com/download).
2. Run:
   ```powershell
   powershell -ExecutionPolicy Bypass -File windows\scripts\package.ps1
   ```
   Add `-NoModels` to skip the AI models (~150 MB).

The script produces `windows\dist\Rondel\` and `windows\dist\Rondel-Windows-x64.zip`. It's self-contained, so the target PC doesn't need .NET. It also downloads ffmpeg (gyan.dev) and pandoc (GitHub), plus the optional on-device models, from their official sources.

## What's inside

```
windows/
  src/Rondel.Core   every action — PDF, images, video, audio, documents, spreadsheets, subtitles,
                    archives, any-file and folder tools, summaries, job runner, history, settings
  src/Rondel.Cli    cross-platform command line (same --cli commands as the Mac app)
  src/Rondel.App    the Windows app: Explorer hook, ring, toast, Settings, History, Welcome, Organize
  scripts/          package.ps1
```

`Rondel.Core` is cross-platform, so the Mac test suite (`scripts/run_tests.py --engine=windows-core`) runs against it on macOS.

## How it differs from the Mac app

| Mac | Windows |
|---|---|
| ⇧ / ⌘ / ⌥ + right-click in Finder | Shift / Ctrl / Alt + right-click in File Explorer or on the desktop |
| Liquid Glass ring | Frosted-glass ring drawn by Rondel (same shape, animations and hover sounds) |
| Menu bar icon | System tray icon |
| Vision (OCR, faces, background removal) | Windows OCR; on-device ONNX models for faces and background removal |
| Apple speech recognition | Whisper, on-device |
| Apple Intelligence summaries | Rondel's quick extractive summary |
| Pages / Keynote | Word / PowerPoint / Excel (if installed) or LibreOffice |
| AirDrop | Windows Share sheet |
| Quick Look | Opens in the default app |
| Shortcuts / Siri actions | Not on Windows. Script `Rondel.exe --cli …` instead |
| Saving HEIC (built in) | Needs Microsoft's free **HEIF Image Extensions** |

## Testing checklist (on your Windows PC)

1. **Start:** run `Rondel.exe`. The Welcome Guide opens and a Rondel icon appears in the tray.
2. **Rings:** in File Explorer, try Shift + right-click on a photo, Ctrl + right-click on a PDF, and Alt + right-click on any file. The ring opens at the cursor, the hover sound plays, and the slice under the pointer lights up.
3. **Desktop:** do the same on a file on the desktop.
4. **Multi-select:** select 3 photos, then Shift + right-click one of them. The hub says "3 photos".
5. **Convert:** convert a photo to WEBP. A toast shows progress, then the result appears next to the original. Click the toast to show it in Explorer.
6. **Long job:** compress a big video. The toast shows a % ring; click it to cancel.
7. **Batch:** convert a folder of mixed images (Alt + right-click the folder, then Convert All).
8. **Windows-specific:**
   - **OCR:** run "Copy Text" on a screenshot.
   - **Presentations:** convert a PPTX to PDF (needs Office or LibreOffice).
   - **Share:** check the share sheet opens.
   - **HEIC:** convert to HEIC (needs HEIF Image Extensions).
9. **Settings:** open Settings from the tray. Change the hover sound, choose an output folder, and turn a ring off. The changes apply immediately.
10. **History and Organize:** check that History lists your actions, and that Organize on a PDF lets you drag pages to reorder.

If anything misbehaves, the log is at `%APPDATA%\Rondel\Rondel.log` (Settings, then About, then Open Log).

## Licences

Rondel's own code is in this repo. Bundled engines: FFmpeg and pandoc (GPL, bundled unmodified, with their licences in `tools\`), PDFium (BSD), ImageMagick via Magick.NET (Apache-2.0), PDFsharp 6.2 (MIT), PdfPig (Apache-2.0), SharpCompress (MIT), ONNX Runtime (MIT), Whisper.net / whisper.cpp (MIT), NAudio (MIT). QuestPDF is used under its free Community licence, which covers individuals and companies with under $1M annual revenue. Models: U²-Net (Apache-2.0), UltraFace (MIT), Whisper (MIT).
