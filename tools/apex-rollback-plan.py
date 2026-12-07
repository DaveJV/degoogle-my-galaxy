#!/usr/bin/env python3
"""Offline APEX rollback planner. Never executes mount/umount or deletes files."""
import argparse
import json
import re
from pathlib import Path

BASE = "/apex/com.google.android.gmssystem"
APK = re.compile(r"/priv-app/PrebuiltGmsCoreVic@[0-9]+(?:/PrebuiltGmsCoreVic[.]apk)?")
DEVICE = re.compile(r"[0-9]+:[0-9]+")
NS = re.compile(r"mnt:\[[0-9]+\]")

def parse_mountinfo(text):
    rows = []
    ids = set()
    for line in text.splitlines():
        fields = line.split()
        if "-" not in fields:
            raise ValueError("Malformed mountinfo")
        sep = fields.index("-")
        if sep < 6 or len(fields) != sep + 4 or not DEVICE.fullmatch(fields[2]):
            raise ValueError("Malformed mountinfo")
        if not fields[0].isdigit() or fields[0] in ids:
            raise ValueError("Duplicate or invalid mount ID")
        ids.add(fields[0])
        rows.append(dict(id=fields[0], device=fields[2], root=fields[3],
                         path=fields[4], options=fields[5].split(","),
                         optional=fields[6:sep], fs=fields[sep+1]))
    if not rows:
        raise ValueError("Empty mountinfo")
    return rows

def plan(journal, snapshots):
    suffix = journal["suffix"]
    version = journal["apex_version"]
    boot = journal["boot_id"]
    if not APK.fullmatch(suffix) or not re.fullmatch(r"[0-9]+", version):
        raise ValueError("Unsupported APEX target")
    if not re.fullmatch(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", boot):
        raise ValueError("Invalid boot identity")
    device, root = journal["source_device"], journal["source_root"]
    if not DEVICE.fullmatch(device) or not root.startswith("/") or root == "/" or any(c.isspace() for c in root):
        raise ValueError("Invalid source identity")
    if any(c in root for c in ("\\", "/../", "/./")) or root.endswith(("/..", "/.")):
        raise ValueError("Ambiguous source identity")
    bases = (BASE, BASE + "@" + version)
    targets = {b + suffix for b in bases}
    seen = set()
    actions = []
    anchor_seen = False
    for snap in snapshots:
        ns, pid = snap["namespace"], snap["pid"]
        if not NS.fullmatch(ns) or type(pid) is not int or pid < 1 or ns in seen:
            raise ValueError("Invalid or duplicate namespace identity")
        seen.add(ns)
        if snap["boot_id"] != boot:
            raise ValueError("Boot identity changed")
        anchor_seen |= pid == 1
        rows = parse_mountinfo(snap["mountinfo"])
        stock = [r for r in rows if r["path"] in bases]
        if len(stock) != 2 or {r["path"] for r in stock} != set(bases):
            raise ValueError("Stock APEX aliases not established")
        if len({r["device"] for r in stock}) != 1 or any(
            r["root"] != "/" or r["fs"] not in ("erofs", "ext4") or
            "ro" not in r["options"] or any(x.startswith("shared:") for x in r["optional"])
            for r in stock):
            raise ValueError("Unexpected stock APEX layout")
        for row in rows:
            path = row["path"]
            if path in targets:
                if (row["device"], row["root"]) != (device, root):
                    raise ValueError("Foreign mount at rollback target")
                if any(x.startswith("shared:") for x in row["optional"]):
                    raise ValueError("Shared rollback target")
                if sum(r["path"] == path for r in rows) != 1:
                    raise ValueError("Stacked rollback target")
                actions.append({"namespace": ns, "pid": pid, "path": path,
                                "expected_device": device, "expected_root": root,
                                "expected_mount_id": row["id"]})
            elif any(path.startswith(b + "/") and
                     (t.startswith(path + "/") or path.startswith(t + "/"))
                     for b, t in ((b, b+suffix) for b in bases)):
                raise ValueError("Ancestor or descendant overlay")
            elif path.startswith(BASE + "@") and not (
                    path == bases[1] or path.startswith(bases[1] + "/")):
                raise ValueError("Unexpected APEX version")
    if not anchor_seen:
        raise ValueError("Missing init namespace")
    actions.sort(key=lambda a: (a["pid"] != 1, a["pid"], a["path"]))
    return {"boot_id": boot, "unmount_candidates": actions,
            "payload_deletion_authorized": False, "execution_authorized": False}

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("journal", type=Path)
    p.add_argument("snapshots", type=Path)
    a = p.parse_args()
    print(json.dumps(plan(json.loads(a.journal.read_text(encoding="utf-8")),
                          json.loads(a.snapshots.read_text(encoding="utf-8"))), indent=2))

if __name__ == "__main__":
    main()
