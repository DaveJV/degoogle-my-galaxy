# Android 17 GMS APEX compatibility research

Status: experimental, activation deliberately disabled. Recorded 2026-12-07.
Baseline: upstream v0.4.3 (1a33a74).

## Device observations

- Samsung SM-S928W, e3q/e3qcsx, Android 17 SDK 37, firmware S928WVLU6EZIF, SELinux enforcing, temporary KernelSU.
- Factory GMS: /apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000/PrebuiltGmsCoreVic.apk. APEX versionCode 2624360, factory module /product/apex/com.google.android.gmssystem.prodvic.apex. Active GMS may be an updated system app under /data/app. Both active and hidden entries have apexModuleName=com.google.android.gmssystem.
- GSF and Play Store remain on system_ext and product respectively. GMS reports PRIVILEGED and PRODUCT.
- Init PID 1 and servicemanager PID 1059 shared namespace mnt:[4026532595]; zygote64 PID 1735 used mnt:[4026535693]; system_server PID 2820 used mnt:[4026535694]. These IDs are session-specific, never constants for production code.
- /product was shared:10 in init and master:10 in both framework namespaces. /apex and both gmssystem aliases (canonical and @2624360) had no shared/master tags in all three namespaces. GMS APEX mounts were read-only EROFS, device 7:192. Existing private APEX views do not automatically receive later binds.
- ro.zygote=zygote64; init.userspace_reboot.is_supported was empty. No restart experiment performed.
- ro.control_privapp_permissions=enforce. Captured PRODUCT XML privapp-permissions-google-product.xml has 29 package blocks, 120 unique GMS allowances, no GMS denials. Three candidate privileged requests absent from observed allowlists: INSTALL_LOCATION_PROVIDER, NETWORK_SCAN, WATCH_APPOPS. Effective PM allowlist command did not report them; deny set empty. Actual APK manifests and full effective permission policy still need verification.
- ACCESS_ADSERVICES_AD_ID, ACCESS_ADSERVICES_ATTRIBUTION and ACCESS_ADSERVICES_TOPICS were confirmed normal permissions owned by com.google.android.adservices.api. FAKE_PACKAGE_SIGNATURE was not found in the device permission registry.
- Latest root-side check did not find inc.whew.android.fakegapps or /data/adb/modules or /data/adb/lspd. Tester reports Vector previously worked on this device; functional spoofing is not yet verified.

## Source research

- [Android 17 AppIdPermissionPolicy](https://android.googlesource.com/platform/frameworks/base/+/android17-release/services/permission/java/com/android/server/permission/access/permission/AppIdPermissionPolicy.kt): getPrivilegedPermissionAllowlistState checks the APEX-specific state first for a PRODUCT APK-in-APEX and falls back to the partition allowance when absent. Explicit APEX denial takes precedence. This corrects an earlier assumption of PRODUCT precedence. Samsung may differ. Host candidate planner conservatively rejects denials from either source and unknown Android permission definitions.
- [Android 17 init service](https://android.googlesource.com/platform/system/core/+/android17-release/init/service.cpp): service start remembers selected mount namespace; servicemanager is assigned the default namespace.
- [Android 17 mount namespaces](https://android.googlesource.com/platform/system/core/+/android17-release/init/mount_namespace.cpp): /apex is private to separate default and bootstrap views.
- [Android 17 Zygote](https://android.googlesource.com/platform/frameworks/base/+/android17-release/core/jni/com_android_internal_os_Zygote.cpp): Zygote unshares its mount namespace and makes root mounts slave recursively. [Zygote init service](https://android.googlesource.com/platform/system/core/+/android17-release/rootdir/init.zygote64.rc) has dependent-service restart actions. Restart inheritance and temporary-root survival are hypotheses, not established by source alone.
- [Vector releases](https://github.com/JingMatrix/Vector/releases): Android 17 support advertised. FakeGApps hook compatibility and temporary-root installation on this firmware require functional tests.
- F-Droid index metadata and corresponding release digests were compared for microG 0.3.18 candidates; actual APK signature and manifest verification were not completed.

## Implementation and review decisions

- Discover only narrowly validated GMS APEX paths, including hidden factory APK for an updated system app. Record APEX evidence even if APK path resolution fails.
- Block activation, standalone update removal, restart, generic recovery and residue cleanup for unsupported APEX layouts. Cleanup dispatcher acquires the lock; prepare already owns it. Hide update removal UI when APEX evidence exists.
- Treat persistent namespace selection as a read-only candidate, not authorization. Known framework namespace visibility checks do not cover every app namespace. No APEX-specific mount/unmount implementation exists yet.
- Host permission audit and candidate XML planner preserve OEM XML bytes except narrowly scoped additions. No permission overlay has been applied.
- Journal replacement is atomic; Windows build exposed failure of renameTo when replacing existing files.
- Signature probe no longer accepts official microG certificate, stock Google certificates or backend permission evidence as functional proof. Comparing package-manager certificates and archive certificates is a diagnostic; archive query may be affected by hooks or split APK parsing. Verify microG self-check independently.
- Independent read-only reviews identified cleanup bypass, namespace-specific rollback, privilege policy and restart issues. No activation approval issued. Do not weaken SELinux or privileged permission enforcement globally.

## Validation

- Debug APK compiled locally and 118 Kotlin tests passed; 47 targeted shell and 18 Python tests passed. Host tests do not validate physical device behavior.
- Last legacy regression run: 317 assertions passed, one asset-parity check failed due to a test-only cmp substitute not accepting -s. Independent hashes matched. ZIP and shellcheck checks skipped because utilities were absent. Run full suite with real utilities before submission.
- No phone mutation, release publication or upstream PR performed by this branch.

## Remaining gates

1. Establish complete APK certificate/manifest and permission definitions; verify both APEX and PRODUCT allow/deny evidence.
2. Validate spoofing framework independently and functional certificate results after replacement.
3. Demonstrate namespace inheritance and temporary-root survival with a separately reviewed harmless restart experiment.
4. Design and validate namespace-aware rollback, preserving all mounted payloads and original package data/update state. Consider app/USAP/WebView namespaces, APEX version and restart identity.
5. Implement guarded activation only after evidence; test stock recovery and regression on real supported firmware. Do not claim general Android 17 compatibility based on one device.
