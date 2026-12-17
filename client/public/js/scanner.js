// Reading barcodes with the camera, for every screen that scans (the till, a transfer, a stock count). The browser's own
// reader (BarcodeDetector, Chrome and Android) is used when it has one; otherwise the vendored ZXing decoder
// (vendor/zxing, Apache-2.0) is loaded once, from this server. A USB or Bluetooth scanner needs none of this: it types
// the code into the focused field and presses Enter. What a code means is always the database's answer
// (catalog.find_code and the scan actions); this module only turns pictures into text.
import { h, icon } from "./ui.js";

const FORMATS = ["ean_13", "ean_8", "upc_a", "upc_e", "code_128", "code_39", "itf", "qr_code", "data_matrix"];
let zxing = null;

/** A short sound and a buzz: ok (one high beep) or not (two low ones). Silent where audio or vibration is unavailable. */
let audio = null;
export function feedback(ok = true) {
  try {
    audio = audio || new (window.AudioContext || window.webkitAudioContext)();
    const tone = (freq, at, len) => {
      const o = audio.createOscillator(), g = audio.createGain();
      o.type = "square"; o.frequency.value = freq; g.gain.value = 0.06;
      o.connect(g); g.connect(audio.destination);
      o.start(audio.currentTime + at); o.stop(audio.currentTime + at + len);
    };
    if (ok) tone(1320, 0, 0.07); else { tone(220, 0, 0.12); tone(196, 0.16, 0.16); }
  } catch { /* no audio */ }
  try { navigator.vibrate?.(ok ? 40 : [70, 50, 70]); } catch { /* no vibration */ }
}

export const cameraAvailable = () => !!navigator.mediaDevices?.getUserMedia && window.isSecureContext;

async function nativeDetector() {
  if (!("BarcodeDetector" in window)) return null;
  try {
    const supported = await window.BarcodeDetector.getSupportedFormats();
    const formats = FORMATS.filter((f) => supported.includes(f));
    if (!formats.length) return null;
    const d = new window.BarcodeDetector({ formats });
    return async (video) => { const r = await d.detect(video); return r[0]?.rawValue || null; };
  } catch { return null; }
}

function loadZxing() {
  if (window.ZXing) return Promise.resolve(window.ZXing);
  zxing = zxing || new Promise((resolve, reject) => {
    const s = document.createElement("script");
    s.src = "/app/vendor/zxing/zxing.min.js"; s.async = true;
    s.onload = () => (window.ZXing ? resolve(window.ZXing) : reject(new Error("decoder did not load")));
    s.onerror = () => { zxing = null; reject(new Error("decoder did not load")); };
    document.head.append(s);
  });
  return zxing;
}

async function zxingDetector() {
  const Z = await loadZxing();
  const hints = new Map();
  hints.set(Z.DecodeHintType.POSSIBLE_FORMATS, [Z.BarcodeFormat.EAN_13, Z.BarcodeFormat.EAN_8, Z.BarcodeFormat.UPC_A, Z.BarcodeFormat.UPC_E,
    Z.BarcodeFormat.CODE_128, Z.BarcodeFormat.CODE_39, Z.BarcodeFormat.ITF, Z.BarcodeFormat.QR_CODE, Z.BarcodeFormat.DATA_MATRIX]);
  hints.set(Z.DecodeHintType.TRY_HARDER, true);
  const reader = new Z.MultiFormatReader(); reader.setHints(hints);
  const canvas = document.createElement("canvas");
  const ctx = canvas.getContext("2d", { willReadFrequently: true });
  return async (video) => {
    const w = video.videoWidth, hgt = video.videoHeight;
    if (!w || !hgt) return null;
    // the middle band of the picture, where the viewfinder is, scaled down: faster and as reliable
    const scale = Math.min(1, 960 / w);
    canvas.width = Math.round(w * scale); canvas.height = Math.round(hgt * 0.6 * scale);
    ctx.drawImage(video, 0, hgt * 0.2, w, hgt * 0.6, 0, 0, canvas.width, canvas.height);
    try {
      const bitmap = new Z.BinaryBitmap(new Z.HybridBinarizer(new Z.HTMLCanvasElementLuminanceSource(canvas)));
      return reader.decodeWithState(bitmap).getText();
    } catch { return null; }   // nothing readable in this frame
    finally { reader.reset(); }
  };
}

/** Decode one picture (a canvas, image or video frame): for tests and for photos. */
export async function decodeImage(source) {
  const native = await nativeDetector();
  if (native) { try { const r = await native(source); if (r) return r; } catch { /* fall back */ } }
  const Z = await loadZxing();
  const canvas = document.createElement("canvas");
  canvas.width = source.width || source.videoWidth; canvas.height = source.height || source.videoHeight;
  canvas.getContext("2d").drawImage(source, 0, 0);
  const reader = new Z.MultiFormatReader();
  const hints = new Map(); hints.set(Z.DecodeHintType.TRY_HARDER, true); reader.setHints(hints);
  try { return reader.decode(new Z.BinaryBitmap(new Z.HybridBinarizer(new Z.HTMLCanvasElementLuminanceSource(canvas)))).getText(); } catch { return null; }
}

/**
 * openScanner({title, hint, onCode, keepOpen}): the camera full screen with a viewfinder. Each code read is handed to
 * onCode(code), which may return {ok, message, adjust} (or a promise of it) to show under the viewfinder. A code is read
 * once: the camera ignores the same code again until another one is scanned, so holding a product in front of it adds
 * one. adjust(delta), when given, puts − and + next to the message to change the quantity of what was just scanned; it
 * returns {ok, message, quantity} too, and quantity (when known) is shown between the buttons. keepOpen scans one item after another (a ticket, a delivery, a count); otherwise the first
 * accepted code closes the camera. A field to type the code is always there, for a worn label or a refused camera.
 * Returns close().
 */
export function openScanner({ title = "Scan a barcode", hint = "Hold the barcode inside the frame.", onCode, keepOpen = false } = {}) {
  let stream = null, timer = null, closed = false, busy = false, last = null, torch = false;
  const video = h("video", { class: "absolute inset-0 w-full h-full object-cover", playsinline: "", muted: "", autoplay: "" });
  video.muted = true; video.setAttribute("playsinline", "");
  const status = h("div", { class: "min-h-[2.75rem] flex items-center justify-center", "aria-live": "polite" });
  const typed = h("input", { class: "flex-1 min-w-0 h-11 px-3 rounded-xl bg-white/10 text-white placeholder:text-white/50 border border-white/20 focus:outline-none focus:border-white/60",
    placeholder: "Or type the code", inputmode: "text", autocomplete: "off", "aria-label": "Type the code",
    onkeydown: (e) => { if (e.key === "Enter" && typed.value.trim()) { e.preventDefault(); handle(typed.value.trim(), false); typed.value = ""; } } });
  const torchBtn = h("button", { type: "button", class: "hidden w-11 h-11 rounded-full bg-white/10 text-white grid place-items-center", "aria-label": "Torch", onclick: () => setTorch(!torch) }, icon("sun", "w-5 h-5"));
  const frame = h("div", { class: "relative w-[min(80vw,26rem)] aspect-[16/9] rounded-2xl shadow-[0_0_0_100vmax_rgba(0,0,0,.55)]" },
    ...["top-0 left-0 border-t-4 border-l-4 rounded-tl-2xl", "top-0 right-0 border-t-4 border-r-4 rounded-tr-2xl", "bottom-0 left-0 border-b-4 border-l-4 rounded-bl-2xl", "bottom-0 right-0 border-b-4 border-r-4 rounded-br-2xl"]
      .map((c) => h("span", { class: `absolute w-8 h-8 border-white ${c}` })),
    h("span", { class: "scanner-line absolute left-4 right-4 h-0.5 bg-rose-500 shadow-[0_0_12px_2px_rgba(244,63,94,.8)]" }));
  const root = h("div", { class: "fixed inset-0 z-[82] bg-black text-white flex flex-col animate-fade-in", role: "dialog", "aria-modal": "true", "aria-label": title },
    video,
    h("div", { class: "relative z-10 flex items-center gap-2 px-3 pt-[max(0.75rem,env(safe-area-inset-top))] pb-3 bg-gradient-to-b from-black/70 to-transparent" },
      h("button", { type: "button", class: "w-11 h-11 rounded-full bg-white/10 grid place-items-center", "aria-label": "Close the camera", onclick: () => close() }, icon("x", "w-5 h-5")),
      h("div", { class: "flex-1 min-w-0 text-center" }, h("div", { class: "text-base font-semibold truncate" }, title), h("div", { class: "text-xs text-white/70 truncate" }, hint)),
      torchBtn),
    h("div", { class: "relative z-0 flex-1 grid place-items-center pointer-events-none" }, frame),
    h("div", { class: "relative z-10 px-4 pt-3 pb-[max(1rem,env(safe-area-inset-bottom))] space-y-3 bg-gradient-to-t from-black/80 to-transparent" },
      status, h("div", { class: "flex gap-2 max-w-md mx-auto" }, typed)));
  document.body.append(root);
  const prevOverflow = document.body.style.overflow; document.body.style.overflow = "hidden";
  const onKey = (e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); close(); } };
  document.addEventListener("keydown", onKey, true);

  function say(text, tone = "info", adjust = null, quantity = null) {
    const cls = { ok: "bg-emerald-500 text-white", error: "bg-rose-500 text-white", info: "bg-white/15 text-white" }[tone];
    const mark = tone === "ok" ? icon("check", "w-4 h-4 shrink-0 mt-0.5") : tone === "error" ? icon("alert", "w-4 h-4 shrink-0 mt-0.5") : null;
    if (!adjust) {
      status.replaceChildren(h("span", { class: `inline-flex items-start gap-2 max-w-full px-4 py-2.5 rounded-2xl text-sm font-medium ${cls}` }, mark, h("span", { class: "line-clamp-2 text-left" }, text)));
      return;
    }
    // what was just scanned, and its quantity with − / + to change it
    const step = (d, label) => h("button", { type: "button", class: "w-11 h-11 rounded-full bg-black/20 hover:bg-black/30 active:scale-95 grid place-items-center shrink-0",
      "aria-label": label, onclick: async () => {
        if (busy) return;
        busy = true;
        try { const r = (await adjust(d)) || { ok: true }; if (r.ok === false) feedback(false); say(r.message || text, r.ok === false ? "error" : "ok", adjust, r.quantity ?? (r.ok === false ? quantity : null)); }
        catch (e) { feedback(false); say(e?.detail || e?.message || String(e), "error", adjust, quantity); }
        finally { busy = false; }
      } }, icon(d < 0 ? "minus" : "plus", "w-5 h-5"));
    status.replaceChildren(h("div", { class: `flex items-center gap-3 w-full max-w-md mx-auto px-3 py-2.5 rounded-2xl ${cls}` },
      mark, h("span", { class: "flex-1 min-w-0 text-sm font-medium leading-snug line-clamp-2 text-left" }, text),
      step(-1, "One less"),
      quantity !== null && quantity !== undefined ? h("span", { class: "min-w-[2ch] text-center text-xl font-semibold tabular-nums", "aria-label": `Quantity ${quantity}` }, String(quantity)) : null,
      step(1, "One more")));
  }
  async function handle(code, fromCamera = true) {
    // the camera sees a code in every frame while it is in view: a code counts once, until another one is scanned
    // (the − / + next to the message change the quantity); a code typed or from a hardware scanner always counts
    if (busy || (fromCamera && code === last)) return;
    last = code; busy = true;
    try {
      const r = (await onCode?.(code)) || { ok: true };
      feedback(r.ok !== false);
      say(r.message || code, r.ok === false ? "error" : "ok", r.ok !== false ? r.adjust || null : null, r.quantity ?? null);
      if (r.ok !== false && !keepOpen) setTimeout(close, 350);
    } catch (e) {
      feedback(false); say(e?.detail || e?.message || String(e), "error");
    } finally { busy = false; }
  }
  async function setTorch(on) {
    const track = stream?.getVideoTracks()[0];
    try { await track.applyConstraints({ advanced: [{ torch: on }] }); torch = on; torchBtn.classList.toggle("bg-amber-400", on); } catch { /* not supported */ }
  }
  async function start() {
    if (!cameraAvailable()) { say("This browser can't use the camera here: type the code below.", "info"); typed.focus(); return; }
    say("Starting the camera…");
    try {
      stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: { ideal: "environment" }, width: { ideal: 1280 }, height: { ideal: 720 } }, audio: false });
    } catch (e) {
      say(e?.name === "NotAllowedError" ? "Camera access was refused. Allow it in the browser's settings, or type the code below." : "No camera found. Type the code below.", "error");
      typed.focus(); return;
    }
    if (closed) return stop();
    video.srcObject = stream;
    try { await video.play(); } catch { /* autoplay policies: the stream still renders */ }
    const caps = stream.getVideoTracks()[0]?.getCapabilities?.() || {};
    if (caps.torch) torchBtn.classList.remove("hidden");
    let detect;
    try { detect = (await nativeDetector()) || (await zxingDetector()); } catch { say("The barcode reader could not start. Type the code below.", "error"); return; }
    say(hint);
    const loop = async () => {
      if (closed) return;
      if (!busy && video.readyState >= 2) {
        const code = await detect(video).catch(() => null);
        if (code) await handle(code.trim());
      }
      timer = setTimeout(loop, 120);
    };
    loop();
  }
  function stop() { stream?.getTracks().forEach((t) => t.stop()); stream = null; }
  function close() {
    if (closed) return;
    closed = true; clearTimeout(timer); stop();
    document.removeEventListener("keydown", onKey, true);
    document.body.style.overflow = prevOverflow;
    root.remove();
  }
  start();
  return close;
}

/** The camera button that sits next to a scan field. */
export function cameraButton(opts, cls = "") {
  return h("button", { type: "button", class: `btn btn-icon ${cls}`, "aria-label": "Scan with the camera", title: "Scan with the camera", onclick: () => openScanner(opts()) }, icon("camera", "w-4 h-4"));
}
