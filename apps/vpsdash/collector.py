#!/usr/bin/env python3
"""VPS Dashboard collector.
  collector.py [local|user@host] [port] [identity]
Chạy local, hoặc qua SSH (không cần cài gì trên VPS, chỉ cần python3): code được nén (zlib) và gửi qua stdin của ssh.
Máy local relay stdout của ssh qua _sanitize_line: đọc từng dòng tối đa 1 MiB (dòng dài hơn bị bỏ tới '\n' kế tiếp);
MỌI dòng được decode (utf-8, lỗi → thay thế) rồi json.loads (NaN/Infinity → null); không phải JSON object thì BỎ; mọi dòng
đến TRƯỚC dòng hello đầu tiên cũng BỎ. Mọi dòng bị gỡ key top-level "__proto__" và helper_install / helper_install_err /
helper_target / sudo_snippet / sudo_snippet_ro do máy từ xa gửi (kể cả key viết escape như "helper\\u005finstall").
User ssh thật lấy MỘT lần bằng "ssh -G" (đúng cả với alias trong ~/.ssh/config). Chỉ dòng hello ĐẦU TIÊN được gán các key
sinh ở local: helper_install (từ file helper local), sudo_snippet / sudo_snippet_ro và helper_target = host; user hello
phải khớp regex VÀ trùng user ssh, không thì (hoặc không xác định được user ssh) user = "", helper_install = "",
sudo_snippet* = "" và helper_install_err = lý do. Dòng sau có key "user" bị ghi đè bằng user đã kiểm của hello đầu.
"tools" (mọi dòng) chỉ giữ ufw / fail2ban / nginx / systemctl, giá trị nằm trong TOOL_PATHS (không khớp → ""), key lạ bỏ.
Dòng được dump lại JSON gọn (không có NaN).
Không sinh được lệnh thì helper_install = "" và helper_install_err = lý do (chuỗi lỗi KHÔNG nằm trong helper_install).
Chạy local: hello có helper_target = "local", sudo_snippet* sinh từ user tiến trình và tools (đã lọc TOOL_PATHS).
sudo_snippet: xem sudo_snippet_info (lệnh 'sh -c …' cài /etc/sudoers.d/quantum-vps, dự phòng khi không cài được helper).

Stdout: mỗi chu kỳ (mặc định 2 s, chỉnh 1..30 s bằng interval) một dòng {"t":"stat",…}; ngoài ra {"t":"hello"|"info"|"result"|"logs"|"sec"|…}.
  ev      {"t":"ev","k":login_ok|login_fail|ban|unban,"ts","ip","user"|"jail","method","allowed"(login_ok: IP thuộc ignoreip)}
          sự kiện theo dõi nền (journal sshd/fail2ban, hoặc file logtarget của fail2ban), gửi ngay khi có; không cần lệnh
  evsrc   {"t":"evsrc","src":"journal"|"f2blog","ok":bool,"err":…}: trạng thái nguồn log (lỗi quyền, thiếu journalctl…)
Stdin: mỗi lệnh một dòng; dòng > 4096 ký tự → result ok=false "lệnh quá dài"; dòng > 1 MiB bị bỏ tới '\\n' kế tiếp:
  interval <s>                  → chu kỳ stat 1..30 s (xử lý ngay)
  histlong                      → {"t":"histlong","points":[…]} (xử lý ngay)
  timers                        → {"t":"timers","systemd":[…],"systemd_text":[…],"cron":[…],"crond":[…],"user":…}
  logsince <unit> <cursor|->    → {"t":"logsince","unit":…,"lines":[…],"cursor":…,"more":bool,"err":…}
                                  cắt theo ranh giới entry: tối đa 200 entry cuối và ~2000 dòng; more = đủ 200 entry
                                  hoặc có cắt bớt. cursor "-" = 200 entry cuối
  svc <start|stop|restart|enable|disable> <unit>
  logs <unit> | dock <start|stop|restart> <runtime> <container> | dlogs <runtime> <container> | kill <pid>  (kill: SIGTERM)
  dstats                        → {"t":"dstats","dstats":{…},"err":""} (lấy mẫu ngay, chỉ runtime đầu tiên có mặt trong
                                  docker, podman; không có runtime hoặc lỗi: dstats {} + err)
  dlogsince <runtime> <container> <since|->
                                → {"t":"dlogsince","id":…,"lines":[…],"since":epoch,"more":bool,"err":…}
                                  lines: ≤200 dòng có timestamp, có thể kèm dòng KHÔNG timestamp (mảnh tiếp nối, xếp ngay sau
                                  dòng trước của cùng luồng stdout/stderr); more = số dòng có timestamp >= 200.
                                  since = epoch (giây, thập phân) của dòng mới nhất + 1 µs, dùng làm since của lần sau;
                                  không có dòng có timestamp: since giữ nguyên (since "-": thời điểm hiện tại).
                                  "-" = 200 dòng cuối. since: epoch nguyên/thập phân, tối đa 12 chữ số nguyên, 9 chữ số thập phân
  drm <docker|podman> <container>
                                → xoá container ĐÃ DỪNG (không -f); đang chạy thì báo lỗi; result
  dcomp <up|down|pull|restart> <docker|podman> <project>
                                → docker/podman compose của project (thư mục + file lấy từ label container có config-hash,
                                  hoặc cache RAM sau lần thành công trước để up lại sau down; kiểm owner/quyền ghi); chạy
                                  với cwd = thư mục project, -f đường dẫn tuyệt đối; result (đã che bí mật) kèm file đã dùng.
                                  up = up -d; pull (timeout 600 s) chiếm 1 slot thao tác (tối đa 2 slot dùng chung)
                                  drm/dcomp/dlogsince KHÔNG dùng fallback sudo chung: chỉ docker, khi lỗi quyền socket docker,
                                  thử lại một lần bằng sudo -n; podman không bao giờ sudo
  runtime: docker | podman | kiri | nerdctl
  sec <ports|ufw|f2b|nginx|sessions> → {"t":"sec","scope":…}  (sessions: items [{user,tty,pid,client,since,shell:{pid,cmd,tty},self}])
  ufw rule <allow|deny> <port[:port][/tcp|udp]|any> <ip|cidr|any> | ufw delete <n> | ufw enable|disable|reload
  f2b ban|unban <jail> <ip> | f2b reload | nginx test|reload
  cfg <unit> / cfgread <unit> <n> / dcfg <rt> <ct> / dcfgread <rt> <ct> <n> / rv <id rN> …  (như trước)
Slot: lệnh đọc (sec, cfg, logs, timers, logsince, dlogsince, dstats, …) tối đa 3 cái đồng thời; trùng hệt dòng đang chạy thì bỏ im lặng;
quá tải thì bỏ im lặng. Lệnh thao tác (svc, dock, kill, drm, dcomp, ufw rule/delete/enable/…, f2b ban/unban/reload, nginx reload)
tối đa 2 cái; quá tải → result ok=false.
Result: {"t":"result","ok":bool,"msg":…,"id":…}.

Stat gồm: t, ts (epoch giây), cpu, cores, mem, disks, rx, tx (byte/s), dr, dw (byte/s), load, uptime, hist, procs và:
  services          chỉ gửi khi nội dung đổi, hoặc ≥15 s từ lần gửi trước. Không có key → QML phải MERGE, không thay cả stat.
  docker            [{rt,id,name,image,state,status,networks,project}] (chỉ gửi như services); networks = [tên network] container đang gắn vào,
                    project = nhãn com.docker.compose.project, "" nếu không có hoặc không khớp tên project hợp lệ
  dstats            {name:{cpu(%),mem(byte),mem_pct(%),net,block}} từ docker/podman stats (~15 s)
  updates           {count,list[:50],mgr,ts,err}: lần đầu sau ~60 s, sau đó mỗi 30 phút; lỗi thì thử lại sau ~5 phút.
                    mgr: apt | dnf | pacman (checkupdates) | pacman-local (pacman -Qu, DB local có thể cũ) | "".
                    err: "" hoặc "unsupported" khi không có trình quản lý gói (UI ẩn)
  certs             [{path,not_after(epoch),days_left}] hoặc {path,err:"perm"|"parse"}; tối đa 50, mỗi giờ
  hist_long_add    {ts (đầu phút),cpu(% TB),mem(% TB),rx,tx (byte/s TB),load (TB load 1 phút)}: 1 điểm/phút, bỏ mẫu đầu
"""
import atexit, base64, datetime, glob, hashlib, ipaddress, json, os, pwd, re, select, shlex, shutil, signal, stat, subprocess, sys, threading, time, zlib
from collections import deque

UNIT = re.compile(r"^[A-Za-z0-9@][A-Za-z0-9@:._\-]{0,119}\Z")
CONT = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.\-]{0,127}\Z")
CURSOR = re.compile(r"^[A-Za-z0-9=;_\-]{1,512}\Z")
JAIL = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_\-]{0,63}\Z")
USER = re.compile(r"^[a-z_][a-z0-9_\-]*\Z")
HOST = re.compile(r"^[A-Za-z0-9_.@:\-]+\Z")
PERM_RX = re.compile(r"ermission|denied|not allowed|not permitted|Access|authori|insufficient|Interactive|Could not find server|\broot\b", re.I)
HELPER = "/usr/local/bin/quantum-vps-helper"
TOOL_PATHS = {   # đường dẫn tool được phép ghép vào sudoers / hiện trên UI (giá trị "tools" của máy từ xa)
    "ufw": ("/usr/sbin/ufw", "/sbin/ufw", "/usr/bin/ufw"),
    "fail2ban": ("/usr/bin/fail2ban-client", "/usr/sbin/fail2ban-client", "/usr/local/bin/fail2ban-client"),
    "nginx": ("/usr/sbin/nginx", "/usr/bin/nginx", "/sbin/nginx", "/usr/local/sbin/nginx", "/usr/local/nginx/sbin/nginx"),
    "systemctl": ("/usr/bin/systemctl", "/bin/systemctl", "/usr/sbin/systemctl"),
}
COMPOSE_NAME = re.compile(r"^(docker-)?compose[A-Za-z0-9._\-]*\.ya?ml\Z|^\.env\Z")
COMPOSE_PROJ = "com.docker.compose.project"   # nhãn docker compose (project, working_dir, config_files)
PROJ = re.compile(r"^[a-z0-9][a-z0-9_\-]{0,62}\Z")   # tên project compose (chữ thường)
SINCE = re.compile(r"^[0-9]{1,12}(\.[0-9]{1,9})?\Z")   # mốc thời gian: epoch giây, có thể thập phân
ENTRY = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T")   # đầu một entry của journalctl -o short-iso
RUNNING_RX = re.compile(r"is running|cannot remove.*running|state improper|stop the container before", re.I)   # drm: container đang chạy
DOCK_PERM = re.compile(r"permission denied while trying to connect to the docker daemon socket", re.I)   # chỉ lỗi quyền socket docker
TS_RX = re.compile(r"^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})")   # RFC3339 đầu dòng (docker logs --timestamps)
_LIBC = None


class Res:
    def __init__(self, rc, out="", err="", noperm=False):
        self.returncode, self.stdout, self.stderr, self.noperm = rc, out, err, noperm


def sp(args, t=10, group=False, cwd=None):
    """subprocess an toàn: stdin = /dev/null (không nuốt lệnh từ QML), có timeout, không ném exception.
    group=True: chạy trong session/nhóm tiến trình riêng (cwd tuỳ chọn); hết giờ thì SIGTERM cả nhóm, chờ 5 s, rồi SIGKILL
    (giết cả tiến trình con, vd plugin docker compose) và trả Res(124, output đã có)."""
    if group:
        return _sp_group(args, t, cwd)
    try:
        r = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, encoding="utf-8", errors="replace", timeout=t)
        return Res(r.returncode, r.stdout, r.stderr)
    except subprocess.TimeoutExpired:
        r = Res(124, "", "hết thời gian chờ (%s s)" % t)
        r.timeout = True
        return r
    except OSError as e:
        return Res(127, "", str(e))


def _sp_group(args, t, cwd):
    try:
        p = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                             encoding="utf-8", errors="replace", cwd=cwd, start_new_session=True)
    except OSError as e:
        return Res(127, "", str(e))
    try:
        out, err = p.communicate(timeout=t)
        return Res(p.returncode, out, err)
    except subprocess.TimeoutExpired:
        pass
    out = err = None
    pg = p.pid   # pgid = pid của leader (start_new_session)
    try:
        os.killpg(pg, signal.SIGTERM)
    except OSError:
        pass
    try:
        out, err = p.communicate(timeout=5)
    except subprocess.TimeoutExpired:
        pass
    # SIGKILL dọn tiến trình con còn sót trong nhóm. Leader chưa reap: pid/pgid chưa thể bị tái dùng. Leader đã reap: chỉ gửi
    # khi nhóm còn thành viên (killpg 0 thành công); kernel không tái dùng pid đang là pgid của nhóm còn sống, nên chỉ còn
    # cửa sổ rất nhỏ giữa hai lần killpg (nhóm vừa rỗng và pid bị cấp lại đúng lúc đó).
    alive = p.returncode is None
    if not alive:
        try:
            os.killpg(pg, 0)
            alive = True
        except OSError:
            pass
    if alive:
        try:
            os.killpg(pg, signal.SIGKILL)
        except OSError:
            pass
        if out is None:
            try:
                out, err = p.communicate(timeout=5)
            except subprocess.TimeoutExpired:
                pass
    if out is None:   # pipe vẫn mở (tiến trình con đã rời nhóm?): đóng pipe, không chờ thêm
        for fh in (p.stdout, p.stderr):
            try:
                fh.close()
            except OSError:
                pass
        try:
            p.wait(5)
        except subprocess.TimeoutExpired:
            pass
    r = Res(124, out or "", ((err or "").rstrip() + "\nhết thời gian chờ (%s s)" % t).lstrip())
    r.timeout = True
    return r


# Code gửi sang máy từ xa qua stdin: đọc từng byte tới '\n' (không buffer quá dòng code), rồi exec payload.
REMOTE_CODE = r'''import os,zlib,base64;exec(compile(zlib.decompress(base64.b64decode(b"".join(iter(lambda:os.read(0,1) or b"\n",b"\n")))),"c","exec"))'''
REMOTE_CMD = "python3 -I -c '" + REMOTE_CODE + "' probe"


def _isnum(x):
    return bool(re.fullmatch(r"[0-9]{1,20}", x or ""))


def _pdeathsig(parent):
    """Preexec (Linux, best-effort): ssh nhận SIGTERM khi collector local chết. Cha đã đổi thì thoát luôn."""
    if _LIBC is not None:
        try:
            _LIBC.prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG
        except Exception:
            pass
    if os.getppid() != parent:
        os._exit(1)


def control_opts(ident=""):
    """ControlMaster dùng chung kết nối SSH. Tên socket chứa hash identity (đổi key không dùng lại master).
    Thư mục phải là của mình, quyền 0700, không phải symlink, và đường dẫn phải < 104 byte; không thì thử thư mục khác, rồi bỏ."""
    key = hashlib.sha256(os.path.expanduser(ident or "").encode()).hexdigest()[:8]
    bases = [os.path.join(os.path.expanduser("~"), ".cache", "quantum-vps")]
    if os.environ.get("XDG_RUNTIME_DIR"):
        bases.append(os.path.join(os.environ["XDG_RUNTIME_DIR"], "quantum-vps"))
    for base in bases:
        try:
            os.makedirs(base, mode=0o700, exist_ok=True)
            st = os.lstat(base)
            if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o077:
                continue
        except OSError:
            continue
        if len(base) + len("/cm-xxxxxxxx-") + 40 + 17 > 104:
            continue
        return ["-o", "ControlMaster=auto", "-o", "ControlPath=" + base + "/cm-" + key + "-%C",
                "-o", "ControlPersist=60"]
    return []


def build_payload():
    """Mã gửi sang máy từ xa: chính file này. Helper không nhúng vào: lệnh cài helper do máy local sinh."""
    with open(os.path.abspath(__file__), "rb") as f:
        return f.read()


_HELPER_KEYS = ("helper_install", "helper_install_err", "helper_target", "sudo_snippet", "sudo_snippet_ro")


def filter_tools(tools):
    """{ufw, fail2ban, nginx, systemctl}: giá trị giữ nguyên chỉ khi nằm trong TOOL_PATHS của tool đó, không thì "";
    key lạ bỏ. Không phải dict → mọi tool "" ."""
    t = tools if isinstance(tools, dict) else {}
    return {k: (t.get(k) if isinstance(t.get(k), str) and t.get(k) in ok else "") for k, ok in TOOL_PATHS.items()}


def sudo_snippet_info(user, root, tools, write=True):
    """Lệnh 'sh -c …' (chạy được trong bash/fish) cài /etc/sudoers.d/quantum-vps làm dự phòng khi không cài được helper;
    chỉ sinh chuỗi. "" khi root, user không khớp USER / là root, hoặc không có tool nào (sau filter_tools).
    Sudoers là MỘT dòng "<user> ALL=(root) NOPASSWD: <lệnh>, <lệnh>, …" (tương đương sudoSnippet cũ của shell.qml), với
    <đường dẫn> lấy từ TOOL_PATHS:
      ufw:        <ufw> status verbose, <ufw> status numbered
                  write: <ufw> reload (allow/deny/delete/enable/disable chỉ qua quantum-vps-helper, không wildcard)
      fail2ban:   <f2b> status, <f2b> status *, <f2b> get * ignoreip
                  write: <f2b> reload (ban/unban chỉ qua quantum-vps-helper, không có wildcard)
      nginx:      <nginx> -t;  write (khi có systemctl): <systemctl> reload nginx
    write=False: chỉ các lệnh đọc. Ghi qua file tạm tên có dấu chấm (sudo bỏ qua), visudo -cf kiểm, rồi mv nguyên tử;
    lỗi thì xoá file tạm. Lưu ý: '*' trong sudoers khớp cả dấu cách (cho phép mọi tham số phía sau)."""
    if root or not isinstance(user, str) or not USER.fullmatch(user) or user == "root":
        return ""
    t, c = filter_tools(tools), []
    if t["ufw"]:
        u = t["ufw"]
        c += [u + " status verbose", u + " status numbered"]
        if write:
            c += [u + " reload"]  # KHÔNG cấp allow/deny/delete/enable/disable với '*' (khớp cả dấu cách → mở/khoá tường lửa tuỳ ý); chỉ qua helper
    if t["fail2ban"]:
        f = t["fail2ban"]
        c += [f + " status", f + " status *", f + " get * ignoreip", f + " get * banip --with-time"]
        if write:
            c += [f + " reload"]  # KHÔNG cấp "set * banip *": '*' khớp cả dấu cách → "set <jail> addaction/action … " chạy lệnh root; ban/unban chỉ qua helper
    if t["nginx"]:
        c.append(t["nginx"] + " -t")
        if write and t["systemctl"]:
            c.append(t["systemctl"] + " reload nginx")
    if not c:
        return ""
    line = user + " ALL=(root) NOPASSWD: " + ", ".join(c)
    tmp = "/etc/sudoers.d/.quantum-vps.tmp"
    script = (
        "set -e; S=0; U=$(mktemp); "
        "trap 'rm -f \"$U\"; [ \"$S\" = 1 ] && sudo rm -f " + tmp + "' EXIT; "
        "printf '%s\\n' '" + line + "' > \"$U\"; "
        "S=1; sudo install -m 0440 -o root -g root \"$U\" " + tmp + "; "
        "sudo visudo -cf " + tmp + "; "
        "sudo mv -f " + tmp + " /etc/sudoers.d/quantum-vps; "
        "sudo visudo -c"
    )
    return "sh -c " + shlex.quote(script)


def ssh_user_of(target, port, ident=""):
    """User ssh thật của target (kể cả alias trong ~/.ssh/config) theo 'ssh -G' (chỉ phân tích cấu hình, không kết nối);
    "" khi không xác định được."""
    r = sp(["ssh", "-G", "-p", port] + (["-i", ident] if ident else []) + ["--", target], 10)
    if r.returncode != 0:
        return ""
    for l in r.stdout.splitlines():
        k, _, v = l.partition(" ")
        if k.lower() == "user":
            return v.strip()
    return ""


def _sanitize_line(raw, target, state, ssh_user=""):
    """Máy local: lọc MỘT dòng stdout của ssh, trả bytes (một dòng JSON) hoặc None (bỏ). Bỏ: không phải JSON object, hoặc
    đến trước dòng hello đầu tiên (state["hello"]). Mọi dòng: gỡ "__proto__" và _HELPER_KEYS của máy từ xa, lọc "tools"
    (filter_tools), "user" (nếu có) ghi đè bằng user đã kiểm của hello đầu. Dòng hello ĐẦU TIÊN được gán helper_install /
    helper_install_err / helper_target / sudo_snippet / sudo_snippet_ro sinh ở local; user hello phải khớp USER và trùng
    ssh_user (user ssh thật, từ ssh_user_of), không thì user = "" và không sinh lệnh."""
    try:
        j = json.loads(raw.decode("utf-8", "replace"), parse_constant=lambda c: None)
    except (ValueError, RecursionError):
        return None
    if not isinstance(j, dict):
        return None
    first = j.get("t") == "hello" and not state.get("hello")
    if not first and not state.get("hello"):
        return None
    for k in _HELPER_KEYS + ("__proto__",):
        j.pop(k, None)
    if "tools" in j or first:
        j["tools"] = filter_tools(j.get("tools"))
    if first:
        state["hello"] = True
        user, root = j.get("user", ""), bool(j.get("root"))
        if not ssh_user:
            err = "Không tạo được lệnh cài helper: không xác định được user ssh"
        elif not isinstance(user, str) or not USER.fullmatch(user):
            err = "Không tạo được lệnh cài helper: tên user không hợp lệ"
        elif user != ssh_user:
            err = "Không tạo được lệnh cài helper: user hello khác user ssh"
        else:
            err = None
        if err is None:
            cmd, err = helper_install_info(user, root)
            sn, sn_ro = sudo_snippet_info(user, root, j["tools"]), sudo_snippet_info(user, root, j["tools"], False)
        else:
            user, cmd, sn, sn_ro = "", "", "", ""
        state["user"] = j["user"] = user
        j["helper_install"], j["helper_install_err"], j["helper_target"] = cmd, err, target
        j["sudo_snippet"], j["sudo_snippet_ro"] = sn, sn_ro
    elif "user" in j:
        j["user"] = state.get("user", "")
    try:
        return (json.dumps(j, separators=(",", ":"), ensure_ascii=False, allow_nan=False) + "\n").encode("utf-8", "replace")
    except (ValueError, TypeError, RecursionError):
        return None


def _read_lines(fh, limit=1 << 20):
    """Các dòng hoàn chỉnh (kết thúc b"\\n") đọc từ fh, mỗi dòng tối đa limit byte; dòng dài hơn (và mảnh cuối không có
    '\\n' lúc EOF) bị bỏ, cùng các mảnh tiếp theo của nó tới '\\n' kế tiếp."""
    skipping = False
    while True:
        raw = fh.readline(limit)
        if not raw:
            return
        if not raw.endswith(b"\n"):
            skipping = True
        elif skipping:
            skipping = False
        else:
            yield raw


def launch_remote():
    global _LIBC
    target = sys.argv[1]
    port = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] else "22"
    ident = sys.argv[3] if len(sys.argv) > 3 else ""
    if target.startswith("-") or not HOST.match(target):
        sys.exit("host không hợp lệ")
    if not _isnum(port) or not 0 < int(port) < 65536:
        sys.exit("cổng không hợp lệ")
    line = base64.b64encode(zlib.compress(build_payload(), 9)) + b"\n"
    try:
        import ctypes
        _LIBC = ctypes.CDLL(None)
    except Exception:
        _LIBC = None
    ident_x = os.path.expanduser(ident) if ident else ""
    ssh_user = ssh_user_of(target, port, ident_x)
    if not ssh_user and "@" in target:
        ssh_user = target.rpartition("@")[0]   # ssh -G lỗi: user@host thì ssh cũng tách user ở '@' cuối
    cmd = ["ssh", "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "ServerAliveInterval=15",
           "-o", "ServerAliveCountMax=3", "-o", "StrictHostKeyChecking=accept-new", "-p", port] + control_opts(ident_x)
    if ident_x:
        cmd += ["-i", ident_x]
    cmd += ["--", target, REMOTE_CMD]
    parent = os.getpid()
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, preexec_fn=lambda: _pdeathsig(parent))
    try:
        proc.stdin.write(line)
        proc.stdin.flush()
    except OSError:
        pass

    def relay_in():   # stdin của mình (từ QML) → stdin của ssh; EOF thì đóng để máy đích thoát
        try:
            while True:
                d = os.read(0, 65536)
                if not d:
                    break
                proc.stdin.write(d)
                proc.stdin.flush()
        except (OSError, ValueError):
            pass
        finally:
            try:
                proc.stdin.close()
            except OSError:
                pass

    def relay_out():  # stdout của ssh → stdout của mình, theo từng dòng (đã lọc qua _sanitize_line)
        out = sys.stdout.buffer
        state = {}
        try:
            for raw in _read_lines(proc.stdout):
                try:
                    line = _sanitize_line(raw, target, state, ssh_user)
                except Exception:
                    line = None
                if line is not None:
                    out.write(line)
                    out.flush()
        except (OSError, ValueError):
            pass

    threading.Thread(target=relay_in, daemon=True).start()
    t_out = threading.Thread(target=relay_out, daemon=True)
    t_out.start()

    def stop(signum, frame):
        try:
            proc.terminate()
        except OSError:
            pass

    for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
        signal.signal(sig, stop)
    rc = proc.wait()
    t_out.join(3)
    sys.exit(rc if rc >= 0 else 128 - rc)


def read(p):
    try:
        with open(p) as f:
            return f.read()
    except OSError:
        return ""


def sh(args, t=8):
    return sp(args, t).stdout


ROOT = os.geteuid() == 0
SUDO = [] if ROOT else ["sudo", "-n"]


def cpu_times():
    out = {}
    for l in read("/proc/stat").splitlines():
        if l.startswith("cpu"):
            p = l.split()
            v = list(map(int, p[1:9]))
            out[p[0]] = (sum(v), v[3] + v[4])
    return out


def meminfo():
    m = {}
    for l in read("/proc/meminfo").splitlines():
        k, _, v = l.partition(":")
        try:
            m[k] = int(v.split()[0]) * 1024
        except (ValueError, IndexError):
            pass
    return m


def net_bytes():
    rx = tx = 0
    for l in read("/proc/net/dev").splitlines()[2:]:
        n, _, v = l.partition(":")
        if n.strip() == "lo" or n.strip().startswith(("veth", "docker", "br-")):
            continue
        f = v.split()
        rx += int(f[0]); tx += int(f[8])
    return rx, tx


def disk_io():
    """Tổng byte đọc/ghi của các ổ vật lý (không tính phân vùng/loop/dm)."""
    r = w = 0
    for l in read("/proc/diskstats").splitlines():
        p = l.split()
        if len(p) > 9 and re.match(r"^(sd[a-z]+|vd[a-z]+|xvd[a-z]+|hd[a-z]+|nvme[0-9]+n[0-9]+|mmcblk[0-9]+)$", p[2]):
            r += int(p[5]) * 512
            w += int(p[9]) * 512
    return r, w


def disks():
    seen, out = set(), []
    for l in read("/proc/mounts").splitlines():
        p = l.split()
        if len(p) < 3 or not p[0].startswith("/dev/") or p[0] in seen or p[1].startswith(("/snap", "/var/lib/docker")):
            continue
        seen.add(p[0])
        try:
            s = os.statvfs(p[1])
        except OSError:
            continue
        tot = s.f_blocks * s.f_frsize
        if tot:
            out.append({"mp": p[1], "total": tot, "used": tot - s.f_bfree * s.f_frsize})
    return out


def procs():
    out = []
    for l in sh(["ps", "-eo", "pid=,user=,pcpu=,pmem=,comm=", "--sort=-pcpu"]).splitlines()[:60]:
        p = l.split(None, 4)
        if len(p) == 5:
            out.append({"pid": int(p[0]), "user": p[1], "cpu": float(p[2]), "mem": float(p[3]), "name": p[4]})
    return out


def services():
    if not shutil.which("systemctl"):
        return []
    out = []
    for l in sh(["systemctl", "list-units", "--type=service", "--all", "--no-legend", "--plain", "--no-pager"], 15).splitlines():
        p = l.split(None, 4)
        if len(p) >= 4 and p[0].endswith(".service") and p[1] != "not-found":
            out.append({"unit": p[0], "active": p[2], "sub": p[3], "desc": p[4] if len(p) > 4 else ""})
    en = {}
    for l in sh(["systemctl", "list-unit-files", "--type=service", "--no-legend", "--no-pager"], 15).splitlines():
        p = l.split()
        if len(p) >= 2:
            en[p[0]] = p[1]
    for s in out:
        s["enabled"] = en.get(s["unit"], "")
    return out


RUNTIMES = ("docker", "podman", "kiri", "nerdctl")   # CLI tương thích docker


DOCKER_PS_FMT = '{{json .}}\t{{json (.Label "' + COMPOSE_PROJ + '")}}'   # docker: nhãn project lấy riêng (không tách chuỗi Labels)


def _proj_label(labels):
    """Nhãn project compose: podman có thể trả dict; chuỗi 'k=v,k=v' (docker khi template riêng lỗi). Chỉ giữ khi khớp PROJ, không thì ""."""
    v = ""
    if isinstance(labels, dict):
        v = labels.get(COMPOSE_PROJ, "")
    elif isinstance(labels, str):
        for kv in labels.split(","):
            k, _, val = kv.partition("=")
            if k == COMPOSE_PROJ:
                v = val
                break
    return v if isinstance(v, str) and PROJ.match(v) else ""


def _nets(v):
    """Tên network của container từ `ps --format json`: docker là chuỗi 'a,b', podman có thể là list. Trả list đã lọc rỗng."""
    if isinstance(v, list):
        items = v
    elif isinstance(v, str):
        items = v.split(",")
    else:
        items = []
    return [x.strip() for x in items if isinstance(x, str) and x.strip()]


def containers():
    """Container của mọi runtime có mặt trên máy; None nếu không có runtime nào."""
    found = [r for r in RUNTIMES if shutil.which(r)]
    if not found:
        return None
    out = []
    for rt in found:
        tpl = rt == "docker"
        r = sp([rt, "ps", "-a", "--format", DOCKER_PS_FMT], 10) if tpl else None
        if r is None or r.returncode != 0:   # template lỗi / không phải docker: cách cũ
            tpl, r = False, sp([rt, "ps", "-a", "--format", "{{json .}}"], 10)
        for l in r.stdout.splitlines():
            proj = None
            if tpl and "\t" in l:
                l, _, pj = l.rpartition("\t")
                try:
                    proj = json.loads(pj)
                except ValueError:
                    proj = None
            try:
                j = json.loads(l)
            except ValueError:
                continue
            if not isinstance(j, dict):
                continue
            out.append({"rt": rt, "id": j.get("ID", ""), "name": j.get("Names", ""), "image": j.get("Image", ""),
                        "state": j.get("State", ""), "status": j.get("Status", ""), "networks": _nets(j.get("Networks")),
                        "project": _proj_label({COMPOSE_PROJ: proj} if isinstance(proj, str) else j.get("Labels"))})
    return out


def osname():
    for l in read("/etc/os-release").splitlines():
        if l.startswith("PRETTY_NAME="):
            return l.split("=", 1)[1].strip('"')
    return "Linux"


_OUT = threading.Lock()          # emit() dùng chung giữa vòng lặp chính và các thread lệnh
_tl = threading.local()         # cur: đối tượng (unit / container / pid) của lệnh đang chạy trong thread này


def emit(o):
    line = json.dumps(o, separators=(",", ":"), default=str) + "\n"
    with _OUT:
        sys.stdout.write(line)
        sys.stdout.flush()


def result(ok, msg, cur=None):
    emit({"t": "result", "ok": bool(ok), "msg": msg, "id": getattr(_tl, "cur", "") if cur is None else cur})


def which(n):
    return shutil.which(n) or shutil.which(n, path="/usr/sbin:/sbin:/usr/local/sbin:" + os.environ.get("PATH", ""))


def ssh_peer():
    """(ip client, cổng sshd) của phiên SSH hiện tại: để không tự chặn chính mình."""
    v = os.environ.get("SSH_CONNECTION", "").split()
    return (v[0], v[3]) if len(v) == 4 else ("", "")


def sec_ports():
    out, seen = [], {}
    for l in sh(["ss", "-tulnpH"], 10).splitlines():
        p = l.split(None, 6)
        if len(p) < 6 or p[1] not in ("LISTEN", "UNCONN"):
            continue
        addr, _, port = p[4].rpartition(":")
        addr = addr.strip("[]")
        if not _isnum(port):
            continue
        if addr in ("0.0.0.0", "::", "*"):
            ex = "public"
        elif addr.startswith("127.") or addr == "::1":
            ex = "local"
        else:
            try:
                ex = "private" if ipaddress.ip_address(addr.split("%")[0]).is_private else "public"
            except ValueError:
                ex = "public"
        m = re.search(r'\("([^"]+)",pid=([0-9]+)', p[6] if len(p) > 6 else "")
        key = (p[0], int(port), ex)
        if key in seen:
            if addr not in seen[key]["addrs"]:
                seen[key]["addrs"].append(addr)
            continue
        seen[key] = {"proto": p[0], "port": int(port), "addrs": [addr], "exposure": ex, "proc": m.group(1) if m else "", "pid": int(m.group(2)) if m else 0}
        out.append(seen[key])
    out.sort(key=lambda x: (x["port"], x["proto"]))
    return {"items": out}


def sec_ufw():
    ufw = which("ufw")
    d = {"installed": bool(ufw)}
    if not ufw:
        return d
    d["unit"] = sh(["systemctl", "is-active", "ufw"]).strip()
    d["enabledConf"] = bool(re.search(r"^ENABLED=yes", read("/etc/ufw/ufw.conf"), re.M))
    r = run([ufw, "status", "verbose"], 10, hargs=["ufw", "status", "verbose"])
    if r.noperm or r.returncode != 0:
        d["perm"] = False
        d["err"] = (r.stderr or r.stdout).strip()[:200]
        return d
    d["perm"] = True
    d["active"] = "Status: active" in r.stdout
    for k, rx in (("defaults", r"^Default:\s*(.+)$"), ("logging", r"^Logging:\s*(.+)$")):
        m = re.search(rx, r.stdout, re.M)
        d[k] = m.group(1).strip() if m else ""
    rules = []
    for l in run([ufw, "status", "numbered"], 10, hargs=["ufw", "status", "numbered"]).stdout.splitlines():
        m = re.match(r"^\[\s*([0-9]+)\]\s+(.+?)\s{2,}(ALLOW|DENY|REJECT|LIMIT)(?:\s+(IN|OUT|FWD))?\s+(.+?)\s*$", l)
        if m:
            rules.append({"n": int(m.group(1)), "to": m.group(2).replace("(v6)", "").strip(), "action": m.group(3), "dir": m.group(4) or "",
                          "from": m.group(5).replace("(v6)", "").strip(), "v6": "(v6)" in l})
    d["rules"] = rules
    return d


def f2b_conf_ignore():
    """ignoreip theo từng section ([DEFAULT], [sshd]…) từ cấu hình; file sau đè file trước (thứ tự như fail2ban)."""
    files = (["/etc/fail2ban/jail.conf"] + sorted(glob.glob("/etc/fail2ban/jail.d/*.conf")) + ["/etc/fail2ban/jail.local"]
             + sorted(glob.glob("/etc/fail2ban/jail.d/*.local")))
    vals = {}
    for f in files:
        sec, cont = None, False
        for raw in read(f).splitlines():
            if not raw.strip() or raw.lstrip().startswith(("#", ";")):
                continue
            m = re.match(r"^\[([^\]]+)\]", raw)
            if m:
                sec, cont = m.group(1), False
                continue
            if sec is None:
                continue
            body = re.sub(r"\s[;#].*$", "", raw)
            if cont and raw[0] in " \t":
                vals[sec] += [t for t in re.split(r"[\s,]+", body.strip()) if t]
                continue
            m = re.match(r"^\s*ignoreip\s*[=:]\s*(.*)$", body)
            cont = bool(m)
            if m:
                vals[sec] = [t for t in re.split(r"[\s,]+", m.group(1).strip()) if t]
    return vals


def f2b_allowed(cl, jail_names):
    """IP được cho phép (ignoreip = whitelist, không bao giờ bị ban). Ưu tiên hỏi server (live), không được thì đọc cấu hình."""
    conf, acc = f2b_conf_ignore(), {}

    def add(ip, jail, src):
        e = acc.setdefault(ip, {"ip": ip, "jails": [], "src": set()})
        if jail not in e["jails"]:
            e["jails"].append(jail)
        e["src"].add(src)
    if jail_names:
        for j in jail_names:
            ips, src = None, "config"
            if cl:
                r = run([cl, "get", j, "ignoreip"], 10, hargs=["fail2ban-client", "get", j, "ignoreip"])
                if r.returncode == 0:
                    ips, src = [m.group(1) for m in re.finditer(r"[|`]-\s*(\S+)", r.stdout)], "live"
            if ips is None:
                ips = conf.get(j, conf.get("DEFAULT", []))
            for ip in ips:
                add(ip, j, src)
    else:
        for sec, ips in conf.items():
            for ip in ips:
                add(ip, "*" if sec == "DEFAULT" else sec, "config")
    out = []
    for e in acc.values():
        s = e["src"]
        out.append({"ip": e["ip"], "jails": e["jails"], "all": (len(e["jails"]) == len(jail_names)) if jail_names else e["jails"] == ["*"],
                    "src": "live" if s == {"live"} else "config" if s == {"config"} else "mixed"})
    return sorted(out, key=lambda x: x["ip"])


F2B_START = re.compile(r"^(\S+)\s+(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s*\+\s*(-?\d+)\s*=")
F2B_LINE = re.compile(r"^(\S+)\s.*?\+\s*(-?\d+)\s*=\s*(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})")


def f2b_banlines(cl, jail):
    """({ip: {"start": "YYYY-MM-DD HH:MM:SS", "dur": giây}}) — lúc bắt đầu và thời lượng chặn hiện tại (từ cùng lệnh get banip --with-time).
    Lỗi / không hỗ trợ → {}."""
    r = run([cl, "get", jail, "banip", "--with-time"], 10, hargs=["fail2ban-client", "get", jail, "banip", "--with-time"])
    out = {}
    if r.returncode != 0:
        return out
    for line in r.stdout.splitlines():
        m = F2B_START.match(line.strip())
        if m:
            out[m.group(1)] = {"start": m.group(2), "dur": max(0, int(m.group(3)))}
    return out


def f2b_until(cl, jail):
    """{ip: "YYYY-MM-DD HH:MM:SS" | "perm"} — lúc hết hạn chặn của từng IP (giờ của máy VPS).
    fail2ban-client get <jail> banip --with-time: mỗi dòng «ip  bắt đầu + thời_gian_chặn = hết_hạn».
    Lỗi / bản fail2ban cũ không hỗ trợ → {} (giao diện hiện «—»)."""
    r = run([cl, "get", jail, "banip", "--with-time"], 10, hargs=["fail2ban-client", "get", jail, "banip", "--with-time"])
    out = {}
    if r.returncode != 0:
        return out
    for line in r.stdout.splitlines():
        m = F2B_LINE.match(line.strip())
        if not m:
            continue
        ip, bantime, until = m.group(1), int(m.group(2)), m.group(3)
        out[ip] = "perm" if bantime < 0 else until
    return out


def f2b_dbfile(base="/etc/fail2ban"):
    """dbfile của fail2ban (CSDL lưu lịch sử ban). File sau ghi đè file trước; mặc định /var/lib/fail2ban/fail2ban.sqlite3."""
    files = [base + "/fail2ban.conf", base + "/fail2ban.local"] + sorted(glob.glob(base + "/fail2ban.d/*.local"))
    val = ""
    for f in files:
        try:
            with open(f, encoding="utf-8", errors="replace") as fh:
                for line in fh:
                    m = re.match(r"\s*dbfile\s*=\s*(.+?)\s*$", line)
                    if m:
                        val = m.group(1)
        except OSError:
            continue
    return val or "/var/lib/fail2ban/fail2ban.sqlite3"


def f2b_bans_sql():
    """Mỗi (jail, ip): số lần bị ban (MAX bancount), lúc ban gần nhất (timeofban) và thời lượng của lần đó (bantime, giây).
    Cột bantime không gom nhóm nhưng SQLite lấy đúng dòng có MAX(timeofban) khi dùng chung với MAX()."""
    return ("SELECT jail, ip, MAX(bancount), MAX(timeofban), bantime FROM bips GROUP BY jail, ip")


def f2b_ban_norm(v):
    """Chuẩn hoá một mục từ CSDL/helper; chấp nhận cả dạng cũ chỉ có số lần (int)."""
    if isinstance(v, dict):
        return {"n": int(v.get("n") or 0), "at": int(v.get("at") or 0), "dur": int(v.get("dur") or 0)}
    return {"n": int(v or 0), "at": 0, "dur": 0}


def f2b_bancounts():
    """({jail: {ip: {n, at, dur}}}, lỗi). Lấy bancount lớn nhất của mỗi (jail, ip) trong bảng bips (bảng bans bị xoá sau dbpurgeage).
    Đọc trực tiếp (sqlite mode=ro); lỗi quyền (CSDL thường root 0600) thì nhờ helper: fail2ban-db bancounts qua sudo -n.
    Không lấy được → {} kèm lỗi ngắn."""
    import sqlite3
    path = f2b_dbfile()
    if not os.path.isfile(path):
        return {}, "không tìm thấy CSDL fail2ban: " + path
    out = {}
    con = None
    try:
        con = sqlite3.connect("file:%s?mode=ro" % path, uri=True, timeout=2)
        for jail, ip, n, at, dur in con.execute(f2b_bans_sql()):
            out.setdefault(jail, {})[ip] = {"n": int(n or 0), "at": int(at or 0), "dur": int(dur or 0)}
        return out, ""
    except sqlite3.Error as e:
        err = str(e)[:120]
    finally:
        if con is not None:
            con.close()
    if not ROOT and helper_ok():
        r = sp(["sudo", "-n", HELPER, "fail2ban-db", "bancounts"], 20)
        if r.returncode == 0:
            try:
                data = json.loads(r.stdout or "{}")
                if isinstance(data, dict):
                    return {str(j): {str(ip): f2b_ban_norm(v) for ip, v in d.items()} for j, d in data.items() if isinstance(d, dict)}, ""
            except (ValueError, TypeError, AttributeError):
                pass
            return {}, "helper trả dữ liệu không hợp lệ"
        return {}, "không đọc được CSDL fail2ban (%s); helper: %s" % (err, (r.stderr or "").strip()[:120] or "lỗi")
    return {}, "không đọc được CSDL fail2ban (%s): thiếu quyền, cần helper quantum-vps-helper mới (cài lại trong dashboard)" % err


def sec_f2b():
    cl = which("fail2ban-client")
    d = {"installed": bool(cl)}
    if not cl:
        return d
    d["unit"] = sh(["systemctl", "is-active", "fail2ban"]).strip()
    r = run([cl, "status"], 10, hargs=["fail2ban-client", "status"])
    if r.noperm or r.returncode != 0:
        d["perm"] = False
        d["err"] = (r.stderr or r.stdout).strip()[:200]
        d["allowed"] = f2b_allowed(None, [])
        return d
    d["perm"] = True
    m = re.search(r"Jail list:\s*(.*)", r.stdout)
    jails = []
    for name in [j.strip() for j in (m.group(1).split(",") if m else []) if j.strip()]:
        s = run([cl, "status", name], 10, hargs=["fail2ban-client", "status", name]).stdout
        def num(k):
            mm = re.search(k + r":\s*([0-9]+)", s)
            return int(mm.group(1)) if mm else 0
        ips = re.search(r"Banned IP list:\s*(.*)", s)
        files = re.search(r"File list:\s*(.*)", s)
        ip_list = ips.group(1).split() if ips else []
        jails.append({"name": name, "curFailed": num("Currently failed"), "totFailed": num("Total failed"),
                      "curBanned": num("Currently banned"), "totBanned": num("Total banned"),
                      "ips": ip_list, "file": files.group(1).strip() if files else "",
                      "until": f2b_until(cl, name) if ip_list else {},
                      "live": f2b_banlines(cl, name) if ip_list else {}})
    counts, dberr = f2b_bancounts()
    for j in jails:
        mine = counts.get(j["name"], {})
        j["counts"] = {ip: v["n"] for ip, v in mine.items()}
        live = j.pop("live", {})
        j["bans"] = {}
        for ip in j["ips"]:
            lv, db = live.get(ip, {}), mine.get(ip, {})
            j["bans"][ip] = {"start": lv.get("start", ""), "dur": lv.get("dur") or db.get("dur", 0)}
    d["jails"] = jails
    d["dberr"] = dberr
    d["allowed"] = f2b_allowed(cl, [j["name"] for j in jails])
    return d


def _blocks(txt):
    """Tách các khối server { … } (đếm ngoặc, bỏ comment)."""
    txt = re.sub(r"#[^\n]*", "", txt)
    out = []
    for m in re.finditer(r"\bserver\s*\{", txt):
        i, depth = m.end(), 1
        while i < len(txt) and depth:
            depth += {"{": 1, "}": -1}.get(txt[i], 0)
            i += 1
        out.append(txt[m.end():i - 1])
    return out


def sec_nginx():
    ng = which("nginx")
    d = {"installed": bool(ng)}
    if not ng:
        return d
    d["unit"] = sh(["systemctl", "is-active", "nginx"]).strip()
    v = sp([ng, "-v"], 10)
    d["version"] = (v.stderr or v.stdout).replace("nginx version:", "").strip()
    sites, unreadable = [], 0
    for f in sorted(glob.glob("/etc/nginx/sites-enabled/*") + glob.glob("/etc/nginx/conf.d/*.conf")):
        txt = read(f)
        if not txt:
            unreadable += 1
            continue
        for b in _blocks(txt):
            names = " ".join(re.findall(r"server_name\s+([^;]+);", b)).split()
            listen = []
            for l in re.findall(r"listen\s+([^;]+);", b):
                if l.strip() not in listen:
                    listen.append(l.strip())
            tg = []
            for kind, rx in (("proxy", r"proxy_pass\s+([^;]+);"), ("fastcgi", r"fastcgi_pass\s+([^;]+);"), ("root", r"\broot\s+([^;]+);")):
                for x in re.findall(rx, b):
                    t = (kind + " " + x.strip())
                    if t not in tg:
                        tg.append(t)
            sites.append({"file": os.path.basename(f), "names": names, "listen": listen, "ssl": bool(re.search(r"ssl_certificate\s|listen\s+[^;]*\bssl\b", b)),
                          "default": bool(re.search(r"default_server", b)), "targets": tg[:4]})
    d["sites"], d["unreadable"] = sites, unreadable
    return d


def _ipcheck(x):
    if "%" in x:   # IPv6 có scope: từ chối
        return None
    try:
        return str(ipaddress.ip_address(x))
    except ValueError:
        return None


def ufw_rule(act, port, frm):
    ufw = which("ufw")
    if not ufw:
        return False, "ufw chưa được cài"
    if act not in ("allow", "deny"):
        return False, "hành động không hợp lệ"
    if port == "any" and frm == "any":
        return False, "cần nhập cổng hoặc IP"
    if "%" in frm:
        return False, "IP có scope (%) không được chấp nhận"
    num, proto, pspec = None, None, None
    if port != "any":
        m = re.match(r"([0-9]{1,5})(?::([0-9]{1,5}))?(?:/(tcp|udp))?\Z", port, re.ASCII)
        if not m or not 1 <= int(m.group(1)) <= 65535 or (m.group(2) and not 1 <= int(m.group(2)) <= 65535):
            return False, "cổng không hợp lệ (vd 80, 443/tcp, 8000:8100/tcp)"
        if m.group(2) and not m.group(3):
            return False, "dải cổng phải kèm /tcp hoặc /udp"
        num = str(int(m.group(1))) + (":" + str(int(m.group(2))) if m.group(2) else "")
        proto = m.group(3)
        pspec = num + ("/" + proto if proto else "")
    net = None
    if frm != "any":
        try:
            net = ipaddress.ip_network(frm, strict=False)
        except ValueError:
            return False, "IP không hợp lệ"
    cip, sport = ssh_peer()
    if act == "deny":   # không tự cắt phiên SSH đang dùng
        if net is not None and cip and ipaddress.ip_address(cip) in net:
            return False, "IP này là máy bạn đang dùng để SSH, chặn sẽ mất kết nối"
        if num == sport and net is None and proto in (None, "tcp"):
            return False, "cổng %s là cổng SSH của phiên hiện tại: không chặn" % sport
    if net is None:
        args = [ufw, act, pspec]
    else:
        args = [ufw, act, "from", str(net)]
        if num:
            args += ["to", "any", "port", num] + (["proto", proto] if proto else [])
    r = run(args, 30, hargs=["ufw"] + args[1:])   # đúng dạng helper chấp nhận
    return r.returncode == 0, (r.stdout + r.stderr).strip().split("\n")[0]


def _proc_stat(pid):
    """(ppid, tty_nr, starttime jiffies) từ /proc/<pid>/stat; None nếu không đọc được (tiến trình đã thoát, không có quyền)."""
    try:
        with open("/proc/%d/stat" % pid, "rb") as f:
            raw = f.read().decode("utf-8", "replace")
        f_ = raw[raw.rfind(")") + 2:].split()   # f_[0] = state (field 3)
        return int(f_[1]), int(f_[4]), int(f_[19])
    except (OSError, ValueError, IndexError):
        return None


def _tty_name(tty_nr):
    """tty_nr (dev_t) → 'pts/N' | 'ttyN' | '' ."""
    major, minor = (tty_nr >> 8) & 0xFFF, (tty_nr & 0xFF) | ((tty_nr >> 12) & 0xFFF00)
    if 136 <= major <= 143:
        return "pts/%d" % minor
    if major == 4:
        return "tty%d" % minor
    return ""


SSH_SESSION = re.compile(r"^sshd: ([a-z_][a-z0-9_.\-]{0,31})@(pts/[0-9]{1,6}|notty)$", re.ASCII)


def _env_client(pid):
    """Client (ip:port) từ SSH_CONNECTION trong môi trường tiến trình (cùng user đọc được). Không có thì ''."""
    try:
        with open("/proc/%d/environ" % pid, "rb") as f:
            data = f.read()
    except OSError:
        return ""
    for kv in data.split(b"\0"):
        if kv.startswith(b"SSH_CONNECTION="):
            v = kv.split(b"=", 1)[1].decode("utf-8", "replace").split()
            if len(v) == 4 and _ipcheck(v[0]):
                return ("[%s]:%s" if ":" in v[0] else "%s:%s") % (v[0], v[1])
    return ""


def sec_sessions():
    """Phiên SSH đang đăng nhập vào máy này: tiến trình 'sshd: user@pts/N' (hoặc @notty, ví dụ phiên không cấp TTY),
    kèm PID sshd của phiên, shell/lệnh con (PID + tên tiến trình), TTY, địa chỉ client, giờ bắt đầu.
    Chỉ đọc: /proc, ss -tnp. Phiên đang chạy collector này được đánh dấu self."""
    procs, kids, cmds = {}, {}, {}
    for d in os.listdir("/proc"):
        if not d.isdigit():
            continue
        pid = int(d)
        st = _proc_stat(pid)
        if st is None:
            continue
        procs[pid] = st
        kids.setdefault(st[0], []).append(pid)
        try:
            with open("/proc/%d/cmdline" % pid, "rb") as f:
                cmds[pid] = f.read().replace(b"\0", b" ").decode("utf-8", "replace").strip()
        except OSError:
            cmds[pid] = ""
    # client (ip:port) của từng tiến trình giữ socket TCP đã nối — chỉ cần với các pid sshd
    peer = {}
    if which("ss"):
        for l in sh(["ss", "-tnpH", "state", "established"], 10).splitlines():
            p = l.split()
            if len(p) < 5:
                continue
            for m in re.finditer(r'pid=([0-9]+)', l):
                peer.setdefault(int(m.group(1)), p[3])   # cột Peer Address:Port
    # tổ tiên của collector này (phiên SSH đang chạy nó)
    mine, cur, seen = set(), os.getpid(), 0
    while cur > 1 and seen < 64:
        mine.add(cur)
        st = procs.get(cur)
        if st is None:
            break
        cur, seen = st[0], seen + 1
    try:
        btime = next(int(l.split()[1]) for l in read("/proc/stat").splitlines() if l.startswith("btime "))
    except (StopIteration, ValueError, IndexError):
        btime = 0
    hz = os.sysconf("SC_CLK_TCK")
    items = []
    for pid, cmd in cmds.items():
        m = SSH_SESSION.match(cmd)
        if not m:
            continue
        user, tty = m.group(1), m.group(2)
        ch = [c for c in kids.get(pid, []) if not cmds.get(c, "").startswith("sshd:")]
        shell = None
        if ch:
            c = min(ch)   # shell đăng nhập / lệnh đầu tiên của phiên
            sc = procs.get(c)
            shell = {"pid": c, "cmd": mask_line(cmds.get(c, ""))[:160] or "?", "tty": _tty_name(sc[1]) if sc else ""}
        st = procs[pid][2] if pid in procs else 0
        items.append({"user": user, "tty": "" if tty == "notty" else tty, "pid": pid,
                      "client": peer.get(pid, "") or (_env_client(shell["pid"]) if shell else "") or _env_client(pid), "since": (btime + st // hz) if btime and st else 0,
                      "shell": shell, "self": pid in mine})
    items.sort(key=lambda x: (x["since"], x["pid"]))
    return {"items": items, "err": "" if (which("ss") or peer) else "thiếu lệnh ss (client không xác định)"}


def run(args, t=60, hargs=None):
    """Chạy lệnh KHÔNG sudo trước (user trong nhóm docker/adm/systemd-journal vẫn chạy được).
    Lỗi quyền: có helper dùng được và hargs → sudo -n HELPER hargs; không thì sudo -n <lệnh gốc> như trước."""
    r = sp(args, t)
    if r.returncode != 0 and not ROOT and PERM_RX.search(r.stderr + r.stdout):
        cmd = (["sudo", "-n", HELPER] + hargs) if (hargs is not None and helper_ok()) else (SUDO + args)
        r2 = sp(cmd, t)
        if r2.returncode == 0 or not re.search(r"password is required|not allowed|a terminal is required", r2.stderr):
            return r2
        r.noperm = True
        r.stderr = "Cần quyền: sudo hỏi mật khẩu. Cấp sudo NOPASSWD cho lệnh này hoặc thêm user vào nhóm (docker / systemd-journal)."
    return r


_HOK = [0.0, False]   # [thời điểm kiểm, helper_ok]


def _probe_helper():
    return os.path.isfile(HELPER) and sp(["sudo", "-n", "-l", HELPER], 5).returncode == 0


def helper_ok():
    """Helper root dùng được (đang là root, hoặc sudo -n cho phép chạy helper). Luồng _helper_watch cập nhật."""
    return True if ROOT else _HOK[1]


def _helper_watch():
    """Kiểm lại helper_ok mỗi 60 s; khi đổi thì emit {"t":"info","helper_ok":…}."""
    while True:
        time.sleep(60)
        ok = _probe_helper()
        if ok != _HOK[1]:
            _HOK[:] = [time.time(), ok]
            emit({"t": "info", "helper_ok": ok})
        else:
            _HOK[0] = time.time()


def safe_user():
    """Tên user của tiến trình (pwd), chỉ khi khớp regex; không thì chuỗi rỗng."""
    try:
        u = pwd.getpwuid(os.getuid()).pw_name
    except (KeyError, OSError):
        return ""
    return u if USER.match(u) else ""


def helper_b64():
    """Base64 của quantum-vps-helper cạnh collector.py (chỉ dùng ở máy local để sinh lệnh cài)."""
    try:
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "quantum-vps-helper"), "rb") as f:
            return base64.b64encode(f.read()).decode()
    except (OSError, NameError):
        return ""


def helper_install_info(user, root):
    """(lệnh, lỗi): lệnh 'sh -c …' (chạy được trong bash/fish) cài helper và sudoers drop-in; chỉ sinh chuỗi, không tự chạy.
    Lỗi là lý do khi không sinh được lệnh (khi đó lệnh = ""). Tên user phải khớp USER.fullmatch nên không bao giờ vào dòng sudoers.
    Kiểm sha256 file tạm trước khi cài; sudoers ghi qua file tạm tên có dấu chấm (sudo bỏ qua), visudo kiểm, rồi mv nguyên tử.
    trap chỉ 'sudo rm -f' file tạm sudoers khi đã tới bước cài nó (S=1), không gọi sudo khi lỗi sớm."""
    if root:
        return "", ""
    if not isinstance(user, str) or not USER.fullmatch(user):
        return "", "Không tạo được lệnh cài helper: tên user không hợp lệ"
    b64 = helper_b64()
    if not b64:
        return "", "Không tìm thấy quantum-vps-helper cạnh collector.py"
    sha = hashlib.sha256(base64.b64decode(b64)).hexdigest()
    line = user + " ALL=(root) NOPASSWD: " + HELPER
    tmp = "/etc/sudoers.d/.quantum-vps.tmp"
    script = (
        'set -e; S=0; T=$(mktemp); U=$(mktemp); '
        "trap 'rm -f \"$T\" \"$U\"; [ \"$S\" = 1 ] && sudo rm -f " + tmp + "' EXIT; "
        "printf '%s' '" + b64 + "' | base64 -d > \"$T\"; "
        "echo '" + sha + "  '\"$T\" | sha256sum -c; "
        "sudo install -m 0755 -o root -g root \"$T\" " + HELPER + "; "
        "printf '%s\\n' '" + line + "' > \"$U\"; "
        "S=1; sudo install -m 0440 -o root -g root \"$U\" " + tmp + "; "
        "sudo visudo -cf " + tmp + "; "
        "sudo mv -f " + tmp + " /etc/sudoers.d/quantum-vps; "
        "sudo visudo -c"
    )
    return "sh -c " + shlex.quote(script), ""


CFG_FILES = {}   # unit -> [đường dẫn] đã liệt kê (cfgread chỉ đọc file nằm trong danh sách này)
SECRET_KEY = re.compile(r"(pass(word|wd)?|secret|token|api[_-]?key|private[_-]?key|credential|cookie|auth[_-]?key)", re.I)
APP_CFG = {
    "nginx": ["/etc/nginx/nginx.conf", "/etc/nginx/sites-enabled/*", "/etc/nginx/conf.d/*.conf"],
    "ssh": ["/etc/ssh/sshd_config", "/etc/ssh/sshd_config.d/*.conf"], "sshd": ["/etc/ssh/sshd_config", "/etc/ssh/sshd_config.d/*.conf"],
    "fail2ban": ["/etc/fail2ban/jail.local", "/etc/fail2ban/fail2ban.local", "/etc/fail2ban/jail.d/*"],
    "ufw": ["/etc/ufw/ufw.conf", "/etc/default/ufw"],
    "docker": ["/etc/docker/daemon.json"], "containerd": ["/etc/containerd/config.toml"],
    "postgresql": ["/etc/postgresql/*/main/postgresql.conf", "/etc/postgresql/*/main/pg_hba.conf"],
    "redis": ["/etc/redis/redis.conf"], "rabbitmq-server": ["/etc/rabbitmq/rabbitmq.conf", "/etc/rabbitmq/rabbitmq-env.conf", "/etc/rabbitmq/advanced.config"],
    "mysql": ["/etc/mysql/my.cnf", "/etc/mysql/mysql.conf.d/*.cnf"], "mariadb": ["/etc/mysql/my.cnf", "/etc/mysql/mariadb.conf.d/*.cnf"],
    "cron": ["/etc/crontab", "/etc/cron.d/*"], "rsyslog": ["/etc/rsyslog.conf", "/etc/rsyslog.d/*.conf"],
    "systemd-resolved": ["/etc/systemd/resolved.conf"], "systemd-timesyncd": ["/etc/systemd/timesyncd.conf"],
    "apache2": ["/etc/apache2/apache2.conf"], "chrony": ["/etc/chrony/chrony.conf"], "unattended-upgrades": ["/etc/apt/apt.conf.d/50unattended-upgrades"],
}
CFG_PROPS = [
    ("Trạng thái", ["Description", "LoadState", "ActiveState", "SubState", "UnitFileState", "Result", "NRestarts", "ActiveEnterTimestamp", "MainPID"]),
    ("Chạy", ["Type", "User", "Group", "WorkingDirectory", "ExecStartPre", "ExecStart", "ExecReload", "ExecStop", "Restart", "RestartUSec", "Environment", "EnvironmentFiles"]),
    ("Tài nguyên", ["MemoryCurrent", "MemoryMax", "CPUUsageNSec", "TasksCurrent", "TasksMax", "LimitNOFILE"]),
    ("Bảo mật", ["NoNewPrivileges", "PrivateTmp", "ProtectSystem", "ProtectHome", "StandardOutput"]),
    ("Phụ thuộc", ["Requires", "Wants", "After", "Before", "WantedBy", "Conflicts"]),
    ("File", ["FragmentPath", "DropInPaths"]),
]


def mask_line(l):
    """Che giá trị trông như bí mật trên MỘT dòng: KEY=… với KEY chứa pass/secret/token…, Environment=…, user:pass@host."""
    l = re.sub(r"(://[^/\s:@]+:)[^@\s/]+(@)", r"\1••••••\2", l)
    m = re.match(r"^(\s*(?:export\s+)?)([A-Za-z0-9_.\-]+)(\s*[=:]\s*)(.+)$", l)
    if m and SECRET_KEY.search(m.group(2)):
        return m.group(1) + m.group(2) + m.group(3) + "••••••"
    if re.match(r"^\s*Environment\s*=", l) or l.startswith("Environment="):
        l = re.sub(r"([A-Za-z0-9_]*(?:pass|secret|token|key|pwd|credential)[A-Za-z0-9_]*=)([^\s\"']+)", r"\1••••••", l, flags=re.I)
    return l


def mask_text(text):
    return "\n".join(mask_line(l) for l in text.splitlines())


def _sensitive(p):
    """Đường dẫn nhạy cảm: không bao giờ đọc (SSH/GPG/AWS/gcloud của user, /root, shadow, sudoers)."""
    rp = os.path.realpath(p)
    home = os.path.expanduser("~")
    if rp == "/root" or rp.startswith("/root/") or rp.startswith("/etc/shadow") or rp.startswith("/etc/sudoers"):
        return True
    return any(rp == d or rp.startswith(d + "/") for d in (
        os.path.join(home, ".ssh"), os.path.join(home, ".gnupg"), os.path.join(home, ".aws"),
        os.path.join(home, ".config", "gcloud")))


def can_read(p):
    """File đọc được mà KHÔNG cần root (user đọc được; nếu collector chạy root thì phải world-readable). Không đọc đường dẫn nhạy cảm."""
    try:
        if _sensitive(p):
            return False
        ok = os.access(p, os.R_OK)
        if ok and ROOT:
            ok = bool(os.stat(p).st_mode & 0o004)
        return ok
    except OSError:
        return False


def _human(n):
    try:
        n = float(n)
    except ValueError:
        return n
    for u in ("B", "KB", "MB", "GB", "TB"):
        if n < 1024:
            return ("%d %s" if u == "B" else "%.1f %s") % (n, u)
        n /= 1024
    return "%.1f PB" % n


def cfg_collect(unit):
    sc = which("systemctl")
    if not sc:
        return {"cat": "", "groups": [], "files": [], "err": "không có systemctl"}
    cat = mask_text(sp([sc, "cat", "--no-pager", "--", unit], 10).stdout)
    keys = [k for _, ks in CFG_PROPS for k in ks]
    raw = sp([sc, "show", "--no-pager"] + [x for k in keys for x in ("-p", k)] + ["--", unit], 10).stdout
    props = {}
    for l in raw.splitlines():
        k, _, v = l.partition("=")
        props[k] = v
    groups, files = [], []

    def addfile(p, kind):
        p = os.path.realpath(p) if os.path.islink(p) else p
        if p and p not in [f["path"] for f in files] and os.path.isfile(p) and len(files) < 40:
            files.append({"path": p, "kind": kind, "readable": can_read(p)})
    addfile(props.get("FragmentPath", ""), "unit")
    for p in props.get("DropInPaths", "").split():
        addfile(p, "drop-in")
    for p in re.findall(r"(/[^\s()]+)", props.get("EnvironmentFiles", "")):
        addfile(p, "env")
    base = unit[:-len(".service")] if unit.endswith(".service") else unit
    base = base.split("@")[0]
    for key, pats in APP_CFG.items():
        if base == key or base.startswith(key):
            for pat in pats:
                for p in sorted(glob.glob(pat)):
                    addfile(p, "app")
            break
    for blk in re.findall(r"argv\[\]=(.*?) ;", props.get("ExecStart", "")):
        for tok in blk.split():
            if tok.startswith("/") and re.search(r"\.(conf|cfg|ini|ya?ml|json|toml|env)$", tok):
                addfile(tok, "arg")
    CFG_FILES[unit] = [f["path"] for f in files]
    for title, ks in CFG_PROPS:
        items = []
        for k in ks:
            v = props.get(k, "").strip()
            if not v or v in ("[not set]", "n/a"):
                continue
            if k.startswith("Exec"):
                cmds = re.findall(r"argv\[\]=(.*?) ;", v)
                v = "  ·  ".join(cmds) if cmds else v
            elif k in ("MemoryCurrent", "MemoryMax") and _isnum(v):
                v = "∞" if int(v) >= 2**63 else _human(v)
            elif k == "CPUUsageNSec" and _isnum(v):
                v = "%.2f s" % (int(v) / 1e9)
            elif k in ("TasksMax", "LimitNOFILE") and _isnum(v) and int(v) >= 2**62:
                v = "∞"
            elif k == "Environment":
                v = mask_text("Environment=" + v)[len("Environment="):]
            if v:
                items.append({"k": k, "v": v})
        if items:
            groups.append({"title": title, "items": items})
    return {"cat": cat, "groups": groups, "files": files}


def cfg_read(unit, n):
    paths = CFG_FILES.get(unit, [])
    if n >= len(paths):
        return {"error": "file không nằm trong danh sách", "text": ""}
    p = paths[n]
    if not can_read(p):
        return {"path": p, "error": "Bị chặn: file này cần quyền root để đọc", "text": "", "blocked": True}
    try:
        with open(p, "rb") as f:
            data = f.read(262145)
    except OSError as e:
        return {"path": p, "error": "không đọc được: %s (có thể cần quyền root)" % e.strerror, "text": ""}
    return {"path": p, "error": "", "truncated": len(data) > 262144, "text": mask_text(data[:262144].decode("utf-8", "replace"))}


def _mask_obj(o):
    """Che giá trị bí mật trong cấu trúc inspect: khóa chứa password/token…, biến môi trường KEY=…, user:pass@host."""
    if isinstance(o, dict):
        return {k: ("••••••" if isinstance(v, str) and v and SECRET_KEY.search(str(k)) else _mask_obj(v)) for k, v in o.items()}
    if isinstance(o, list):
        return [_mask_obj(x) for x in o]
    if isinstance(o, str):
        m = re.match(r"^([A-Za-z0-9_.\-]+)=(.*)$", o, re.S)
        if m and SECRET_KEY.search(m.group(1)):
            return m.group(1) + "=••••••"
        return re.sub(r"(://[^/\s:@]+:)[^@\s/]+(@)", r"\1••••••\2", o)
    return o


def dcfg_collect(rt, name):
    r = run([rt, "inspect", name], 20)
    if r.returncode != 0:
        return {"kind": "ct", "rt": rt, "err": clean(r.stderr + "\n" + r.stdout) or "inspect lỗi (exit %d)" % r.returncode, "tabs": {}, "files": []}
    try:
        j = _mask_obj(json.loads(r.stdout)[0])
    except (ValueError, IndexError, TypeError):
        return {"kind": "ct", "rt": rt, "err": "không đọc được kết quả inspect", "tabs": {}, "files": []}
    cfg, hc, st, ns = j.get("Config") or {}, j.get("HostConfig") or {}, j.get("State") or {}, j.get("NetworkSettings") or {}

    def grp(title, items):
        its = [{"k": str(k), "v": str(v)} for k, v in items if v not in (None, "", [], {}, False)]
        return {"title": title, "items": its} if its else None

    def join(x):
        return " ".join(x) if isinstance(x, list) else x
    rp = hc.get("RestartPolicy") or {}
    health = (st.get("Health") or {}).get("Status")
    mem = hc.get("Memory") or 0
    over = grp("Tổng quan", [("Name", (j.get("Name") or "").lstrip("/")), ("Image", cfg.get("Image")), ("ImageID", (j.get("Image") or "")[:19]),
                              ("Created", j.get("Created")), ("Status", st.get("Status")), ("StartedAt", st.get("StartedAt")),
                              ("FinishedAt", (st.get("FinishedAt") or "") if st.get("Status") != "running" else ""), ("ExitCode", st.get("ExitCode") if st.get("Status") != "running" else ""),
                              ("Health", health), ("RestartCount", j.get("RestartCount")), ("OOMKilled", st.get("OOMKilled")), ("Pid", st.get("Pid"))])
    run_ = grp("Chạy", [("Entrypoint", join(cfg.get("Entrypoint"))), ("Cmd", join(cfg.get("Cmd"))), ("User", cfg.get("User")), ("WorkingDir", cfg.get("WorkingDir")),
                        ("Hostname", cfg.get("Hostname")), ("RestartPolicy", ((rp.get("Name") or "") + (" (max %s)" % rp["MaximumRetryCount"] if rp.get("MaximumRetryCount") else "")).strip()),
                        ("Privileged", hc.get("Privileged")), ("ReadonlyRootfs", hc.get("ReadonlyRootfs")), ("CapAdd", join(hc.get("CapAdd"))), ("CapDrop", join(hc.get("CapDrop"))),
                        ("Healthcheck", join((cfg.get("Healthcheck") or {}).get("Test")))])
    res = grp("Tài nguyên", [("Memory", _human(mem) if mem else ""), ("CpuShares", hc.get("CpuShares")),
                             ("CPUs", ("%.2f" % (hc["NanoCpus"] / 1e9)) if hc.get("NanoCpus") else ""), ("PidsLimit", hc.get("PidsLimit"))])
    ports = []
    binds = hc.get("PortBindings") or ns.get("Ports") or {}
    for p, bs in sorted(binds.items()):
        ports.append((p, ", ".join("%s:%s" % (b.get("HostIp") or "0.0.0.0", b.get("HostPort")) for b in bs) if bs else "(chỉ expose, không publish ra host)"))
    for p in sorted((cfg.get("ExposedPorts") or {}).keys()):
        if p not in binds:
            ports.append((p, "(chỉ expose, không publish ra host)"))
    nets = []
    for n, d in sorted((ns.get("Networks") or {}).items()):
        nets.append((n, " · ".join(x for x in ["IP " + (d.get("IPAddress") or "—"), "gw " + d["Gateway"] if d.get("Gateway") else "", "mac " + d["MacAddress"] if d.get("MacAddress") else "",
                                              "alias " + ",".join(d["Aliases"]) if d.get("Aliases") else ""] if x)))
    net = [x for x in (grp("Cổng", ports), grp("Mạng (mode: %s)" % (hc.get("NetworkMode") or "?"), nets)) if x]
    mounts = [((m.get("Destination") or m.get("Target") or "?"), "%s  %s  (%s)" % (m.get("Type", ""), m.get("Source") or m.get("Name") or "", "rw" if m.get("RW", True) else "ro")) for m in (j.get("Mounts") or [])]
    stor = [x for x in (grp("Mounts", mounts), grp("Tmpfs", sorted((hc.get("Tmpfs") or {}).items()))) if x]
    envs = [tuple(e.split("=", 1)) if "=" in e else (e, "") for e in (cfg.get("Env") or [])]
    labels = sorted((cfg.get("Labels") or {}).items())
    tabs = {"overview": [x for x in (over, run_, res) if x], "net": net, "storage": stor,
            "env": [x for x in (grp("Environment", envs),) if x], "labels": [x for x in (grp("Labels", labels),) if x]}
    files = []
    lab = cfg.get("Labels") or {}
    wd = lab.get("com.docker.compose.project.working_dir") or ""
    wd_real = os.path.realpath(wd) if wd else ""
    for p in (lab.get("com.docker.compose.project.config_files") or "").split(","):
        p = p.strip()
        if p and not p.startswith("/") and wd:
            p = os.path.join(wd, p)
        if not p or not os.path.isfile(p):
            continue
        for c in (p, os.path.join(os.path.dirname(p), ".env")):   # compose file + .env cùng thư mục
            if not os.path.isfile(c) or c in [f["path"] for f in files]:
                continue
            rc = os.path.realpath(c)
            if not COMPOSE_NAME.match(os.path.basename(c)) or not wd_real or not rc.startswith(wd_real + "/") or _sensitive(rc):
                continue
            files.append({"path": c, "kind": "compose" if c == p else "env", "readable": can_read(c)})
    key = rt + ":" + name
    CFG_FILES[key] = [f["path"] for f in files]
    return {"kind": "ct", "rt": rt, "tabs": {k: v for k, v in tabs.items() if v}, "json": json.dumps(j, indent=2, ensure_ascii=False), "files": files}


def reveal(kind, args):
    """Trả lại giá trị GỐC của một dòng/trường đã bị che. Chỉ hoạt động với đúng những chỗ đã bị che; không phải đường đọc file tùy ý."""
    try:
        if kind == "unit" and len(args) == 2 and UNIT.match(args[0]) and _isnum(args[1]) and which("systemctl"):
            lines = sp([which("systemctl"), "cat", "--no-pager", "--", args[0]], 10).stdout.splitlines()
            raw = lines[int(args[1]) - 1]
            return raw if mask_line(raw) != raw else None
        if kind == "prop" and len(args) == 2 and UNIT.match(args[0]) and args[1] == "Environment" and which("systemctl"):
            out = sp([which("systemctl"), "show", "--no-pager", "-p", "Environment", "--", args[0]], 10).stdout
            raw = out.strip().partition("=")[2]
            return raw if mask_line("Environment=" + raw) != "Environment=" + raw else None
        if kind == "file" and len(args) == 3 and UNIT.match(args[0]) and _isnum(args[1]) and _isnum(args[2]):
            paths = CFG_FILES.get(args[0], [])
            p = paths[int(args[1])]
            if not can_read(p):
                return None
            with open(p, "rb") as f:
                raw = f.read(262144).decode("utf-8", "replace").splitlines()[int(args[2]) - 1]
            return raw if mask_line(raw) != raw else None
        if kind in ("env", "label", "json") and len(args) >= 3 and args[0] in RUNTIMES and CONT.match(args[1]):
            r = run([args[0], "inspect", args[1]], 20)
            j = json.loads(r.stdout)[0]
            cfg = j.get("Config") or {}
            if kind == "env":
                for e in cfg.get("Env") or []:
                    k, _, v = e.partition("=")
                    if k == args[2]:
                        return v if _mask_obj(e) != e else None
            elif kind == "label":
                v = (cfg.get("Labels") or {}).get(args[2])
                return v if v is not None and _mask_obj({args[2]: v}) != {args[2]: v} else None
            else:
                n = int(args[2])
                raw = json.dumps(j, indent=2, ensure_ascii=False).splitlines()[n - 1]
                masked = json.dumps(_mask_obj(j), indent=2, ensure_ascii=False).splitlines()[n - 1]
                return raw if raw != masked else None
    except (IndexError, ValueError, OSError, TypeError, subprocess.SubprocessError):
        return None
    return None


def clean(msg):
    """Bỏ tiền tố log của fail2ban-client (ngày giờ, tên, [pid]) và lấy dòng lỗi có nghĩa."""
    lines = [re.sub(r"^[0-9]{4}-[0-9][0-9]-[0-9][0-9] [0-9:,]+\s+\S+\s+\[[0-9]+\]:\s*", "", l).strip() for l in msg.strip().splitlines() if l.strip()]
    err = [l for l in lines if "ERROR" in l or "error" in l.lower()]
    return (err or lines or [""])[-1].replace("ERROR", "").strip()


def f2b_run(args, t=30, hargs=None):
    """fail2ban-client: server có thể bận (đang reload) hoặc chưa sẵn sàng → thử lại 1 lần sau 1,5 s."""
    r = run(args, t, hargs)
    if r.returncode != 0 and "Could not find server" in (r.stderr + r.stdout):
        time.sleep(1.5)
        r = run(args, t, hargs)
        if r.returncode != 0 and "Could not find server" in (r.stderr + r.stdout):
            r.stderr = "fail2ban-client không kết nối được tới server fail2ban (đang khởi động lại / reload?). Thử lại sau vài giây."
    return r


FLOG_FILES = {"nginx-error": "/var/log/nginx/error.log", "nginx-access": "/var/log/nginx/access.log"}
FLOG_CHUNK = 65536   # tối đa byte đọc mỗi lượt theo dõi


def f2b_logtarget(cl=None, base="/etc/fail2ban"):
    """logtarget của fail2ban. Đọc từ file cấu hình (đọc công khai, không cần socket/quyền của fail2ban-client);
    file sau ghi đè file trước (conf → local → d/*.local). Không có dòng nào thì mặc định là file /var/log/fail2ban.log."""
    files = [base + "/fail2ban.conf", base + "/fail2ban.local"] + sorted(glob.glob(base + "/fail2ban.d/*.local"))
    val = ""
    for f in files:
        try:
            with open(f, encoding="utf-8", errors="replace") as fh:
                for line in fh:
                    m = re.match(r"\s*logtarget\s*=\s*(.+?)\s*$", line)
                    if m:
                        val = m.group(1)
        except OSError:
            continue
    return val or "/var/log/fail2ban.log"


def flog_path(key):
    """(đường dẫn file, lỗi). fail2ban: đọc logtarget; nếu không phải file (SYSLOG/STDOUT…) thì không theo dõi file được."""
    if key == "fail2ban":
        cl = which("fail2ban-client")
        if not cl:
            return "", "fail2ban chưa được cài trên máy này"
        tgt = f2b_logtarget(cl)
        if tgt.startswith("/"):
            return tgt, ""
        return "", "fail2ban ghi log tới %s (không phải file), không theo dõi realtime được" % (tgt or "?")
    if key in FLOG_FILES:
        if not which("nginx"):
            return "", "nginx chưa được cài trên máy này"
        return FLOG_FILES[key], ""
    return "", "nguồn log không hợp lệ"


def _flog_err(path, stderr, default):
    """Thông báo lỗi đọc file log; lỗi quyền thì kèm cách sửa (thêm user vào nhóm adm, không nới sudo)."""
    # app chỉ hiện dòng đầu, tối đa 160 ký tự: lỗi quyền viết gọn trên một dòng kèm lệnh sửa
    if PERM_RX.search(stderr or "") or "Cần quyền" in (stderr or ""):
        return "không đọc được %s (thiếu quyền). Trên VPS chạy: sudo usermod -aG adm $USER rồi đăng nhập lại" % path
    return "không đọc được %s: %s" % (path, (stderr or "").strip()[:200] or default)


def flog_since(key, pos):
    """Theo dõi file log tăng dần. pos = số byte đã đọc, hoặc "-" (lần đầu: 200 dòng cuối).
    Trả dict {lines, pos, more, err}. File bị xoay vòng (nhỏ hơn pos) thì đọc lại từ đầu."""
    path, err = flog_path(key)
    if err:
        return {"lines": [], "pos": pos, "more": False, "err": err}
    st = run(["stat", "-c", "%s", "--", path], 10)
    if st.returncode != 0:
        return {"lines": [], "pos": pos, "more": False, "err": _flog_err(path, st.stderr, "lỗi stat")}
    size = int(st.stdout.strip() or 0)
    if pos == "-":
        t = run(["tail", "-n", "200", "--", path], 15)
        if t.returncode != 0:
            return {"lines": [], "pos": size, "more": False, "err": _flog_err(path, t.stderr, "lỗi tail")}
        return {"lines": t.stdout.splitlines(), "pos": size, "more": False, "err": ""}
    p = int(pos)
    if size < p:
        p = 0
    if size == p:
        return {"lines": [], "pos": p, "more": False, "err": ""}
    # quá một chunk (lần đầu sau khi file bị xoay vòng / đọc lâu): bỏ phần cũ, giữ chunk cuối
    start = max(p, size - FLOG_CHUNK)
    t = run(["tail", "-c", "+%d" % (start + 1), "--", path], 15)   # không dùng pipe: lỗi tail không bị che
    if t.returncode != 0:
        return {"lines": [], "pos": p, "more": False, "err": _flog_err(path, t.stderr, "lỗi đọc")}
    data = t.stdout.encode("utf-8")
    skip = 0
    if start > p:   # vừa nhảy cóc: bỏ đoạn dòng dở đầu tiên
        skip = data.find(b"\n") + 1
    rest = data[skip:]
    idx = rest.rfind(b"\n")
    rest = rest[:idx + 1] if idx >= 0 else b""   # chỉ nhận dòng đã đủ; dòng dở dang đợi lượt sau
    return {"lines": rest.decode("utf-8", "replace").splitlines(), "pos": start + skip + len(rest), "more": False, "err": ""}


# ------------------------------------------------------------------ sự kiện đăng nhập / ban → dòng {"t":"ev"} (theo dõi nền)
# Chỉ ĐỌC log: journalctl -f (sshd, fail2ban) và tail -F tới file logtarget của fail2ban. Không ghi gì, không cần lệnh từ app.
EV_SSH_OK = re.compile(r"Accepted (\S+) for (\S+) from (\S+) port \d+")
EV_SSH_FAIL = re.compile(r"Failed (\S+) for (?:invalid user )?(\S+) from (\S+) port \d+")
EV_F2B = re.compile(r"\[([A-Za-z0-9_.\-]+)\] (Ban|Unban) (\S+)\s*$")
EVQ = deque(maxlen=500)         # dòng {"t":"ev"|"evsrc"} chờ gửi; thêm từ thread đọc log, lấy trong vòng lặp chính
EV_PROCS = []                   # tiến trình theo dõi log (dọn khi collector thoát)
EV_NETS = [0.0, []]             # [thời điểm đọc, ignoreip dạng ip_network] (cache 60 s)


def ev_allowed(ip):
    """IP có nằm trong ignoreip của fail2ban (whitelist, không bao giờ bị ban) không."""
    if time.time() - EV_NETS[0] > 60:
        nets = []
        for ips in f2b_conf_ignore().values():
            for x in ips:
                try:
                    nets.append(ipaddress.ip_network(x, strict=False))
                except ValueError:
                    pass
        EV_NETS[:] = [time.time(), nets]
    try:
        a = ipaddress.ip_address(ip)
    except ValueError:
        return False
    return any(a in n for n in EV_NETS[1] if n.version == a.version)


def ev_parse(line):
    m = EV_SSH_OK.search(line)
    if m:
        return {"t": "ev", "k": "login_ok", "method": m.group(1), "user": m.group(2), "ip": m.group(3), "allowed": ev_allowed(m.group(3))}
    m = EV_SSH_FAIL.search(line)
    if m:
        return {"t": "ev", "k": "login_fail", "method": m.group(1), "user": m.group(2), "ip": m.group(3)}
    m = EV_F2B.search(line)
    if m:
        return {"t": "ev", "k": "ban" if m.group(2) == "Ban" else "unban", "jail": m.group(1), "ip": m.group(3)}
    return None


def _ev_reader(src, cmd):
    """Thread nền: đọc từng dòng của tiến trình theo dõi, đẩy sự kiện vào EVQ rồi đánh thức vòng lặp chính."""
    try:
        p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except OSError as e:
        EVQ.append({"t": "evsrc", "src": src, "ok": False, "err": str(e)[:200]})
        notify()
        return
    EV_PROCS.append(p)
    EVQ.append({"t": "evsrc", "src": src, "ok": True, "err": ""})
    notify()
    for raw in p.stdout:
        ev = ev_parse(raw.decode("utf-8", "replace").strip())
        if ev is not None:
            ev["ts"] = round(time.time(), 3)
            EVQ.append(ev)
            notify()
    p.wait()
    err = p.stderr.read().decode("utf-8", "replace").strip().splitlines()
    EVQ.append({"t": "evsrc", "src": src, "ok": False, "err": (err[-1] if err else "nguồn log đã dừng")[:200]})
    notify()


def ev_start():
    """Bắt đầu theo dõi: journal (sshd, ssh, fail2ban) và file logtarget của fail2ban nếu là file."""
    if which("journalctl"):
        threading.Thread(target=_ev_reader, daemon=True, args=("journal", ["journalctl", "-f", "-n", "0", "--no-pager", "-o", "cat",
                         "-u", "ssh", "-u", "sshd", "-u", "fail2ban"])).start()
    else:
        EVQ.append({"t": "evsrc", "src": "journal", "ok": False, "err": "thiếu journalctl: không theo dõi được đăng nhập SSH"})
    if which("fail2ban-client"):
        path = f2b_logtarget()
        if path.startswith("/") and os.path.isfile(path):
            if os.access(path, os.R_OK):
                threading.Thread(target=_ev_reader, daemon=True, args=("f2blog", ["tail", "-n", "0", "-F", "--", path])).start()
            else:
                EVQ.append({"t": "evsrc", "src": "f2blog", "ok": False,
                            "err": "không đọc được %s (thiếu quyền). Trên VPS chạy: sudo usermod -aG adm $USER rồi đăng nhập lại" % path})
    atexit.register(lambda: [p.kill() for p in EV_PROCS if p.poll() is None])


def ev_flush():
    """Gửi mọi sự kiện đang chờ (gọi trong vòng lặp chính, sau mỗi dòng stat)."""
    while EVQ:
        try:
            o = EVQ.popleft()
        except IndexError:
            break
        emit(o)


def command(line):
    """Một lệnh, chạy trong thread nền. Lệnh cần root: thử không sudo trước, lỗi quyền thì helper / sudo -n."""
    a = line.strip().split()
    if not a:
        return
    _tl.cur = a[-1]   # đối tượng (unit / container / pid) của lệnh: để giao diện tắt trạng thái chờ
    if a[0] == "svc" and len(a) == 3 and a[1] in ("start", "stop", "restart", "enable", "disable") and UNIT.match(a[2]):
        r = run([which("systemctl") or "systemctl", a[1], "--", a[2]], 60, hargs=["systemctl", a[1], "--", a[2]])
        msg = (r.stderr or r.stdout).strip()
        if r.noperm:
            msg = "sudo cần mật khẩu: cài quantum-vps-helper (lệnh cài trong hello.helper_install) hoặc cấu hình NOPASSWD cho systemctl."
        result(r.returncode == 0, msg or "%s %s" % (a[1], a[2]))
    elif a[0] == "logs" and len(a) == 2 and UNIT.match(a[1]):
        r = run(["journalctl", "--no-pager", "-q", "-o", "short", "-n", "150", "--unit=" + a[1]], 15)
        txt = r.stdout.strip() or ("(không đọc được log) " + r.stderr.strip() + "\nThêm user vào nhóm: sudo usermod -aG systemd-journal $USER (đăng nhập lại)")
        emit({"t": "logs", "id": a[1], "text": txt})
    elif a[0] == "flogsince" and len(a) == 3 and a[1] in ("fail2ban", "nginx-error", "nginx-access") and (a[2] == "-" or a[2].isdigit()):
        d = flog_since(a[1], a[2] if a[2] == "-" else int(a[2]))
        emit({"t": "flogsince", "id": a[1], "lines": d["lines"], "pos": d["pos"], "more": d["more"], "err": d["err"]})
    elif a[0] == "dock" and len(a) == 4 and a[1] in ("start", "stop", "restart") and a[2] in RUNTIMES and CONT.match(a[3]):
        r = run([a[2], a[1], "--", a[3]])
        result(r.returncode == 0, (r.stderr or r.stdout).strip())
    elif a[0] == "dlogs" and len(a) == 3 and a[1] in RUNTIMES and CONT.match(a[2]):
        r = run([a[1], "logs", "--tail", "150", "--", a[2]], 15)
        emit({"t": "logs", "id": a[2], "text": r.stdout + r.stderr})
    elif a[0] == "sec" and len(a) == 2 and a[1] in ("ports", "ufw", "f2b", "nginx", "sessions"):
        d = {"ports": sec_ports, "ufw": sec_ufw, "f2b": sec_f2b, "nginx": sec_nginx, "sessions": sec_sessions}[a[1]]()
        d.update({"t": "sec", "scope": a[1], "at": time.time()})
        emit(d)
    elif a[0] == "sec":
        # phạm vi lạ (vd "alerts": trang chỉ có ở giao diện) thì báo rõ, không dùng thông báo chung "lệnh không hợp lệ"
        result(False, "phạm vi sec không hợp lệ: " + (a[1] if len(a) > 1 else "(trống)"))
    elif a[0] == "ufw" and len(a) == 5 and a[1] == "rule":
        ok, msg = ufw_rule(a[2], a[3], a[4])
        result(ok, msg or "ufw " + " ".join(a[2:]))
    elif a[0] == "ufw" and len(a) == 3 and a[1] == "delete" and _isnum(a[2]) and which("ufw"):
        r = run([which("ufw"), "--force", "delete", a[2]], 30, hargs=["ufw", "delete", a[2]])
        result(r.returncode == 0, ((r.stderr or r.stdout).strip().split("\n") or [""])[-1] or "ufw delete " + a[2])
    elif a[0] == "ufw" and len(a) == 2 and a[1] in ("enable", "disable", "reload") and which("ufw"):
        args = [which("ufw")] + (["--force", "enable"] if a[1] == "enable" else [a[1]])
        r = run(args, 30, hargs=["ufw", a[1]])
        result(r.returncode == 0, ((r.stderr or r.stdout).strip().split("\n") or [""])[0] or "ufw " + a[1])
    elif a[0] == "f2b" and len(a) == 4 and a[1] in ("ban", "unban") and JAIL.match(a[2]) and _ipcheck(a[3]) and which("fail2ban-client"):
        ip = _ipcheck(a[3])
        if a[1] == "ban" and ip == ssh_peer()[0]:
            result(False, "Từ chối: đây là IP máy bạn đang dùng để SSH")
        else:
            op = "banip" if a[1] == "ban" else "unbanip"
            r = f2b_run([which("fail2ban-client"), "set", a[2], op, ip], 30, hargs=["fail2ban-client", "set", a[2], op, ip])
            out = r.stdout.strip()
            if r.returncode == 0 and a[1] == "unban":
                msg = ("Đã gỡ chặn %s khỏi %s" if out == "1" else "%s không đang bị chặn trong %s") % (ip, a[2])
            elif r.returncode == 0:
                msg = "Đã chặn %s trong %s" % (ip, a[2])
            else:
                msg = clean(r.stderr + "\n" + r.stdout) or "lỗi không rõ (exit %d)" % r.returncode
            result(r.returncode == 0, msg)
    elif a[0] == "f2b" and len(a) == 3 and a[1] == "allowip" and _ipcheck(a[2]) and which("fail2ban-client"):
        # thêm IP vào ignoreip của MỌI jail đang chạy (tác động tới khi fail2ban khởi động lại)
        cl, ip = which("fail2ban-client"), _ipcheck(a[2])
        st = run([cl, "status"], 10, hargs=["fail2ban-client", "status"])
        m = re.search(r"Jail list:\s*(.*)", st.stdout) if st.returncode == 0 else None
        jails = [j.strip() for j in (m.group(1).split(",") if m else []) if j.strip()]
        if not jails:
            result(False, "Không có jail nào đang chạy (hoặc không đọc được fail2ban)")
        else:
            bad = []
            for j in jails:
                r = f2b_run([cl, "set", j, "addignoreip", ip], 30, hargs=["fail2ban-client", "set", j, "addignoreip", ip])
                if r.returncode != 0:
                    bad.append(j + ": " + (clean(r.stderr + "\n" + r.stdout) or "exit %d" % r.returncode))
            if bad:
                result(False, "Thêm %s thất bại ở: %s" % (ip, "; ".join(bad)))
            else:
                result(True, "Đã thêm %s vào ignoreip của %d jail (tới khi fail2ban khởi động lại)" % (ip, len(jails)))
    elif a[0] == "f2b" and len(a) == 2 and a[1] == "reload" and which("fail2ban-client"):
        r = f2b_run([which("fail2ban-client"), "reload"], 30, hargs=["fail2ban-client", "reload"])
        result(r.returncode == 0, "Đã nạp lại fail2ban" if r.returncode == 0 else (clean(r.stderr + "\n" + r.stdout) or "reload lỗi (exit %d)" % r.returncode))
    elif a[0] == "nginx" and len(a) == 2 and a[1] == "test" and which("nginx"):
        r = run([which("nginx"), "-t"], 20, hargs=["nginx", "-t"])
        emit({"t": "logs", "id": "test", "text": ((r.stdout + r.stderr).strip() or "(không có output)") + ("" if r.returncode == 0 else "\n\n[exit %d]" % r.returncode)})
    elif a[0] == "nginx" and len(a) == 2 and a[1] == "reload" and which("nginx") and which("systemctl"):
        r = run([which("systemctl"), "reload", "--", "nginx"], 30, hargs=["systemctl", "reload", "--", "nginx"])
        result(r.returncode == 0, ((r.stderr or r.stdout).strip().split("\n") or [""])[-1] or "nginx reloaded")
    elif a[0] == "cfg" and len(a) == 2 and UNIT.match(a[1]):
        d = cfg_collect(a[1])
        d.update({"t": "cfg", "id": a[1]})
        emit(d)
    elif a[0] == "cfgread" and len(a) == 3 and UNIT.match(a[1]) and _isnum(a[2]):
        d = cfg_read(a[1], int(a[2]))
        d.update({"t": "cfgfile", "id": a[1], "n": int(a[2])})
        emit(d)
    elif a[0] == "dcfg" and len(a) == 3 and a[1] in RUNTIMES and CONT.match(a[2]) and which(a[1]):
        d = dcfg_collect(a[1], a[2])
        d.update({"t": "cfg", "id": a[2]})
        emit(d)
    elif a[0] == "dcfgread" and len(a) == 4 and a[1] in RUNTIMES and CONT.match(a[2]) and _isnum(a[3]):
        d = cfg_read(a[1] + ":" + a[2], int(a[3]))
        d.update({"t": "cfgfile", "id": a[2], "n": int(a[3])})
        emit(d)
    elif a[0] == "rv" and len(a) >= 4 and re.match(r"^r[0-9]+$", a[1]):
        v = reveal(a[2], a[3:])
        emit({"t": "reveal", "key": a[1], "value": v, "err": "" if v is not None else "Không có giá trị bí mật ở vị trí này (hoặc file bị chặn)"})
    elif a[0] == "kill" and len(a) == 2 and _isnum(a[1]) and 1 < int(a[1]) <= 4194304:
        pid = str(int(a[1]))
        r = run([which("kill") or "kill", "-TERM", pid], 10, hargs=["kill", "-TERM", pid])
        result(r.returncode == 0, (r.stderr or "").strip() or "kill " + pid)
    elif a[0] == "logsince" and len(a) == 3 and UNIT.match(a[1]) and (a[2] == "-" or CURSOR.match(a[2])):
        args = ["journalctl", "--no-pager", "-q", "-o", "short-iso", "-n", "200", "--show-cursor", "--unit=" + a[1]]
        if a[2] != "-":
            args.append("--after-cursor=" + a[2])
        r = run(args, 20)
        lines = r.stdout.splitlines()
        cur = a[2] if a[2] != "-" else ""
        if lines and lines[-1].startswith("-- cursor: "):
            cur = lines.pop()[len("-- cursor: "):].strip() or cur
        lines, more = _journal_tail(lines)
        emit({"t": "logsince", "unit": a[1], "lines": lines, "cursor": cur, "more": more,
              "err": "" if r.returncode == 0 else (r.stderr.strip()[:300] or "lỗi journalctl")})
    elif a == ["dstats"]:
        d = dstats_collect()
        emit({"t": "dstats", "dstats": (d or {}).get("dstats", {}),
              "err": "" if d is not None else "Không có docker/podman, hoặc lệnh stats lỗi / hết thời gian chờ"})
    elif a[0] == "dlogsince" and len(a) == 4 and a[1] in RUNTIMES and CONT.match(a[2]) and (a[3] == "-" or SINCE.match(a[3])):
        emit(dlogsince_collect(a[1], a[2], a[3]))
    elif a[0] == "drm" and len(a) == 3 and a[1] in ("docker", "podman") and CONT.match(a[2]):
        if not which(a[1]):
            result(False, "Không có %s trên máy" % a[1])
        else:
            r, _ = dsp(a[1], [a[1], "rm", "--", a[2]], 60, group=True)
            if r.returncode == 0:
                result(True, "Đã xoá container " + a[2])
            elif RUNNING_RX.search((r.stderr + "\n" + r.stdout).replace(a[2], "")):   # bỏ tên container trước khi so
                result(False, "Container đang chạy: dừng nó trước rồi mới xoá (lệnh này không xoá container đang chạy)")
            else:
                result(False, mask_text(clean(r.stderr + "\n" + r.stdout)) or "rm lỗi (exit %d)" % r.returncode)
    elif a[0] == "dcomp" and len(a) == 4 and a[1] in DCOMP and a[2] in ("docker", "podman") and PROJ.match(a[3]):
        dcomp_run(a[1], a[2], a[3])
    elif a == ["reqscan"]:
        emit(reqscan_collect())
    elif a == ["timers"]:
        emit(timers_collect())
    else:
        result(False, "lệnh không hợp lệ: " + a[0])


WAKE = [None, None]   # pipe đánh thức vòng lặp chính (đầu đọc, đầu ghi)


def notify():
    if WAKE[1] is not None:
        try:
            os.write(WAKE[1], b"x")
        except OSError:
            pass


class Bg:
    """Thu thập chậm trong thread nền: vòng lặp chính chỉ đọc cache. Sau kick, khi có số liệu mới thì đánh thức vòng lặp chính.
    delay: chờ trước lần chạy đầu; retry: chu kỳ thử lại khi fn trả None (lỗi)."""
    def __init__(self, fn, period, always=False, force=0, delay=0, retry=None):
        self.fn, self.period, self.always, self.force, self.delay, self.retry = fn, period, always, force, delay, retry
        self.lock, self.val, self.dig, self.wake = threading.Lock(), None, None, threading.Event()
        self.kgen = self.ngen = 0   # số lần kick / lần kick đã notify (chỉ notify khi lần chạy BẮT ĐẦU sau kick)
        threading.Thread(target=self._loop, daemon=True).start()

    def _loop(self):
        if self.delay:
            self.wake.wait(self.delay)
            self.wake.clear()
        while True:
            with self.lock:
                gen = self.kgen
            try:
                v = self.fn()
            except Exception:
                v = None
            if v is not None:
                dig = hashlib.sha1(json.dumps(v, sort_keys=True, default=str).encode()).hexdigest()
                with self.lock:
                    self.val, self.dig = v, dig
                    fire = gen > self.ngen
                    if fire:
                        self.ngen = gen
                wait = self.period
                if fire:
                    notify()
            else:
                wait = self.retry or self.period
            self.wake.wait(wait)
            self.wake.clear()

    def kick(self):
        with self.lock:
            self.kgen += 1
        self.wake.set()

    def get(self):
        with self.lock:
            return self.val, self.dig


_UNITS = {"B": 1, "kB": 1e3, "KB": 1e3, "KiB": 1024, "MB": 1e6, "MiB": 1024 ** 2, "GB": 1e9, "GiB": 1024 ** 3, "TB": 1e12, "TiB": 1024 ** 4}


def _size(s):
    m = re.match(r"\s*([0-9.]+)\s*([A-Za-z]+)", s or "")
    if not m or m.group(2) not in _UNITS:
        return 0.0
    try:
        return float(m.group(1)) * _UNITS[m.group(2)]
    except ValueError:
        return 0.0


def _pctf(s):
    try:
        return float(str(s).strip().rstrip("%"))
    except ValueError:
        return 0.0


def dstats_collect():
    """CPU/RAM/IO/mạng theo container (docker hoặc podman stats, một lần lấy mẫu)."""
    rt = next((r for r in ("docker", "podman") if which(r)), None)
    if not rt:
        return None
    r = sp([rt, "stats", "--no-stream", "--format", "{{json .}}"], 25)
    if r.returncode != 0:
        return None
    out = {}
    for l in r.stdout.splitlines():
        try:
            j = json.loads(l)
        except ValueError:
            continue
        name = j.get("Name") or j.get("Container") or ""
        if name:
            out[name] = {"cpu": _pctf(j.get("CPUPerc")), "mem": round(_size((j.get("MemUsage") or "").split("/")[0])),
                         "mem_pct": _pctf(j.get("MemPerc")), "net": j.get("NetIO", ""), "block": j.get("BlockIO", "")}
    return {"dstats": out}


DCOMP = {"up": (["up", "-d"], 300), "down": (["down"], 180), "pull": (["pull"], 600), "restart": (["restart"], 180)}   # hành động compose → (tham số, timeout s)


def _num(x):
    try:
        return float(str(x).strip())
    except ValueError:
        return None


CPU_CHIPS = ("coretemp", "k10temp", "zenpower", "cpu_thermal", "acpitz")


def _hw_temp_fan():
    """Nhiệt độ CPU (°C) và tốc độ quạt (rpm, lớn nhất) từ hwmon; không có thì dùng thermal_zone."""
    best, prio, fan = None, 0, None
    for d in sorted(glob.glob("/sys/class/hwmon/hwmon*")):
        name = read(d + "/name").strip()
        for f in sorted(glob.glob(d + "/temp*_input")):
            v = _num(read(f))
            if v is None or name not in CPU_CHIPS:
                continue
            label = read(f.replace("_input", "_label")).strip().lower()
            p = 2 if any(k in label for k in ("package", "tctl", "tdie")) else 1
            if p > prio:
                best, prio = round(v / 1000, 1), p
        for f in glob.glob(d + "/fan*_input"):
            v = _num(read(f))
            if v is not None:
                fan = max(fan or 0, int(v))
    if best is None:
        zs = [_num(read(z)) for z in sorted(glob.glob("/sys/class/thermal/thermal_zone*/temp"))]
        zs = [z for z in zs if z is not None and z > 0]
        if zs:
            best = round(max(zs) / 1000, 1)
    return best, fan


def _cpu_mhz():
    """Xung nhịp CPU hiện tại (trung bình các nhân) và tối đa, MHz."""
    cur = [_num(read(p)) for p in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq")]
    cur = [c / 1000 for c in cur if c is not None]
    mx = [_num(read(p)) for p in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/cpuinfo_max_freq")]
    mx = [m / 1000 for m in mx if m is not None]
    if not cur:
        cur = [float(l.split(":")[1]) for l in read("/proc/cpuinfo").splitlines() if l.startswith("cpu MHz")]
    return (round(sum(cur) / len(cur)) if cur else None), (round(max(mx)) if mx else None)


def _gpu():
    """GPU: NVIDIA qua nvidia-smi (tải, nhiệt độ, VRAM, xung); AMD/Intel qua sysfs (chỉ tải)."""
    if which("nvidia-smi"):
        r = sp(["nvidia-smi", "--query-gpu=name,utilization.gpu,temperature.gpu,memory.used,memory.total,clocks.gr,clocks.max.gr",
                "--format=csv,noheader,nounits"], 5)
        if r.returncode == 0 and r.stdout.strip():
            p = [x.strip() for x in r.stdout.strip().splitlines()[0].split(",")]
            if len(p) >= 7:
                return {"name": p[0], "util": _num(p[1]), "temp": _num(p[2]), "vramUsed": _num(p[3]),
                        "vramTotal": _num(p[4]), "mhz": _num(p[5]), "mhzMax": _num(p[6])}
    for d in sorted(glob.glob("/sys/class/drm/card[0-9]/device")):
        b = _num(read(d + "/gpu_busy_percent"))
        if b is not None:
            return {"name": "GPU", "util": b, "temp": None, "vramUsed": None, "vramTotal": None, "mhz": None, "mhzMax": None}
    return None


def hw_collect():
    """Nhiệt độ CPU, quạt, xung nhịp CPU và GPU (đọc nhanh từ sysfs / nvidia-smi)."""
    temp, fan = _hw_temp_fan()
    mhz, mhz_max = _cpu_mhz()
    return {"hw": {"temp": temp, "fan": fan, "mhz": mhz, "mhzMax": mhz_max, "gpu": _gpu()}}


def _tail(out, n=3):
    """n dòng có chữ cuối của output (đã strip), dùng làm thông báo result."""
    lines = [l.strip() for l in out.splitlines() if l.strip()]
    return "\n".join(lines[-n:])


DCOMP_CACHE = {}   # (rt, project) -> (thư mục, [file]) của lần dcomp_target thành công gần nhất (để up lại sau down)
DCOMP_BUSY, DCOMP_LOCK = set(), threading.Lock()   # (rt, project) đang chạy compose (không cho chạy trùng)
SUDO_DENY = re.compile(r"^sudo: .*(password is required|a terminal is required|not allowed to execute)", re.M)   # sudo -n từ chối, chưa chạy lệnh


def dsp(rt, args, t, group=False, cwd=None, sudo=None):
    """sp() cho lệnh docker/podman, KHÔNG dùng fallback sudo chung của run(). Trả (Res, có dùng sudo không).
    sudo=None: chạy thường; chỉ khi rt là docker và stderr là lỗi quyền socket docker thì thử lại MỘT lần với sudo -n.
    sudo=True/False: dùng đúng chế độ đó (podman không bao giờ sudo)."""
    if sudo is None:
        r = sp(args, t, group, cwd)
        if rt != "docker" or ROOT or r.returncode == 0 or not DOCK_PERM.search(r.stderr):
            return r, False
        sudo = True
    sudo = bool(sudo) and rt == "docker" and not ROOT
    if not sudo:
        return sp(args, t, group, cwd), False
    # killpg từ user thường không giết được tiến trình root (EPERM; sudo use_pty tách session) → timeout chạy phía root tự dọn,
    # sp chờ lâu hơn (t + 15). sudoers chỉ cho docker (không cho timeout) thì sudo từ chối trước khi chạy gì → chạy kiểu cũ.
    t0 = time.time()
    r = sp(SUDO + ["timeout", "-k", "5", str(t)] + args, t + 15, group, cwd)
    if r.returncode != 0 and SUDO_DENY.search(r.stderr):
        t0 = time.time()
        r = sp(SUDO + args, t, group, cwd)
    if getattr(r, "timeout", False):
        r.stderr = (r.stderr.rstrip() + "\nhết thời gian chờ: có thể vẫn đang chạy").lstrip()
    elif r.returncode in (124, 137, -9) and time.time() - t0 >= t:
        r.stderr = (r.stderr.rstrip() + "\nhết thời gian chờ (%s s, đã dừng)" % t).lstrip()
    elif r.returncode != 0 and re.search(r"password is required|a terminal is required", r.stderr):
        r.stderr = "Cần quyền docker: thêm user vào nhóm docker (đăng nhập lại) hoặc cấp sudo NOPASSWD cho docker."
    return r, sudo


def _owner_ok(p):
    """Thuộc root hoặc chính user này và không ghi được bởi group/other."""
    try:
        st = os.stat(p)
    except OSError:
        return False
    return st.st_uid in (0, os.getuid()) and (st.st_mode & 0o022) == 0


def _dcomp_check(wd, paths):
    """(thư mục thật, [file thật], lỗi): thư mục tuyệt đối tồn tại; file tồn tại, tên khớp COMPOSE_NAME (không .env),
    nằm dưới thư mục, không nhạy cảm; thư mục và file thuộc root/user này và không ghi được bởi user khác."""
    if not isinstance(wd, str) or not os.path.isabs(wd) or not os.path.isdir(wd):
        return "", [], "Thư mục compose không tồn tại: %s" % wd
    wd_real = os.path.realpath(wd)
    if _sensitive(wd_real):
        return "", [], "Thư mục compose nằm ở đường dẫn bị chặn"
    files = []
    for p in paths:
        p = p.strip()
        if not p:
            continue
        rp = os.path.realpath(p if os.path.isabs(p) else os.path.join(wd, p))
        base = os.path.basename(p)
        if (not COMPOSE_NAME.match(base) or base == ".env" or not COMPOSE_NAME.match(os.path.basename(rp))
                or os.path.basename(rp) == ".env" or not os.path.isfile(rp) or not rp.startswith(wd_real + "/") or _sensitive(rp)):
            return "", [], "File compose không hợp lệ hoặc nằm ngoài thư mục project: " + base
        if rp not in files:
            files.append(rp)
    if not files:
        return "", [], "Không tìm được file compose của project"
    if not all(_owner_ok(x) for x in [wd_real] + files):
        return "", [], "file/thư mục compose ghi được bởi user khác"
    return wd_real, files, ""


def dcomp_target(rt, proj):
    """(thư mục, [file compose], lỗi, sudo) của project compose, lấy label working_dir/config_files từ container thuộc project.
    Chỉ nhận container có label config-hash (com.docker.compose.config-hash; podman-compose: io.podman.compose.config-hash);
    mọi container phải cùng working_dir và config_files. Kiểm như _dcomp_check. Không còn container (sau down) thì dùng
    DCOMP_CACHE và kiểm lại toàn bộ. sudo: chế độ quyết định ở bước ps (docker lỗi quyền socket), dùng chung cho inspect/compose."""
    r, su = dsp(rt, [rt, "ps", "-a", "--filter", "label=" + COMPOSE_PROJ + "=" + proj, "--format", "{{.ID}}"], 20)
    if r.returncode != 0:
        return "", [], clean(r.stderr + "\n" + r.stdout) or "ps lỗi (exit %d)" % r.returncode, su
    ids = r.stdout.split()[:50]
    if not ids:
        if (rt, proj) in DCOMP_CACHE:
            wd, files = DCOMP_CACHE[(rt, proj)]
            return _dcomp_check(wd, files) + (su,)
        return "", [], "Không có container nào thuộc project " + proj, su
    r, _ = dsp(rt, [rt, "inspect", "--"] + ids, 20, sudo=su)
    try:
        js = json.loads(r.stdout) if r.returncode == 0 else []
    except ValueError:
        js = []
    labs = []
    for j in js if isinstance(js, list) else []:
        cfg = j.get("Config") if isinstance(j, dict) else None
        lab = cfg.get("Labels") if isinstance(cfg, dict) else None
        if (isinstance(lab, dict) and lab.get(COMPOSE_PROJ + ".working_dir")
                and (lab.get("com.docker.compose.config-hash") or (rt == "podman" and lab.get("io.podman.compose.config-hash")))):
            labs.append(lab)
    if not labs:
        return "", [], "Không đọc được thư mục compose của project (thiếu label working_dir / config-hash)", su
    wd = labs[0][COMPOSE_PROJ + ".working_dir"]
    cf = labs[0].get(COMPOSE_PROJ + ".config_files") or ""
    if any(l[COMPOSE_PROJ + ".working_dir"] != wd or (l.get(COMPOSE_PROJ + ".config_files") or "") != cf for l in labs):
        return "", [], "Các container của project %s khác thư mục / file compose" % proj, su
    wd_real, files, err = _dcomp_check(wd, cf.split(","))
    if not err:
        DCOMP_CACHE[(rt, proj)] = (wd_real, files)
    return wd_real, files, err, su


def _short(p):
    home = os.path.expanduser("~")
    return "~" + p[len(home):] if home not in ("", "/") and (p == home or p.startswith(home + "/")) else p


def dcomp_run(act, rt, proj):
    """Chạy compose của project: kiểm 'rt compose version' trước; file/thư mục lấy từ label (hoặc cache), không nhận từ QML.
    Chạy với cwd = thư mục project, -f đường dẫn tuyệt đối, trong nhóm tiến trình riêng (hết giờ thì giết cả nhóm).
    Cùng (rt, project) đang chạy thì result ok=false ngay (DCOMP_BUSY)."""
    with DCOMP_LOCK:
        if (rt, proj) in DCOMP_BUSY:
            return result(False, "compose của project %s đang chạy" % proj)
        DCOMP_BUSY.add((rt, proj))
    try:
        _dcomp_run(act, rt, proj)
    finally:
        with DCOMP_LOCK:
            DCOMP_BUSY.discard((rt, proj))


def _dcomp_run(act, rt, proj):
    sub, t = DCOMP[act]
    if not which(rt):
        return result(False, "Không có %s trên máy" % rt)
    if sp([rt, "compose", "version"], 15).returncode != 0:
        return result(False, "Thiếu docker compose v2 (%s compose version lỗi)" % rt)
    wd, files, err, su = dcomp_target(rt, proj)
    if err:
        return result(False, err)
    args = [rt, "compose", "-p", proj] + [x for f in files for x in ("-f", f)] + sub
    r, _ = dsp(rt, args, t, group=True, cwd=wd, sudo=su)
    out = mask_text(_tail(r.stdout + "\n" + r.stderr))
    used = "[%s: %s]" % (_short(wd), ", ".join(os.path.relpath(f, wd) for f in files))
    if r.returncode == 0:
        result(True, (out or "compose %s %s xong" % (act, proj)) + "\n" + used)
    else:
        result(False, (out or "compose %s lỗi (exit %d)" % (act, r.returncode)) + "\n" + used)


def _journal_tail(lines, n=200, maxl=2000):
    """Cắt output journalctl theo ranh giới entry (dòng khớp ENTRY mở entry, dòng tiếp nối thuộc entry trước):
    giữ tối đa n entry cuối và không quá maxl dòng (luôn giữ ít nhất entry cuối, cắt ở maxl dòng đầu của nó).
    Trả (dòng, more): more = số entry >= n hoặc có cắt bớt."""
    ents = []
    for l in lines:
        if ENTRY.match(l) or not ents:
            ents.append([l])
        else:
            ents[-1].append(l)
    keep, total, cut = [], 0, False
    for e in reversed(ents):
        if len(keep) >= n or (keep and total + len(e) > maxl):
            cut = True
            break
        cut = cut or len(e) > maxl
        keep.append(e[:maxl])
        total += len(keep[-1])
    nent = sum(1 for e in ents if ENTRY.match(e[0]))
    return [l for e in reversed(keep) for l in e], nent >= n or cut


def _rfc3339(line):
    """Epoch (giây, thập phân) của timestamp RFC3339 đầu dòng; None nếu không có."""
    m = TS_RX.match(line)
    if not m:
        return None
    try:
        d = datetime.datetime.strptime(m.group(1), "%Y-%m-%dT%H:%M:%S").replace(tzinfo=datetime.timezone.utc)
    except ValueError:
        return None
    off = m.group(3)
    if off != "Z":
        sign = 1 if off[0] == "+" else -1
        d -= sign * datetime.timedelta(hours=int(off[1:3]), minutes=int(off[4:6]))
    return d.timestamp() + float("0" + (m.group(2) or ""))


def _dlog_parse(out, err, n=200):
    """Tách output docker/podman logs --timestamps (stdout, stderr) bằng '\\n' (bỏ '\\r' cuối dòng). Dòng không có timestamp
    kế thừa ts của dòng trước trong cùng luồng (đầu luồng: 0). Sắp ổn định theo (ts, luồng, chỉ số). Giữ tối đa n dòng có
    timestamp cuối (kèm dòng tiếp nối của chúng). Trả (dòng, ts lớn nhất hoặc None, số dòng có timestamp)."""
    rows = []
    for si, txt in enumerate((out or "", err or "")):
        last = 0.0
        for i, l in enumerate(txt.split("\n")):
            l = l.rstrip("\r")
            if not l.strip():
                continue
            ts = _rfc3339(l)
            if ts is not None:
                last = ts
            rows.append((last, si, i, l, ts is not None))
    rows.sort(key=lambda x: (x[0], x[1], x[2]))
    nts = sum(1 for x in rows if x[4])
    k, seen = len(rows), 0
    while k > 0 and seen < n:   # lùi tới dòng có timestamp thứ n từ cuối
        k -= 1
        seen += rows[k][4]
    keep = rows[k:] if seen >= n else rows
    tss = [x[0] for x in rows if x[4]]
    return [x[3] for x in keep], (max(tss) if tss else None), nts


def dlogsince_collect(rt, ct, since):
    """Log container từ mốc since (epoch giây; "-" = 200 dòng cuối), có timestamp để lần sau đọc tiếp.
    Gộp stdout + stderr (_dlog_parse). since trả về = dòng mới nhất + 1 µs (docker --since là inclusive);
    không có dòng nào có timestamp: since giữ nguyên (since "-": thời điểm hiện tại)."""
    args = [rt, "logs", "--timestamps", "--tail", "200"] + (["--since", since] if since != "-" else []) + ["--", ct]
    d = {"t": "dlogsince", "id": ct, "lines": [], "since": time.time() if since == "-" else float(since), "more": False, "err": ""}
    if not which(rt):
        d["err"] = "Không có %s trên máy" % rt
        return d
    r, _ = dsp(rt, args, 20)
    if r.returncode != 0:
        d["err"] = clean(r.stderr + "\n" + r.stdout) or "logs lỗi (exit %d)" % r.returncode
        return d
    d["lines"], mx, nts = _dlog_parse(r.stdout, r.stderr)
    d["more"] = nts >= 200
    if mx is not None:
        d["since"] = round(mx + 0.000001, 6)
    return d


# ---- tìm request lỗi theo correlationId / traceId (popup log: bảng theo service và toàn máy)
REQ_ID_RX = re.compile(r"\b(correlation|trace)[-_]?id[\"']?\s*[:=]\s*[\"']?([A-Za-z0-9][A-Za-z0-9._:\-]{5,127})", re.I)
REQ_ERR_RX = re.compile(r"\b(error|err|failed|failure|fatal|critical|exception|traceback|panic|unhandled|timed out|timeout|refused|unable)\b"
                        r"|\b(status(?:code)?|http|code)[\"']?\s*[:=/ ]\s*5\d\d\b", re.I)
REQ_WARN_RX = re.compile(r"\b(warn|warning)\b|\b(status(?:code)?|http|code)[\"']?\s*[:=/ ]\s*4\d\d\b", re.I)
REQ_MAX_ROWS, REQ_MAX_CT, REQ_BUDGET = 500, 15, 25.0


def _fmt_ts(ts):
    return datetime.datetime.fromtimestamp(ts).strftime("%Y-%m-%d %H:%M:%S") if ts else ""


def req_group(entries):
    """entries: (dòng, service, epoch|None). Gom theo (loại, id, service): số dòng, dòng lỗi (5xx / error…), dòng cảnh báo
    (warn / 4xx), lần cuối, dòng mẫu (dòng lỗi gần nhất, không có thì dòng gần nhất). Sắp: nhiều lỗi trước."""
    agg = {}
    for line, svc, ts in entries:
        ids = {(m.group(1).lower(), m.group(2)) for m in REQ_ID_RX.finditer(line)}
        if not ids:
            continue
        lv = 2 if REQ_ERR_RX.search(line) else 1 if REQ_WARN_RX.search(line) else 0
        for kind, rid in ids:
            a = agg.setdefault((kind, rid, svc), {"kind": kind, "id": rid, "svc": svc, "n": 0, "err": 0, "warn": 0, "last": "", "sample": ""})
            a["n"] += 1
            a["err"] += lv == 2
            a["warn"] += lv == 1
            if ts:
                a["last"] = max(a["last"], _fmt_ts(ts))
            if lv == 2 or a["err"] == 0:
                a["sample"] = mask_line(line.strip())[:200]
    return sorted(agg.values(), key=lambda a: (-a["err"], -a["n"]))


def reqscan_collect():
    """Quét log toàn máy (journal 1 giờ gần nhất, tối đa 4000 dòng; docker/podman: container đang chạy, tối đa
    REQ_MAX_CT, 1 giờ gần nhất) tìm correlationId / traceId. Chỉ đọc. Trả {"t":"reqscan","rows":[…],"scanned":n,"total":n,"err":…}."""
    t0 = time.monotonic()
    entries, errs = [], []
    r = run(["journalctl", "--no-pager", "-q", "-o", "json", "--since=-1h", "-n", "4000"], 25)
    if r.returncode == 0:
        for raw in r.stdout.splitlines():
            try:
                j = json.loads(raw)
            except ValueError:
                continue
            if not isinstance(j, dict) or not isinstance(j.get("MESSAGE"), str) or not j["MESSAGE"]:
                continue
            try:
                ts = int(j.get("__REALTIME_TIMESTAMP", "0")) / 1e6
            except (TypeError, ValueError):
                ts = None
            entries.append((j["MESSAGE"], str(j.get("_SYSTEMD_UNIT") or j.get("SYSLOG_IDENTIFIER") or "?"), ts or None))
    else:
        errs.append("journal: " + (clean(r.stderr + "\n" + r.stdout) or "lỗi journalctl"))
    rt = next((x for x in ("docker", "podman") if which(x)), "")
    if rt:
        r, _ = dsp(rt, [rt, "ps", "--format", "{{.Names}}"], 10)
        names = [n for n in r.stdout.split() if CONT.match(n)][:REQ_MAX_CT] if r.returncode == 0 else []
        for name in names:
            if time.monotonic() - t0 > REQ_BUDGET:
                errs.append("hết thời gian quét: bỏ qua một số container")
                break
            r, _ = dsp(rt, [rt, "logs", "--timestamps", "--since", "1h", "--tail", "400", "--", name], 15)
            if r.returncode != 0:
                continue
            lines, _, _ = _dlog_parse(r.stdout, r.stderr, 400)
            entries.extend((l, name, _rfc3339(l)) for l in lines)
    rows = req_group(entries)
    return {"t": "reqscan", "rows": rows[:REQ_MAX_ROWS], "scanned": len(entries), "total": len(rows), "err": "; ".join(errs)}


def updates_collect():
    """Số gói có bản cập nhật (chỉ đọc danh sách, không cài gì). None = lỗi (thử lại sau ~5 phút).
    apt list --upgradable; dnf check-update (exit 100 = có cập nhật; bỏ phần 'Obsoleting'); checkupdates (exit 2 = không có);
    pacman -Qu khi không có checkupdates hoặc checkupdates lỗi (exit ngoài 0/2): DB local có thể cũ (mgr "pacman-local");
    exit 1 + stdout rỗng + stderr rỗng = không có gói.
    Không có trình quản lý gói nào: mgr "" và err "unsupported" (UI ẩn)."""
    ts = time.time()
    if which("apt"):
        r = sp(["apt", "list", "--upgradable"], 120)
        if r.returncode != 0:
            return None
        names, mgr = [l.split("/")[0].strip() for l in r.stdout.splitlines() if "[upgradable" in l], "apt"
    elif which("dnf"):
        r = sp(["dnf", "-q", "check-update"], 180)
        if r.returncode not in (0, 100):
            return None
        names = []
        for l in r.stdout.splitlines():
            if l.startswith("Obsoleting"):
                break
            t = l.split()
            if len(t) == 3 and re.match(r"^[A-Za-z0-9+_.~\-]+\.[A-Za-z0-9_]+\Z", t[0]):
                names.append(t[0].rsplit(".", 1)[0])
        mgr = "dnf"
    elif which("checkupdates") or which("pacman"):
        r = sp(["checkupdates"], 180) if which("checkupdates") else None
        if r is not None and r.returncode in (0, 2):
            names, mgr = [l.split()[0] for l in r.stdout.splitlines() if l.strip()], "pacman"
        elif not which("pacman"):
            return None
        else:   # không có checkupdates, hoặc nó lỗi (vd sync DB lỗi): pacman -Qu trên DB local
            r = sp(["pacman", "-Qu"], 60)
            if r.returncode == 1 and not r.stdout.strip() and not r.stderr.strip():
                names = []
            elif r.returncode != 0:
                return None
            else:
                names = [l.split()[0] for l in r.stdout.splitlines() if l.strip()]
            mgr = "pacman-local"
    else:
        return {"updates": {"count": 0, "list": [], "mgr": "", "ts": ts, "err": "unsupported"}}
    names = list(dict.fromkeys(names))
    return {"updates": {"count": len(names), "list": names[:50], "mgr": mgr, "ts": ts, "err": ""}}


def _nginx_texts():
    """Nội dung các file cấu hình nginx theo include (tối đa 3 mức, glob được). File không đọc được → chuỗi rỗng."""
    out, todo, seen = [], [("/etc/nginx/nginx.conf", 0)], set()
    while todo and len(out) < 200:
        pat, dep = todo.pop(0)
        paths = sorted(glob.glob(pat)) if any(ch in pat for ch in "*?[") else [pat]
        for p in paths:
            if p in seen or not os.path.isfile(p):
                continue
            seen.add(p)
            txt = re.sub(r"#[^\n]*", "", read(p)) if can_read(p) else ""
            out.append((p, txt))
            if dep < 3:
                for inc in re.findall(r"\binclude\s+([^;\s]+)\s*;", txt):
                    todo.append((inc if inc.startswith("/") else os.path.join("/etc/nginx", inc), dep + 1))
    return out


def certs_collect():
    """Hạn chứng chỉ SSL của nginx (ssl_certificate theo include). Không đọc được → {path, err:"perm"} (không dùng helper). Tối đa 50."""
    if not which("openssl"):
        return {"certs": []}
    paths = []
    for _, txt in _nginx_texts():
        for p in re.findall(r"ssl_certificate\s+[\"']?([^\"';\s]+)[\"']?\s*;", txt):
            if p.startswith("/") and p not in paths:
                paths.append(p)
    now, out = time.time(), []
    for p in paths[:50]:
        item = {"path": p}
        if not can_read(p) or not os.path.isfile(p):
            item["err"] = "perm"
        else:
            m = re.search(r"notAfter=(.+)", sp([which("openssl"), "x509", "-enddate", "-noout", "-in", p], 10).stdout)
            exp = None
            if m:
                try:
                    exp = datetime.datetime.strptime(re.sub(r"\s+", " ", m.group(1)).strip(), "%b %d %H:%M:%S %Y %Z") \
                        .replace(tzinfo=datetime.timezone.utc).timestamp()
                except ValueError:
                    exp = None
            if exp is None:
                item["err"] = "parse"
            else:
                item.update(not_after=int(exp), days_left=int((exp - now) // 86400))
        out.append(item)
    return {"certs": out}


def _sec(v):
    """systemd đưa thời điểm dạng micro-giây epoch: đổi sang giây (None nếu không có)."""
    return int(v) // 1000000 if isinstance(v, (int, float)) and v > 0 else None


def timers_collect():
    """Lịch systemd timer (JSON nếu systemctl hỗ trợ, không thì text), crontab của user, file trong /etc/cron.d."""
    out = {"t": "timers", "systemd": [], "systemd_text": [], "cron": [], "crond": [], "user": safe_user()}
    sc = which("systemctl")
    if sc:
        r = sp([sc, "list-timers", "--all", "--no-pager", "--output=json"], 15)
        data = None
        if r.returncode == 0:
            try:
                data = json.loads(r.stdout)
            except ValueError:
                data = None
        if isinstance(data, list):
            for j in data:
                if isinstance(j, dict):
                    out["systemd"].append({"unit": j.get("unit", ""), "activates": j.get("activates", ""),
                                           "next": _sec(j.get("next")), "last": _sec(j.get("last"))})
        else:
            r2 = sp([sc, "list-timers", "--all", "--no-pager", "--no-legend"], 15)
            out["systemd_text"] = [l for l in r2.stdout.splitlines() if l.strip()][:100]
    cr = which("crontab")
    if cr:
        r = sp([cr, "-l"], 10)
        out["cron"] = [l for l in r.stdout.splitlines() if l.strip() and not l.lstrip().startswith("#")][:200]
    try:
        out["crond"] = sorted(os.listdir("/etc/cron.d"))[:100]
    except OSError:
        pass
    return out


HL = deque(maxlen=1440)   # lịch sử 24 h: mỗi điểm là trung bình một phút, chỉ trong RAM
HL_LOCK = threading.Lock()
READ_SEM = threading.BoundedSemaphore(3)   # slot lệnh đọc
ACT_SEM = threading.BoundedSemaphore(2)    # slot lệnh thao tác
RUNNING = set()        # dòng lệnh đọc đang chạy (trùng hệt thì bỏ)
RUN_LOCK = threading.Lock()
BG = {}


def is_action(a):
    if not a:
        return False
    if a[0] in ("svc", "dock", "kill", "drm", "dcomp"):
        return True
    if a[0] == "ufw" and len(a) >= 2 and a[1] in ("rule", "delete", "enable", "disable", "reload"):
        return True
    if a[0] == "f2b" and len(a) >= 2 and a[1] in ("ban", "unban", "reload", "allowip"):
        return True
    return a[0] == "nginx" and len(a) == 2 and a[1] == "reload"


def dispatch(line):
    a = line.split()
    cur = a[-1]
    act = is_action(a)
    sem = ACT_SEM if act else READ_SEM
    with RUN_LOCK:
        if not act and line in RUNNING:
            return
    if not sem.acquire(blocking=False):
        if act:
            result(False, "Quá nhiều thao tác đang chạy, thử lại sau vài giây", cur)
        return
    with RUN_LOCK:
        RUNNING.add(line)

    def done():
        with RUN_LOCK:
            RUNNING.discard(line)
        sem.release()

    def work():
        try:
            command(line)
        except Exception as e:
            result(False, str(e) or "lỗi không rõ", cur)
        finally:
            done()
        if a[0] in ("svc", "dock", "kill", "drm", "dcomp"):
            time.sleep(0.3)   # chờ tác động của thao tác, rồi làm mới services/docker (đánh thức vòng lặp khi có số liệu)
            for k in (("services", "docker") if a[0] in ("svc", "dock", "kill") else ("docker", "dstats")):
                if k in BG:
                    BG[k].kick()

    try:
        threading.Thread(target=work, daemon=True).start()
    except RuntimeError:
        done()
        result(False, "không tạo được thread", cur)


def _avg(xs):
    return sum(xs) / len(xs) if xs else 0.0


def probe():
    global BG
    _HOK[:] = [time.time(), True if ROOT else _probe_helper()]
    hi, hi_err = helper_install_info(safe_user(), ROOT)
    tools = {"ufw": which("ufw"), "fail2ban": which("fail2ban-client"), "nginx": which("nginx"), "systemctl": which("systemctl")}
    emit({"t": "hello", "host": os.uname().nodename, "os": osname(), "kernel": os.uname().release,
          "cores": os.cpu_count() or 1, "root": ROOT, "runtimes": [r for r in RUNTIMES if shutil.which(r)],
          "user": safe_user(), "tools": tools,
          "helper_ok": helper_ok(), "helper_install": hi, "helper_install_err": hi_err, "helper_target": "local",
          "sudo_snippet": sudo_snippet_info(safe_user(), ROOT, tools), "sudo_snippet_ro": sudo_snippet_info(safe_user(), ROOT, tools, False)})
    if not ROOT:
        threading.Thread(target=_helper_watch, daemon=True).start()
    WAKE[0], WAKE[1] = os.pipe()
    os.set_blocking(WAKE[1], False)
    ev_start()
    BG = {
        "services": Bg(lambda: {"services": services()}, 4, force=15),
        "docker": Bg(lambda: {"docker": containers()}, 4, force=15),
        "procs": Bg(lambda: {"procs": procs()}, 2, always=True),
        "disks": Bg(lambda: {"disks": disks()}, 5, always=True),
        "dstats": Bg(dstats_collect, 15),
        "updates": Bg(updates_collect, 1800, delay=60, retry=300),
        "certs": Bg(certs_collect, 3600),
        "hw": Bg(hw_collect, 5),
    }
    interval = 2.0
    prev, pnet, pt, pio = cpu_times(), net_bytes(), time.time(), disk_io()
    hist = {"cpu": [], "mem": [], "rx": [], "tx": [], "dr": [], "dw": []}
    sent, sent_at = {}, {}
    first, acc, bucket = True, [], None
    bbuf, skipping, end = b"", False, 0.0
    while True:
        t0 = time.time()
        cur, net, io = cpu_times(), net_bytes(), disk_io()
        dt = max(0.1, t0 - pt)

        def pct(k):
            tt, ii = cur[k][0] - prev[k][0], cur[k][1] - prev[k][1]
            return round(100 * (1 - ii / tt), 1) if tt > 0 else 0.0
        cores = [pct(k) for k in sorted((k for k in cur if k != "cpu"), key=lambda s: int(s[3:]))]
        cpu = pct("cpu")
        m = meminfo()
        mt, ma = m.get("MemTotal", 1), m.get("MemAvailable", 0)
        memp = round(100 * (mt - ma) / mt, 1)
        rx, tx = (net[0] - pnet[0]) / dt, (net[1] - pnet[1]) / dt
        dr, dw = max(0, io[0] - pio[0]) / dt, max(0, io[1] - pio[1]) / dt
        for k, v in (("cpu", cpu), ("mem", memp), ("rx", rx), ("tx", tx), ("dr", dr), ("dw", dw)):
            hist[k] = (hist[k] + [v])[-60:]
        up = float(read("/proc/uptime").split()[0] or 0)
        la = read("/proc/loadavg").split()[:3]
        load1 = float(la[0]) if la else 0.0
        st = {"t": "stat", "ts": round(t0, 3), "cpu": cpu, "cores": cores,
              "mem": {"total": mt, "used": mt - ma, "swapTotal": m.get("SwapTotal", 0),
                      "swapUsed": m.get("SwapTotal", 0) - m.get("SwapFree", 0), "cached": m.get("Cached", 0) + m.get("Buffers", 0)},
              "rx": rx, "tx": tx, "dr": dr, "dw": dw, "load": la, "uptime": up, "hist": hist}
        for name, b in BG.items():
            val, dig = b.get()
            if val is None:
                continue
            if b.always or dig != sent.get(name) or (b.force and t0 - sent_at.get(name, 0) >= b.force):
                st.update(val)
                sent[name], sent_at[name] = dig, t0
        if not first:   # bỏ mẫu đầu (dt ≈ 0)
            if bucket is None:
                bucket = t0
            acc.append((cpu, memp, rx, tx, load1))
            if t0 - bucket >= 60:
                pt_ = {"ts": int(bucket), "cpu": round(_avg([x[0] for x in acc]), 1), "mem": round(_avg([x[1] for x in acc]), 1),
                       "rx": round(_avg([x[2] for x in acc])), "tx": round(_avg([x[3] for x in acc])),
                       "load": round(_avg([x[4] for x in acc]), 2)}
                with HL_LOCK:
                    HL.append(pt_)
                st["hist_long_add"] = pt_
                acc, bucket = [], t0
        first = False
        emit(st)
        ev_flush()
        prev, pnet, pio, pt = cur, net, io, t0
        end = t0 + interval
        while True:
            left = end - time.time()
            if left <= 0:
                break
            try:
                ready = select.select([0, WAKE[0]], [], [], left)[0]
            except (OSError, ValueError):
                return
            if WAKE[0] in ready:   # có số liệu mới sau thao tác: emit ngay
                try:
                    os.read(WAKE[0], 4096)
                except OSError:
                    pass
                break
            if 0 not in ready:
                continue
            try:
                d = os.read(0, 65536)
            except OSError:
                return
            if not d:
                return
            if skipping:   # đang bỏ một dòng quá dài: bỏ tới '\n'
                k = d.find(b"\n")
                if k < 0:
                    continue
                d, skipping = d[k + 1:], False
            bbuf += d
            while b"\n" in bbuf:
                raw, bbuf = bbuf.split(b"\n", 1)
                line = raw.decode("utf-8", "replace").strip()
                if not line:
                    continue
                if len(line) > 4096:
                    result(False, "lệnh quá dài", "")
                elif line.startswith("interval "):
                    try:
                        interval = min(30.0, max(1.0, float(line.split()[1])))
                    except (ValueError, IndexError):
                        pass
                elif line == "histlong":
                    with HL_LOCK:
                        pts = list(HL)
                    emit({"t": "histlong", "points": pts})
                else:
                    dispatch(line)
            if len(bbuf) > (1 << 20):   # dòng > 1 MiB: bỏ cho tới '\n' kế tiếp, không parse
                bbuf, skipping = b"", True


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "probe" or len(sys.argv) < 2 or sys.argv[1] == "local":
        probe()
    else:
        launch_remote()
