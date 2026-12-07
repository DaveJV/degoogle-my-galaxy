#!/usr/bin/env python3
"""Offline screening of an APK permission inventory against a captured GMS APEX allowlist.

This is not an activation gate or proof of Android compatibility. Effective OEM
allowlists, permission ownership, explicit denials and package scan behavior
must also be checked on the target device.
"""
import argparse
import json
import xml.etree.ElementTree as ET
from pathlib import Path

ANDROID = "{http://schemas.android.com/apk/res/android}"
GMS = "com.google.android.gms"

def audit(requested, platform, allowed):
    levels = {e.get(ANDROID + "name"): e.get(ANDROID + "protectionLevel", "")
              for e in platform.findall("permission")}
    privileged = {p for p in requested if "privileged" in levels.get(p, "").split("|")
                  or levels.get(p) == "signatureOrSystem"}
    return {
        "privileged_requested": sorted(privileged),
        "not_in_captured_apex_allowlist": sorted(privileged - allowed),
        "unclassified_android_permissions": sorted(p for p in requested
            if p.startswith("android.permission.") and p not in levels),
        "activation_validated": False,
    }

def captured_permission_sets(report):
    import re
    match = re.search(r"(?m)^===== apex_permissions =====\s*$", report)
    if match:
        section = re.split(r"(?m)^===== [A-Za-z_]+ =====\s*$", report[match.end():], maxsplit=1)[0]
    elif "=== PERMISSIONS ===" in report:
        section = report.split("=== PERMISSIONS ===", 1)[1].split("=== PACKAGE DETAILS ===", 1)[0]
    else:
        raise ValueError("Missing APEX permissions section")
    # Multiple XML documents may be concatenated in the diagnostic export.
    blocks = re.findall(r"<privapp-permissions\b[^>]*>.*?</privapp-permissions>", section, re.S)
    allowed, denied = set(), set()
    matched = False
    for block in blocks:
        node = ET.fromstring(block)
        if node.get("package") != GMS:
            continue
        matched = True
        allowed.update(e.get("name") for e in node.findall("permission") if e.get("name"))
        denied.update(e.get("name") for e in node.findall("deny-permission") if e.get("name"))
    if not matched:
        raise ValueError("No GMS APEX permission declaration found")
    return allowed, denied

def captured_allowlist(report):
    allowed, denied = captured_permission_sets(report)
    return allowed - denied

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("diagnostics", type=Path)
    parser.add_argument("framework_manifest", type=Path)
    parser.add_argument("requested_permissions_json", type=Path,
                        help="JSON array of permission names or F-Droid usesPermission entries")
    args = parser.parse_args()
    items = json.loads(args.requested_permissions_json.read_text(encoding="utf-8"))
    requested = {item if isinstance(item, str) else item["name"] for item in items}
    allowed, denied = captured_permission_sets(args.diagnostics.read_text(encoding="utf-8"))
    result = audit(requested, ET.parse(args.framework_manifest).getroot(), allowed - denied)
    result["captured_apex_allow"] = sorted(allowed)
    result["captured_apex_deny"] = sorted(denied)
    print(json.dumps(result, indent=2))

if __name__ == "__main__":
    main()
