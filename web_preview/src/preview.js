// Read-only document preview for the phone (Word, Excel, PowerPoint, PDF,
// video, audio and images the phone cannot decode itself, such as SVG). The app loads
// assets/preview/preview.html into a WebView that may not navigate anywhere,
// sends the file's bytes in base64 pieces (jcBegin / jcAppend) and calls
// jcRender. Nothing is fetched from the network, macros never run and links
// in documents do not open. Mirrors the desktop's DocumentPreview.tsx.
import { renderAsync } from "docx-preview";
import { init as initPptx } from "pptx-preview";
import * as XLSX from "xlsx";
import * as pdfjs from "pdfjs-dist/legacy/build/pdf.mjs";
import * as pdfWorker from "pdfjs-dist/legacy/build/pdf.worker.mjs";

// pdf.js runs its "worker" on the main thread (no worker file to load from
// the app's assets).
globalThis.pdfjsWorker = pdfWorker;

const MAX_SHEET_ROWS = 2000;
const MAX_SHEET_COLS = 100;
const MAX_PDF_PAGES = 300;

const SYMBOL_BULLETS = { "\uF0B7": "•", "\uF0A7": "▪", "\uF0D8": "➢", "\uF0FC": "✓", "\uF076": "❖" };

let pieces = [];
const root = () => document.getElementById("root");

function post(msg) {
  try {
    window.JC.postMessage(JSON.stringify(msg));
  } catch (_) {
    /* not inside the app */
  }
}

function bytes() {
  const total = pieces.reduce((n, p) => n + p.length, 0);
  const out = new Uint8Array(total);
  let at = 0;
  for (const p of pieces) {
    out.set(p, at);
    at += p.length;
  }
  pieces = [];
  return out;
}

window.jcBegin = () => {
  pieces = [];
  root().replaceChildren();
};

window.jcAppend = (b64) => {
  const bin = atob(b64);
  const arr = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i);
  pieces.push(arr);
};

window.jcRender = async (kind, mime, dark) => {
  document.documentElement.classList.toggle("dark", !!dark);
  const el = root();
  el.replaceChildren();
  el.className = `kind-${kind}`;
  const data = bytes();
  try {
    const note =
      kind === "docx" ? await docx(el, data)
      : kind === "pptx" ? await pptx(el, data)
      : kind === "pdf" ? await pdf(el, data)
      : kind === "sheet" ? sheet(el, data)
      : kind === "media" ? await media(el, data, mime)
      : await image(el, data, mime);
    post({ type: "done", note: note || null });
  } catch (e) {
    post({ type: "error", message: String((e && e.message) || e) });
  }
};

// Links inside documents never navigate.
document.addEventListener(
  "click",
  (e) => {
    if (e.target.closest && e.target.closest("a")) e.preventDefault();
  },
  true,
);

const avail = () => Math.max(280, document.documentElement.clientWidth - 16);

/** Shrinks content wider than the screen; the user can pinch to zoom in. */
function fit(inner) {
  if (!inner) return;
  const page = inner.querySelector("section.docx");
  const w = page ? page.offsetWidth : inner.scrollWidth;
  if (w > avail()) inner.style.zoom = String(avail() / w);
}

async function docx(el, data) {
  await renderAsync(data.buffer, el, undefined, {
    inWrapper: true,
    breakPages: true,
    ignoreLastRenderedPageBreak: true,
    renderAltChunks: false,
    renderComments: false,
    useBase64URL: false,
    experimental: false,
  });
  for (const style of el.querySelectorAll("style")) {
    const text = style.textContent || "";
    const fixed = text.replace(/[\uF0A7\uF0B7\uF0D8\uF0FC\uF076]/g, (c) => SYMBOL_BULLETS[c] || "•");
    if (fixed !== text) style.textContent = fixed;
  }
  fit(el.querySelector(".docx-wrapper"));
  return null;
}

async function pptx(el, data) {
  const width = avail();
  const previewer = initPptx(el, { width, height: Math.round((width * 9) / 16), mode: "list" });
  // Slide text reaches the DOM still entity-escaped from the XML.
  await previewer.preview(data.buffer);
  if (previewer.slideCount === 0) throw new Error("No slides could be read from this file.");
  return null;
}

async function pdf(el, data) {
  const doc = await pdfjs.getDocument({ data, useWasm: false, enableXfa: false }).promise;
  const pages = Math.min(doc.numPages, MAX_PDF_PAGES);
  const width = avail();
  // Sharper than the screen so pinch zoom stays readable.
  const dpr = Math.min(3, (window.devicePixelRatio || 1) * 1.5);
  for (let i = 1; i <= pages; i++) {
    const page = await doc.getPage(i);
    const base = page.getViewport({ scale: 1 });
    const viewport = page.getViewport({ scale: (width / base.width) * dpr });
    const canvas = document.createElement("canvas");
    canvas.width = Math.floor(viewport.width);
    canvas.height = Math.floor(viewport.height);
    canvas.style.width = `${Math.floor(viewport.width / dpr)}px`;
    canvas.style.height = `${Math.floor(viewport.height / dpr)}px`;
    el.appendChild(canvas);
    await page.render({ canvas, viewport }).promise;
    page.cleanup();
  }
  return doc.numPages > pages ? `Showing the first ${pages} of ${doc.numPages} pages.` : null;
}

function colName(i) {
  let s = "";
  for (let n = i + 1; n > 0; n = Math.floor((n - 1) / 26)) s = String.fromCharCode(65 + ((n - 1) % 26)) + s;
  return s;
}

function sheet(el, data) {
  const wb = XLSX.read(data, { type: "array", cellFormula: false, cellHTML: false });
  if (!wb.SheetNames.length) throw new Error("This file has no sheets.");
  const scroller = document.createElement("div");
  scroller.className = "sheet";
  const tabs = document.createElement("div");
  tabs.className = "tabs";
  const note = document.createElement("div");
  note.className = "note";
  el.append(scroller, note, tabs);

  const show = (index) => {
    const name = wb.SheetNames[index];
    const all = XLSX.utils.sheet_to_json(wb.Sheets[name], { header: 1, raw: false, defval: "", blankrows: true });
    const rows = all.slice(0, MAX_SHEET_ROWS);
    const width = all.reduce((m, r) => Math.max(m, r.length), 0);
    const cols = Math.min(width, MAX_SHEET_COLS);
    const table = document.createElement("table");
    const head = table.createTHead().insertRow();
    head.appendChild(document.createElement("th"));
    for (let c = 0; c < cols; c++) {
      const th = document.createElement("th");
      th.textContent = colName(c);
      head.appendChild(th);
    }
    const body = table.createTBody();
    rows.forEach((row, r) => {
      const tr = body.insertRow();
      const th = document.createElement("th");
      th.textContent = String(r + 1);
      tr.appendChild(th);
      for (let c = 0; c < cols; c++) tr.insertCell().textContent = String(row[c] ?? "");
    });
    scroller.replaceChildren(table);
    scroller.scrollTo(0, 0);
    note.textContent =
      all.length > MAX_SHEET_ROWS || width > MAX_SHEET_COLS
        ? `Showing the first ${MAX_SHEET_ROWS} rows and ${MAX_SHEET_COLS} columns.`
        : "";
    [...tabs.children].forEach((b, i) => b.classList.toggle("on", i === index));
  };

  if (wb.SheetNames.length > 1) {
    wb.SheetNames.forEach((name, i) => {
      const b = document.createElement("button");
      b.textContent = name;
      b.onclick = () => show(i);
      tabs.appendChild(b);
    });
  } else {
    tabs.remove();
  }
  show(0);
  return null;
}

function media(el, data, mime) {
  const tag = mime.startsWith("audio/") ? "audio" : "video";
  const m = document.createElement(tag);
  m.controls = true;
  m.playsInline = true;
  m.preload = "metadata";
  m.src = URL.createObjectURL(new Blob([data], { type: mime }));
  el.appendChild(m);
  return new Promise((resolve, reject) => {
    m.onloadedmetadata = () => resolve(null);
    m.onerror = () => reject(new Error(`This ${tag} format cannot be played on the phone.`));
  });
}

function image(el, data, mime) {
  // SVG goes through <img>, where its scripts never run.
  const img = document.createElement("img");
  img.src = URL.createObjectURL(new Blob([data], { type: mime || "application/octet-stream" }));
  img.alt = "";
  el.appendChild(img);
  return new Promise((resolve, reject) => {
    img.onload = () => resolve(null);
    img.onerror = () => reject(new Error("This image could not be decoded."));
  });
}
