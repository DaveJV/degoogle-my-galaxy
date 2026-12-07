import importlib.util
import unittest
from pathlib import Path
import xml.etree.ElementTree as ET

spec = importlib.util.spec_from_file_location(
    "apex_permission_audit", Path(__file__).resolve().parents[1] / "tools/apex-permission-audit.py")
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)

class PermissionAuditTest(unittest.TestCase):
    def test_missing_privileged_only(self):
        framework = ET.fromstring("""<manifest xmlns:android="http://schemas.android.com/apk/res/android">
          <permission android:name="android.permission.A" android:protectionLevel="signature|privileged"/>
          <permission android:name="android.permission.B" android:protectionLevel="signature|privileged"/>
          <permission android:name="android.permission.C" android:protectionLevel="normal"/>
        </manifest>""")
        result = audit.audit({"android.permission.A", "android.permission.B", "android.permission.C",
                              "android.permission.UNKNOWN"}, framework, {"android.permission.A"})
        self.assertEqual(["android.permission.B"], result["not_in_captured_apex_allowlist"])
        self.assertEqual(["android.permission.UNKNOWN"], result["unclassified_android_permissions"])
        self.assertFalse(result["activation_validated"])

    def test_other_package_and_deny(self):
        report = """=== PERMISSIONS ===
        <permissions><privapp-permissions package="com.google.android.gms">
        <permission name="A"/><permission name="B"/><deny-permission name="B"/>
        </privapp-permissions><privapp-permissions package="other"><permission name="C"/>
        </privapp-permissions></permissions>
        === PACKAGE DETAILS ==="""
        self.assertEqual({"A"}, audit.captured_allowlist(report))

    def test_current_diagnostic_header(self):
        report = """===== apex_permissions =====
<permissions><privapp-permissions package="com.google.android.gms"><permission name="A"/></privapp-permissions></permissions>
===== staged_sessions =====
<privapp-permissions package="com.google.android.gms"><permission name="B"/></privapp-permissions>"""
        self.assertEqual({"A"}, audit.captured_allowlist(report))

    def test_missing_package_fails(self):
        with self.assertRaises(ValueError):
            audit.captured_allowlist("=== PERMISSIONS ===\n<permissions/>\n=== PACKAGE DETAILS ===")

if __name__ == "__main__":
    unittest.main()
