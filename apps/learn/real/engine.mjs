// Docker engine riêng của một lab: dockerd chạy BÊN TRONG container lab. Image, container, cổng, volume của bài
// không dính gì tới Docker của máy, và mất hết khi đóng bài. Backend đọc trạng thái qua một socket gắn ra ngoài.
import http from "node:http";
import { execFile, spawn } from "node:child_process";
import { mkdirSync, rmSync } from "node:fs";
import { join } from "node:path";

const docker = (args, opts = {}) => new Promise((resolve, reject) =>
  execFile("docker", args, { encoding: "utf8", timeout: 600000, maxBuffer: 32 * 1024 * 1024, ...opts }, (e, out, err) => (e ? reject(Object.assign(e, { stderr: err })) : resolve(out))));

const has = (img) => docker(["image", "inspect", "-f", "ok", img]).then(() => true, () => false);
const pulls = new Map();      // nhiều bài cùng cần một image ⇒ chỉ tải một lần
/** Bảo đảm máy có image. → tên image dùng được: chính nó, hoặc bản -alpine cùng số phiên bản (nhẹ hơn nhiều, dùng như nhau). */
function onHost(img, note) {
  if (!pulls.has(img)) pulls.set(img, (async () => {
    const small = /^(postgres|redis|nginx|node|rabbitmq):[\d.]+$/.test(img) ? img + "-alpine" : img;
    if (await has(img)) return img;
    if (small !== img && await has(small)) return small;
    note?.(`Đang tải image ${small} (chỉ lần đầu)…`);
    await docker(["pull", "-q", small]);
    return small;
  })().finally(() => pulls.delete(img)));
  return pulls.get(img);
}

export class LabEngine {
  constructor({ name, dir }) { this.name = name; this.dir = dir; this.sock = join(dir, "docker.sock"); mkdirSync(dir, { recursive: true, mode: 0o700 }); }
  async start() {
    await docker(["exec", this.name, "systemctl", "start", "docker"], { timeout: 60000 });
  }
  stop() { try { rmSync(this.dir, { recursive: true, force: true }); } catch {} }
  /** Gọi Docker API của lab. → { status, json } */
  api(method, path) {
    return new Promise((resolve, reject) => {
      const r = http.request({ socketPath: this.sock, method, path, headers: { Host: "docker" }, timeout: 20000 }, (res) => {
        const b = [];
        res.on("data", (c) => b.push(c));
        res.on("end", () => { let json = null; try { json = JSON.parse(Buffer.concat(b).toString("utf8")); } catch {} resolve({ status: res.statusCode, json }); });
      });
      r.on("timeout", () => r.destroy(new Error("docker của lab không trả lời")));
      r.on("error", reject);
      r.end();
    });
  }
  /** Chạy docker trong lab. */
  docker(args, opts) { return docker(["exec", this.name, "docker", ...args], opts); }
  /** Chép image của máy vào lab (tải về máy trước nếu chưa có), khỏi tải lại mỗi lần mở bài. */
  async load(images, note) {
    if (!images.length) return;
    const src = await Promise.all(images.map((i) => onHost(i, note)));
    await this.#copy([...new Set(src)]);
    for (const [k, i] of images.entries()) if (src[k] !== i) await this.docker(["tag", src[k], i]);
    const extra = src.filter((x) => !images.includes(x));
    if (extra.length) await this.docker(["rmi", ...new Set(extra)]).catch(() => {});      // chỉ gỡ tên phụ
  }
  async #copy(images) {
    await new Promise((resolve, reject) => {
      const src = spawn("docker", ["save", ...images], { stdio: ["ignore", "pipe", "ignore"] });
      const dst = spawn("docker", ["exec", "-i", this.name, "docker", "load", "-q"], { stdio: ["pipe", "ignore", "pipe"] });
      let err = "";
      dst.stderr.on("data", (d) => (err += d));
      dst.stdin.on("error", () => {});
      src.stdout.pipe(dst.stdin);
      src.on("error", reject); dst.on("error", reject);
      dst.on("close", (c) => (c ? reject(new Error(err.trim() || "docker load lỗi")) : resolve()));
    });
  }
  /** Dựng image từ một Dockerfile (không có thư mục kèm theo). */
  build(tag, dockerfile) {
    return new Promise((resolve, reject) => {
      const p = spawn("docker", ["exec", "-i", this.name, "docker", "build", "-q", "-t", tag, "-"], { stdio: ["pipe", "ignore", "pipe"] });
      let err = "";
      p.stderr.on("data", (d) => (err += d));
      p.on("error", reject);
      p.on("close", (c) => (c ? reject(new Error(err.trim().split("\n").pop())) : resolve()));
      p.stdin.end(dockerfile);
    });
  }
}
