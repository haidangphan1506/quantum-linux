#!/usr/bin/env node
// Quantum Learn backend: nạp engine khoá học (shell mô phỏng + dữ liệu bài) của dự án course-vps,
// rồi phục vụ shell.qml qua stdin/stdout, mỗi dòng một JSON.
//
//   vào : {"id":1,"op":"catalog"}
//         {"id":2,"op":"open","key":"lab:lb1","host":"vps","user":"u","lesson":"lb1","debug":""}
//         {"id":3,"op":"run","key":"lab:lb1","text":"ls","passed":[true,false,...]}
//         {"id":4,"op":"complete","key":"lab:lb1","line":"cd ph"}
//         {"id":5,"op":"reset","key":"lab:lb1"}
//         {"id":6,"op":"load"}   {"id":7,"op":"save","data":{...}}
//         {"id":8,"op":"export","data":{...}}        → báo cáo .md + bản sao lưu .json trong ~/Documents/QuantumLearn
//         {"id":9,"op":"backups"}                    → các bản sao lưu (xuất tay + tự động mỗi ngày)
//         {"id":10,"op":"restore","path":"…","data":{...}} → gộp bản sao lưu vào tiến độ hiện tại
//   ra  : {"id":1,"ok":true,...} hoặc {"id":1,"ok":false,"error":"..."}
//
// Nguồn khoá học: $QUANTUM_LEARN_COURSE, hoặc ~/Documents/course-vps, ~/Documents/tutor/course-vps (chỗ cũ).
// Tiến độ: $XDG_STATE_HOME/quantum/learn.json (cùng cấu trúc với store Redux của bản web).
// Mỗi ngày giữ thêm một bản sao lưu tự động ($XDG_STATE_HOME/quantum/learn-backups, 30 ngày gần nhất).
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, statSync, unlinkSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { createInterface } from "node:readline";
import { pathToFileURL } from "node:url";
import * as hostTerm from "./real/hostterm.mjs";
import * as realTerm from "./real/realterm.mjs";
import * as simTerm from "./real/simterm.mjs";
import { feedShadow, lenientEquiv } from "./lenient.mjs";

// Nơi chạy terminal:
//   host      bash của chính máy này (mọi lab; sự cố chỉ đụng tới file trong home)
//   container máy Ubuntu thật trong container, có systemd/nginx/ufw/Docker riêng, lỗi được dựng thật (cần docker)
//   sim       shell mô phỏng của khoá học (sự cố cần thứ không có thật: SSH tới VPS, GitHub, Cloudflare…)
// Sự cố nào chạy ở đâu: real/routes.json (không ghi → sim), theo kết quả chạy thử lời giải mẫu của từng sự cố.
// QUANTUM_LEARN_TERM=host|container|sim ép tất cả chạy ở một nơi.
const TERMS = { host: hostTerm, container: realTerm, sim: simTerm };
const FORCE = TERMS[process.env.QUANTUM_LEARN_TERM] ? process.env.QUANTUM_LEARN_TERM : "";
const ROUTES = JSON.parse(readFileSync(new URL("./real/routes.json", import.meta.url), "utf8"));
const placeOf = (debug) => FORCE || (!debug ? "host" : ROUTES.host.includes(debug) ? "host" : ROUTES.container.includes(debug) ? "container" : "sim");
const termOf = (key) => TERMS[placeOf(key.startsWith("dbg:") ? key.slice(4) : "")];

const HOME = homedir();
const STATE = join(process.env.XDG_STATE_HOME || join(HOME, ".local/state"), "quantum", "learn.json");
const AUTO_DIR = join(dirname(STATE), "learn-backups");
const KEEP_AUTO = 30;

function documentsDir() {
  try {
    const d = execFileSync("xdg-user-dir", ["DOCUMENTS"], { encoding: "utf8" }).trim();
    if (d && d !== HOME && existsSync(d)) return d;
  } catch {}
  return join(HOME, "Documents");
}
const EXPORT_DIR = process.env.QUANTUM_LEARN_EXPORT || join(documentsDir(), "QuantumLearn");
const ENGINE = "lib/course/engine/index.js";

function findCourse() {
  const cands = [
    process.env.QUANTUM_LEARN_COURSE,
    join(HOME, "Documents/course-vps"),
    join(HOME, "Documents/tutor/course-vps"),
  ].filter(Boolean);
  return cands.find((d) => existsSync(join(d, ENGINE))) ?? null;
}

const send = (obj) => process.stdout.write(JSON.stringify(obj) + "\n");

let engine = null; // { lessons, ip, Shell, equiv }
let loadError = null;
const course = findCourse();
try {
  if (!course) throw new Error("Không tìm thấy mã nguồn course-vps (đặt biến QUANTUM_LEARN_COURSE).");
  globalThis.window ??= globalThis;
  await import(pathToFileURL(join(course, ENGINE)).href);
  const g = globalThis;
  engine = { lessons: g.COURSE.lessons, ip: g.VPS.IP, Shell: g.VPS.Shell, equiv: g.COURSE.equiv, cham: g.VPS.cmds?.cham };
} catch (e) {
  loadError = String(e?.message ?? e);
}

const byId = new Map(engine?.lessons.map((l) => [l.id, l]) ?? []);
const shells = new Map(); // key → { sh, lesson, debug }

/** Tách một câu lab thành đề bài và các case cần đạt. Câu không khai báo yêu cầu riêng thì có một case chung. */
function splitAsk({ text, task }) {
  if (!task?.c?.length) return { ask: text, cases: ["Kết quả đúng như đề bài yêu cầu"] };
  return { ask: text.split(" Yêu cầu: **1)**")[0], cases: task.c.map((c) => c[0]) };
}

/** Câu đang làm (câu đầu tiên chưa pass) đã đạt những case nào, theo bộ chấm `cham` của khoá học. */
function caseState(s, passed) {
  const items = s.lesson.lab.items;
  const i = items.findIndex((_, k) => !passed[k]);
  if (i < 0) return null;
  const last = s.sh.histLines?.at(-1);
  const failed = last && !ranOk(last) && !expectsFailure(s.lesson, i) ? `Lệnh vừa chạy bị lỗi (mã thoát ${last.code}) nên không được tính.` : "";
  if (!items[i].task || !engine.cham) return { i, ok: [], err: failed };
  let out = "";
  try { withOkHist(s, () => engine.cham([String(i + 1)], { sh: s.sh, out: (t) => (out += t) })); } catch { return null; }
  const rows = out.split("\n");
  const ok = rows.filter((r) => /^ [✔✘] /.test(r)).map((r) => r[1] === "✔");
  return { i, ok, err: failed || (/^ [✔✘] |^Câu \d+ /.test(rows[0]) ? "" : rows[0]) };
}

/** Dữ liệu bài học dạng JSON (bỏ các hàm setup/check). */
function catalog() {
  return {
    ip: engine.ip,
    source: course,
    lessons: engine.lessons.map((l) => {
      const here = (v, key, user) => (termOf(key).localize?.(v, key, user) ?? v);
      return {
        id: l.id,
        group: l.group,
        short: l.short,
        title: l.title,
        dek: l.dek,
        theory: l.theory,
        quiz: l.quiz.map(({ q, opts, ans, why }) => ({ q, opts, ans, why })),
        lab: { host: l.lab.host, user: l.lab.user, items: here(l.lab.items.map((it) => ({ hint: it.hint, ...splitAsk(it) })), `lab:${l.id}`, l.lab.user) },
        debugs: l.debugs.map(({ id, title, hard, host, user, symptom, story, goal, hints, fix, cause, fig }) => ({
          id, title, hard: !!hard, host, user, cause, fig, ...here({ symptom, story, goal, hints, fix }, `dbg:${id}`, user),
        })),
      };
    }),
  };
}

function open({ key, lesson, debug }) {
  let s = shells.get(key);
  if (!s) {
    const l = byId.get(lesson);
    if (!l) throw new Error(`Không có bài ${lesson}`);
    const d = debug ? l.debugs.find((x) => x.id === debug) : null;
    if (debug && !d) throw new Error(`Không có sự cố ${debug}`);
    const src = d ?? l.lab;
    s = { sh: new engine.Shell({ host: src.host, user: src.user, setup: src.setup }), lesson: l, debug: d };
    shells.set(key, s);
  }
  return { prompt: s.sh.prompt() };
}

// Lệnh chạy lỗi thì không được tính. Thoát bằng tín hiệu (Ctrl+C khi đang `logs -f`, ống bị đóng…) không phải lỗi.
const SIGNALS = new Set([130, 141, 143]);
const ranOk = (h) => !h.code || SIGNALS.has(h.code);

/** Câu mà chính lệnh mẫu có lệnh trả về lỗi (vd. `diff` hai file khác nhau, `ls khong-co`): chấp nhận lệnh lỗi. */
const failing = new Map(); // id bài → [true nếu câu cần lệnh lỗi]
function expectsFailure(l, i) {
  if (!failing.has(l.id)) {
    const sh = new engine.Shell({ host: l.lab.host, user: l.lab.user, setup: l.lab.setup });
    failing.set(l.id, l.lab.items.map((it) => {
      const n = sh.hist.length;
      try { return !!sh.run(it.hint).code || sh.hist.slice(n).some((h) => h.code > 0); } catch { return false; }
    }));
  }
  return failing.get(l.id)[i];
}

/** Chạy `fn` với lịch sử lệnh chỉ còn các lệnh thành công. */
function withOkHist(s, fn) {
  const all = s.sh.hist;
  s.sh.hist = all.filter(ranOk);
  try { return fn(); } finally { s.sh.hist = all; }
}

/** Phiên mô phỏng phát lại các lệnh đã gõ; mặc định bỏ các lệnh chạy lỗi trên máy. */
function shadowOf(s, lesson, withFailed = false) {
  if (!s.sh.histLines) return s.sh.cmdLog?.length ? s.sh : null;
  const holder = (s.shadows ??= {})[withFailed ? "all" : "ok"] ??= {};
  try { return feedShadow(engine, lesson, holder, withFailed ? s.sh.histLines : s.sh.histLines.filter(ranOk)); } catch { return null; }
}

/**
 * Chấm lab theo thứ tự (dễ → khó): chỉ câu đầu tiên chưa pass được xét; đạt thì xét tiếp câu sau,
 * gặp câu chưa đạt thì dừng. Việc làm trước cho câu còn khoá vẫn được tính khi câu trước đó pass.
 */
function gradeLab(s, passed) {
  const budget = { t0: Date.now(), ms: 1500 };
  const newly = [];
  const items = s.lesson.lab.items;
  for (let i = 0; i < items.length; i++) {
    if (passed[i]) continue;
    const it = items[i], mayFail = expectsFailure(s.lesson, i);
    const check = () => { try { return !!it.check(s.sh); } catch { return false; } };
    let ok = mayFail ? check() : withOkHist(s, check);
    // chấm theo kết quả: engine.equiv rồi bản nới lỏng (khác cờ/khác lệnh nhưng cùng kết quả vẫn đạt).
    // Câu có danh sách case (task) thì chỉ chấm theo các case đó.
    const shadow = ok || it.task ? null : shadowOf(s, s.lesson, mayFail);
    if (shadow) {
      if (engine.equiv) { try { ok = !!engine.equiv(s.lesson, shadow, it, budget); } catch {} }
      if (!ok) { try { ok = lenientEquiv(engine, s.lesson, shadow, it, { t0: Date.now(), ms: 2000 }); } catch {} }
    }
    if (!ok) break;
    newly.push(i);
  }
  return newly;
}

/** Chạy lệnh rồi chấm: lab → các câu chưa pass vừa đạt; sự cố → đã sửa xong chưa. */
function run({ key, text, passed = [] }) {
  const s = shells.get(key);
  if (!s) throw new Error("Terminal chưa mở");
  let r;
  try {
    r = s.sh.run(text);
  } catch (e) {
    r = { out: `lỗi mô phỏng: ${e?.message ?? e}\n`, code: 1 };
  }
  const res = { out: r.out ?? "", code: r.code ?? 0, clear: !!r.clear, needMore: !!r.needMore, prompt: s.sh.prompt() };
  if (r.needMore) return res;
  (s.sh.cmdLog ||= []).push({ t: text, out: res.out, code: res.code });

  if (s.debug) {
    let ok = false;
    try {
      ok = !!s.debug.check(s.sh);
    } catch {}
    res.solved = ok;
  } else {
    res.newly = gradeLab(s, passed);
  }
  return res;
}

function complete({ key, line }) {
  const s = shells.get(key);
  if (!s) return { word: "", matches: [] };
  try {
    return s.sh.complete(line) ?? { word: "", matches: [] };
  } catch {
    return { word: "", matches: [] };
  }
}

function load() {
  try {
    return { data: JSON.parse(readFileSync(STATE, "utf8")) };
  } catch {
    return { data: null };
  }
}

function writeAtomic(path, text) {
  mkdirSync(dirname(path), { recursive: true });
  const tmp = `${path}.tmp`;
  writeFileSync(tmp, text);
  renameSync(tmp, path); // ghi nguyên tử: không bao giờ để lại file hỏng
}

const pad = (n) => String(n).padStart(2, "0");
const day = (d = new Date()) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const stamp = (d = new Date()) => `${day(d)}-${pad(d.getHours())}${pad(d.getMinutes())}`;
const fmtTime = (t) => {
  const d = new Date(t);
  return `${pad(d.getDate())}/${pad(d.getMonth() + 1)}/${d.getFullYear()} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
};

function save({ data }) {
  const text = JSON.stringify(data);
  writeAtomic(STATE, text);
  // bản sao lưu tự động của ngày hôm nay (ghi đè trong ngày), giữ KEEP_AUTO ngày gần nhất
  writeAtomic(join(AUTO_DIR, `learn-${day()}.json`), text);
  const old = readdirSync(AUTO_DIR).filter((f) => /^learn-\d{4}-\d{2}-\d{2}\.json$/.test(f)).sort().slice(0, -KEEP_AUTO);
  for (const f of old) {
    try {
      unlinkSync(join(AUTO_DIR, f));
    } catch {}
  }
  return { savedAt: Date.now() };
}

/** Gộp hai bản tiến độ, không làm mất dữ liệu (giống mergeProgress của bản web). */
function merge(a, b) {
  const o = { labs: {}, quiz: {}, debugs: {}, wrong: {}, flag: {}, theory: {}, hist: [], qord: {}, labOrd: {} };
  const seen = new Set();
  for (const src of [a, b]) {
    if (!src || typeof src !== "object") continue;
    for (const [k, arr] of Object.entries(src.labs ?? {})) {
      const cur = o.labs[k] ?? [];
      (arr ?? []).forEach((v, i) => (cur[i] = cur[i] || !!v));
      o.labs[k] = cur;
    }
    for (const [k, m] of Object.entries(src.quiz ?? {})) {
      o.quiz[k] ??= {};
      for (const [q, v] of Object.entries(m ?? {})) if (o.quiz[k][q] == null) o.quiz[k][q] = v;
    }
    for (const [k, v] of Object.entries(src.debugs ?? {})) if (v) o.debugs[k] = true;
    for (const [k, m] of Object.entries(src.theory ?? {})) {
      o.theory[k] ??= {};
      for (const [i, v] of Object.entries(m ?? {})) if (v) o.theory[k][i] = true;
    }
    for (const [k, m] of Object.entries(src.wrong ?? {})) {
      o.wrong[k] ??= {};
      for (const [q, v] of Object.entries(m ?? {})) o.wrong[k][q] = Math.max(o.wrong[k][q] ?? 0, v ?? 0);
    }
    for (const [k, m] of Object.entries(src.flag ?? {})) {
      o.flag[k] ??= {};
      for (const [q, v] of Object.entries(m ?? {})) if (v) o.flag[k][q] = true;
    }
    for (const x of src.hist ?? []) {
      const key = `${x?.l}:${x?.t}`;
      if (x && x.l && !seen.has(key)) {
        seen.add(key);
        o.hist.push(x);
      }
    }
    Object.assign(o.qord, src.qord ?? {});
    Object.assign(o.labOrd, src.labOrd ?? {});
  }
  o.hist.sort((x, y) => x.t - y.t);
  if (o.hist.length > 300) o.hist = o.hist.slice(-300);
  // giữ vị trí đang học + giao diện của bản hiện tại
  return { ...o, cur: a?.cur ?? b?.cur ?? "", step: a?.step ?? 0, ui: a?.ui ?? {} };
}

/** Số liệu từng bài (dùng cho báo cáo). */
function summarize(p) {
  return engine.lessons.map((l, i) => {
    const q = p.quiz?.[l.id] ?? {};
    const quizNow = l.quiz.filter((x, j) => q[j] === x.ans).length;
    const best = Math.max(quizNow, ...(p.hist ?? []).filter((h) => h.l === l.id).map((h) => h.s));
    const lab = l.lab.items.filter((_, j) => p.labs?.[l.id]?.[j]).length;
    const dbg = l.debugs.filter((d) => p.debugs?.[d.id]).length;
    const total = l.quiz.length + l.lab.items.length + l.debugs.length;
    return { i, l, best, lab, dbg, done: quizNow + lab + dbg, total };
  });
}

function report(p) {
  const rows = summarize(p);
  const sum = (f) => rows.reduce((a, r) => a + f(r), 0);
  const full = rows.filter((r) => r.done === r.total).length;
  const out = [
    "# Kết quả học tập: Khoá học VPS Linux",
    "",
    `Xuất lúc ${fmtTime(Date.now())} từ Quantum Learn.`,
    "",
    "| Chỉ số | Kết quả |",
    "|---|---|",
    `| Bài hoàn thành | ${full} / ${rows.length} |`,
    `| Quiz đúng (tốt nhất) | ${sum((r) => r.best)} / ${sum((r) => r.l.quiz.length)} |`,
    `| Lab đã pass | ${sum((r) => r.lab)} / ${sum((r) => r.l.lab.items.length)} |`,
    `| Sự cố đã sửa | ${sum((r) => r.dbg)} / ${sum((r) => r.l.debugs.length)} |`,
    "",
  ];
  let group = "";
  for (const r of rows) {
    if (r.l.group !== group) {
      group = r.l.group;
      out.push(`## ${group}`, "", "| Bài | Quiz | Lab | Sự cố | Tiến độ |", "|---|---:|---:|---:|---:|");
    }
    const pct = Math.round((r.done / Math.max(1, r.total)) * 100);
    out.push(`| ${r.i + 1}. ${r.l.short} | ${r.best}/${r.l.quiz.length} | ${r.lab}/${r.l.lab.items.length} | ${r.dbg}/${r.l.debugs.length} | ${pct}%${pct === 100 ? " ✓" : ""} |`);
    if (rows[r.i + 1]?.l.group !== group) out.push("");
  }
  const hist = (p.hist ?? []).slice(-30).reverse();
  if (hist.length) {
    const byId = new Map(engine.lessons.map((l) => [l.id, l]));
    out.push("## Lịch sử làm quiz (30 lượt gần nhất)", "", "| Thời gian | Bài | Điểm |", "|---|---|---:|");
    for (const h of hist) out.push(`| ${fmtTime(h.t)} | ${byId.get(h.l)?.short ?? h.l} | ${h.s}/${h.n} |`);
    out.push("");
  }
  return out.join("\n");
}

function exportReport({ data }) {
  const base = `ket-qua-${stamp()}`;
  const json = join(EXPORT_DIR, `${base}.json`);
  const md = join(EXPORT_DIR, `${base}.md`);
  writeAtomic(json, JSON.stringify({ app: "quantum-learn", version: 1, exportedAt: Date.now(), progress: data }, null, 1));
  writeAtomic(md, report(data));
  return { dir: EXPORT_DIR, json, md };
}

/** Đọc một file sao lưu: của app này ({progress}), bản lưu learn.json, hoặc bản sao lưu dán từ bản web. */
function readBackup(path) {
  let o;
  try {
    o = JSON.parse(readFileSync(path, "utf8"));
  } catch (e) {
    throw new Error(e?.code === "ENOENT" ? "Không tìm thấy file sao lưu" : "File sao lưu không đọc được (không phải JSON)");
  }
  const p = o && typeof o === "object" && o.progress ? o.progress : o;
  if (!p || typeof p !== "object" || !(p.labs || p.quiz || p.debugs || p.hist)) throw new Error("File không phải bản sao lưu kết quả học tập");
  return p;
}

function backups() {
  mkdirSync(EXPORT_DIR, { recursive: true }); // để nút "Mở thư mục" luôn mở được
  const list = [];
  const scan = (dir, kind, re) => {
    if (!existsSync(dir)) return;
    for (const f of readdirSync(dir)) {
      if (!re.test(f)) continue;
      const path = join(dir, f);
      list.push({ path, name: f, kind, mtime: statSync(path).mtimeMs });
    }
  };
  scan(EXPORT_DIR, "export", /\.json$/);
  scan(AUTO_DIR, "auto", /^learn-\d{4}-\d{2}-\d{2}\.json$/);
  list.sort((a, b) => b.mtime - a.mtime);
  return { dir: EXPORT_DIR, autoDir: AUTO_DIR, list: list.slice(0, 20) };
}

function restore({ path, data }) {
  return { data: merge(data, readBackup(path)) };
}


/** Chấm lại theo trạng thái hiện tại của shell (mô phỏng hoặc đã đồng bộ từ container thật). */
function gradeNow(s, passed) {
  const res = {};
  if (s.debug) {
    let ok = false;
    try { ok = !!s.debug.check(s.sh); } catch {}
    // trạng thái chỉ có trong phiên bash (biến môi trường, set -o…): chấm trên bản phát lại các lệnh đã gõ
    if (!ok && s.sh.histLines?.length) { try { ok = !!s.debug.check(shadowOf(s, { lab: s.debug })); } catch {} }
    res.solved = ok;
  } else {
    res.newly = gradeLab(s, passed);
    const now = passed.slice();
    for (const i of res.newly) now[i] = true;
    res.cases = caseState(s, now);
  }
  return res;
}

/** Bài/sự cố có lệnh đụng tới hệ thống (sudo, dịch vụ, tiến trình, docker…) → giao diện cảnh báo. */
const SYS = /\b(sudo|apt|systemctl|nginx|ufw|docker|certbot|fail2ban\S*|journalctl|adduser|useradd|usermod|userdel|sshd|kill|pkill|killall|crontab|reboot|shutdown)\b/;
const touchesSystem = (s) => SYS.test(JSON.stringify(s.debug ? [s.debug.hints, s.debug.fix] : s.lesson.lab.items.map((i) => i.hint)));

// ---- Terminal thật: real/hostterm.mjs (máy này) hoặc real/realterm.mjs (container)
const cleaned = realTerm.cleanupStale().catch(() => {});   // xoá container mồ côi của lần chạy trước, xong mới tạo cái đầu tiên
const opened = new Map();      // key → terminal đang giữ phiên
const at = (key) => opened.get(key) ?? termOf(key);
async function ropen({ key, lesson, debug, passed = [], rows, cols }) {
  let place = placeOf(debug), term = TERMS[place];
  if (place === "container") {
    await cleaned;
    // không có docker: vẫn làm được sự cố, trên shell mô phỏng
    if (!(await term.available())) { if (FORCE) throw new Error("Không kết nối được docker. Hãy bật dịch vụ docker rồi bấm «Đặt lại»."); place = "sim"; term = simTerm; }
  }
  opened.set(key, term);
  shells.delete(key);
  open({ key, lesson, debug });
  const s = shells.get(key);
  s.passed = passed.slice();
  s.sh.usesDocker = /\bdocker\b/.test(JSON.stringify(s.debug ? [s.debug.hints, s.debug.fix] : ""));
  const user = s.sh.user, host = s.sh.hostName;
  await term.start({ key, simSh: s.sh, host, user, rows, cols, emit: send });
  term.onState(key, async () => {
    const r = gradeNow(s, s.passed);
    for (const i of r.newly ?? []) s.passed[i] = true;
    send({ ev: "grade", key, ...r });
  });
  return { place, sys: touchesSystem(s) };
}

const ops = {
  catalog,
  open,
  run,
  complete,
  reset: ({ key }) => (shells.delete(key), at(key).stop(key).then(() => ({}))),
  ropen,
  rinput: ({ key, text }) => (at(key).input(key, Buffer.from(String(text), "utf8").toString("base64")), {}),
  rresize: ({ key, rows, cols }) => (at(key).resize(key, rows, cols), {}),
  rscroll: ({ key, delta }) => (at(key).scroll(key, delta), {}),
  rrepaint: ({ key }) => (at(key).repaint(key), {}),
  rstop: ({ key }) => at(key).stop(key).then(() => ({})),
  load,
  save,
  export: exportReport,
  backups,
  restore,
};
const needsEngine = new Set(["catalog", "open", "run", "complete", "export"]);

createInterface({ input: process.stdin }).on("line", (line) => {
  if (!line.trim()) return;
  let msg;
  try {
    msg = JSON.parse(line);
  } catch {
    return send({ id: null, ok: false, error: "JSON không hợp lệ" });
  }
  const fn = ops[msg.op];
  try {
    if (!fn) throw new Error(`op không hỗ trợ: ${msg.op}`);
    if (needsEngine.has(msg.op) && !engine) throw new Error(loadError ?? "Engine chưa nạp");
    Promise.resolve(fn(msg)).then(
      (r) => send({ id: msg.id, ok: true, ...r }),
      (e) => send({ id: msg.id, ok: false, error: String(e?.message ?? e) }),
    );
  } catch (e) {
    send({ id: msg.id, ok: false, error: String(e?.message ?? e) });
  }
});

// al salir (stdin cerrado o señal) se borran los contenedores de lab
const bye = () => Promise.all([hostTerm.stopAll(), realTerm.stopAll()]).finally(() => process.exit(0));
process.stdin.on("end", bye);
process.on("SIGTERM", bye);
process.on("SIGINT", bye);

