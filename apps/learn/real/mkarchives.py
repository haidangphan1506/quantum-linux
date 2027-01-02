#!/usr/bin/env python3
"""Dựng file nén THẬT cho đầu bài. stdin: JSON [{path, kind: "tar"|"tar.gz"|"zip"|"gz", ents: [{name, dir, mode, text, size}]}]."""
import gzip, io, json, sys, tarfile, time, zipfile

MAX_PAD = 8 * 1024 * 1024
def data(e):
    b = e.get("text", "").encode()
    return b + b"\0" * max(0, min(e.get("size") or 0, MAX_PAD) - len(b))

for a in json.load(sys.stdin):
    if a["kind"] == "gz":
        with gzip.open(a["path"], "wb") as f: f.write(data(a["ents"][0]))
    elif a["kind"] == "zip":
        with zipfile.ZipFile(a["path"], "w", zipfile.ZIP_DEFLATED) as z:
            for e in a["ents"]: z.writestr(e["name"] + ("/" if e["dir"] else ""), b"" if e["dir"] else data(e))
    else:
        with tarfile.open(a["path"], "w:gz" if a["kind"] == "tar.gz" else "w") as t:
            for e in a["ents"]:
                i = tarfile.TarInfo(e["name"]); i.mode = e["mode"]; i.mtime = time.time()
                if e["dir"]: i.type = tarfile.DIRTYPE; t.addfile(i)
                else: b = data(e); i.size = len(b); t.addfile(i, io.BytesIO(b))
