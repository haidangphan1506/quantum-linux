// Terminal của Quantum Learn chạy THẲNG bash của máy (không container, không cách ly).
// - $HOME của phiên = thư mục riêng của bài (~/.local/share/quantum-learn/labs/<bài>), chỉ file đầu bài trong home được dựng
//   ở đó. Backend không tự ghi gì ra ngoài thư mục này; nhưng lệnh người học gõ có tác dụng thật lên máy.
// - Sau mỗi lệnh: đọc lại file thật + lịch sử lệnh, nạp vào shell của khoá học để các hàm check() chấm.
import { execFile, execFileSync, spawn } from "node:child_process";
import { chmodSync, closeSync, existsSync, linkSync, lstatSync, lutimesSync, mkdirSync, openSync, readFileSync, readSync, readdirSync, readlinkSync, renameSync, rmSync, symlinkSync, truncateSync, utimesSync, writeFileSync } from "node:fs";
import { homedir, userInfo } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { VT } from "./vt.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const LABS = join(process.env.XDG_DATA_HOME || join(homedir(), ".local/share"), "quantum-learn", "labs");
const ME = userInfo();
const MAX_TEXT = 65536;      // chỉ đọc nội dung tới cỡ này khi chấm
const MAX_NODES = 20000;
const OUTSIDE = ["/tmp", "/srv", "/opt", "/var/www", "/etc"];   // nơi ngoài home mà bài có thể tạo file
// lệnh đúng thì chạy mãi tới khi người học thoát: còn chạy sau LIVE_MS nghĩa là đã thành công, chấm luôn
const LIVE = /\b(logs|journalctl|tail)\b.*\s(-[a-zA-Z]*[fF]\b|--follow\b)|\bexec\b.*\s(-[a-z]*t[a-z]*|--tty)\s/;
const LIVE_MS = 1200;
const sessions = new Map();

export const available = async () => true;
export const cleanupStale = async () => {};

const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
/** Đổi tiền tố đường dẫn `from` → `to` trong một đoạn chữ (không đụng vào tên dài hơn như /home/duong2). */
const swap = (text, from, to) => String(text).replace(new RegExp(esc(from) + "(?![\\w.-])", "g"), () => to);

const labDir = (key) => join(LABS, key.replace(/[^a-zA-Z0-9_-]/g, "-"));
/** Đề bài ghi sẵn /home/<người dùng>/… : đổi sang thư mục thật của bài, để lệnh gợi ý không trúng home thật. */
export const localize = (value, key, user) => value == null ? value : JSON.parse(swap(JSON.stringify(value), `/home/${user}`, join(labDir(key), "home")));

/** Xoá thư mục bài cũ; nếu còn file không xoá được (vd. của root) thì đổi tên để bài mới luôn bắt đầu sạch. */
function clearLab(dir) {
  try { rmSync(dir, { recursive: true, force: true }); } catch {}
  if (existsSync(dir)) renameSync(dir, `${dir}.cu-${Date.now()}`);
}

/** Dựng file đầu bài (chỉ phần trong home) ra thư mục thật. Trả về ino → node gốc. */
function provision(s) {
  const { simSh, home, simHome } = s;
  const n = simSh.fs.n;
  const paths = Object.keys(n).filter((p) => p.startsWith(simHome + "/")).sort();
  const shift = Date.now() - (globalThis.VPS?.base?.NOW_MS ?? Date.now());   // giữ đúng "cũ bao nhiêu ngày"
  const linked = new Map();
  const made = [];
  mkdirSync(home, { recursive: true, mode: 0o755 });
  for (const p of paths) {
    const e = n[p], real = home + p.slice(simHome.length);
    mkdirSync(dirname(real), { recursive: true });
    if (e.t === "d") mkdirSync(real, { recursive: true });
    else if (e.t === "l") symlinkSync(swap(e.target, simHome, home), real);
    else if (linked.has(e)) { linkSync(linked.get(e), real); continue; }
    else {
      const text = swap(e.c ?? "", simHome, home);
      writeFileSync(real, text);
      if (e.size > Buffer.byteLength(text)) truncateSync(real, e.size);      // file "nặng" của bài: file thưa, không tốn đĩa
      linked.set(e, real);
    }
    made.push([real, e]);
  }
  // file nén của bài: shell khoá học chỉ giữ mô tả, ở đây dựng file nén thật
  const { arcs = {}, gz = {} } = simSh.W?.lin2 ?? {};
  const ent = (name, e) => ({ name, dir: e.t === "d", mode: (e.mode ?? 0o644) & 0o7777, text: swap(e.c ?? "", simHome, home), size: e.size });
  const packs = [
    ...Object.entries(arcs).map(([p, a]) => [p, a.kind, a.ents.filter((x) => x.node && x.node.t !== "l").map((x) => ent(x.name, x.node))]),
    ...Object.entries(gz).map(([p, e]) => [p, "gz", [ent("", e)]]),
  ].filter(([p]) => p.startsWith(simHome + "/") && n[p]).map(([p, kind, ents]) => ({ path: home + p.slice(simHome.length), kind, ents }));
  if (packs.length) execFileSync("python3", ["-I", join(HERE, "mkarchives.py")], { input: JSON.stringify(packs), timeout: 20000 });
  // từ sâu ra nông, để quyền/giờ của thư mục cha không bị các file con làm đổi
  for (const [real, e] of made.reverse()) {
    if (e.t !== "l") chmodSync(real, (e.mode ?? (e.t === "d" ? 0o755 : 0o644)) & 0o7777);
    const ms = e.mt ?? (e.mdays != null ? Date.now() - shift - e.mdays * 86400000 : null);
    if (ms != null) { const t = (ms + shift) / 1000; (e.t === "l" ? lutimesSync : utimesSync)(real, t, t); }
    const st = lstatSync(real);
    s.origin.set(st.ino, { e, mtimeMs: st.mtimeMs, uid: st.uid });
  }
}

function readText(path, size) {
  let fd;
  try {
    fd = openSync(path, "r");
    const b = Buffer.alloc(Math.min(size, MAX_TEXT));
    return b.subarray(0, readSync(fd, b, 0, b.length, 0)).toString("utf8").replace(/\0+$/, "");
  } catch { return ""; } finally { if (fd != null) closeSync(fd); }
}

const names = { user: new Map(), group: new Map() };
function idName(kind, id) {
  const m = names[kind];
  if (!m.has(id)) {
    try {
      for (const l of readFileSync(kind === "user" ? "/etc/passwd" : "/etc/group", "utf8").split("\n")) { const f = l.split(":"); if (f[2]) m.set(+f[2], f[0]); }
    } catch {}
    if (!m.has(id)) m.set(id, String(id));
  }
  return m.get(id);
}

/** Một mục thật → node của shell khoá học. */
function toNode(s, path, st, seen) {
  if (!st.isDirectory() && seen.has(st.ino)) return seen.get(st.ino);        // hard link: cùng một node
  const o = s.origin.get(st.ino);
  const e = { mode: st.mode & 0o7777, owner: st.uid === ME.uid ? s.simSh.user : idName("user", st.uid) };
  if (st.gid !== ME.gid) e.group = idName("group", st.gid);
  if (o && st.uid === o.uid) { e.owner = o.e.owner; if (o.e.group) e.group = o.e.group; }   // chủ sở hữu theo đề (không dựng được nếu thiếu root)
  if (o && o.mtimeMs === st.mtimeMs) { if (o.e.mt != null) e.mt = o.e.mt; if (o.e.mdays != null) e.mdays = o.e.mdays; }
  if (st.isDirectory()) e.t = "d";
  else if (st.isSymbolicLink()) { e.t = "l"; e.target = swap(readlinkSync(path), s.home, s.simHome); }
  else {
    e.t = "f";
    e.c = st.isFile() ? swap(readText(path, st.size), s.home, s.simHome) : "";
    if (st.size > MAX_TEXT) e.size = st.size;
    if (st.nlink > 1) e.nl = st.nlink;
    seen.set(st.ino, e);
  }
  return e;
}

function readHome(s, nodes) {
  const seen = new Map();
  let count = 0;
  const walk = (dir, sim) => {
    let list;
    try { list = readdirSync(dir); } catch { return; }
    for (const f of list) {
      if (++count > MAX_NODES) return;
      const p = join(dir, f);
      if (p === s.hist) continue;
      let st;
      try { st = lstatSync(p); nodes[`${sim}/${f}`] = toNode(s, p, st, seen); } catch { continue; }
      if (st.isDirectory()) walk(p, `${sim}/${f}`);
    }
  };
  nodes[s.simHome] = toNode(s, s.home, lstatSync(s.home), seen);
  walk(s.home, s.simHome);
}

/** Tách dòng lệnh thành từng lệnh đơn, hiểu dấu nháy: `grep 'a|b' f | wc -l` → [grep 'a|b' f, wc -l]. */
function splitCommands(line) {
  const out = [];
  let raw = "", bare = "", quote = "";
  const push = () => { if (raw.trim()) out.push([raw.trim(), bare.trim()]); raw = bare = ""; };
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (quote) { raw += c; if (c === quote) quote = ""; else bare += c; }
    else if (c === "\\") { raw += c + (line[i + 1] ?? ""); bare += line[++i] ?? ""; }
    else if (c === "'" || c === '"') { raw += c; quote = c; }
    else if (c === "|" || c === ";" || c === "\n" || (c === "&" && line[i + 1] === "&")) push(), c === "&" && i++;
    else { raw += c; bare += c; }
  }
  push();
  return out;
}

/** File ngoài home vừa được tạo/sửa từ lúc mở bài. */
function readOutside(s, nodes) {
  return new Promise((resolve) => {
    execFile("find", [...OUTSIDE.filter(existsSync), "-xdev", "-newercm", s.marker, "-print0"], { encoding: "utf8", timeout: 5000, maxBuffer: 16 * 1024 * 1024 }, (_e, out) => {
      const seen = new Map();
      for (const p of String(out || "").split("\0").filter(Boolean).slice(0, 2000)) {
        try { nodes[p] = toNode(s, p, lstatSync(p), seen); } catch {}
      }
      resolve();
    });
  });
}

function readHistory(s) {
  const hist = [], histLines = [];
  let raw = "";
  try { raw = readFileSync(s.hist, "utf8"); } catch {}
  if (s.live) raw += `0\t${s.live}\0`;
  for (const rec of raw.split("\0")) {
    const i = rec.indexOf("\t");
    if (i < 0) continue;
    const code = parseInt(rec, 10) || 0;
    const cmd = swap(rec.slice(i + 1).trim(), s.home, s.simHome);
    if (!cmd) continue;
    histLines.push({ cmd, code });
    // mỗi lệnh đơn trong dòng là một mục (check() so với dạng đã bỏ dấu nháy, như shell của khoá học)
    for (const forms of splitCommands(cmd)) for (const part of new Set(forms)) hist.push({ cmd: part, code, sudo: /^sudo\b/.test(part), out: "" });
  }
  return { hist, histLines };
}

async function runGrade(s) {
  if (s.grading) { s.again = true; return; }
  s.grading = true;
  try {
    const nodes = { ...s.base };
    readHome(s, nodes);
    await readOutside(s, nodes);
    s.simSh.fs.n = nodes;
    Object.assign(s.simSh, readHistory(s));
    if (s.pwd) s.simSh.cwd = swap(s.pwd, s.home, s.simHome);
    if (sessions.get(s.key) === s) await s.onState?.(s);
  } catch (e) {
    s.emit({ ev: "note", key: s.key, text: "Không đọc được trạng thái bài: " + (e?.message ?? e) });
  } finally {
    s.grading = false;
    if (s.again) { s.again = false; scheduleGrade(s); }
  }
}
function scheduleGrade(s) {
  clearTimeout(s.gradeTimer);
  s.gradeTimer = setTimeout(() => runGrade(s), 150);
}

export async function start({ key, simSh, emit, rows = 28, cols = 100 }) {
  await stop(key);
  const dir = labDir(key);
  clearLab(dir);
  const simHome = simSh.home, home = join(dir, "home");
  const s = { key, dir, home, simHome, simSh, emit, hist: join(dir, "history"), marker: join(dir, "start"), origin: new Map(), base: {},
    vt: new VT(rows, cols), offset: 0, dead: false, ready: false, timer: null, gradeTimer: null, grading: false, again: false };
  for (const [p, e] of Object.entries(simSh.fs.n)) if (p !== simHome && !p.startsWith(simHome + "/")) s.base[p] = e;
  provision(s);
  writeFileSync(s.hist, "", { mode: 0o600 });
  writeFileSync(s.marker, "");
  sessions.set(key, s);

  const env = { ...process.env, HOME: home, QL_HIST: s.hist, HISTFILE: join(dir, "bash_history"), TERM: "xterm-256color" };
  for (const k of ["XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME", "BASH_ENV", "PROMPT_COMMAND"]) delete env[k];
  let cwd = swap(simSh.cwd || simHome, simHome, home);
  if (!existsSync(cwd)) cwd = home;
  const vt = s.vt;
  const pty = s.pty = spawn("python3", ["-I", join(HERE, "ptyhost.py"), "bash", "--rcfile", join(HERE, "hostrc"), "-i"], { cwd, env, stdio: ["pipe", "pipe", "inherit"] });
  pty.on("error", (e) => { s.dead = true; emit({ ev: "note", key, text: "Không mở được shell: " + e.message }); });
  pty.stdin.on("error", () => {});
  if (rows !== 28 || cols !== 100) pty.stdin.write(JSON.stringify({ r: [rows, cols] }) + "\n");
  vt.reply = (t) => write(s, Buffer.from(t));
  vt.onOsc = (o) => {
    if (!o.startsWith("777;ql")) return;
    clearTimeout(s.liveTimer);
    s.live = "";
    if (o === "777;qlrun") {
      s.liveTimer = setTimeout(() => {
        let cmd = "";
        try { cmd = readFileSync(s.hist + ".run", "utf8").trim(); } catch {}
        if (!LIVE.test(cmd)) return;
        s.live = cmd;
        scheduleGrade(s);
      }, LIVE_MS);
      return;
    }
    const m = /^777;ql;(-?\d+);(.*)$/.exec(o);
    if (!m) return;
    s.pwd = m[2];
    if (s.ready) scheduleGrade(s); else s.ready = true;   // dấu nhắc đầu tiên không tính
  };
  let acc = "";
  pty.stdout.on("data", (d) => {
    acc += d.toString("latin1");
    let i;
    while ((i = acc.indexOf("\n")) >= 0) {
      const line = acc.slice(0, i); acc = acc.slice(i + 1);
      let m; try { m = JSON.parse(line); } catch { continue; }
      if (m.o) { vt.write(Buffer.from(m.o, "base64")); s.offset = 0; schedulePaint(s); }
      else if (m.x != null) { s.dead = true; paint(s); emit({ ev: "exit", key, code: m.x }); }
    }
  });
  pty.on("exit", () => { s.dead = true; });
  await runGrade(s);
}

function write(s, buf) {
  if (s.dead || !s.pty?.stdin.writable) return;
  s.pty.stdin.write(JSON.stringify({ i: buf.toString("base64") }) + "\n");
}
function schedulePaint(s) { s.timer ??= setTimeout(() => { s.timer = null; paint(s); }, 25); }
function paint(s) { if (sessions.get(s.key) === s) s.emit({ ev: "screen", key: s.key, ...s.vt.snapshot(s.offset), dead: s.dead }); }

export function input(key, b64) { const s = sessions.get(key); if (s) write(s, Buffer.from(b64, "base64")); }
export function resize(key, rows, cols) {
  const s = sessions.get(key);
  if (!s || rows < 2 || cols < 10 || (rows === s.vt.rows && cols === s.vt.cols)) return;
  s.vt.resize(rows, cols);
  if (!s.dead) s.pty.stdin.write(JSON.stringify({ r: [rows, cols] }) + "\n");
  paint(s);
}
export function scroll(key, delta) {
  const s = sessions.get(key);
  if (!s) return;
  s.offset = Math.max(0, Math.min(s.vt.scrollback.length, s.offset + delta));
  paint(s);
}
export function repaint(key) { const s = sessions.get(key); if (s) paint(s); }
export function onState(key, fn) { const s = sessions.get(key); if (s) s.onState = fn; }

export async function stop(key) {
  const s = sessions.get(key);
  if (!s) return;
  sessions.delete(key);
  clearTimeout(s.timer); clearTimeout(s.gradeTimer); clearTimeout(s.liveTimer);
  const gone = s.dead ? null : new Promise((r) => { s.pty.once("exit", r); setTimeout(r, 1000).unref(); });
  s.pty.kill();          // đóng PTY: bash và các job của nó nhận SIGHUP
  await gone;
  clearLab(s.dir);
}
export const stopAll = () => Promise.all([...sessions.keys()].map(stop));
