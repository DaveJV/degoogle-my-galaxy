import importlib.util
import pathlib
import unittest

spec = importlib.util.spec_from_file_location("rollback", pathlib.Path(__file__).resolve().parents[1] / "tools/apex-rollback-plan.py")
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
BOOT = "65804f26-3942-4729-a7ce-647aee577fac"
BASE = m.BASE
SUFFIX = "/priv-app/PrebuiltGmsCoreVic@362204000"
J = dict(boot_id=BOOT, apex_version="2624360", suffix=SUFFIX, source_device="253:1", source_root="/local/tmp/degoogle-mask/gms")
STOCK = f"218 57 7:88 / {BASE}@2624360 ro,nodev - erofs /dev/block/loop11 ro\n219 57 7:88 / {BASE} ro,nodev - erofs /dev/block/loop11 ro\n"
def mount(path=BASE+SUFFIX, device="253:1", root=J["source_root"], optional="", mid=800):
    return f"{mid} 219 {device} {root} {path} rw {optional} - f2fs /dev/block/dm-1 rw\n"
def snap(pid=1, text=STOCK, boot=BOOT, ns=None):
    return dict(pid=pid, namespace=ns or f"mnt:[{pid+100}]", boot_id=boot, mountinfo=text)
class TestRollback(unittest.TestCase):
    def test_clean(self):
        self.assertEqual(m.plan(J,[snap()])["unmount_candidates"],[])
    def test_inherited(self):
        out=m.plan(J,[snap(16648,STOCK+mount()),snap(1,STOCK+mount())])
        self.assertEqual([x["pid"] for x in out["unmount_candidates"]],[1,16648])
        self.assertFalse(out["payload_deletion_authorized"])
        self.assertFalse(out["execution_authorized"])
    def test_versioned(self):
        self.assertEqual(len(m.plan(J,[snap(text=STOCK+mount(BASE+"@2624360"+SUFFIX))])["unmount_candidates"]),1)
    def test_foreign(self):
        with self.assertRaises(ValueError): m.plan(J,[snap(text=STOCK+mount(device="253:2"))])
    def test_shared(self):
        with self.assertRaises(ValueError): m.plan(J,[snap(text=STOCK+mount(optional="shared:9"))])
    def test_stacked(self):
        with self.assertRaises(ValueError): m.plan(J,[snap(text=STOCK+mount()+mount(mid=801))])
    def test_ancestor_descendant(self):
        for path in [BASE+"/priv-app",BASE+SUFFIX+"/base.apk"]:
            with self.assertRaises(ValueError): m.plan(J,[snap(text=STOCK+mount(path))])
    def test_wrong_boot(self):
        with self.assertRaises(ValueError): m.plan(J,[snap(boot="other")])
    def test_missing_anchor(self):
        with self.assertRaises(ValueError): m.plan(J,[snap(22)])
    def test_duplicate_namespace(self):
        with self.assertRaises(ValueError): m.plan(J,[snap(),snap(22,ns="mnt:[101]")])
    def test_bad_stock(self):
        for stock in [STOCK.splitlines()[0], STOCK.replace("ro,nodev","rw,nodev"), STOCK.replace("ro,nodev -","ro,nodev shared:2 -"),STOCK.replace("7:88 / "+BASE+" ro","7:89 / "+BASE+" ro")]:
            with self.assertRaises(ValueError): m.plan(J,[snap(text=stock)])
    def test_other_version(self):
        with self.assertRaises(ValueError): m.plan(J,[snap(text=STOCK+mount(BASE+"@999"+SUFFIX))])
    def test_malformed(self):
        with self.assertRaises(ValueError): m.plan(J,[snap(text=STOCK+"bad line")])
if __name__=="__main__":
    unittest.main()
