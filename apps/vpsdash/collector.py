#!/usr/bin/env python3
"""VPS Dashboard collector.
  collector.py [local|user@host] [port] [identity]
Chạy local, hoặc qua SSH (không cần cài gì trên VPS, chỉ cần python3): tự gửi chính file này sang VPS.
Mỗi giây ghi 1 dòng JSON ra stdout. Lệnh ở stdin:
  interval <s> | svc <start|stop|restart|enable|disable> <unit> | logs <unit>
  dock <start|stop|restart> <runtime> <container> | dlogs <runtime> <container> | kill <pid>
  runtime: docker | podman | kiri | nerdctl
  sec <ports|ufw|f2b|nginx>                      → dòng {"t":"sec","scope":…} (chi tiết bảo mật / web)
  ufw rule <allow|deny> <port[:port][/tcp|udp]|any> <ip|cidr|any> | ufw delete <n> | ufw enable|disable|reload
  f2b ban|unban <jail> <ip> | f2b reload | nginx test|reload
  cfg <unit>            → {"t":"cfg",…}: unit file (systemctl cat), thuộc tính, danh sách file cấu hình liên quan
  cfgread <unit> <n>    → {"t":"cfgfile",…}: nội dung file thứ n trong danh sách của cfg (chỉ file đã liệt kê)
  dcfg <runtime> <container> | dcfgread <runtime> <container> <n>   → như cfg/cfgread nhưng cho container (inspect)
  rv <id rN> unit <unit> <dòng> | prop <unit> Environment | file <key> <n> <dòng> | env|label <rt> <ct> <KEY> | json <rt> <ct> <dòng>
                        → {"t":"reveal","key":id,"value":…}: giá trị gốc của chỗ đã bị che (chỉ trả khi đúng là chỗ bị che)
"""
import base64, glob, getpass, ipaddress, json, os, re, select, shutil, subprocess, sys, time

UNIT = re.compile(r"^[A-Za-z0-9@:._\\-]{1,120}$")
CONT = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.\\-]{0,127}$")


def launch_remote():
    target = sys.argv[1]
    port = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] else "22"
    ident = sys.argv[3] if len(sys.argv) > 3 else ""
    if target.startswith("-") or not re.match(r"^[A-Za-z0-9_.@:\\-]+$", target):
        sys.exit("host không hợp lệ")
    src = base64.b64encode(open(__file__, "rb").read()).decode()
    code = "import base64,sys;sys.argv=['c','probe'];exec(compile(base64.b64decode('%s'),'c','exec'))" % src
    cmd = ["ssh", "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8",
           "-o", "ServerAliveInterval=10", "-o", "StrictHostKeyChecking=accept-new", "-p", port]
    if ident:
        cmd += ["-i", os.path.expanduser(ident)]
    cmd += ["--", target, "python3 -c \"%s\"" % code]
    os.execvp("ssh", cmd)


def read(p):
    try:
        with open(p) as f:
            return f.read()
    except OSError:
        return ""


def sh(args, t=8):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=t).stdout
    except Exception:
        return ""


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
        if len(p) > 9 and re.match(r"^(sd[a-z]+|vd[a-z]+|xvd[a-z]+|hd[a-z]+|nvme\d+n\d+|mmcblk\d+)$", p[2]):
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


def containers():
    """Container của mọi runtime có mặt trên máy; None nếu không có runtime nào."""
    found = [r for r in RUNTIMES if shutil.which(r)]
    if not found:
        return None
    out = []
    for rt in found:
        for l in sh([rt, "ps", "-a", "--format", "{{json .}}"], 10).splitlines():
            try:
                j = json.loads(l)
            except ValueError:
                continue
            out.append({"rt": rt, "id": j.get("ID", ""), "name": j.get("Names", ""), "image": j.get("Image", ""),
                        "state": j.get("State", ""), "status": j.get("Status", "")})
    return out


def osname():
    for l in read("/etc/os-release").splitlines():
        if l.startswith("PRETTY_NAME="):
            return l.split("=", 1)[1].strip('"')
    return "Linux"


def emit(o):
    sys.stdout.write(json.dumps(o, separators=(",", ":")) + "\n")
    sys.stdout.flush()


CUR = ""   # đối tượng (unit / container / pid) của lệnh đang chạy: để giao diện tắt trạng thái chờ


def result(ok, msg):
    emit({"t": "result", "ok": ok, "msg": msg, "id": CUR})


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
        if not port.isdigit():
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
        m = re.search(r'\("([^"]+)",pid=(\d+)', p[6] if len(p) > 6 else "")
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
    r = run([ufw, "status", "verbose"], 10)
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
    for l in run([ufw, "status", "numbered"], 10).stdout.splitlines():
        m = re.match(r"^\[\s*(\d+)\]\s+(.+?)\s{2,}(ALLOW|DENY|REJECT|LIMIT)(?:\s+(IN|OUT|FWD))?\s+(.+?)\s*$", l)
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
            m = re.match(r"^ignoreip\s*[=:]\s*(.*)$", body)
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
                r = run([cl, "get", j, "ignoreip"], 10)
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


def sec_f2b():
    cl = which("fail2ban-client")
    d = {"installed": bool(cl)}
    if not cl:
        return d
    d["unit"] = sh(["systemctl", "is-active", "fail2ban"]).strip()
    r = run([cl, "status"], 10)
    if r.noperm or r.returncode != 0:
        d["perm"] = False
        d["err"] = (r.stderr or r.stdout).strip()[:200]
        d["allowed"] = f2b_allowed(None, [])
        return d
    d["perm"] = True
    m = re.search(r"Jail list:\s*(.*)", r.stdout)
    jails = []
    for name in [j.strip() for j in (m.group(1).split(",") if m else []) if j.strip()]:
        s = run([cl, "status", name], 10).stdout
        def num(k):
            mm = re.search(k + r":\s*(\d+)", s)
            return int(mm.group(1)) if mm else 0
        ips = re.search(r"Banned IP list:\s*(.*)", s)
        files = re.search(r"File list:\s*(.*)", s)
        jails.append({"name": name, "curFailed": num("Currently failed"), "totFailed": num("Total failed"),
                      "curBanned": num("Currently banned"), "totBanned": num("Total banned"),
                      "ips": ips.group(1).split() if ips else [], "file": files.group(1).strip() if files else ""})
    d["jails"] = jails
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
    v = subprocess.run([ng, "-v"], capture_output=True, text=True)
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
    num, proto = None, None
    if port != "any":
        m = re.match(r"^(\d{1,5})(?::(\d{1,5}))?(?:/(tcp|udp))?$", port)
        if not m or int(m.group(1)) > 65535 or (m.group(2) and int(m.group(2)) > 65535):
            return False, "cổng không hợp lệ (vd 80, 443/tcp, 8000:8100/tcp)"
        if m.group(2) and not m.group(3):
            return False, "dải cổng phải kèm /tcp hoặc /udp"
        num = m.group(1) + (":" + m.group(2) if m.group(2) else "")
        proto = m.group(3)
    net = None
    if frm != "any":
        try:
            net = ipaddress.ip_network(frm, strict=False)
        except ValueError:
            return False, "IP không hợp lệ"
    cip, sport = ssh_peer()
    if act == "deny":   # không tự cắt phiên SSH đang dùng
        if net is not None and cip and ipaddress.ip_address(cip) in net:
            return False, "Từ chối: IP này là máy bạn đang dùng để SSH, chặn sẽ mất kết nối"
        if num == sport and net is None and proto in (None, "tcp"):
            return False, "Từ chối: cổng %s là cổng SSH của phiên hiện tại" % sport
    if net is None:
        args = [ufw, act, port]
    else:
        args = [ufw, act, "from", str(net)]
        if num:
            args += ["to", "any", "port", num] + (["proto", proto] if proto else [])
    r = run(args, 30)
    return r.returncode == 0, (r.stdout + r.stderr).strip().split("\n")[0]


def run(args, t=60):
    """Chạy lệnh, KHÔNG sudo trước (user trong nhóm docker/adm/systemd-journal vẫn chạy được); lỗi quyền thì thử sudo -n."""
    r = subprocess.run(args, capture_output=True, text=True, timeout=t)
    r.noperm = False
    if r.returncode != 0 and SUDO and re.search(r"ermission|denied|not allowed|Access|authori|insufficient|Interactive|Could not find server|\broot\b", r.stderr + r.stdout, re.I):
        r2 = subprocess.run(SUDO + args, capture_output=True, text=True, timeout=t)
        r2.noperm = False
        if r2.returncode == 0 or not re.search(r"password is required|not allowed|a terminal is required", r2.stderr):
            return r2
        r.noperm = True
        r.stderr = "Cần quyền: sudo hỏi mật khẩu. Cấp sudo NOPASSWD cho lệnh này hoặc thêm user vào nhóm (docker / systemd-journal)."
    return r


# ---- cấu hình của service ---------------------------------------------------------------------------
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


def can_read(p):
    """File đọc được mà KHÔNG cần root: user đọc được, và nếu collector đang chạy bằng root thì file phải world-readable."""
    try:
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
    cat = mask_text(subprocess.run([sc, "cat", "--no-pager", unit], capture_output=True, text=True, timeout=10).stdout)
    keys = [k for _, ks in CFG_PROPS for k in ks]
    raw = subprocess.run([sc, "show", "--no-pager", unit] + [x for k in keys for x in ("-p", k)], capture_output=True, text=True, timeout=10).stdout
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
            elif k in ("MemoryCurrent", "MemoryMax") and v.isdigit():
                v = "∞" if int(v) >= 2**63 else _human(v)
            elif k == "CPUUsageNSec" and v.isdigit():
                v = "%.2f s" % (int(v) / 1e9)
            elif k in ("TasksMax", "LimitNOFILE") and v.isdigit() and int(v) >= 2**62:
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
    key = rt + ":" + name
    for p in (lab.get("com.docker.compose.project.config_files") or "").split(","):
        p = p.strip()
        if p and not p.startswith("/") and lab.get("com.docker.compose.project.working_dir"):
            p = os.path.join(lab["com.docker.compose.project.working_dir"], p)
        if p and os.path.isfile(p) and p not in [f["path"] for f in files]:
            files.append({"path": p, "kind": "compose", "readable": can_read(p)})
    CFG_FILES[key] = [f["path"] for f in files]
    return {"kind": "ct", "rt": rt, "tabs": {k: v for k, v in tabs.items() if v}, "json": json.dumps(j, indent=2, ensure_ascii=False), "files": files}


def reveal(kind, args):
    """Trả lại giá trị GỐC của một dòng/trường đã bị che. Chỉ hoạt động với đúng những chỗ đã bị che; không phải đường đọc file tùy ý."""
    try:
        if kind == "unit" and len(args) == 2 and UNIT.match(args[0]) and args[1].isdigit() and which("systemctl"):
            lines = subprocess.run([which("systemctl"), "cat", "--no-pager", args[0]], capture_output=True, text=True, timeout=10).stdout.splitlines()
            raw = lines[int(args[1]) - 1]
            return raw if mask_line(raw) != raw else None
        if kind == "prop" and len(args) == 2 and UNIT.match(args[0]) and args[1] == "Environment" and which("systemctl"):
            out = subprocess.run([which("systemctl"), "show", "--no-pager", args[0], "-p", "Environment"], capture_output=True, text=True, timeout=10).stdout
            raw = out.strip().partition("=")[2]
            return raw if mask_line("Environment=" + raw) != "Environment=" + raw else None
        if kind == "file" and len(args) == 3 and UNIT.match(args[0]) and args[1].isdigit() and args[2].isdigit():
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
    lines = [re.sub(r"^\d{4}-\d\d-\d\d [\d:,]+\s+\S+\s+\[\d+\]:\s*", "", l).strip() for l in msg.strip().splitlines() if l.strip()]
    err = [l for l in lines if "ERROR" in l or "error" in l.lower()]
    return (err or lines or [""])[-1].replace("ERROR", "").strip()


def f2b_run(args, t=30):
    """fail2ban-client: server có thể bận (đang reload) hoặc chưa sẵn sàng → thử lại 1 lần sau 1,5 s."""
    r = run(args, t)
    if r.returncode != 0 and "Could not find server" in (r.stderr + r.stdout):
        time.sleep(1.5)
        r = run(args, t)
        if r.returncode != 0 and "Could not find server" in (r.stderr + r.stdout):
            r.stderr = "fail2ban-client không kết nối được tới server fail2ban (đang khởi động lại / reload?). Thử lại sau vài giây."
    return r


def command(line):
    global CUR
    a = line.strip().split()
    if not a:
        return
    CUR = a[-1]
    if a[0] == "svc" and len(a) == 3 and a[1] in ("start", "stop", "restart", "enable", "disable") and UNIT.match(a[2]):
        r = subprocess.run(SUDO + ["systemctl", a[1], a[2]], capture_output=True, text=True, timeout=60)
        msg = (r.stderr or r.stdout).strip()
        if r.returncode != 0 and "password is required" in msg:
            msg = "sudo cần mật khẩu: cấu hình NOPASSWD cho systemctl (visudo) để điều khiển service từ app."
        result(r.returncode == 0, msg or "%s %s" % (a[1], a[2]))
    elif a[0] == "logs" and len(a) == 2 and UNIT.match(a[1]):
        r = run(["journalctl", "-u", a[1], "-n", "150", "--no-pager", "-q", "-o", "short"], 15)
        txt = r.stdout.strip() or ("(không đọc được log) " + r.stderr.strip() + "\nThêm user vào nhóm: sudo usermod -aG systemd-journal $USER (đăng nhập lại)")
        emit({"t": "logs", "id": a[1], "text": txt})
    elif a[0] == "dock" and len(a) == 4 and a[1] in ("start", "stop", "restart") and a[2] in RUNTIMES and CONT.match(a[3]):
        r = run([a[2], a[1], a[3]])
        result(r.returncode == 0, (r.stderr or r.stdout).strip())
    elif a[0] == "dlogs" and len(a) == 3 and a[1] in RUNTIMES and CONT.match(a[2]):
        r = run([a[1], "logs", "--tail", "150", a[2]], 15)
        emit({"t": "logs", "id": a[2], "text": r.stdout + r.stderr})
    elif a[0] == "sec" and len(a) == 2 and a[1] in ("ports", "ufw", "f2b", "nginx"):
        d = {"ports": sec_ports, "ufw": sec_ufw, "f2b": sec_f2b, "nginx": sec_nginx}[a[1]]()
        d.update({"t": "sec", "scope": a[1], "at": time.time()})
        emit(d)
    elif a[0] == "ufw" and len(a) == 5 and a[1] == "rule":
        ok, msg = ufw_rule(a[2], a[3], a[4])
        result(ok, msg or "ufw " + " ".join(a[2:]))
    elif a[0] == "ufw" and len(a) == 3 and a[1] == "delete" and a[2].isdigit() and which("ufw"):
        r = run([which("ufw"), "--force", "delete", a[2]], 30)
        result(r.returncode == 0, ((r.stderr or r.stdout).strip().split("\n") or [""])[-1] or "ufw delete " + a[2])
    elif a[0] == "ufw" and len(a) == 2 and a[1] in ("enable", "disable", "reload") and which("ufw"):
        args = [which("ufw")] + (["--force", "enable"] if a[1] == "enable" else [a[1]])
        r = run(args, 30)
        result(r.returncode == 0, ((r.stderr or r.stdout).strip().split("\n") or [""])[0] or "ufw " + a[1])
    elif a[0] == "f2b" and len(a) == 4 and a[1] in ("ban", "unban") and re.match(r"^[A-Za-z0-9_.-]{1,64}$", a[2]) and _ipcheck(a[3]) and which("fail2ban-client"):
        ip = _ipcheck(a[3])
        if a[1] == "ban" and ip == ssh_peer()[0]:
            result(False, "Từ chối: đây là IP máy bạn đang dùng để SSH")
        else:
            r = f2b_run([which("fail2ban-client"), "set", a[2], "banip" if a[1] == "ban" else "unbanip", ip])
            out = r.stdout.strip()
            if r.returncode == 0 and a[1] == "unban":
                msg = ("Đã gỡ chặn %s khỏi %s" if out == "1" else "%s không đang bị chặn trong %s") % (ip, a[2])
            elif r.returncode == 0:
                msg = "Đã chặn %s trong %s" % (ip, a[2])
            else:
                msg = clean(r.stderr + "\n" + r.stdout) or "lỗi không rõ (exit %d)" % r.returncode
            result(r.returncode == 0, msg)
    elif a[0] == "f2b" and len(a) == 2 and a[1] == "reload" and which("fail2ban-client"):
        r = f2b_run([which("fail2ban-client"), "reload"])
        result(r.returncode == 0, "Đã nạp lại fail2ban" if r.returncode == 0 else (clean(r.stderr + "\n" + r.stdout) or "reload lỗi (exit %d)" % r.returncode))
    elif a[0] == "nginx" and len(a) == 2 and a[1] == "test" and which("nginx"):
        r = run([which("nginx"), "-t"], 20)
        emit({"t": "logs", "id": "test", "text": ((r.stdout + r.stderr).strip() or "(không có output)") + ("" if r.returncode == 0 else "\n\n[exit %d]" % r.returncode)})
    elif a[0] == "nginx" and len(a) == 2 and a[1] == "reload" and which("nginx") and which("systemctl"):
        r = run([which("systemctl"), "reload", "nginx"], 30)
        result(r.returncode == 0, ((r.stderr or r.stdout).strip().split("\n") or [""])[-1] or "nginx reloaded")
    elif a[0] == "cfg" and len(a) == 2 and UNIT.match(a[1]):
        d = cfg_collect(a[1])
        d.update({"t": "cfg", "id": a[1]})
        emit(d)
    elif a[0] == "cfgread" and len(a) == 3 and UNIT.match(a[1]) and a[2].isdigit():
        d = cfg_read(a[1], int(a[2]))
        d.update({"t": "cfgfile", "id": a[1], "n": int(a[2])})
        emit(d)
    elif a[0] == "dcfg" and len(a) == 3 and a[1] in RUNTIMES and CONT.match(a[2]) and which(a[1]):
        d = dcfg_collect(a[1], a[2])
        d.update({"t": "cfg", "id": a[2]})
        emit(d)
    elif a[0] == "dcfgread" and len(a) == 4 and a[1] in RUNTIMES and CONT.match(a[2]) and a[3].isdigit():
        d = cfg_read(a[1] + ":" + a[2], int(a[3]))
        d.update({"t": "cfgfile", "id": a[2], "n": int(a[3])})
        emit(d)
    elif a[0] == "rv" and len(a) >= 4 and re.match(r"^r\d+$", a[1]):
        v = reveal(a[2], a[3:])
        emit({"t": "reveal", "key": a[1], "value": v, "err": "" if v is not None else "Không có giá trị bí mật ở vị trí này (hoặc file bị chặn)"})
    elif a[0] == "kill" and len(a) == 2 and a[1].isdigit() and int(a[1]) > 1:
        r = subprocess.run(SUDO + ["kill", "-TERM", a[1]], capture_output=True, text=True)
        result(r.returncode == 0, (r.stderr or "").strip() or "kill " + a[1])


def probe():
    interval, tick = 2.0, 0
    prev, pnet, pt = cpu_times(), net_bytes(), time.time()
    pio = disk_io()
    hist = {"cpu": [], "mem": [], "rx": [], "tx": [], "dr": [], "dw": []}
    svc, dock, buf = [], None, ""
    emit({"t": "hello", "host": os.uname().nodename, "os": osname(), "kernel": os.uname().release,
          "cores": os.cpu_count() or 1, "root": ROOT, "runtimes": [r for r in RUNTIMES if shutil.which(r)],
          "user": getpass.getuser(), "tools": {"ufw": which("ufw"), "fail2ban": which("fail2ban-client"), "nginx": which("nginx"), "systemctl": which("systemctl")}})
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
        rx, tx = (net[0] - pnet[0]) / dt, (net[1] - pnet[1]) / dt
        dr, dw = max(0, io[0] - pio[0]) / dt, max(0, io[1] - pio[1]) / dt
        for k, v in (("cpu", cpu), ("mem", round(100 * (mt - ma) / mt, 1)), ("rx", rx), ("tx", tx), ("dr", dr), ("dw", dw)):
            hist[k] = (hist[k] + [v])[-60:]
        if tick % 3 == 0:
            svc, dock = services(), containers()
        up = float(read("/proc/uptime").split()[0] or 0)
        la = read("/proc/loadavg").split()[:3]
        emit({"t": "stat", "cpu": cpu, "cores": cores, "mem": {"total": mt, "used": mt - ma, "swapTotal": m.get("SwapTotal", 0),
              "swapUsed": m.get("SwapTotal", 0) - m.get("SwapFree", 0), "cached": m.get("Cached", 0) + m.get("Buffers", 0)},
              "disks": disks(), "rx": rx, "tx": tx, "dr": dr, "dw": dw,
              "load": la, "uptime": up, "hist": hist, "procs": procs(), "services": svc, "docker": dock})
        prev, pnet, pio, pt, tick = cur, net, io, t0, tick + 1
        end = t0 + interval
        while True:
            left = end - time.time()
            if left <= 0:
                break
            r, _, _ = select.select([sys.stdin], [], [], left)
            if r:
                d = os.read(sys.stdin.fileno(), 4096).decode(errors="ignore")
                if not d:
                    return
                buf += d
                while "\n" in buf:
                    line, buf = buf.split("\n", 1)
                    if line.startswith("interval "):
                        try:
                            interval = min(30, max(1, float(line.split()[1])))
                        except ValueError:
                            pass
                    else:
                        try:
                            command(line)
                        except Exception as e:
                            result(False, str(e))
                        tick = 0  # nạp lại danh sách service/container ngay sau thao tác
                        end = min(end, time.time() + 0.3)


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "probe" or len(sys.argv) < 2 or sys.argv[1] == "local":
        probe()
    else:
        launch_remote()
