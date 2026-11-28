
import { pathToFileURL } from "node:url";
const course = "/home/haidangphan/Documents/tutor/course-vps";
globalThis.window ??= globalThis;
await import(pathToFileURL(course + "/lib/course/engine/index.js").href);
const G = globalThis, V = G.VPS, C = G.COURSE;
globalThis.__setup = (s) => { C.vpsBase(s); };
const cmds = process.argv.slice(2);
const sh = new V.Shell({ host: "vps", user: "haidangphan", setup: (s) => { C.vpsBase(s); if (globalThis.__pg) V.pgInit(s, { owner: "root", hbaPath: "/etc/postgresql/16/main/pg_hba.conf", hba: "local all postgres peer\nlocal all all scram-sha-256\nhost all all 127.0.0.1/32 scram-sha-256\n", roles: { postgres: { super: true, login: true, pw: "Pg-Super-9xK2" }, app: { super: false, login: true, pw: "Ab12cd34ef56" } } }); } });
for (const c of cmds) { let o; try { o = sh.run(c); } catch (e) { o = { out: "THROW: " + e.message, code: -1 }; } console.log("$ " + c + "\n[" + o.code + "] " + String(o.out).slice(0, 400)); }
