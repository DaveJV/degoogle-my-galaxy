#!/usr/bin/env python3
"""Audit the two exact microG payload manifests against captured OEM permissions.

Offline only. Never grants permissions or authorizes activation.
"""
import argparse
import hashlib
import json
import re
from pathlib import Path
import xml.etree.ElementTree as ET

PAYLOADS = {
    "com.google.android.gms": "1094fa60ace2367ac52bd08d1bd4f33fa8144ba930e355121b28234b8ebbf382",
    "com.android.vending": "3f1bde2f72bca746fbb53b61a32c2a85fcb026f886ee96d6fe9a05de9a6c6d5b",
}
REVIEWED_GMS = {"android.permission." + n for n in
                ("INSTALL_LOCATION_PROVIDER", "NETWORK_SCAN", "WATCH_APPOPS")}
FAKE = "android.permission.FAKE_PACKAGE_SIGNATURE"
HEADER = re.compile(r"^\s*Permission \[([^\]]+)\]\s*(?:\([^)]*\))?\s*:\s*$")
REQ = re.compile(r"^uses-permission: name='([^']+)'(?: maxSdkVersion='([0-9]+)')?$")
SET = re.compile(r"\{(?:[A-Za-z0-9_.]+(?:,\s*[A-Za-z0-9_.]+)*)?\}")

def requested_permissions(text, pkg, sdk=37):
    lines = text.lstrip("\ufeff").splitlines()
    if not lines or lines[0] != "package: " + pkg:
        raise ValueError("Unexpected aapt package identity")
    result = set()
    for line in lines[1:]:
        if not line.startswith("uses-permission:"):
            continue
        m = REQ.fullmatch(line)
        if not m:
            raise ValueError("Unrecognized aapt permission record")
        if m[2] is None or int(m[2]) >= sdk:
            result.add(m[1])
    if not result:
        raise ValueError("Empty APK permission inventory")
    return result

def permission_registry(text):
    if not text.strip() or "Permissions:" not in text:
        raise ValueError("Missing permission registry")
    records = {}
    key = None
    def put(k, value):
        if k in records and records[k] != value:
            raise ValueError("Conflicting registry entry: " + k)
        records[k] = value
    owner = prot = None
    for line in text.splitlines():
        m = HEADER.fullmatch(line)
        if m:
            if key and key.startswith("android.permission."):
                put(key, (owner, prot))
            key, owner, prot = m[1], None, None
        elif key:
            x = re.search(r"\bsourcePackage=([\w.]+)", line)
            if x:
                owner = x[1]
            x = re.search(r"\bprot=([\w|]+)", line)
            if x:
                prot = x[1]
    if key and key.startswith("android.permission."):
        put(key, (owner, prot))
    if "android.permission.INTERNET" not in records:
        raise ValueError("Incomplete permission registry")
    return records

def permission_set(text):
    value = text.strip()
    if not SET.fullmatch(value):
        raise ValueError("Unrecognized permission set")
    return {x.strip() for x in value[1:-1].split(",") if x.strip()}

def xml_allowlist(documents, package):
    allow, deny = set(), set()
    found = False
    for xml in documents:
        if re.search(br"<!DOCTYPE|<!ENTITY", xml, re.I):
            raise ValueError("Unsupported XML")
        root = ET.fromstring(xml)
        if root.tag not in ("permissions", "config"):
            raise ValueError("Unexpected permission XML root")
        for node in root.findall("privapp-permissions"):
            if node.get("package") != package:
                continue
            found = True
            for child in node:
                name = child.get("name")
                if child.tag not in ("permission", "deny-permission") or not name:
                    raise ValueError("Malformed privileged permission entry")
                (allow if child.tag == "permission" else deny).add(name)
    if allow & deny:
        raise ValueError("Conflicting XML allow/deny entries")
    return found, allow, deny

def audit(pkg, requested, registry, product, apex, shell_allow, shell_deny):
    if pkg not in PAYLOADS:
        raise ValueError("Unsupported package")
    pf, pa, pd = product
    af, aa, ad = apex
    if pa & pd or aa & ad:
        raise ValueError("Conflicting permission evidence")
    # Android 17 shell selects the APEX package map if it exists. Actual policy
    # evaluates each permission in APEX then falls back to PRODUCT.
    expected_allow, expected_deny = (aa, ad) if af else (pa, pd)
    if shell_allow != expected_allow or shell_deny != expected_deny:
        raise ValueError("Shell allowlist does not agree with captured XML")
    if not pf and not af:
        raise ValueError("No privileged package allowlist found")
    unknown = set()
    privileged = set()
    absent_fake = False
    for name in requested:
        if not name.startswith("android.permission."):
            continue
        if name not in registry:
            if name == FAKE:
                absent_fake = True
            else:
                unknown.add(name)
            continue
        owner, prot = registry[name]
        if not owner or not prot:
            unknown.add(name)
        elif "privileged" in prot.split("|") or prot == "signatureOrSystem":
            # Privileged permission allowlist enforcement is platform-defined.
            if owner != "android":
                unknown.add(name)
            else:
                privileged.add(name)
    denied = privileged & (pd | ad)
    missing = privileged - (pa | aa)
    reviewed = REVIEWED_GMS if pkg == "com.google.android.gms" else set()
    return {
        "package": pkg, "privileged_requested": sorted(privileged),
        "missing_privileged": sorted(missing), "explicitly_denied": sorted(denied),
        "unclassified": sorted(unknown), "absent_fake_signature_permission": absent_fake,
        "candidate_additions": sorted(missing & reviewed),
        "unreviewed_missing": sorted(missing - reviewed),
        "shell_view": "apex" if af else "product",
        "evidence_pass": not (unknown or denied or missing - reviewed),
        "activation_authorized": False,
    }

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("package", choices=PAYLOADS)
    p.add_argument("apk", type=Path)
    p.add_argument("aapt_permissions", type=Path)
    p.add_argument("registry", type=Path)
    p.add_argument("shell_allow", type=Path)
    p.add_argument("shell_deny", type=Path)
    p.add_argument("--product", type=Path, action="append", required=True)
    p.add_argument("--apex", type=Path, action="append", default=[])
    a = p.parse_args()
    if hashlib.sha256(a.apk.read_bytes()).hexdigest() != PAYLOADS[a.package]:
        raise ValueError("APK digest mismatch")
    result = audit(a.package, requested_permissions(a.aapt_permissions.read_text(encoding="utf-8-sig"), a.package),
        permission_registry(a.registry.read_text(encoding="utf-8-sig")),
        xml_allowlist([x.read_bytes() for x in a.product], a.package),
        xml_allowlist([x.read_bytes() for x in a.apex], a.package),
        permission_set(a.shell_allow.read_text(encoding="utf-8-sig")),
        permission_set(a.shell_deny.read_text(encoding="utf-8-sig")))
    print(json.dumps(result, indent=2))
    return 0 if result["evidence_pass"] else 3

if __name__ == "__main__":
    raise SystemExit(main())
