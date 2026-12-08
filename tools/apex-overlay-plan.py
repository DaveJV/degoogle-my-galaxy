#!/usr/bin/env python3
"""Generate a host-only, narrowly scoped candidate permission XML.

Inputs are a stock XML from the target firmware, a trusted APK's permission
inventory, PRODUCT allow/deny sets and a separately captured APEX allowlist. No Android
commands, mounts, permission grants, or device modifications are performed.
"""
import argparse
import hashlib
import json
import re
import xml.etree.ElementTree as ET
from xml.parsers import expat
from pathlib import Path, PurePosixPath

PACKAGE = "com.google.android.gms"
REVIEWED = frozenset("android.permission." + p for p in (
    "INSTALL_LOCATION_PROVIDER", "NETWORK_SCAN", "WATCH_APPOPS"))
TARGET = re.compile(r"/product/etc/(?:permissions|sysconfig)/[A-Za-z0-9_.-]+\.xml")
APEX_TARGET = "/apex/com.google.android.gmssystem/etc/permissions/privapp_allowlist_com.google.android.gmssystem.xml"
ANDROID = "{http://schemas.android.com/apk/res/android}"

def parse_set(raw):
    raw = raw.strip()
    if not re.fullmatch(r"\{(?:[A-Za-z0-9_.]+(?:,\s*[A-Za-z0-9_.]+)*)?\}", raw):
        raise ValueError("Expected one complete Package Manager permission set")
    return {v.strip() for v in raw[1:-1].split(",") if v.strip()}

def insert_permissions(stock, missing):
    """Use the parser's byte offset; do not reserialize OEM XML."""
    if not missing:
        return stock
    parser = expat.ParserCreate()
    depth = 0
    selected = False
    ends = []
    def start(name, attrs):
        nonlocal depth, selected
        depth += 1
        if depth == 2 and name == "privapp-permissions" and attrs.get("package") == PACKAGE:
            selected = True
    def end(name):
        nonlocal depth, selected
        if depth == 2 and selected:
            ends.append(parser.CurrentByteIndex)
            selected = False
        depth -= 1
    parser.StartElementHandler = start
    parser.EndElementHandler = end
    parser.Parse(stock, True)
    if len(ends) != 1 or not stock[ends[0]:].startswith(b"</privapp-permissions>"):
        raise ValueError("Cannot locate an unambiguous GMS closing tag")
    offset = ends[0]
    line = stock.rfind(b"\n", 0, offset) + 1
    indent = stock[line:offset]
    if indent.strip():
        # A compact XML fixture may place the closing tag inline.
        insertion = b"".join(b'<permission name="' + n.encode("ascii") + b'"/>' for n in sorted(missing))
    else:
        newline = b"\r\n" if b"\r\n" in stock else b"\n"
        offset = line
        insertion = b"".join(indent + b'    <permission name="' + n.encode("ascii") + b'"/>' + newline
                             for n in sorted(missing))
    result = stock[:offset] + insertion + stock[offset:]
    ET.fromstring(result)
    return result

def plan(stock, target, requested, platform, allow, deny, apex_allow, apex_deny):
    if (not TARGET.fullmatch(target) and target != APEX_TARGET) or ".." in PurePosixPath(target).parts:
        raise ValueError("Target must be an existing reviewed configuration XML")
    if allow & deny or apex_allow & apex_deny:
        raise ValueError("Conflicting permission evidence")
    if re.search(br"<!DOCTYPE|<!ENTITY", stock, re.I):
        raise ValueError("Unsupported XML declaration")
    root = ET.fromstring(stock, parser=ET.XMLParser(target=ET.TreeBuilder(insert_comments=True)))
    if root.tag not in ("permissions", "config"):
        raise ValueError("Not an Android permission configuration")
    matches = [x for x in root.findall("privapp-permissions") if x.get("package") == PACKAGE]
    if len(matches) != 1:
        raise ValueError("Exactly one existing GMS permission block required")
    block = matches[0]
    local_allow = {x.get("name") for x in block.findall("permission")}
    local_deny = {x.get("name") for x in block.findall("deny-permission")}
    target_allow, target_deny = (apex_allow, apex_deny) if target == APEX_TARGET else (allow, deny)
    if not local_allow <= target_allow or not local_deny <= target_deny:
        raise ValueError("Stock XML conflicts with effective permission evidence")
    levels = {x.get(ANDROID+"name"): x.get(ANDROID+"protectionLevel", "")
              for x in platform.findall("permission")}
    unknown = {p for p in requested if p.startswith("android.permission.") and p not in levels}
    if unknown:
        raise ValueError("Unclassified Android permissions require device evidence: " + ", ".join(sorted(unknown)))
    privileged = {p for p in requested if "privileged" in levels.get(p, "").split("|")
                  or levels.get(p) == "signatureOrSystem"}
    # android17-release checks the APEX entry first and falls back to
    # the partition allowlist if no APEX entry exists. Conservatively
    # preserve explicit denials from either source.
    if privileged & (deny | apex_deny):
        raise ValueError("Explicit OEM denial must not be overridden")
    missing = privileged - (allow | apex_allow)
    if missing - REVIEWED:
        raise ValueError("Unreviewed privileged permissions: " + ", ".join(sorted(missing-REVIEWED)))
    output = insert_permissions(stock, missing)
    return output, {
        "target": target,
        "stock_sha256": hashlib.sha256(stock).hexdigest(),
        "candidate_sha256": hashlib.sha256(output).hexdigest(),
        "package": PACKAGE,
        "added": sorted(missing),
        "already_allowed_by_apex": sorted(privileged & apex_allow),
        "unclassified_android_permissions": sorted(p for p in requested
            if p.startswith("android.permission.") and p not in levels),
        "activation_validated": False,
    }

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("stock_xml", type=Path)
    p.add_argument("device_target")
    p.add_argument("framework_manifest", type=Path)
    p.add_argument("requested_json", type=Path)
    p.add_argument("effective_allow", type=Path)
    p.add_argument("effective_deny", type=Path)
    p.add_argument("apex_allow", type=Path)
    p.add_argument("apex_deny", type=Path)
    p.add_argument("output", type=Path)
    a = p.parse_args()
    items = json.loads(a.requested_json.read_text(encoding="utf-8"))
    requested = {item if isinstance(item, str) else item["name"] for item in items}
    output, report = plan(a.stock_xml.read_bytes(), a.device_target, requested,
        ET.parse(a.framework_manifest).getroot(),
        parse_set(a.effective_allow.read_text(encoding="utf-8")),
        parse_set(a.effective_deny.read_text(encoding="utf-8")),
        parse_set(a.apex_allow.read_text(encoding="utf-8")),
        parse_set(a.apex_deny.read_text(encoding="utf-8")))
    with a.output.open("xb") as f:
        f.write(output)
    print(json.dumps(report, indent=2))

if __name__ == "__main__":
    main()
