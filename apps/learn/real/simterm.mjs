// Terminal MÔ PHỎNG: shell của khoá học (engine của course-vps) hiện qua cùng bộ vẽ với terminal thật.
// Dùng cho các sự cố cần thứ không có thật trên máy: SSH tới VPS, GitHub, Cloudflare, image riêng…
// Lỗi của sự cố luôn có sẵn và lời giải mẫu luôn sửa được. Ở đây chỉ có phần gõ lệnh (sửa dòng, lịch sử, Tab).
import { VT } from "./vt.mjs";

const sessions = new Map();
export const available = async () => true;
export const cleanupStale = async () => {};

const out = (s, text) => s.vt.write(Buffer.from(text));
const width = (t) => [...t.replace(/\x1b\[[0-9;]*m/g, "")].length;
const promptOf = (s) => (s.pending ? "> " : s.simSh.prompt().replace(/\s*$/, " "));

/** Vẽ lại dòng đang gõ (dấu nhắc + nội dung), đặt con trỏ đúng chỗ kể cả khi dòng dài bị xuống hàng. */
function redraw(s) {
  const cols = s.vt.cols, p = promptOf(s), all = width(p) + s.line.length, at = width(p) + s.pos;
  out(s, (s.row ? `\x1b[${s.row}A` : "") + "\r\x1b[J" + `\x1b[1;32m${p}\x1b[0m` + s.line.join("") + (all % cols === 0 ? " \r" : ""));
  const endRow = Math.floor(all / cols);
  s.row = Math.floor(at / cols);
  const col = at % cols;
  out(s, (endRow > s.row ? `\x1b[${endRow - s.row}A` : "") + "\r" + (col ? `\x1b[${col}C` : ""));
}
function fresh(s) { s.line = []; s.pos = 0; s.row = 0; s.hi = s.hist.length; redraw(s); }
function setLine(s, text) { s.line = [...text]; s.pos = s.line.length; redraw(s); }

function enter(s) {
  s.pos = s.line.length; redraw(s); out(s, "\r\n");
  const line = s.line.join("");
  const text = s.pending ? s.pending + "\n" + line : line;
  if (line.trim() && s.hist.at(-1) !== line) s.hist.push(line);
  s.pending = "";
  if (text.trim()) {
    let r;
    try { r = s.simSh.run(text); } catch (e) { r = { out: `lỗi mô phỏng: ${e?.message ?? e}\n`, code: 1 }; }
    if (r.needMore) { s.pending = text; return fresh(s); }
    (s.simSh.cmdLog ||= []).push({ t: text, out: r.out ?? "", code: r.code ?? 0 });
    if (r.clear) out(s, "\x1b[H\x1b[2J");
    const o = String(r.out ?? "");
    if (o) out(s, o.replace(/\r?\n/g, "\r\n") + (o.endsWith("\n") ? "" : "\r\n"));
    s.dirty = true;
  }
  fresh(s);
}

function tab(s) {
  const left = s.line.slice(0, s.pos).join("");
  let c; try { c = s.simSh.complete(left); } catch {}
  if (!c?.matches?.length) return;
  const full = c.matches.map(String);
  let common = full[0];
  for (const m of full) while (!m.startsWith(common)) common = common.slice(0, -1);
  const add = common.startsWith(c.word) ? common.slice(c.word.length) : "";
  const ins = [...add, ...(full.length === 1 && !common.endsWith("/") && !s.line[s.pos] ? [" "] : [])];
  if (ins.length) { s.line.splice(s.pos, 0, ...ins); s.pos += ins.length; redraw(s); }
  else if (full.length > 1) { s.pos = s.line.length; redraw(s); out(s, "\r\n" + full.join("  ") + "\r\n"); s.row = 0; redraw(s); }
}

const KEYS = {
  "\r": enter, "\n": enter, "\t": tab,
  "\x7f": (s) => { if (s.pos) { s.line.splice(--s.pos, 1); redraw(s); } },
  "\x01": (s) => { s.pos = 0; redraw(s); }, "\x05": (s) => { s.pos = s.line.length; redraw(s); },
  "\x15": (s) => { s.line.splice(0, s.pos); s.pos = 0; redraw(s); }, "\x0b": (s) => { s.line.length = s.pos; redraw(s); },
  "\x17": (s) => { let i = s.pos; while (i && s.line[i - 1] === " ") i--; while (i && s.line[i - 1] !== " ") i--; s.line.splice(i, s.pos - i); s.pos = i; redraw(s); },
  "\x0c": (s) => { out(s, "\x1b[H\x1b[2J"); s.row = 0; redraw(s); },
  "\x03": (s) => { s.pos = s.line.length; redraw(s); out(s, "^C\r\n"); s.pending = ""; fresh(s); },
  "\x04": (s) => { if (!s.line.length && !s.pending) { s.line = [..."exit"]; enter(s); } },
  left: (s) => { if (s.pos) { s.pos--; redraw(s); } }, right: (s) => { if (s.pos < s.line.length) { s.pos++; redraw(s); } },
  up: (s) => { if (s.hi > 0) setLine(s, s.hist[--s.hi]); }, down: (s) => { if (s.hi < s.hist.length) setLine(s, s.hist[++s.hi] ?? ""); },
  del: (s) => { if (s.pos < s.line.length) { s.line.splice(s.pos, 1); redraw(s); } },
};
KEYS["\b"] = KEYS["\x7f"]; KEYS.home = KEYS["\x01"]; KEYS.end = KEYS["\x05"];
const ESC = { A: "up", B: "down", C: "right", D: "left", H: "home", F: "end", "1~": "home", "4~": "end", "3~": "del" };

export async function start({ key, simSh, emit, rows = 28, cols = 100 }) {
  const s = { key, simSh, emit, vt: new VT(rows, cols), line: [], pos: 0, row: 0, hist: [], hi: 0, pending: "", offset: 0, dirty: false };
  sessions.set(key, s);
  fresh(s); paint(s);
}
function paint(s) { s.emit({ ev: "screen", key: s.key, ...s.vt.snapshot(s.offset), dead: false }); }
export function input(key, b64) {
  const s = sessions.get(key);
  if (!s) return;
  s.offset = 0;
  const text = Buffer.from(b64, "base64").toString("utf8").replace(/\x1b\[20[01]~/g, "").replace(/\r\n/g, "\r");
  for (const m of text.matchAll(/\x1b(?:\[|O)([\d;]*[A-Za-z~])|\x1b|[^\x1b]/gu)) {
    const k = m[1] ? ESC[m[1]] : m[0];
    if (KEYS[k]) KEYS[k](s);
    else if (!m[1] && k >= " ") { s.line.splice(s.pos++, 0, k); redraw(s); }
  }
  paint(s);
  if (s.dirty) { s.dirty = false; Promise.resolve(s.onState?.(s)).catch(() => {}); }
}
export function resize(key, rows, cols) {
  const s = sessions.get(key);
  if (!s || rows < 2 || cols < 10 || (rows === s.vt.rows && cols === s.vt.cols)) return;
  s.vt.resize(rows, cols); s.row = 0; redraw(s); paint(s);
}
export function scroll(key, delta) {
  const s = sessions.get(key);
  if (!s) return;
  s.offset = Math.max(0, Math.min(s.vt.scrollback.length, s.offset + delta)); paint(s);
}
export function repaint(key) { const s = sessions.get(key); if (s) paint(s); }
export function onState(key, fn) { const s = sessions.get(key); if (s) s.onState = fn; }
export async function stop(key) { sessions.delete(key); }
export const stopAll = async () => sessions.clear();
