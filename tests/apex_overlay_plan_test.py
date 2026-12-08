import importlib.util
import unittest
from pathlib import Path
import xml.etree.ElementTree as ET
spec = importlib.util.spec_from_file_location("overlay", Path(__file__).resolve().parents[1] / "tools/apex-overlay-plan.py")
overlay = importlib.util.module_from_spec(spec)
spec.loader.exec_module(overlay)
A = "android.permission.DUMP"
B = "android.permission.INSTALL_LOCATION_PROVIDER"
C = "android.permission.NETWORK_SCAN"
D = "android.permission.WATCH_APPOPS"
E = "android.permission.REBOOT"
STOCK = b'<permissions><!-- retain --><feature name="x"/><privapp-permissions package="other"><permission name="Y"/></privapp-permissions><privapp-permissions package="com.google.android.gms"><permission name="android.permission.DUMP"/></privapp-permissions></permissions>'
TARGET = "/product/etc/permissions/privapp-permissions-google.xml"
PLATFORM = ET.fromstring('<manifest xmlns:android="http://schemas.android.com/apk/res/android">' +
    ''.join(f'<permission android:name="{p}" android:protectionLevel="signature|privileged"/>' for p in [A,B,C,D,E]) +
    '</manifest>')

def plan(stock, target, requested, platform, allow, deny):
    return overlay.plan(stock, target, requested, platform, allow, deny, set(), set())

class TestPlan(unittest.TestCase):
    def test_apex_already_allows(self):
        _, report = overlay.plan(STOCK,TARGET,{A,B,C},PLATFORM,{A},set(),{B},set())
        self.assertEqual([C], report["added"])
        self.assertEqual([B], report["already_allowed_by_apex"])

    def test_apex_denial_cannot_be_overridden(self):
        with self.assertRaisesRegex(ValueError, "Explicit OEM denial"):
            overlay.plan(STOCK,TARGET,{A,B},PLATFORM,{A},set(),set(),{B})

    def test_conflicting_apex_evidence(self):
        with self.assertRaisesRegex(ValueError, "Conflicting"):
            overlay.plan(STOCK,TARGET,{A,B},PLATFORM,{A},set(),{B},{B})

    def test_exact_additions(self):
        xml, report = plan(STOCK,TARGET,{A,B,C,D},PLATFORM,{A},set())
        self.assertEqual(report["added"], sorted([B,C,D]))
        root=ET.fromstring(xml)
        self.assertEqual(root.find("feature").get("name"),"x")
        self.assertEqual(root.findall("privapp-permissions")[0].find("permission").get("name"),"Y")
        self.assertIn(b"<!-- retain -->",xml)
        self.assertFalse(report["activation_validated"])
    def test_byte_preservation(self):
        xml, _ = plan(STOCK,TARGET,{A,B,C,D},PLATFORM,{A},set())
        for perm in sorted([B,C,D]):
            xml = xml.replace(b'<permission name="'+perm.encode()+b'"/>', b'', 1)
        self.assertEqual(STOCK, xml)
    def test_multiline_crlf_preservation(self):
        stock = b'<permissions>\r\n    <privapp-permissions package="com.google.android.gms">\r\n        <permission name="android.permission.DUMP"/>\r\n    </privapp-permissions>\r\n</permissions>\r\n'
        xml, _ = plan(stock,TARGET,{A,B},PLATFORM,{A},set())
        self.assertEqual(stock,xml.replace(b'        <permission name="'+B.encode()+b'"/>\r\n',b'',1))
    def test_idempotent(self):
        xml,_=plan(STOCK,TARGET,{A,B},PLATFORM,{A,B},set())
        _,report=plan(xml,TARGET,{A,B},PLATFORM,{A,B},set())
        self.assertEqual([],report["added"])
    def test_unknown_permission_blocks_candidate(self):
        with self.assertRaisesRegex(ValueError, "Unclassified"):
            plan(STOCK,TARGET,{A,"android.permission.UNKNOWN"},PLATFORM,{A},set())
    def test_denied(self):
        with self.assertRaises(ValueError):
            plan(STOCK,TARGET,{A,B},PLATFORM,{A},{B})
    def test_unreviewed(self):
        with self.assertRaises(ValueError):
            plan(STOCK,TARGET,{A,E},PLATFORM,{A},set())
    def test_apex_target(self):
        xml, report = overlay.plan(STOCK, overlay.APEX_TARGET, {A,B,C,D}, PLATFORM, {C}, set(), {A}, set())
        self.assertEqual(report["added"], sorted([B,D]))
        self.assertEqual(report["target"], overlay.APEX_TARGET)
        for perm in [B,D]:
            xml=xml.replace(b'<permission name="'+perm.encode()+b'"/>', b'', 1)
        self.assertEqual(xml, STOCK)
    def test_apex_target_requires_apex_evidence(self):
        with self.assertRaisesRegex(ValueError, "Stock XML conflicts"):
            overlay.plan(STOCK, overlay.APEX_TARGET, {A,B}, PLATFORM, {A}, set(), set(), set())
    def test_wrong_partition(self):
        with self.assertRaises(ValueError):
            plan(STOCK,"/apex/com.google.android.gmssystem/etc/permissions/privapp.xml",{A,B},PLATFORM,{A},set())
    def test_stale_evidence(self):
        with self.assertRaises(ValueError):
            plan(STOCK,TARGET,{A,B},PLATFORM,set(),set())
    def test_invalid_output(self):
        with self.assertRaises(ValueError):
            overlay.parse_set("Error: package unavailable")
        self.assertEqual(set(), overlay.parse_set("{}"))
        self.assertEqual({A,B}, overlay.parse_set("{"+A+", "+B+"}"))
    def test_duplicate_package(self):
        with self.assertRaises(ValueError):
            plan(STOCK.replace(b'</permissions>', b'<privapp-permissions package="com.google.android.gms"/></permissions>'),TARGET,{A,B},PLATFORM,{A},set())

if __name__ == "__main__":
    unittest.main()
