#!/usr/bin/env python3
"""End-to-end test of every Rondel action, run through the installed app (with its bundled tools).

    python3 scripts/run_tests.py            # build fixtures if needed, run everything
    python3 scripts/run_tests.py --fresh    # rebuild fixtures first
    python3 scripts/run_tests.py pdf video  # only some categories

Creates TestRun/ in the project:
    fixtures/   sample files of every type
    runs/       one folder per test with its inputs and outputs
    report.md   results
Each output is checked for real (duration, size, codec, pages, text, archive integrity, …).
Your Rondel settings are ignored (factory defaults) and your text clipboard is restored afterwards.
"""
import hashlib, json, os, shutil, subprocess, sys, time, zipfile, datetime

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.join(REPO, "TestRun")
FIX = os.path.join(ROOT, "fixtures")
RUNS = os.path.join(ROOT, "runs")
APP = os.path.expanduser("~/Applications/Rondel.app")
RONDEL = os.path.join(APP, "Contents/MacOS/Rondel")
BIN = os.path.join(APP, "Contents/Resources/bin")
FFMPEG, FFPROBE, PANDOC = (os.path.join(BIN, t) for t in ("ffmpeg", "ffprobe", "pandoc"))
HELPER = os.path.join(ROOT, "bin/test_helper")

# --engine windows-core runs the Windows version's engine (windows/src/Rondel.Cli) here, with Homebrew's tools.
ENGINE = next((a.split("=", 1)[1] for a in sys.argv if a.startswith("--engine=")), "mac")
CORE_DLL = os.path.join(REPO, "windows/src/Rondel.Cli/bin/Debug/net11.0/Rondel.Cli.dll")
if ENGINE == "windows-core":
    RONDEL_CMD = ["/opt/homebrew/bin/dotnet", CORE_DLL]
    FFMPEG, FFPROBE, PANDOC = "/opt/homebrew/bin/ffmpeg", "/opt/homebrew/bin/ffprobe", "/opt/homebrew/bin/pandoc"
    ROOT = os.path.join(REPO, "TestRun-windows-core")
    RUNS = os.path.join(ROOT, "runs")
else:
    RONDEL_CMD = [RONDEL]

def _models():
    d = os.path.join(os.path.dirname(CORE_DLL), "tools/models")
    return set(os.listdir(d)) if os.path.isdir(d) else set()

# What the Windows engine can't do on a Mac (or without its optional models).
WINDOWS_CORE_LIMITS = {
    "Scanned PDF → TXT (OCR)": ("skip", "OCR uses Windows' built-in text recognizer — test on Windows"),
    "JPG → HEIC": ("limit", "HEIC needs the HEIF Image Extensions"),
    "Copy text (OCR)": ("limit", "Text recognition isn't available"),
    "PDF → PAGES": ("limit", "Unknown command"),
    "DOCX → PAGES": ("limit", "Unknown command"),
    "PPTX → PDF": ("limit", "Needs PowerPoint or LibreOffice"),
    "PPTX → JPG": ("limit", "Needs PowerPoint or LibreOffice"),
    "PPTX → PNG": ("limit", "Needs PowerPoint or LibreOffice"),
}


def sh(*cmd, cwd=None, timeout=300, check=True):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout)
    if check and r.returncode != 0:
        raise RuntimeError(f"{' '.join(map(str, cmd))}\n{r.stderr[-800:]}")
    return r.stdout


# ---------------------------------------------------------------- fixtures

def build_fixtures():
    shutil.rmtree(FIX, ignore_errors=True)
    os.makedirs(FIX)
    os.makedirs(os.path.dirname(HELPER), exist_ok=True)
    sh("xcrun", "swiftc", "-O", os.path.join(REPO, "scripts/test_helper.swift"), "-o", HELPER, timeout=600)
    sh(HELPER, "fixtures", FIX)
    f = lambda n: os.path.join(FIX, n)

    # images
    sh("sips", "-s", "format", "jpeg", "/Library/User Pictures/Animals/Parrot.heic", "--out", f("photo.jpg"))
    sh("sips", "-s", "format", "heic", f("photo.jpg"), "--out", f("photo.heic"))
    with open(f("broken.jpg"), "w") as fh: fh.write("this is not really a picture")

    # media
    ff = lambda *a: sh(FFMPEG, "-hide_banner", "-loglevel", "error", "-y", *a)
    ff("-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=30:duration=12", "-f", "lavfi", "-i", "sine=frequency=440:duration=12",
       "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", "-metadata", "title=Secret Title", f("clip.mp4"))
    ff("-i", f("clip.mp4"), "-c", "copy", f("clip.mov"))
    ff("-i", f("clip.mp4"), "-vf", "scale=1280:540,pad=1280:720:0:90:black", "-c:a", "copy", f("letterbox.mp4"))
    ff("-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=30:duration=60", "-c:v", "libx264", "-preset", "ultrafast", f("long.mp4"))
    sh("say", "-o", f("speech.aiff"), "Hello there. This is a short recording used to test the audio tools in Rondel.")
    sh("say", "-o", f("swear.aiff"), "This is a damn good test of the bleep feature. Nothing else in this sentence is rude.")
    sh("say", "-o", f("meeting.aiff"), "Welcome to the weekly planning meeting. Revenue grew by eighteen percent this quarter. "
       "The team agreed to hire two more engineers. We will launch the new app in March. Thanks everyone for joining.")
    ff("-i", f("speech.aiff"), "-c:a", "libmp3lame", "-q:a", "2", "-metadata", "artist=Test Artist", f("speech.mp3"))
    ff("-f", "lavfi", "-i", "sine=frequency=300:duration=3", "-f", "lavfi", "-i", "sine=frequency=900:duration=3",
       "-filter_complex", "[0][1]join=inputs=2:channel_layout=stereo", f("stereo.wav"))

    # documents
    html = ("<h1>Project Report</h1><p>Revenue grew by <b>18 percent</b> this quarter. The team shipped three releases.</p>"
            "<ul><li>Europe led growth</li><li>Costs stayed flat</li></ul><p>Next year the budget rises to 4.2 million.</p>")
    open(f("page.html"), "w").write(html)
    sh("textutil", "-convert", "docx", "-output", f("report.docx"), f("page.html"))
    sh("textutil", "-convert", "rtf", "-output", f("memo.rtf"), f("page.html"))
    sh("textutil", "-convert", "odt", "-output", f("letter.odt"), f("page.html"))
    md = ("# Quarterly Notes\n\nRevenue grew by **18 percent** this quarter.\n\n- Europe led growth\n- Costs stayed flat\n\n"
          "| Region | Units |\n|---|---|\n| Europe | 1200 |\n| Asia | 860 |\n\nThe board approved a research budget of 4.2 million.\n")
    open(f("notes.md"), "w").write(md)
    open(f("notes.txt"), "w").write("Revenue grew by 18 percent this quarter. Europe led the growth while costs stayed flat. "
                                    "The board approved a research budget of 4.2 million for next year. Hiring will continue.\n")
    sh(PANDOC, f("notes.md"), "-o", f("book.epub"), "--metadata", "title=Test Book")
    sh(PANDOC, f("notes.md"), "-o", f("deck.pptx"))

    # spreadsheets
    open(f("items.csv"), "w").write('name,qty,price\n"Widget, large",3,9.99\nGadget,10,1.5\n')
    open(f("items.tsv"), "w").write("name\tqty\nWidget\t3\nGadget\t10\n")
    z = zipfile.ZipFile(f("budget.xlsx"), "w")
    z.writestr("[Content_Types].xml", '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>')
    z.writestr("xl/workbook.xml", '<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Q1" sheetId="1" r:id="rId1"/><sheet name="Q2" sheetId="2" r:id="rId2"/></sheets></workbook>')
    z.writestr("xl/_rels/workbook.xml.rels", '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Target="worksheets/sheet2.xml"/></Relationships>')
    z.writestr("xl/sharedStrings.xml", '<?xml version="1.0"?><sst><si><t>Item</t></si><si><t>Cost</t></si><si><t>Rent</t></si></sst>')
    z.writestr("xl/worksheets/sheet1.xml", '<?xml version="1.0"?><worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row><row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>1200</v></c></row></sheetData></worksheet>')
    z.writestr("xl/worksheets/sheet2.xml", '<?xml version="1.0"?><worksheet><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>Food</t></is></c><c r="B1"><v>300.5</v></c></row></sheetData></worksheet>')
    z.close()

    # subtitles
    cues = ["Hello <i>world</i>", "Second line\nwraps here", "Welcome back to the quarterly review.",
            "Revenue grew by eighteen percent compared with last year.", "Most of that growth came from customers in Europe.",
            "Costs stayed flat, so our margin improved.", "Next quarter we will open a new office in Frankfurt.",
            "Thanks for watching, and see you next time."]
    srt = "".join(f"{n+1}\n00:00:{n*3+1:02},000 --> 00:00:{n*3+3:02},500\n{c}\n\n" for n, c in enumerate(cues))
    open(f("movie.srt"), "w").write(srt)
    open(f("movie.vtt"), "w").write("WEBVTT\n\n00:00:01.000 --> 00:00:03.500\nHello world\n\n00:00:04.000 --> 00:00:06.000\nSecond line\n")

    # archives and folders
    proj = f("proj"); os.makedirs(os.path.join(proj, "sub"))
    open(os.path.join(proj, "a.txt"), "w").write("alpha\n"); open(os.path.join(proj, "sub/b.txt"), "w").write("beta\n")
    sh("zip", "-r", "-q", f("proj.zip"), "proj", cwd=FIX)
    sh("tar", "-cf", f("proj.tar"), "proj", cwd=FIX)
    sh("tar", "-czf", f("proj.tar.gz"), "proj", cwd=FIX)
    shutil.copy(f("notes.txt"), f("single.txt")); sh("gzip", f("single.txt"))
    shutil.rmtree(proj)
    album = f("album"); os.makedirs(os.path.join(album, "day1")); os.makedirs(os.path.join(album, "day2"))
    shutil.copy(f("photo.jpg"), os.path.join(album, "day1/beach.jpg"))
    shutil.copy(f("photo.heic"), os.path.join(album, "day2/sunset.heic"))
    shutil.copy(f("speech.mp3"), os.path.join(album, "day2/voice.mp3"))
    shutil.copy(f("report.docx"), os.path.join(album, "notes.docx"))


# ---------------------------------------------------------------- inspectors

def probe(p):
    out = json.loads(sh(FFPROBE, "-v", "error", "-show_entries",
                        "format=duration:format_tags=title,artist:stream=codec_type,codec_name,width,height,channels", "-of", "json", p))
    s = out.get("streams", [])
    v = next((x for x in s if x["codec_type"] == "video"), None)
    a = next((x for x in s if x["codec_type"] == "audio"), None)
    return {"dur": float(out.get("format", {}).get("duration", 0) or 0), "v": v and v["codec_name"], "a": a and a["codec_name"],
            "w": v and v.get("width"), "h": v and v.get("height"), "ch": a and a.get("channels"),
            "tags": out.get("format", {}).get("tags", {})}

def img(p):
    o = sh("sips", "-g", "pixelWidth", "-g", "pixelHeight", "-g", "hasAlpha", "-g", "format", p)
    get = lambda k: o.split(k + ": ")[1].split("\n")[0].strip() if k + ": " in o else None
    return {"w": int(get("pixelWidth") or 0), "h": int(get("pixelHeight") or 0), "alpha": get("hasAlpha") == "yes", "fmt": get("format")}

def pdf(p): return json.loads(sh(HELPER, "pdfinfo", p))

def text(p):
    ext = p.rsplit(".", 1)[-1].lower()
    if ext in ("docx", "odt", "rtf", "html", "doc"): return sh("textutil", "-convert", "txt", "-stdout", p)
    if ext == "pdf": return pdf(p)["text"]
    if ext == "epub": return sh(PANDOC, p, "-t", "plain")
    return open(p, encoding="utf-8", errors="replace").read()

def size(p):
    if os.path.isdir(p): return sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(p) for f in fs)
    return os.path.getsize(p)

def files_in(p): return sorted(os.path.join(d, f) for d, _, fs in os.walk(p) for f in fs if not f.startswith("."))

def zip_ok(p):
    with zipfile.ZipFile(p) as z: return z.testzip() is None and len(z.namelist()) > 0

def basic_check(p):
    """Generic validity check by file type. Returns a short description or raises."""
    if os.path.isdir(p):
        fs = files_in(p)
        assert fs, "empty folder"
        basic_check(fs[0])
        return f"{len(fs)} files"
    assert os.path.getsize(p) > 0, "empty file"
    ext = p.rsplit(".", 1)[-1].lower() if "." in os.path.basename(p) else ""
    if p.endswith(".tar.gz"): sh("tar", "-tzf", p); return "valid tar.gz"
    if ext in ("png", "jpg", "jpeg", "heic", "avif", "tiff", "bmp", "webp") and ext != "webp":
        i = img(p); assert i["w"] > 0, "unreadable image"; return f"{i['w']}×{i['h']}"
    if ext == "webp":
        assert open(p, "rb").read(12)[8:12] == b"WEBP", "not WebP"; return "WebP"
    if ext in ("mp4", "mov", "mkv", "webm", "avi", "wmv", "gif", "mp3", "m4a", "wav", "flac", "ogg", "opus", "aiff", "wma"):
        m = probe(p); assert m["dur"] > 0 or ext == "gif", "no duration"
        return f"{m['v'] or ''}{'+' if m['v'] and m['a'] else ''}{m['a'] or ''} {m['dur']:.1f}s".strip()
    if ext == "pdf":
        i = pdf(p); assert "error" not in i, "unreadable PDF"; return f"{i['pages']} pages"
    if ext in ("docx", "xlsx", "pptx", "epub", "ods", "zip"):
        assert zip_ok(p), "corrupt zip container"; return "valid " + ext.upper()
    if ext == "tar": sh("tar", "-tf", p); return "valid tar"
    if ext in ("odt", "rtf", "html"): assert text(p).strip(), "no text"; return "readable"
    return f"{os.path.getsize(p)} bytes"


# ---------------------------------------------------------------- tests

T = []  # (category, name, command, inputs, options, check, expectation)

SPEECH = "--speech" in sys.argv

def test(cat, name, cmd, inputs, opts=(), check=None, expect=None, speech=False):
    """expect: None = must succeed; ("fail", text) = must fail with text; ("limit", reason) = known limitation.
    speech: needs Speech Recognition — runs only with --speech, launched as the app so the prompt names Rondel."""
    if speech and not SPEECH:
        expect = ("skip", "Needs Speech Recognition permission — run with --speech")
    T.append(dict(cat=cat, name=name, cmd=cmd, inputs=list(inputs), opts=list(opts), check=check, expect=expect, speech=speech))

def near(a, b, tol): return abs(a - b) <= tol

# PDF tools
test("PDF tools", "Compress", "compress", ["photos.pdf"],
     check=lambda o, i: (size(o[0]) < size(i[0]) * 0.3, f"{size(i[0])//1024} KB → {size(o[0])//1024} KB"))
test("PDF tools", "Merge", "merge", ["report.pdf", "appendix.pdf"], check=lambda o, i: (pdf(o[0])["pages"] == 5, f"{pdf(o[0])['pages']} pages"))
test("PDF tools", "Split pages", "split", ["report.pdf"], check=lambda o, i: (len(files_in(o[0])) == 3, f"{len(files_in(o[0]))} PDFs"))
test("PDF tools", "Rotate 90°", "rotate", ["report.pdf"], check=lambda o, i: (pdf(o[0])["rotation"] == 90, "rotation 90°"))
test("PDF tools", "To images", "images", ["report.pdf"], check=lambda o, i: (len(files_in(o[0])) == 3, f"{len(files_in(o[0]))} PNGs"))
test("PDF tools", "Extract text", "text", ["report.pdf"], check=lambda o, i: ("revenue" in text(o[0]).lower(), "text found"))
test("PDF tools", "Protect", "protect", ["report.pdf"], ["--password", "s3cret"], check=lambda o, i: (pdf(o[0])["locked"], "locked"))
test("PDF tools", "Unlock", "unlock", ["locked.pdf"], ["--password", "rondel"],
     check=lambda o, i: (not pdf(o[0])["locked"] and pdf(o[0])["pages"] == 2, "unlocked, 2 pages"))
test("PDF tools", "Unlock (wrong password)", "unlock", ["locked.pdf"], ["--password", "nope"], expect=("fail", "Wrong password"))
test("PDF tools", "Strip metadata", "metadata", ["report.pdf"],
     check=lambda o, i: (not ({"Title", "Author", "Keywords"} & set(pdf(o[0])["attributes"])), "no title/author/keywords"))

# PDF convert
test("PDF convert", "PDF → DOCX", "pdf-docx", ["report.pdf"], check=lambda o, i: ("revenue" in text(o[0]).lower(), "text kept"))
test("PDF convert", "PDF → PPTX", "pdf-pptx", ["report.pdf"],
     check=lambda o, i: (len([n for n in zipfile.ZipFile(o[0]).namelist() if n.startswith("ppt/slides/slide")]) == 3, "3 slides"))
def xlsx_cells(p):
    z = zipfile.ZipFile(p); return " ".join(z.read(n).decode() for n in z.namelist() if n.startswith("xl/worksheets/"))
test("PDF convert", "PDF → XLSX (table)", "pdf-xlsx", ["table.pdf"],
     check=lambda o, i: (all(w in xlsx_cells(o[0]) for w in ["Europe", "Widget", "54000", "Americas"]), "rows & numbers found"))
test("PDF convert", "PDF → JPG", "pdf-jpg", ["report.pdf"], check=lambda o, i: (len(files_in(o[0])) == 3, "3 JPGs"))
test("PDF convert", "PDF → PNG", "pdf-png", ["report.pdf"], check=lambda o, i: (len(files_in(o[0])) == 3, "3 PNGs"))
test("PDF convert", "PDF → EPUB", "pdf-epub", ["report.pdf"], check=lambda o, i: ("revenue" in text(o[0]).lower(), "text kept"))
test("PDF convert", "PDF → TXT", "pdf-txt", ["report.pdf"], check=lambda o, i: ("revenue" in text(o[0]).lower(), "text kept"))
test("PDF convert", "PDF → MD", "pdf-md", ["report.pdf"], check=lambda o, i: ("revenue" in text(o[0]).lower(), "text kept"))
test("PDF convert", "Scanned PDF → TXT (OCR)", "pdf-txt", ["scanned.pdf"], check=lambda o, i: ("INVOICE 4821" in text(o[0]).upper(), "OCR read invoice"))
test("PDF convert", "PDF → PAGES", "pdf-pages", ["report.pdf"], expect=("limit", "Needs the Pages app"))

# Image convert
for fmt in ["png", "jpg", "webp", "heic", "avif", "tiff", "bmp"]:
    test("Image convert", f"JPG → {fmt.upper()}" if fmt != "jpg" else "HEIC → JPG", f"to-{'jpeg' if fmt == 'jpg' else fmt}",
         ["photo.heic" if fmt == "jpg" else "photo.jpg"], check=lambda o, i: (True, basic_check(o[0])))
test("Image convert", "Transparent PNG → JPG (white bg)", "to-jpeg", ["text.png"], check=lambda o, i: (not img(o[0])["alpha"], "flattened, no alpha"))
test("Image convert", "Images → one PDF", "to-pdf", ["photo.jpg", "text.png"], check=lambda o, i: (pdf(o[0])["pages"] == 2, "2 pages"))
test("Image convert", "Batch with a broken file", "to-webp", ["photo.jpg", "text.png", "big.png", "broken.jpg"],
     check=lambda o, i: (len(o) == 3, "3 converted, broken one reported"), expect=("partial", "1 failed"))

# Image tools
test("Image tools", "Compress", "img-compress", ["big.png"], check=lambda o, i: (size(o[0]) < size(i[0]), f"{size(i[0])//1024} KB → {size(o[0])//1024} KB"))
test("Image tools", "Resize 50%", "img-resize", ["photo.jpg"], check=lambda o, i: (img(o[0])["w"] == img(i[0])["w"] // 2, f"{img(o[0])['w']}px wide"))
test("Image tools", "Remove background", "img-removeBackground", ["photo.jpg"], check=lambda o, i: (img(o[0])["alpha"], "transparent PNG"))
test("Image tools", "Rotate", "img-rotate", ["text.png"], check=lambda o, i: ((img(o[0])["w"], img(o[0])["h"]) == (400, 1200), "400×1200"))
test("Image tools", "Black & white", "img-grayscale", ["photo.jpg"], check=lambda o, i: (True, basic_check(o[0])))
test("Image tools", "Copy text (OCR)", "img-copyText", ["text.png"], check=lambda o, i: ("Invoice" in sh("pbpaste"), "text on clipboard"))
test("Image tools", "Strip metadata", "img-stripMetadata", ["photo.jpg"], check=lambda o, i: (True, basic_check(o[0])))
test("Image tools", "Blur faces", "img-blurFaces", ["photo.jpg"], expect=("limit", "No faces found"))

# Video convert
for fmt, vc in [("mkv", "h264"), ("webm", "vp9"), ("avi", "mpeg4"), ("wmv", "wmv2"), ("mov", "h264"), ("gif", "gif"), ("mp3", None)]:
    test("Video convert", f"MP4 → {fmt.upper()}", f"media-{fmt}", ["clip.mp4"],
         check=lambda o, i, vc=vc: (probe(o[0])["v"] == vc and (vc == "gif" or near(probe(o[0])["dur"], 12, 0.5)), basic_check(o[0])))
test("Video convert", "MOV → MP4 (rewrap)", "media-mp4", ["clip.mov"], check=lambda o, i: (probe(o[0])["v"] == "h264", basic_check(o[0])))

# Video tools
test("Video tools", "Compress", "video-compress", ["clip.mp4"], check=lambda o, i: (size(o[0]) < size(i[0]), f"{size(i[0])//1024} KB → {size(o[0])//1024} KB"))
test("Video tools", "Strip metadata", "video-metadata", ["clip.mp4"], check=lambda o, i: ("title" not in probe(o[0])["tags"], "title tag removed"))
test("Video tools", "Mute", "video-mute", ["clip.mp4"], check=lambda o, i: (probe(o[0])["a"] is None, "no audio track"))
test("Video tools", "Trim 2s–5s", "video-trim", ["clip.mp4"], ["--range", "2", "5"], check=lambda o, i: (near(probe(o[0])["dur"], 3, 0.15), f"{probe(o[0])['dur']:.2f}s"))
test("Video tools", "Crop: remove black bars", "video-crop", ["letterbox.mp4"], ["--choice", "0"], check=lambda o, i: ((probe(o[0])["w"], probe(o[0])["h"]) == (1280, 540), "1280×540"))
test("Video tools", "Crop: square", "video-crop", ["clip.mp4"], ["--choice", "1"], check=lambda o, i: (probe(o[0])["w"] == probe(o[0])["h"] == 720, "720×720"))
test("Video tools", "Crop: 9:16", "video-crop", ["clip.mp4"], ["--choice", "2"], check=lambda o, i: (near(probe(o[0])["w"] / probe(o[0])["h"], 9 / 16, 0.01), f"{probe(o[0])['w']}×{probe(o[0])['h']}"))
test("Video tools", "Speed 2×", "video-speed", ["clip.mp4"], ["--choice", "3"], check=lambda o, i: (near(probe(o[0])["dur"], 6, 0.3), f"{probe(o[0])['dur']:.2f}s"))
test("Video tools", "Snapshot: middle frame", "video-snapshot", ["clip.mp4"], ["--choice", "0"], check=lambda o, i: (img(o[0])["w"] == 1280, "1280×720 PNG"))
test("Video tools", "Snapshot: contact sheet", "video-snapshot", ["clip.mp4"], ["--choice", "2"], check=lambda o, i: (True, basic_check(o[0])))
test("Video tools", "Snapshot: every 10 s", "video-snapshot", ["clip.mp4"], ["--choice", "3"], check=lambda o, i: (len(files_in(o[0])) >= 1, f"{len(files_in(o[0]))} frames"))
test("Video tools", "Split into 2", "video-split", ["clip.mp4"], ["--choice", "0"],
     check=lambda o, i: ([round(probe(p)["dur"]) for p in files_in(o[0])] == [6, 6], " + ".join(f"{probe(p)['dur']:.1f}s" for p in files_in(o[0]))))
test("Video tools", "Blur faces", "video-redact", ["clip.mp4"], expect=("limit", "No faces found"))
test("Video tools", "Cancel mid-way", "video-compress", ["long.mp4"], ["--cancel-after", "1.5"], expect=("fail", "Cancelled"),
     check=lambda o, i: (not os.path.exists(i[0].replace(".mp4", " (compressed).mp4")), "no partial file left"))

# Audio convert
for fmt, ac in [("m4a", "aac"), ("mp3", "mp3"), ("wav", "pcm_s16le"), ("flac", "flac"), ("ogg", "vorbis"), ("opus", "opus"), ("wma", "wmav2")]:
    test("Audio convert", f"AIFF → {fmt.upper()}", f"media-{fmt}", ["speech.aiff"], check=lambda o, i, ac=ac: (probe(o[0])["a"] == ac, basic_check(o[0])))
test("Audio convert", "MP3 → AIFF", "media-aiff", ["speech.mp3"], check=lambda o, i: (probe(o[0])["a"] == "pcm_s16be", basic_check(o[0])))

# Audio tools
test("Audio tools", "Compress", "audio-compress", ["speech.aiff"], check=lambda o, i: (size(o[0]) < size(i[0]), f"{size(i[0])//1024} KB → {size(o[0])//1024} KB"))
test("Audio tools", "Strip metadata", "audio-metadata", ["speech.mp3"], check=lambda o, i: ("artist" not in probe(o[0])["tags"], "artist tag removed"))
test("Audio tools", "Normalize", "audio-normalize", ["speech.mp3"], check=lambda o, i: (True, basic_check(o[0])))
test("Audio tools", "Waveform image", "audio-visualize", ["speech.mp3"], check=lambda o, i: (img(o[0])["w"] == 2400, "2400×600 PNG"))
test("Audio tools", "Trim", "audio-trim", ["speech.mp3"], ["--range", "0.5", "2"], check=lambda o, i: (near(probe(o[0])["dur"], 1.5, 0.15), f"{probe(o[0])['dur']:.2f}s"))
for c, (label, ch) in enumerate([("mono", 1), ("stereo copy", 2), ("swap L/R", 2), ("left only", 1), ("right only", 1)]):
    test("Audio tools", f"Channels: {label}", "audio-channels", ["stereo.wav"], ["--choice", str(c)], check=lambda o, i, ch=ch: (probe(o[0])["ch"] == ch, f"{probe(o[0])['ch']} ch"))
test("Audio tools", "Bleep profanity", "audio-bleep", ["swear.aiff"], speech=True,
     check=lambda o, i: (near(probe(o[0])["dur"], probe(i[0])["dur"], 0.3), "bleeped copy, same length"))

# Documents
for fmt in ["pdf", "txt", "md", "html", "epub", "png", "jpg"]:
    test("Documents", f"DOCX → {fmt.upper()}", f"doc-{fmt}", ["report.docx"],
         check=lambda o, i, fmt=fmt: (fmt in ("png", "jpg") or "revenue" in text(o[0] if fmt != "md" else o[0]).lower(), basic_check(o[0])))
test("Documents", "RTF → DOCX", "doc-docx", ["memo.rtf"], check=lambda o, i: ("revenue" in text(o[0]).lower(), "text kept"))
test("Documents", "ODT → PDF", "doc-pdf", ["letter.odt"], check=lambda o, i: ("revenue" in text(o[0]).lower(), basic_check(o[0])))
test("Documents", "Markdown → PDF", "doc-pdf", ["notes.md"], check=lambda o, i: ("revenue" in text(o[0]).lower(), basic_check(o[0])))
test("Documents", "Markdown → DOCX", "doc-docx", ["notes.md"], check=lambda o, i: ("revenue" in text(o[0]).lower(), "text kept"))
test("Documents", "HTML → EPUB", "doc-epub", ["page.html"], check=lambda o, i: ("revenue" in text(o[0]).lower(), "text kept"))
test("Documents", "DOCX → PAGES", "doc-pages", ["report.docx"], expect=("limit", "Needs the Pages app"))
for fmt in ["pdf", "docx", "txt", "md", "html"]:
    test("EPUB", f"EPUB → {fmt.upper()}", f"doc-{fmt}", ["book.epub"], check=lambda o, i: ("revenue" in text(o[0]).lower(), basic_check(o[0])))

# Presentations
for fmt in ["pdf", "jpg", "png"]:
    test("Presentations", f"PPTX → {fmt.upper()}", f"slides-{fmt}", ["deck.pptx"], expect=("limit", "Needs Keynote or LibreOffice"))

# Spreadsheets
test("Spreadsheets", "CSV → ODS", "sheet-ods", ["items.csv"], check=lambda o, i: (zip_ok(o[0]) and b"Widget, large" in zipfile.ZipFile(o[0]).read("content.xml"), "quoted comma kept"))
test("Spreadsheets", "CSV → TSV", "sheet-tsv", ["items.csv"], check=lambda o, i: ("Widget, large\t3\t9.99" in text(o[0]), "columns intact"))
test("Spreadsheets", "CSV → PDF", "sheet-pdf", ["items.csv"], check=lambda o, i: ("Gadget" in text(o[0]), basic_check(o[0])))
test("Spreadsheets", "XLSX → CSV (2 sheets)", "sheet-csv", ["budget.xlsx"],
     check=lambda o, i: (len(o) == 2 and "Rent,1200" in text(sorted(o)[0]), f"{len(o)} CSVs"))
test("Spreadsheets", "XLSX → ODS", "sheet-ods", ["budget.xlsx"], check=lambda o, i: (zip_ok(o[0]), "valid ODS"))
test("Spreadsheets", "XLSX → PDF", "sheet-pdf", ["budget.xlsx"], check=lambda o, i: ("Rent" in text(o[0]), basic_check(o[0])))
test("Spreadsheets", "TSV → CSV", "sheet-csv", ["items.tsv"], check=lambda o, i: ("Widget,3" in text(o[0]), "converted"))

# Subtitles
test("Subtitles", "SRT → VTT", "sub-vtt", ["movie.srt"], check=lambda o, i: (text(o[0]).startswith("WEBVTT") and "00:00:01.000 --> 00:00:03.500" in text(o[0]), "timings kept"))
test("Subtitles", "SRT → TXT", "sub-txt", ["movie.srt"], check=lambda o, i: ("Hello world" in text(o[0]) and "<i>" not in text(o[0]), "tags stripped"))
test("Subtitles", "VTT → SRT", "sub-srt", ["movie.vtt"], check=lambda o, i: ("00:00:01,000 --> 00:00:03,500" in text(o[0]), "timings kept"))

# Archives
test("Archives", "Extract ZIP", "extract", ["proj.zip"], check=lambda o, i: (len(files_in(o[0])) == 2, "2 files"))
test("Archives", "Extract TAR.GZ", "extract", ["proj.tar.gz"], check=lambda o, i: (len(files_in(o[0])) == 2, "2 files"))
test("Archives", "Extract single .gz file", "extract", ["single.txt.gz"], check=lambda o, i: ("Revenue" in text(o[0]), "decompressed"))
test("Archives", "ZIP → TAR", "archive-tar", ["proj.zip"], check=lambda o, i: (True, basic_check(o[0])))
test("Archives", "ZIP → TAR.GZ", "archive-gzip", ["proj.zip"], check=lambda o, i: (True, basic_check(o[0])))
test("Archives", "TAR.GZ → ZIP (no __MACOSX)", "archive-zip", ["proj.tar.gz"],
     check=lambda o, i: (not any("__MACOSX" in n for n in zipfile.ZipFile(o[0]).namelist()), "clean zip"))

# Any-file ring
test("Any file", "Zip two files", "file-zip", ["photo.jpg", "notes.txt"], check=lambda o, i: (len(zipfile.ZipFile(o[0]).namelist()) == 2, "2 entries"))
test("Any file", "SHA-256", "file-hash", ["photo.jpg"],
     check=lambda o, i: (sh("pbpaste").strip() == hashlib.sha256(open(i[0], "rb").read()).hexdigest(), "matches shasum"))
test("Any file", "Rename with numbering", "file-rename", ["notes.txt", "items.csv", "movie.srt"], ["--text", "Doc ###"],
     check=lambda o, i: (sorted(os.path.basename(p) for p in o) == ["Doc 001.csv", "Doc 002.srt", "Doc 003.txt"], ", ".join(sorted(os.path.basename(p) for p in o))))
for src in ["report.pdf", "report.docx", "book.epub", "movie.srt", "notes.txt"]:
    test("Summarize", f"Summarize {src.split('.')[-1].upper()}", "file-summarize", [src],
         check=lambda o, i: (len(open(o[0]).read()) > 60 and "- " in open(o[0]).read(), open(o[0]).read().splitlines()[2][:70] + "…"))
test("Summarize", "Summarize a recording", "file-summarize", ["meeting.aiff"], speech=True,
     check=lambda o, i: (any(p.endswith("(transcript).txt") and "revenue" in open(p).read().lower() for p in o), "transcribed & summarized"))

# Folder ring
test("Folders", "Zip folder", "folder-zip", ["album"], check=lambda o, i: (len(zipfile.ZipFile(o[0]).namelist()) >= 4, "zipped"))
test("Folders", "Convert all images → PNG", "folder-batchConvert", ["album"], ["--text", "image:png"],
     check=lambda o, i: (sorted(os.path.relpath(p, o[0]) for p in files_in(o[0])) == ["day1/beach.png", "day2/sunset.png"], "sub-folders mirrored"))
test("Folders", "Convert all audio → M4A", "folder-batchConvert", ["album"], ["--text", "audio:m4a"],
     check=lambda o, i: (len(files_in(o[0])) == 1, "1 file"))
test("Folders", "Flatten", "folder-flatten", ["album"], check=lambda o, i: (len(os.listdir(o[0])) == 4, f"{len(os.listdir(o[0]))} files, flat"))
test("Folders", "Rename folder", "folder-rename", ["album"], ["--text", "Holiday 2026"], check=lambda o, i: (os.path.basename(o[0]) == "Holiday 2026", "renamed"))

MANUAL = [("Any file", "Copy Path, AirDrop, Quick Look, Reveal"), ("Folders", "Copy Path, Largest Files window"),
          ("PDF tools", "Organize window (drag to reorder)"), ("App", "Rings, hover sounds, toast progress/cancel button, History, Settings, Welcome Guide, Shortcuts actions")]


# ---------------------------------------------------------------- runner

def run(t):
    work = os.path.join(RUNS, t["cat"].replace(" ", "_"), t["name"].replace("/", "-").replace(" ", "_"))
    shutil.rmtree(work, ignore_errors=True); os.makedirs(work)
    inputs = []
    for n in t["inputs"]:
        src, dst = os.path.join(FIX, n), os.path.join(work, n)
        (shutil.copytree if os.path.isdir(src) else shutil.copy2)(src, dst)
        inputs.append(dst)
    exp = t["expect"]
    if ENGINE == "windows-core":
        m = _models()
        if t["name"] in WINDOWS_CORE_LIMITS: exp = WINDOWS_CORE_LIMITS[t["name"]]
        elif t["cmd"] == "img-removeBackground" and "u2netp.onnx" not in m: exp = ("limit", "needs the U²-Net model")
        elif t["cmd"] in ("img-blurFaces", "video-redact") and "ultraface.onnx" not in m: exp = ("limit", "needs the face model")
        elif t["speech"]: exp = None if any(x.startswith("ggml-") for x in m) else ("limit", "needs the Whisper model")
        t = {**t, "speech": False}  # the Windows engine runs speech itself (Whisper), not through the Mac app
    if exp and exp[0] == "skip":
        return dict(status="skip", note=exp[1], secs=0, msg="")
    start = time.time()
    if t["speech"]:
        # Launch through LaunchServices so macOS attributes the permission prompt to Rondel, not this script.
        out_f, err_f = os.path.join(work, ".stdout"), os.path.join(work, ".stderr")
        code = subprocess.run(["open", "-n", "-W", "--env", "RONDEL_FACTORY_DEFAULTS=1", "--stdout", out_f, "--stderr", err_f,
                               APP, "--args", "--cli", t["cmd"], *t["opts"], *inputs], timeout=900).returncode
        stdout = open(out_f).read() if os.path.exists(out_f) else ""
        r = subprocess.CompletedProcess([], 1 if stdout.startswith("Error") else code, stdout,
                                        open(err_f).read() if os.path.exists(err_f) else "")
    else:
        r = subprocess.run([*RONDEL_CMD, "--cli", t["cmd"], *t["opts"], *inputs], cwd=work, capture_output=True, text=True, timeout=600,
                           env={**os.environ, "RONDEL_FACTORY_DEFAULTS": "1", "DOTNET_ROOT": "/opt/homebrew/opt/dotnet/libexec"})
    secs = time.time() - start
    lines = [l for l in r.stdout.splitlines() if "CFURLGetFSRef" not in l and "attributedStringScaled" not in l]
    outputs = [l.split("→ ", 1)[1].strip() for l in lines if l.strip().startswith("→")]
    msg = next((l for l in lines if l and not l.startswith(" ")), r.stderr.strip()[-160:])
    res = dict(secs=secs, msg=msg, outputs=outputs, code=r.returncode)

    if exp and exp[0] == "limit":
        res.update(status="limit" if exp[1].lower() in msg.lower() else "fail", note=exp[1] if exp[1].lower() in msg.lower() else f"expected “{exp[1]}”")
        return res
    if exp and exp[0] == "fail":
        ok = exp[1].lower() in msg.lower() and r.returncode != 0
        note = f"failed as expected: {exp[1]}"
        if ok and t["check"]:
            try:
                ok2, extra = t["check"](outputs, inputs); ok = ok and ok2; note += f"; {extra}"
            except Exception as e:
                ok, note = False, f"check error: {e}"
        res.update(status="pass" if ok else "fail", note=note if ok else f"expected failure “{exp[1]}”, got: {msg}")
        return res
    if r.returncode != 0 and not (exp and exp[0] == "partial"):
        res.update(status="fail", note=msg); return res
    try:
        if not outputs and t["cmd"] not in ("file-hash", "img-copyText"):
            raise AssertionError("no output files")
        for o in outputs: assert os.path.exists(o), f"missing {os.path.basename(o)}"
        ok, note = t["check"](outputs, inputs) if t["check"] else (True, basic_check(outputs[0]))
        if exp and exp[0] == "partial":
            ok = ok and exp[1] in msg; note = f"{note}; “{msg}”"
        res.update(status="pass" if ok else "fail", note=note if ok else f"check failed: {note}")
    except Exception as e:
        res.update(status="fail", note=f"{type(e).__name__}: {e}")
    return res


def report(results, total_secs):
    icon = {"pass": "✅", "fail": "❌", "limit": "⚠️", "skip": "⏭️"}
    counts = {k: sum(1 for _, r in results if r["status"] == k) for k in icon}
    out = [f"# Rondel test report", "",
           f"_{datetime.datetime.now():%Y-%m-%d %H:%M} · engine: {'Windows version (Rondel.Core, run on macOS)' if ENGINE == 'windows-core' else f'installed app `{APP}`'} · factory settings · {total_secs:.0f}s_", "",
           f"**{counts['pass']} passed · {counts['fail']} failed · {counts['limit']} known limitations · {counts['skip']} skipped** "
           f"(of {len(results)} automated checks)", ""]
    cats = []
    for t, _ in results:
        if t["cat"] not in cats: cats.append(t["cat"])
    for c in cats:
        rows = [(t, r) for t, r in results if t["cat"] == c]
        p = sum(1 for _, r in rows if r["status"] == "pass")
        out += [f"## {c} — {p}/{len(rows)}", "", "| | Action | Input | Result | Time |", "|---|---|---|---|---|"]
        for t, r in rows:
            note = (r.get("note") or "").replace("|", "\\|").replace("\n", " ")[:110]
            out.append(f"| {icon[r['status']]} | {t['name']} | {', '.join(t['inputs'])} | {note} | {r['secs']:.1f}s |")
        out.append("")
    fails = [(t, r) for t, r in results if r["status"] == "fail"]
    if fails:
        out += ["## Failures", ""]
        for t, r in fails:
            out += [f"### {t['cat']} · {t['name']}", f"- command: `{t['cmd']}` {' '.join(t['opts'])} on {', '.join(t['inputs'])}",
                    f"- message: {r.get('msg')}", f"- detail: {r.get('note')}", ""]
    out += ["## Not automated (check by hand)", ""] + [f"- **{a}:** {b}" for a, b in MANUAL] + [""]
    return "\n".join(out)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not os.path.exists(RONDEL): sys.exit(f"Rondel isn't installed at {APP} — run ./build.sh first")
    if ENGINE == "windows-core" and not os.path.exists(CORE_DLL): sys.exit("build windows/src/Rondel.Cli first (dotnet build)")
    print(f"engine: {ENGINE}")
    if "--fresh" in sys.argv or not os.path.exists(os.path.join(FIX, "album")):
        print("building fixtures…"); build_fixtures()
    clip = subprocess.run(["pbpaste"], capture_output=True).stdout
    selected = [t for t in T if not args or any(a.lower() in t["cat"].lower() for a in args)]
    results, start = [], time.time()
    try:
        for n, t in enumerate(selected, 1):
            r = run(t)
            results.append((t, r))
            print(f"[{n:3}/{len(selected)}] {r['status']:5} {t['cat']} · {t['name']} — {(r.get('note') or '')[:80]}", flush=True)
    finally:
        subprocess.run(["pbcopy"], input=clip)  # put the user's clipboard back
    md = report(results, time.time() - start)
    open(os.path.join(ROOT, "report.md"), "w").write(md)
    print("\n" + md.split("\n")[4])
    print(f"report: {os.path.join(ROOT, 'report.md')}")


if __name__ == "__main__":
    main()
