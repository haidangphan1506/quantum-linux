// Docker trong lab (engine riêng của lab, xem engine.mjs):
//   provisionDocker / bridgeDocker : các bài VPS, trạng thái ở W.containers / W.images / W.volumes
//   provisionDk / bridgeDk         : nhóm "Docker & Compose", trạng thái ở W.dk. Lỗi được dựng bằng chính các lệnh
//                                    docker mà bài khai báo (W.dk.start), chạy thật trong lab.
import { execFile } from "node:child_process";
import { dirname, posix } from "node:path";

const STUB_NAMES = /^(tutor-[a-z0-9-]+)(:|$)/;     // image hư cấu của khoá học → image giả nhỏ dựng tại chỗ

/** Bài có dùng Docker không. */
export const needsDocker = (simSh) => !!(simSh.W?.dk || (simSh.W?.containers ?? []).length || simSh.usesDocker);

/** Image giả cho ứng dụng của khoá học: app Node nhỏ trả /, /health, /api/* (hoặc worker chỉ ngủ). Không cần mạng để dựng. */
function stubFile(img) {
  const main = /worker/.test(img) ? "console.log('worker started');setInterval(()=>{},1e6);" : "const http=require('http'),p=+process.env.PORT||3000;"
    + "http.createServer((q,r)=>{const u=q.url.split('?')[0],j=/^\\/(health|healthz|api)(\\/|$)/.test(u);r.writeHead(200,{'Content-Type':j?'application/json':'text/html'});"
    + "r.end(/^\\/health/.test(u)?'{\"status\":\"ok\"}\\n':j?'{\"ok\":true}\\n':'<!doctype html><title>Tutor</title><h1>Tutor</h1>\\n');}).listen(p,'0.0.0.0',()=>console.log('listening on '+p));";
  const b64 = (t) => Buffer.from(t).toString("base64");
  return `FROM ${STUB_BASE}
WORKDIR /app
RUN mkdir dist && echo ${b64(main + "process.on('SIGTERM',()=>process.exit(0));\n")} | base64 -d > dist/main.js && echo ${b64('{"name":"tutor-api","version":"1.0.0"}\n')} | base64 -d > package.json && chown -R node /app
ENV PORT=3000
USER node
CMD ["node","dist/main.js"]
`;
}
const STUB_BASE = "node:22-alpine";

/** Thư mục làm việc của một project compose trong hệ file mô phỏng (thư mục chứa docker-compose.yml). */
function projectDir(simSh, proj) {
  const n = simSh.fs.n;
  const files = Object.keys(n).filter((p) => /\/(docker-)?compose\.ya?ml$/.test(p) && n[p].t === "f");
  return dirname(files.find((p) => posix.basename(dirname(p)) === proj) ?? files[0] ?? simSh.home + "/" + proj);
}

/** Dựng các container có sẵn của bài trong engine của lab. */
export async function provisionDocker(simSh, ctx) {
  const W = simSh.W;
  const cts = (W?.containers ?? []).filter((c) => c && c.name && c.image);
  const d = (args, o) => ctx.engine.docker(args, o);
  const nets = new Set(), vols = new Set();
  // image bài có sẵn: của container, trong danh sách image, và trong các file compose
  const n = simSh.fs.n, listed = (Array.isArray(W?.images) ? W.images : []).map((i) => `${i.repo}:${i.tag}`);
  const composed = Object.keys(n).filter((p) => /compose[\w.-]*\.ya?ml$/.test(p) && n[p].t === "f").flatMap((p) => [...String(n[p].c).matchAll(/^\s*image:\s*["']?([\w./:-]+)["']?\s*$/gm)].map((m) => m[1]));
  const usable = (i) => STUB_NAMES.test(i) || /^(postgres|redis|nginx|node|rabbitmq|alpine|busybox|hello-world)(:|$)/.test(i);
  const images = [...new Set([...cts.map((c) => c.image), ...[...listed, ...composed].filter(usable)])], stubs = images.filter((i) => STUB_NAMES.test(i));
  await ctx.engine.load([...images.filter((i) => !STUB_NAMES.test(i)), ...(stubs.length ? [STUB_BASE] : [])], ctx.note);
  for (const i of stubs) await ctx.engine.build(i, stubFile(i));
  for (const c of cts) {
    const proj = c.proj || null;
    const dir = proj ? projectDir(simSh, proj) : null;
    const compose = proj ? ["--label", `com.docker.compose.project=${proj}`, "--label", `com.docker.compose.service=${c.svc || c.name}`,
      "--label", "com.docker.compose.container-number=1", "--label", "com.docker.compose.oneoff=False",
      "--label", "com.docker.compose.config-hash=quantum-learn",      // thiếu nhãn này thì compose không nhận container là của mình
      "--label", `com.docker.compose.project.working_dir=${dir}`, "--label", `com.docker.compose.project.config_files=${dir}/docker-compose.yml`] : [];
    const args = ["run", "-d", "--name", c.name, ...compose];
    if (proj) {
      const net = `${proj}_default`;
      if (!nets.has(net)) {
        nets.add(net);
        await d(["network", "create", "--label", `com.docker.compose.project=${proj}`, "--label", "com.docker.compose.network=default", net]).catch(() => {});
      }
      args.push("--network", net, "--network-alias", c.svc || c.name);
    }
    const env = Object.assign({}, c.env || {});
    const firstCont = (c.ports || [])[0]?.cont;
    if (STUB_NAMES.test(c.image) && !env.PORT) env.PORT = String(firstCont || 3000);
    for (const [k, v] of Object.entries(env)) args.push("-e", `${k}=${v}`);
    for (const p of c.ports || []) if (p.host && p.cont) args.push("-p", `${p.bind && p.bind !== "0.0.0.0" ? p.bind + ":" : ""}${p.host}:${p.cont}`);
    if (c.restartPolicy && c.restartPolicy !== "no") args.push("--restart", c.restartPolicy);
    if (c.memMB) args.push("--memory", `${c.memMB}m`);
    for (const v of c.svcCfg?.volumes ?? []) {
      const parts = String(v).split(":");
      const [src, dst] = parts;
      if (!dst) continue;
      if (/^[A-Za-z0-9][\w.-]*$/.test(src)) {
        const vn = proj ? `${proj}_${src}` : src;
        if (!vols.has(vn)) {
          vols.add(vn);
          await d(["volume", "create", ...(proj ? ["--label", `com.docker.compose.project=${proj}`, "--label", `com.docker.compose.volume=${src}`] : []), vn]).catch(() => {});
        }
        args.push("-v", `${vn}:${dst}`);
      } else {
        parts[0] = posix.resolve(dir ?? simSh.home, src);
        args.push("-v", parts.join(":"));
      }
    }
    args.push(c.image);
    try {
      await d(args, { timeout: 120000 });
      if (c.state === "exited" || c.state === "created") await d(["stop", "-t", "1", c.name]).catch(() => {});
    } catch (e) {
      const msg = String(e.stderr || e.message).split("\n").find((x) => /error|failed|denied|conflict/i.test(x)) || e.message;
      ctx.note?.(`Không dựng được container ${c.name}: ${msg.trim().slice(0, 300)}`);
    }
  }
}

/** Trạng thái thật → mô hình docker của khoá học. */
export async function bridgeDocker(simSh, engine, nodes, user) {
  const W = simSh.W;
  if (!W) return;
  const list = (await engine.api("GET", "/containers/json?all=1")).json ?? [];
  const old = W.containers ?? [];
  const next = [];
  for (const it of list) {
    const r = await engine.api("GET", `/containers/${it.Id}/json`);
    const j = r.json;
    if (!j) continue;
    const name = j.Name.replace(/^\//, "");
    const prev = old.find((c) => c.name === name) ?? {};
    const env = {};
    for (const e of j.Config?.Env ?? []) { const i = e.indexOf("="); env[e.slice(0, i)] = e.slice(i + 1); }
    const ports = [];
    for (const [cport, arr] of Object.entries(j.HostConfig?.PortBindings ?? {})) {
      for (const b of arr || []) ports.push({ bind: b.HostIp || "0.0.0.0", host: +b.HostPort, cont: parseInt(cport, 10) });
    }
    const L = j.Config?.Labels ?? {};
    const netsObj = j.NetworkSettings?.Networks ?? {};
    next.push(Object.assign({}, prev, {
      id: j.Id.slice(0, 12), name, image: j.Config?.Image, state: j.State?.Status, status: it.Status,
      exitCode: j.State?.ExitCode ?? 0, ports, env,
      restartPolicy: j.HostConfig?.RestartPolicy?.Name || "no",
      memMB: j.HostConfig?.Memory ? Math.round(j.HostConfig.Memory / 1048576) : null,
      proj: L["com.docker.compose.project"] ?? prev.proj, svc: L["com.docker.compose.service"] ?? prev.svc,
      nets: Object.keys(netsObj), ip: Object.values(netsObj)[0]?.IPAddress ?? prev.ip,
      health: j.State?.Health?.Status ?? null, portErr: null,
    }));
  }
  W.containers = next;
  const imgs = (await engine.api("GET", "/images/json")).json ?? [];
  const prevImgs = Array.isArray(W.images) ? W.images : [];
  W.images = imgs.flatMap((i) => (i.RepoTags?.length ? i.RepoTags : ["<none>:<none>"]).map((t) => {
    const k = t.lastIndexOf(":");
    const repo = t.slice(0, k), tag = t.slice(k + 1);
    const prev = prevImgs.find((x) => x.repo === repo && x.tag === tag) ?? {};
    return Object.assign({}, prev, { repo, tag, id: i.Id.replace(/^sha256:/, "").slice(0, 12), size: Math.round(i.Size / 1e6) + "MB" });
  }));
  const vols = (await engine.api("GET", "/volumes")).json?.Volumes ?? [];
  W.volumes = vols.map((v) => v.Name);
  // nhóm docker và đăng nhập registry: đọc từ hệ file thật của lab
  const grp = String(nodes["/etc/group"]?.c ?? "").split("\n").find((l) => l.startsWith("docker:"));
  if (grp != null) W.dockerGroup = grp.split(":")[3]?.split(",").includes(user) || user === "root";
  const home = user === "root" ? "/root" : "/home/" + user;
  try {
    const cfg = JSON.parse(nodes[home + "/.docker/config.json"]?.c ?? "{}");
    const auths = Object.keys(cfg.auths ?? {});
    if (auths.length) W.dockerLogin = auths[0].replace(/^https?:\/\//, "").replace(/\/v1\/?$/, "").replace(/^index\.docker\.io$/, "docker.io");
  } catch {}
}

/** Nhóm "Docker & Compose": đặt file về lúc đầu bài rồi chạy lại từng lệnh gây lỗi bằng docker thật. */
export async function provisionDk(simSh, { engine, name, user, note }) {
  const { files = {}, run = [], remote = [], crash = {} } = simSh.W.dk.start ?? {};
  const text = (t) => (Array.isArray(t) ? t.join("\n") + "\n" : String(t));
  const all = [...Object.values(files).map(text), ...run].join("\n");
  const images = new Set(all.match(/\b(?:postgres|redis|rabbitmq|nginx|node|alpine|busybox):(?=\d|alpine|latest)[\w.-]+/g) ?? []);
  if (remote.length) images.add("alpine:3");
  await engine.load([...images], note);
  for (const img of remote) {        // image riêng của khoá học (không có trên Docker Hub): bản giả chạy được, hoặc hỏng đúng như đề
    const c = crash[img];
    await engine.build(img, `FROM alpine:3\nWORKDIR /app\nRUN printf '%s\\n' '#!/bin/sh' ${c
      ? `${c.slice(1).map((l) => q(`echo ${q(l)} >&2`)).join(" ")} 'exit ${c[0]}'` : `'echo "[Nest] LOG  Nest application successfully started"' 'trap "exit 0" TERM INT' 'while :; do sleep 1 & wait $!; done'`} > /usr/local/bin/node && chmod +x /usr/local/bin/node\nCMD ["node","dist/main.js"]\n`);
  }
  const put = Object.entries(files).map(([f, t]) => `mkdir -p "$(dirname ${q(f)})"; printf %s ${q(Buffer.from(text(t)).toString("base64"))} | base64 -d > ${q(f)}`);
  const script = [...put, ...run.map((c) => (/^docker (compose )?.*\bexec\b/.test(c)      // dịch vụ bên trong có thể chưa sẵn sàng: thử lại
    ? `for i in $(seq 40); do { ${c}\n} </dev/null && break; sleep 1; done` : `{ ${c}\n} </dev/null`)), "true"].join("\n");
  await new Promise((resolve) => execFile("docker", ["exec", "-u", user, "-w", simSh.cwd, name, "bash", "-c", script], { timeout: 240000, maxBuffer: 16 * 1024 * 1024 },
    (e, _o, err) => { if (e?.killed) note("Dựng sự cố quá lâu, có thể thiếu một phần trạng thái ban đầu."); if (process.env.QL_DEBUG) console.error("dk setup", err); resolve(); }));
}
const q = (s) => "'" + String(s).replace(/'/g, "'\\''") + "'";

/** Trạng thái docker thật → W.dk (các trường mà check() của sự cố đọc). */
const imageFiles = new Map();      // id image → file trong /app (nội dung chỉ lấy cho .next/static)
export async function bridgeDk(simSh, engine) {
  const d = simSh.W.dk, get = async (p) => (await engine.api("GET", p)).json;
  const cts = await Promise.all(((await get("/containers/json?all=1")) ?? []).map((c) => get(`/containers/${c.Id}/json`)));
  const env = (l) => Object.fromEntries((l ?? []).map((e) => { const i = e.indexOf("="); return [e.slice(0, i), e.slice(i + 1)]; }));
  const shellCmd = (c) => Array.isArray(c) && /(^|\/)sh$/.test(c[0]) && c[1] === "-c";
  d.cts = cts.filter((j) => j?.State).map((j) => {
    const L = j.Config.Labels ?? {}, hc = j.State.Health?.Status;
    return { id: j.Id, name: j.Name.slice(1), image: j.Config.Image, state: j.State.Status, exit: j.State.ExitCode, env: env(j.Config.Env), cmd: j.Config.Cmd, shellCmd: shellCmd(j.Config.Cmd),
      ports: Object.entries(j.HostConfig.PortBindings ?? {}).flatMap(([to, a]) => (a ?? []).map((b) => ({ ip: b.HostIp || "0.0.0.0", host: +b.HostPort, to: parseInt(to, 10) }))),
      mounts: (j.Mounts ?? []).map((m) => ({ name: m.Type === "volume" ? m.Name : null, host: m.Type === "bind" ? m.Source : null, to: m.Destination, ro: !m.RW })),
      nets: Object.keys(j.NetworkSettings.Networks ?? {}), restart: j.HostConfig.RestartPolicy?.Name || "no", hc: !!hc, health: hc ?? null, user: j.Config.User, logs: [], fs: {},
      proj: L["com.docker.compose.project"] ?? null, svc: L["com.docker.compose.service"] ?? null };
  });
  const imgs = {};
  for (const i of (await get("/images/json")) ?? []) for (const tag of i.RepoTags ?? []) {
    const c = (await get(`/images/${encodeURI(tag)}/json`))?.Config ?? {};
    imgs[tag] = { id: i.Id, size: Math.round(i.Size / 1e6), user: c.User || "", cmd: c.Cmd ?? null, shellCmd: shellCmd(c.Cmd), files: /^(hoc-app|tutor-ui):/.test(tag) ? await filesOf(engine, tag, i.Id) : {} };
  }
  d.images = imgs;
  const vols = {};
  for (const v of (await get("/volumes"))?.Volumes ?? []) vols[v.Name] = { fs: {}, db: {} };
  for (const c of d.cts) {
    const v = vols[c.mounts.find((m) => m.name)?.name];
    if (!v || c.state !== "running") continue;
    if (/postgres/.test(c.image)) v.db.dbs = await pgState(engine, c).catch(() => ({ postgres: {} }));
    else if (/rabbitmq/.test(c.image)) v.db.perm = await mqPerm(engine, c).catch(() => ({}));
  }
  d.vols = vols;
}
async function filesOf(engine, tag, id) {
  if (!imageFiles.has(id)) {
    const out = await engine.docker(["run", "--rm", "--network", "none", "--entrypoint", "sh", tag, "-c",
      "find /app -name node_modules -prune -o -type f -print; find /app/.next/static -type f -size -200k 2>/dev/null | while read -r f; do printf '\\001%s\\002' \"$f\"; cat \"$f\"; done"], { timeout: 30000 }).catch(() => null);
    if (out == null) return {};
    const [list, ...body] = out.split("\x01");
    const files = Object.fromEntries(list.split("\n").filter(Boolean).map((f) => [f, ""]));
    for (const b of body) { const i = b.indexOf("\x02"); files[b.slice(0, i)] = b.slice(i + 1); }
    imageFiles.set(id, files);
  }
  return imageFiles.get(id);
}
async function pgState(engine, c) {
  const sql = (db, s) => engine.docker(["exec", c.name, "psql", "-U", c.env.POSTGRES_USER || "postgres", "-d", db, "-Atc", s], { timeout: 10000 }).then((o) => o.split("\n").filter(Boolean));
  const dbs = {};
  for (const db of await sql("postgres", "select datname from pg_database where not datistemplate")) {
    dbs[db] = {};
    for (const t of await sql(db, "select tablename from pg_tables where schemaname='public'")) dbs[db][t] = {};
  }
  return dbs;
}
async function mqPerm(engine, c) {
  const out = await engine.docker(["exec", c.name, "rabbitmqctl", "-q", "list_permissions", "-p", "/", "--no-table-headers"], { timeout: 20000 });
  return Object.fromEntries(out.split("\n").filter(Boolean).map((l) => l.split("\t")).map(([u, ...p]) => [u, p]));
}
