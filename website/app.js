/* Rondel site: live ring demo, use cases and formats. No dependencies, no trackers. */

// Where the Download buttons point. Fill these in when the builds are hosted.
// Installers live in Vercel Blob; "?download=1" makes the browser save the file instead of opening it.
const BLOB = "https://4mjycexslzquaxbd.public.blob.vercel-storage.com/downloads";
const DOWNLOADS = {
  mac: `${BLOB}/Rondel.dmg?download=1`,
  windows: `${BLOB}/Rondel-Setup.exe?download=1`,
};

// ---------------------------------------------------------------- icons (24px stroke glyphs)

const ICONS = {
  compress: "M4 14h6v6M20 10h-6V4M14 10l7-7M3 21l7-7",
  merge: "M6 3v6a4 4 0 0 0 4 4h4a4 4 0 0 1 4 4v4M18 3v6M6 21v-4",
  split: "M6 3a3 3 0 1 0 0 6 3 3 0 0 0 0-6zM6 15a3 3 0 1 0 0 6 3 3 0 0 0 0-6zM20 4 8.1 15.9M14.5 14.5 20 20M8.1 8.1 12 12",
  rotate: "M21 12a9 9 0 1 1-3-6.7L21 8M21 3v5h-5",
  lock: "M5 11h14v10H5zM8 11V7a4 4 0 0 1 8 0v4",
  unlock: "M5 11h14v10H5zM8 11V7a4 4 0 0 1 7.5-2",
  tag: "M20.6 13.4 13.4 20.6a2 2 0 0 1-2.8 0L3 13V3h10l7.6 7.6a2 2 0 0 1 0 2.8zM7.5 7.5h.01",
  grid: "M3 3h7v7H3zM14 3h7v7h-7zM14 14h7v7h-7zM3 14h7v7H3z",
  resize: "M15 3h6v6M9 21H3v-6M21 3l-7 7M3 21l7-7",
  person: "M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0",
  contrast: "M12 3a9 9 0 1 0 0 18zM12 3a9 9 0 0 1 0 18",
  eyeoff: "M3 3l18 18M10.6 10.6a2 2 0 0 0 2.8 2.8M9.9 5.1A10 10 0 0 1 22 12a17 17 0 0 1-3.2 4M6.6 6.6A17 17 0 0 0 2 12s3.6 7 10 7a9.7 9.7 0 0 0 5.4-1.6",
  text: "M4 7V4h16v3M9 20h6M12 4v16",
  mute: "M11 5 6 9H2v6h4l5 4zM22 9l-6 6M16 9l6 6",
  scissors: "M6 3a3 3 0 1 0 0 6 3 3 0 0 0 0-6zM6 15a3 3 0 1 0 0 6 3 3 0 0 0 0-6zM20 4 8.1 15.9M14.5 14.5 20 20M8.1 8.1 12 12",
  crop: "M6 2v14a2 2 0 0 0 2 2h14M18 22V8a2 2 0 0 0-2-2H2",
  gauge: "M12 14l4-4M3.3 19a9 9 0 1 1 17.4 0",
  camera: "M3 7h4l2-3h6l2 3h4v13H3zM12 17a4 4 0 1 0 0-8 4 4 0 0 0 0 8z",
  film: "M3 3h18v18H3zM7 3v18M17 3v18M3 8h4M3 16h4M17 8h4M17 16h4",
  wave: "M2 12h2M6 8v8M10 4v16M14 7v10M18 10v4M22 12h0",
  chart: "M3 3v18h18M7 15l4-4 3 3 6-6",
  speakers: "M4 4h7v16H4zM13 4h7v16h-7zM7.5 15h0M16.5 15h0",
  bleep: "M12 9v4M12 17h.01M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z",
  summarize: "M4 6h16M4 12h10M4 18h7",
  zip: "M8 3h8l4 4v14H4V3zM12 3v2M12 7v2M12 11v2M11 15h2v3h-2z",
  link: "M10 13a5 5 0 0 0 7.5.5l3-3a5 5 0 0 0-7-7l-1.7 1.7M14 11a5 5 0 0 0-7.5-.5l-3 3a5 5 0 0 0 7 7l1.7-1.7",
  rename: "M4 20h16M6 16l10-10 3 3-10 10H6z",
  share: "M4 12v8h16v-8M12 3v13M7 8l5-5 5 5",
  hash: "M4 9h16M4 15h16M10 3 8 21M16 3l-2 18",
  eye: "M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z",
  folder: "M3 7h6l2 2h10v11H3z",
  convertall: "M17 1l4 4-4 4M3 11V9a4 4 0 0 1 4-4h14M7 23l-4-4 4-4M21 13v2a4 4 0 0 1-4 4H3",
  flatten: "M12 2 2 7l10 5 10-5zM2 17l10 5 10-5M2 12l10 5 10-5",
  extract: "M21 8v13H3V8M1 3h22v5H1zM12 12v6M9 15l3 3 3-3",
};

// ---------------------------------------------------------------- demo data (same rings as the app)

const fmt = (label, extra = {}) => ({ caption: label, title: `Convert to ${label}`, ...extra });
const tool = (caption, title, icon, extra = {}) => ({ caption, title, icon, ...extra });

const RINGS = {
  pdf: {
    shift: ["DOCX", "PAGES", "PPTX", "XLSX", "JPG", "PNG", "EPUB", "TXT", "MD"].map(f => fmt(f)),
    command: [
      tool("COMPRESS", "Compress", "compress"), tool("MERGE", "Merge", "merge", { off: "Select 2+ PDFs" }),
      tool("METADATA", "Strip Metadata", "tag"), tool("ROTATE", "Rotate 90°", "rotate"), tool("SPLIT", "Split Pages", "split"),
      tool("PROTECT", "Protect", "lock"), tool("ORGANIZE", "Organize Pages", "grid"), tool("UNLOCK", "Unlock", "unlock"),
    ],
  },
  image: {
    shift: ["PNG", "JPG", "WEBP", "HEIC", "AVIF", "TIFF", "BMP", "PDF"].map(f => fmt(f, f === "HEIC" ? { off: "Already HEIC" } : {})),
    command: [
      tool("COMPRESS", "Compress", "compress"), tool("RESIZE ½", "Resize to 50%", "resize"), tool("REMOVE BG", "Remove Background", "person"),
      tool("ROTATE", "Rotate 90°", "rotate"), tool("B & W", "Black & White", "contrast"), tool("BLUR FACES", "Blur Faces", "eyeoff"),
      tool("COPY TEXT", "Copy Text (OCR)", "text"), tool("METADATA", "Strip Metadata", "tag"),
    ],
  },
  video: {
    shift: ["MP4", "MKV", "WEBM", "AVI", "WMV", "MOV", "GIF", "MP3"].map(f => fmt(f, f === "MOV" ? { off: "Already MOV" } : {})),
    command: [
      tool("COMPRESS", "Compress", "compress"), tool("METADATA", "Strip Metadata", "tag"), tool("MUTE", "Remove Audio", "mute"),
      tool("TRIM", "Trim", "scissors"), tool("CROP", "Crop", "crop"), tool("SPEED", "Change Speed", "gauge"),
      tool("SNAPSHOT", "Snapshot", "camera"), tool("SPLIT", "Split", "film"), tool("REDACT", "Blur Faces", "eyeoff"),
    ],
  },
  audio: {
    shift: ["M4A", "MP3", "WAV", "FLAC", "OGG", "OPUS", "AIFF", "WMA"].map(f => fmt(f, f === "MP3" ? { off: "Already MP3" } : {})),
    command: [
      tool("COMPRESS", "Compress", "compress"), tool("METADATA", "Strip Metadata", "tag"), tool("NORMALIZE", "Normalize Loudness", "wave"),
      tool("VISUALIZE", "Waveform Image", "chart"), tool("TRIM", "Trim", "scissors"), tool("CHANNELS", "Channels", "speakers"),
      tool("BLEEP", "Bleep Profanity", "bleep"),
    ],
  },
  sheet: { shift: ["ODS", "CSV", "TSV", "PDF"].map(f => fmt(f)) },
  doc: { shift: ["PAGES", "PDF", "DOCX", "TXT", "MD", "HTML", "EPUB", "PNG", "JPG"].map(f => fmt(f, f === "MD" ? { off: "Already MD" } : {})) },
  archive: { shift: ["ZIP", "TAR", "GZIP"].map(f => fmt(f, f === "ZIP" ? { off: "Already ZIP" } : {})), command: [tool("EXTRACT", "Extract Archive", "extract")] },
};

const FILE_TOOLS = (summarize) => [
  ...(summarize ? [tool("SUMMARIZE", "Summarize", "summarize")] : []),
  tool("ZIP", "Compress to ZIP", "zip"), tool("COPY PATH", "Copy Path", "link"), tool("RENAME", "Rename", "rename"),
  tool("AIRDROP", "Share via AirDrop", "share"), tool("HASH", "Copy SHA-256", "hash"), tool("QUICK LOOK", "Quick Look", "eye"),
  tool("REVEAL", "Reveal in Finder", "folder"),
];
const FOLDER_TOOLS = [
  tool("ZIP", "Compress to ZIP", "zip"), tool("CONVERT ALL", "Convert Everything Inside", "convertall"), tool("FLATTEN", "Flatten", "flatten"),
  tool("LARGEST", "Largest Files", "chart"), tool("COPY PATH", "Copy Path", "link"), tool("RENAME", "Rename", "rename"),
];

const FILES = [
  { name: "Quarterly report.pdf", kind: "pdf", badge: "PDF", color: "#F0433A", size: 4.8 },
  { name: "Beach day.heic", kind: "image", badge: "HEIC", color: "#FF8A00", size: 3.1 },
  { name: "Interview.mov", kind: "video", badge: "MOV", color: "#7A5CFF", size: 212 },
  { name: "Podcast ep 12.mp3", kind: "audio", badge: "MP3", color: "#1DB37E", size: 38 },
  { name: "Budget 2026.xlsx", kind: "sheet", badge: "XLSX", color: "#16A34A", size: 0.4 },
  { name: "Meeting notes.md", kind: "doc", badge: "MD", color: "#57506B", size: 0.02 },
  { name: "Project files.zip", kind: "archive", badge: "ZIP", color: "#A16207", size: 18 },
  { name: "Holiday photos", kind: "folder" },
];

function ringFor(file, key) {
  if (file.kind === "folder") return FOLDER_TOOLS;
  if (key === "option") return FILE_TOOLS(["pdf", "video", "audio", "doc"].includes(file.kind));
  const rings = RINGS[file.kind];
  return rings[key] ?? FILE_TOOLS(["pdf", "video", "audio", "doc"].includes(file.kind));
}

// ---------------------------------------------------------------- ring geometry (port of SliceShape)

const G = { size: 360, inner: 66, outer: 150, gap: 5, corner: 14, hub: 56 };
const C = G.size / 2;
const angleOf = (i, n) => -Math.PI / 2 + i * 2 * Math.PI / n;

/** Annular sector with parallel-sided gaps; inset by the corner radius (the stroke grows it back, rounded). */
function slicePath(centerAngle, span, inner, outer) {
  const r = Math.min(G.corner, Math.max(0, (outer - inner) / 2 - 0.5));
  const ri = inner + r, ro = outer - r, d = G.gap / 2 + r;
  const corner = (radius, edge, sign) => {
    const dd = Math.min(d, radius * 0.95), t = Math.sqrt(Math.max(0, radius * radius - dd * dd));
    const ux = Math.cos(edge), uy = Math.sin(edge);
    return [C + ux * t - uy * sign * dd, C + uy * t + ux * sign * dd];
  };
  const a0 = centerAngle - span / 2, a1 = centerAngle + span / 2;
  const is0 = corner(ri, a0, 1), os0 = corner(ro, a0, 1), oe1 = corner(ro, a1, -1), ie1 = corner(ri, a1, -1);
  const large = span > Math.PI ? 1 : 0;
  const p = (pt) => `${pt[0].toFixed(2)} ${pt[1].toFixed(2)}`;
  return { d: `M${p(is0)} L${p(os0)} A${ro} ${ro} 0 ${large} 1 ${p(oe1)} L${p(ie1)} A${ri} ${ri} 0 ${large} 0 ${p(is0)} Z`, stroke: r * 2 };
}

const svgNS = "http://www.w3.org/2000/svg";
const el = (tag, attrs = {}, parent) => {
  const e = document.createElementNS(svgNS, tag);
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
  if (parent) parent.appendChild(e);
  return e;
};

// ---------------------------------------------------------------- sound (port of the "wood" hover tick)

const sound = { on: !window.matchMedia("(prefers-reduced-motion: reduce)").matches, ctx: null, buffers: {} };
function tick(enabled) {
  if (!sound.on) return;
  try {
    sound.ctx ??= new (window.AudioContext || window.webkitAudioContext)();
    const key = enabled ? "on" : "off";
    if (!sound.buffers[key]) {
      const rate = sound.ctx.sampleRate, dur = 0.04, n = Math.floor(rate * dur);
      const buf = sound.ctx.createBuffer(1, n, rate), data = buf.getChannelData(0);
      const pitch = enabled ? 1 : 0.55, gain = enabled ? 0.21 : 0.09;
      let lp = 0;
      for (let i = 0; i < n; i++) {
        const t = i / rate;
        const s = Math.sin(2 * Math.PI * 520 * pitch * t) + 0.4 * Math.sin(2 * Math.PI * 1380 * pitch * t);
        lp += (Math.random() * 2 - 1 - lp) * 0.35;
        const env = Math.min(1, t / 0.0012) * Math.exp(-t / 0.008) * Math.min(1, (dur - t) / 0.003);
        data[i] = (s + lp * 0.25 * Math.exp(-t / 0.003)) * env * gain;
      }
      sound.buffers[key] = buf;
    }
    const src = sound.ctx.createBufferSource();
    src.buffer = sound.buffers[key];
    src.connect(sound.ctx.destination);
    src.start();
  } catch { /* audio unavailable */ }
}

// ---------------------------------------------------------------- demo

const demo = document.querySelector(".demo");
const filesEl = document.getElementById("files");
const layer = document.getElementById("ring-layer");
const toastEl = document.getElementById("toast");
let currentKey = "shift";
let ring = null;

function fileIcon(f) {
  if (f.kind === "folder") return `<span class="file-icon folder"><span class="sheet"></span></span>`;
  return `<span class="file-icon"><span class="sheet"></span><span class="tag" style="background:${f.color}">${f.badge}</span></span>`;
}

function renderFiles() {
  filesEl.innerHTML = "";
  FILES.forEach((f, i) => {
    const b = document.createElement("button");
    b.type = "button";
    b.className = "file" + (f.fresh ? " fresh" : "");
    b.setAttribute("role", "listitem");
    b.setAttribute("aria-label", `${f.name}. Opens the ring.`);
    b.innerHTML = `${fileIcon(f)}<span class="name">${f.name}</span>`;
    b.addEventListener("click", (e) => openRing(i, e, keyFromEvent(e)));
    b.addEventListener("contextmenu", (e) => { e.preventDefault(); openRing(i, e, keyFromEvent(e)); });
    filesEl.appendChild(b);
    f.fresh = false;
  });
}

/** Real modifier keys work too: Shift / Cmd or Ctrl / Option or Alt + click. */
function keyFromEvent(e) {
  if (e.shiftKey) return "shift";
  if (e.metaKey || e.ctrlKey) return "command";
  if (e.altKey) return "option";
  return currentKey;
}

document.querySelectorAll(".demo-keys [data-key]").forEach((b) => {
  b.addEventListener("click", () => {
    currentKey = b.dataset.key;
    document.querySelectorAll(".demo-keys [data-key]").forEach((x) => x.setAttribute("aria-checked", String(x === b)));
  });
});

document.querySelector(".sound-toggle").addEventListener("click", (e) => {
  sound.on = !sound.on;
  e.currentTarget.setAttribute("aria-pressed", String(sound.on));
  e.currentTarget.textContent = sound.on ? "Sound on" : "Sound off";
});

function openRing(fileIndex, event, key) {
  closeRing(true);
  const file = FILES[fileIndex];
  const items = ringFor(file, key);
  filesEl.querySelectorAll(".file").forEach((x, i) => x.classList.toggle("selected", i === fileIndex));

  const box = demo.getBoundingClientRect();
  const scale = box.width < 520 ? 0.82 : 1;
  const half = (G.size / 2) * scale;
  let cx = (event.clientX || box.left + box.width / 2) - box.left;
  let cy = (event.clientY || box.top + box.height / 2) - box.top;
  if (!event.clientX) { const r = event.currentTarget.getBoundingClientRect(); cx = r.left + r.width / 2 - box.left; cy = r.top + r.height / 2 - box.top; }
  // Keep the visible ring (outer edge ≈ 164px) inside the desktop area, below the key chips.
  const reach = (G.outer + G.corner) * scale + 6;
  const top = filesEl.offsetTop;
  cx = Math.min(Math.max(cx, reach), box.width - reach);
  cy = Math.min(Math.max(cy, top + reach), box.height - reach);

  const wrap = document.createElement("div");
  wrap.className = "ring opening";
  wrap.style.left = `${cx - G.size / 2}px`;
  wrap.style.top = `${cy - G.size / 2}px`;
  wrap.setAttribute("role", "menu");
  wrap.setAttribute("aria-label", `Actions for ${file.name}`);

  const svg = el("svg", { viewBox: `0 0 ${G.size} ${G.size}` });
  const defs = el("defs", {}, svg);
  const grad = el("linearGradient", { id: "hot", x1: "0", y1: "0", x2: "0", y2: "1" }, defs);
  el("stop", { offset: "0", "stop-color": "#FF8A3D" }, grad);
  el("stop", { offset: "1", "stop-color": "#E8401A" }, grad);
  const group = el("g", { class: "ring-shadow" }, svg);

  const n = items.length, span = 2 * Math.PI / n;
  const segs = items.map((item, i) => {
    const angle = angleOf(i, n);
    const { d, stroke } = slicePath(angle, span, G.inner, G.outer);
    const seg = el("g", { class: "seg" + (item.off ? " off" : ""), role: "menuitem", tabindex: "-1", "aria-label": item.off ? `${item.title} (unavailable: ${item.off})` : item.title }, group);
    const glass = el("g", { opacity: "0.78" }, seg);
    el("path", { d, fill: "#fff", stroke: "#fff", "stroke-width": stroke, "stroke-linejoin": "round", class: "slice" }, glass);
    const fill = el("g", { class: "slice-fill" }, seg);
    el("path", { d, fill: "url(#hot)", stroke: "url(#hot)", "stroke-width": stroke, "stroke-linejoin": "round" }, fill);
    const mid = (G.inner + G.outer) / 2;
    const lx = C + Math.cos(angle) * mid, ly = C + Math.sin(angle) * mid;
    if (item.icon) {
      const g = el("g", { transform: `translate(${lx - 9} ${ly - 17}) scale(0.75)` }, seg);
      el("path", { d: ICONS[item.icon] || ICONS.compress, class: "icon" }, g);
      const t = el("text", { x: lx, y: ly + 15, "text-anchor": "middle", class: "label small" }, seg);
      t.textContent = item.caption;
    } else {
      const t = el("text", { x: lx, y: ly + 5, "text-anchor": "middle", class: "label" }, seg);
      t.textContent = item.caption;
    }
    return seg;
  });

  el("circle", { cx: C, cy: C, r: G.hub, class: "hub" }, group);
  const hubText = el("text", { x: C, y: C, "text-anchor": "middle", class: "hub-title" }, group);
  const setHub = (text) => {
    hubText.innerHTML = "";
    const words = text.split(" "), lines = [""];
    for (const w of words) { if ((lines.at(-1) + " " + w).trim().length > 15) lines.push(w); else lines[lines.length - 1] = (lines.at(-1) + " " + w).trim(); }
    lines.slice(0, 3).forEach((line, i, arr) => {
      const span = el("tspan", { x: C, dy: i === 0 ? `${-(arr.length - 1) * 0.6 + 0.35}em` : "1.2em" }, hubText);
      span.textContent = line;
    });
  };
  setHub(file.name.replace(/\.[^.]+$/, ""));

  wrap.appendChild(svg);
  layer.appendChild(wrap);
  ring = { wrap, segs, items, file, fileIndex, key, cx, cy, hovered: null, setHub, opened: performance.now() };
  demo.classList.add("ring-open");

  wrap.addEventListener("pointermove", hover);
  wrap.addEventListener("click", commit);
  wrap.addEventListener("pointerleave", () => setHovered(null));
}

function hover(e) {
  if (!ring) return;
  const box = ring.wrap.getBoundingClientRect();
  const s = box.width / G.size;
  const dx = (e.clientX - box.left) / s - C, dy = (e.clientY - box.top) / s - C;
  const dist = Math.hypot(dx, dy);
  let index = null;
  if (dist >= 50 && dist <= 190) {
    const n = ring.items.length, step = 2 * Math.PI / n;
    let a = Math.atan2(dy, dx) + Math.PI / 2;
    if (a < 0) a += 2 * Math.PI;
    index = Math.round(a / step) % n;
  }
  setHovered(index);
}

function setHovered(index) {
  if (!ring || index === ring.hovered) return;
  if (ring.hovered != null) ring.segs[ring.hovered].classList.remove("hot");
  ring.hovered = index;
  if (index == null) { ring.setHub(ring.file.name.replace(/\.[^.]+$/, "")); return; }
  const item = ring.items[index];
  if (!item.off) ring.segs[index].classList.add("hot");
  ring.setHub(item.off || item.title);
  tick(!item.off);
}

function commit(e) {
  if (!ring) return;
  if (e) hover(e);
  if (ring.hovered == null) { closeRing(); return; }
  const item = ring.items[ring.hovered];
  if (item.off) return;
  const { file, cx, cy } = ring;
  closeRing();
  runJob(file, item);
}

function closeRing(instant = false) {
  if (!ring) return;
  const w = ring.wrap;
  ring = null;
  demo.classList.remove("ring-open");
  filesEl.querySelectorAll(".file").forEach((x) => x.classList.remove("selected"));
  if (instant) { w.remove(); return; }
  w.classList.remove("opening");
  w.classList.add("closing");
  w.addEventListener("animationend", () => w.remove(), { once: true });
}

document.addEventListener("keydown", (e) => {
  if (!ring) return;
  if (e.key === "Escape") closeRing();
  const n = Number(e.key);
  if (n >= 1 && n <= ring.items.length) { setHovered(n - 1); commit(); }
});
document.addEventListener("pointerdown", (e) => {
  if (ring && !ring.wrap.contains(e.target) && !e.target.closest(".file")) closeRing();
});

// ---------------------------------------------------------------- simulated jobs

function outcome(file, item) {
  const base = file.name.replace(/\.[^.]+$/, ""), ext = file.name.split(".").pop();
  const cap = item.caption;
  if (!item.icon) {
    const e = cap.toLowerCase();
    return { name: `${base}.${e === "gzip" ? "tar.gz" : e}`, msg: `Saved “${base}.${e === "gzip" ? "tar.gz" : e}”` };
  }
  const table = {
    "Compress": [`${base} (compressed).${ext === "mov" ? "mp4" : ext}`, file.size ? `${fmtSize(file.size)} → ${fmtSize(file.size * 0.21)}  (−79%)` : "Compressed"],
    "Strip Metadata": [`${base} (no metadata).${ext}`, `Removed location and camera details from “${base}”`],
    "Rotate 90°": [`${base} (rotated).${ext}`, `Rotated “${base}”`],
    "Split Pages": [`${base} – Pages`, `Split “${base}” into 12 PDFs`],
    "Protect": [`${base} (protected).pdf`, `Protected “${base}”`],
    "Unlock": [`${base} (unlocked).pdf`, `Unlocked “${base}”`],
    "Organize Pages": [null, "Organize window opened"],
    "Resize to 50%": [`${base} (50%).${ext}`, `Resized “${base}”`],
    "Remove Background": [`${base} (no background).png`, `Cut out “${base}”`],
    "Black & White": [`${base} (b&w).${ext}`, `Made “${base}” black & white`],
    "Blur Faces": [`${base} (faces blurred).${ext === "mov" ? "mp4" : ext}`, `Blurred 3 faces in “${base}”`],
    "Copy Text (OCR)": [null, "Copied 214 words"],
    "Remove Audio": [`${base} (muted).${ext}`, `Removed audio from “${base}”`],
    "Trim": [`${base} (trimmed).${ext === "mov" ? "mp4" : ext}`, `Trimmed “${base}”`],
    "Crop": [`${base} (cropped).mp4`, `Cropped “${base}” to 9:16`],
    "Change Speed": [`${base} (2×).mp4`, `Changed speed of “${base}”`],
    "Snapshot": [`${base} (contact sheet).jpg`, `Captured frames from “${base}”`],
    "Split": [`${base} – Parts`, `Split “${base}” into 3 parts`],
    "Normalize Loudness": [`${base} (normalized).${ext}`, `Normalized “${base}”`],
    "Waveform Image": [`${base} (waveform).png`, `Drew waveform of “${base}”`],
    "Channels": [`${base} (mono).${ext}`, `Remixed “${base}”`],
    "Bleep Profanity": [`${base} (bleeped).${ext}`, "Bleeped 4 words"],
    "Extract Archive": [base, `Extracted “${file.name}”`],
    "Summarize": [`${base} (summary).md`, "Summary copied"],
    "Compress to ZIP": [`${base}.zip`, `Zipped “${file.name}”`],
    "Copy Path": [null, "Copied path"],
    "Rename": [null, "Renamed 1 item"],
    "Share via AirDrop": [null, "AirDrop opened"],
    "Copy SHA-256": [null, "SHA-256 9f86d081884c… copied"],
    "Quick Look": [null, "Quick Look opened"],
    "Reveal in Finder": [null, "Shown in Finder"],
    "Convert Everything Inside": [`${base} (JPG)`, "Converted 48 photos to JPG · saved 120 MB"],
    "Flatten": [`${base} (flattened)`, "Flattened 48 files"],
    "Largest Files": [null, "6.4 GB in 312 files"],
  };
  const [name, msg] = table[item.title] || [null, item.title];
  return { name, msg };
}

const fmtSize = (mb) => mb >= 1 ? `${mb.toFixed(mb >= 10 ? 0 : 1)} MB` : `${Math.round(mb * 1000)} KB`;

let jobTimer = null;
function runJob(file, item) {
  const { name, msg } = outcome(file, item);
  clearInterval(jobTimer);
  toastEl.hidden = false;
  const instant = !name;
  const label = item.icon ? `${item.title}…` : `Converting to ${item.caption}…`;
  let p = instant ? 1 : 0;
  const draw = () => {
    if (p < 1) {
      const a = p * 2 * Math.PI, x = 11 + 9 * Math.sin(a), y = 11 - 9 * Math.cos(a);
      toastEl.innerHTML = `<svg class="progress" viewBox="0 0 22 22"><circle cx="11" cy="11" r="9" fill="none" stroke="rgba(28,21,48,.15)" stroke-width="2.6"/><path d="M11 2 A9 9 0 ${a > Math.PI ? 1 : 0} 1 ${x.toFixed(2)} ${y.toFixed(2)}" fill="none" stroke="#FF5A1F" stroke-width="2.6" stroke-linecap="round"/></svg><span>${label}<small>${Math.round(p * 100)}% · click to cancel</small></span>`;
    } else {
      toastEl.innerHTML = `<span class="done">✓</span><span>${msg}${name ? `<small>Click to show in Finder</small>` : ""}</span>`;
    }
  };
  draw();
  if (instant) return hideToastLater();
  jobTimer = setInterval(() => {
    p = Math.min(1, p + 0.06 + Math.random() * 0.05);
    draw();
    if (p >= 1) {
      clearInterval(jobTimer);
      if (name && !FILES.some((f) => f.name === name)) {
        const isFolder = !/\.[a-z0-9]+$/i.test(name) || name.includes(" – ");
        const ext = name.split(".").pop().toUpperCase();
        FILES.push(isFolder ? { name, kind: "folder", fresh: true } : { name, kind: file.kind, badge: ext.slice(0, 4), color: file.color, size: (file.size || 1) * 0.3, fresh: true });
        if (FILES.length > 12) FILES.splice(8, 1);
        renderFiles();
      }
      hideToastLater();
    }
  }, 90);
}

let hideTimer = null;
function hideToastLater() {
  clearTimeout(hideTimer);
  hideTimer = setTimeout(() => { toastEl.hidden = true; }, 3200);
}

renderFiles();

// ---------------------------------------------------------------- use cases

const USE_CASES = [
  ["everyday", "Open iPhone photos on any computer", "HEIC photos turned into plain JPGs that every app and website accepts.", "⇧", "JPG"],
  ["everyday", "Shrink a PDF that's too big to email", "Scans and image-heavy PDFs drop by 80–95% while the text stays sharp.", "⌘", "Compress"],
  ["everyday creators", "Fit a video under a chat app's size limit", "Compress a phone video to a size WhatsApp, Discord or email will take.", "⌘", "Compress"],
  ["everyday", "Turn a voice memo into an MP3", "M4A, WAV or anything else into the format every player understands.", "⇧", "MP3"],
  ["everyday", "Open a ZIP, RAR or 7z without another app", "Extracts next to the archive. A single item comes out without an extra folder.", "⌘", "Extract"],
  ["everyday work", "Fix a sideways scan", "Rotate every page of a PDF, or a photo, by 90°.", "⌘", "Rotate"],
  ["work", "Get a table out of a PDF and into Excel", "Rondel finds the rows and columns on each page and writes a real spreadsheet.", "⇧", "XLSX"],
  ["work", "Edit a PDF in Word", "Text, headings and lists come across into an editable DOCX.", "⇧", "DOCX"],
  ["work", "Combine scans into one PDF", "Select the PDFs, right-click one, and they merge in name order.", "⌘", "Merge"],
  ["work", "Reorder or remove pages", "Drag thumbnails, rotate or delete pages, then save a clean copy.", "⌘", "Organize"],
  ["work", "Get the gist of a 60-page report", "A short summary of the key facts and numbers, copied and saved.", "⌥", "Summarize"],
  ["work", "Copy the text out of a screenshot", "On-device OCR reads the image and puts the words on your clipboard.", "⌘", "Copy text"],
  ["work", "Turn lecture slides into images", "Every slide of a PowerPoint saved as a PNG or JPG.", "⇧", "PNG"],
  ["work privacy", "Password-protect a contract", "Anyone opening the PDF needs the password you set.", "⌘", "Protect"],
  ["creators", "Make a GIF from a screen recording", "Smooth, small GIFs with a proper colour palette.", "⇧", "GIF"],
  ["creators", "Cut a product photo out of its background", "A transparent PNG, ready for a store listing or a slide.", "⌘", "Remove BG"],
  ["creators", "Trim the dead air off a clip", "Set a start and end time; the cut is frame-accurate.", "⌘", "Trim"],
  ["creators", "Crop landscape video to 9:16 for Reels and Shorts", "Centre crops to vertical, square, 16:9 or 4:5, or remove black bars.", "⌘", "Crop"],
  ["creators", "Even out a podcast's volume", "Loudness normalized to the level podcast apps expect.", "⌘", "Normalize"],
  ["creators", "Bleep the swearing in a recording", "Speech is recognized on your computer and each swear gets a beep.", "⌘", "Bleep"],
  ["creators", "Get a contact sheet of a video", "Nine frames in a grid, the middle frame, or one every ten seconds.", "⌘", "Snapshot"],
  ["privacy", "Remove GPS from photos before posting", "Location, camera and date details stripped without re-compressing.", "⌘", "Metadata"],
  ["privacy creators", "Blur faces of people in the background", "Faces are found automatically in photos and in every frame of a video.", "⌘", "Blur faces"],
  ["privacy", "Check a download hasn't been tampered with", "The SHA-256 checksum is copied so you can compare it with the publisher's.", "⌥", "Hash"],
  ["power", "Convert a whole folder of photos for a website", "Every image inside becomes WEBP, with the sub-folders mirrored.", "⌥", "Convert all"],
  ["power", "Rename 200 files in one go", "Type “Trip ###” and get Trip 001, Trip 002 and so on.", "⌥", "Rename"],
  ["power", "Find what's eating space in a folder", "The 40 largest files, with sizes and a Show button for each.", "⌥", "Largest"],
  ["power", "Untangle a folder tree", "Every file from every sub-folder copied into one flat folder.", "⌥", "Flatten"],
  ["power creators", "Convert SRT subtitles for the web", "SRT to VTT and back, timings exact. Or plain text for a transcript.", "⇧", "VTT"],
  ["power", "Automate it", "On Mac, use Rondel's actions in Shortcuts. On Windows, script Rondel.exe --cli.", "⇧", "Shortcuts"],
];

const ucList = document.getElementById("uc-list");
function renderUseCases(group) {
  ucList.innerHTML = "";
  USE_CASES.filter(([g]) => group === "all" || g.split(" ").includes(group)).forEach(([, title, text, key, slice]) => {
    const li = document.createElement("li");
    li.className = "uc";
    li.innerHTML = `<h3>${title}</h3><p>${text}</p>
      <span class="recipe" aria-label="Hold ${key === "⇧" ? "Shift" : key === "⌘" ? "Command" : "Option"}, right-click, choose ${slice}">
        <kbd>${key}</kbd><span class="plus">+ right-click</span><span class="slice-chip">${slice}</span></span>`;
    ucList.appendChild(li);
  });
}
document.querySelectorAll(".uc-filter [data-group]").forEach((b) => {
  b.addEventListener("click", () => {
    document.querySelectorAll(".uc-filter [data-group]").forEach((x) => x.setAttribute("aria-selected", String(x === b)));
    renderUseCases(b.dataset.group);
  });
});
renderUseCases("all");

// ---------------------------------------------------------------- formats

const FORMATS = [
  ["Images", "JPG, PNG, HEIC, WEBP, AVIF, TIFF, BMP, GIF and more", ["PNG", "JPG", "WEBP", "HEIC", "AVIF", "TIFF", "BMP", "PDF"], ["Compress", "Resize", "Remove background", "Rotate", "Black & white", "Blur faces", "Copy text", "Strip metadata"]],
  ["Video", "MP4, MOV, MKV, WEBM, AVI, WMV and more", ["MP4", "MOV", "MKV", "WEBM", "AVI", "WMV", "GIF", "MP3"], ["Compress", "Trim", "Crop", "Speed", "Snapshot", "Split", "Mute", "Blur faces", "Strip metadata"]],
  ["Audio", "MP3, M4A, WAV, FLAC, OGG, OPUS, AIFF, WMA", ["M4A", "MP3", "WAV", "FLAC", "OGG", "OPUS", "AIFF", "WMA"], ["Compress", "Normalize", "Trim", "Channels", "Waveform image", "Bleep", "Strip metadata"]],
  ["PDF", "Any PDF, including scans", ["DOCX", "PAGES", "PPTX", "XLSX", "JPG", "PNG", "EPUB", "TXT", "MD"], ["Compress", "Merge", "Split", "Rotate", "Organize", "Protect", "Unlock", "Strip metadata"]],
  ["Documents", "DOCX, DOC, RTF, ODT, Markdown, HTML, TXT", ["PDF", "DOCX", "PAGES", "MD", "HTML", "TXT", "EPUB", "PNG", "JPG"], ["Summarize"]],
  ["Books", "EPUB", ["PDF", "DOCX", "PAGES", "TXT", "MD", "HTML"], ["Summarize"]],
  ["Slides", "PPTX, PPT, Keynote, ODP", ["PDF", "JPG", "PNG"], []],
  ["Spreadsheets", "XLSX, XLS, ODS, CSV, TSV", ["ODS", "CSV", "TSV", "PDF"], []],
  ["Subtitles", "SRT, VTT", ["SRT", "VTT", "TXT"], ["Summarize"]],
  ["Archives", "ZIP, TAR, TAR.GZ, 7Z, RAR, GZ", ["ZIP", "TAR", "GZIP"], ["Extract"]],
  ["Any file or folder", "Everything else", [], ["Zip", "Rename", "Share", "Copy path", "SHA-256", "Convert folder", "Flatten", "Largest files"]],
];
const table = document.getElementById("format-table");
FORMATS.forEach(([title, from, to, tools]) => {
  const row = document.createElement("div");
  row.className = "format-row";
  row.innerHTML = `<div><h3>${title}</h3><span class="from">From ${from}</span></div>
    <div class="pills">${to.map((t) => `<span class="pill">${t}</span>`).join("")}${tools.map((t) => `<span class="pill tool">${t}</span>`).join("")}</div>`;
  table.appendChild(row);
});

// ---------------------------------------------------------------- downloads

document.querySelectorAll("[data-download]").forEach((a) => { a.href = DOWNLOADS[a.dataset.download] || "#download"; });
