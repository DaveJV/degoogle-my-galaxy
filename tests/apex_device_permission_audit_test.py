import importlib.util
import pathlib
import unittest
spec = importlib.util.spec_from_file_location("audit", pathlib.Path(__file__).resolve().parents[1]/"tools/apex-device-permission-audit.py")
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
P = "com.google.android.gms"
D = "android.permission.DUMP"
I = "android.permission.INSTALL_LOCATION_PROVIDER"
F = m.FAKE
N = "android.permission.INTERNET"
R = {D:("android","signature|privileged"), I:("android","signature|privileged"), N:("android","normal")}
NONE=(False,set(),set())
PRODUCT=(True,{D},set())
class TestAudit(unittest.TestCase):
    def test_requests(self):
        s=f"package: {P}\nuses-permission: name='{D}'\nuses-permission: name='{I}' maxSdkVersion='22'\n"
        self.assertEqual(m.requested_permissions(s,P),{D})
        with self.assertRaises(ValueError): m.requested_permissions(s,"bad")
    def test_registry(self):
        s=f"Permissions:\n  Permission [{N}] (abc):\n    sourcePackage=android\n    uid=1000 prot=normal\n  Permission [{D}] (def):\n    sourcePackage=android\n    uid=1000 prot=signature|privileged|development\n"
        self.assertEqual(m.permission_registry(s)[D],("android","signature|privileged|development"))
        with self.assertRaises(ValueError): m.permission_registry("Permissions:\n")
    def test_apex_precedence(self):
        out=m.audit(P,{D,I,F},R,PRODUCT,(True,{I},set()),{I},set())
        self.assertEqual(out["missing_privileged"],[])
        self.assertTrue(out["evidence_pass"])
        self.assertTrue(out["absent_fake_signature_permission"])
        self.assertFalse(out["activation_authorized"])
    def test_missing_reviewed(self):
        out=m.audit(P,{D,I},R,PRODUCT,NONE,{D},set())
        self.assertEqual(out["candidate_additions"],[I])
        self.assertTrue(out["evidence_pass"])
    def test_shell_mismatch(self):
        with self.assertRaises(ValueError): m.audit(P,{D,I},R,PRODUCT,(True,{I},set()),{D,I},set())
    def test_deny(self):
        out=m.audit(P,{D,I},R,PRODUCT,(True,set(),{D}),set(),{D})
        self.assertFalse(out["evidence_pass"])
        self.assertEqual(out["explicitly_denied"],[D])
    def test_unknown(self):
        self.assertFalse(m.audit(P,{D,"android.permission.UNKNOWN"},R,PRODUCT,NONE,{D},set())["evidence_pass"])
    def test_unreviewed_companion(self):
        self.assertFalse(m.audit("com.android.vending",{I},R,PRODUCT,NONE,{D},set())["evidence_pass"])
    def test_xml(self):
        xml=f'<permissions><privapp-permissions package="{P}"><permission name="{D}"/></privapp-permissions></permissions>'.encode()
        self.assertEqual(m.xml_allowlist([xml],P),PRODUCT)
        self.assertEqual(m.xml_allowlist([],P),NONE)
    def test_sets(self):
        self.assertEqual(m.permission_set("{"+D+", "+I+"}"),{D,I})
        with self.assertRaises(ValueError): m.permission_set("Error")
if __name__=="__main__": unittest.main()
