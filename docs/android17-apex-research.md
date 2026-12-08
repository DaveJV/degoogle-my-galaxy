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

## 2026-12-07 follow-up: framework and payload verification

- Device tester reports Vector 2.2 build 3120 activates after replacing NeoZygisk v2.4 build 301 with Zygisk Next. The recommended replacement was 1.5.2; actual installed version and stability duration have not been independently captured. Earlier NeoZygisk reported a traced/injected zygote and a loaded Vector module, but rearm failed and the manually started Vector daemon logged "No Vector module reached system_server". Rescue Party warm reboots were observed; root cause is not established. Do not conflate a daemon status response with framework activation.
- FakeGApps 6.6 source tag 589065476b1da92a12a993067f56eabc43e798b3 was inspected locally. It hooks ComputerEngine.generatePackageInfo for SDK 33 and newer and only alters returned signatures for com.google.android.gms and com.android.vending. Android 17 AOSP retains the class, hook method (PackageStateInternal, long, int), four-argument SigningDetails constructor (Signature[], int, ArraySet, Signature[]) and SigningInfo(SigningDetails). Source compatibility is plausible; Samsung's actual runtime and Xposed behavior remain unverified. No need for a fork based solely on SDK level.
- Sources: https://github.com/whew-inc/FakeGApps/tree/6.6 ; https://android.googlesource.com/platform/frameworks/base/+/android17-release/services/core/java/com/android/server/pm/ComputerEngine.java ; https://android.googlesource.com/platform/frameworks/base/+/android17-release/core/java/android/content/pm/SigningDetails.java ; https://android.googlesource.com/platform/frameworks/base/+/android17-release/core/java/android/content/pm/SigningInfo.java .
- Downloaded official release APKs and verified APK v1/v2 signatures with Android build-tools 34.0.0 apksigner. Both microG packages have one signer, SHA-256 9bd06727e62796c0130eb6dab39b73157451582cbd138e86c468acc395d14165. Both SHA-256 payload hashes match GitHub release API digests:
  - com.google.android.gms-252432036.apk: 1094fa60ace2367ac52bd08d1bd4f33fa8144ba930e355121b28234b8ebbf382
  - com.android.vending-84022636.apk: 3f1bde2f72bca746fbb53b61a32c2a85fcb026f886ee96d6fe9a05de9a6c6d5b
  - FakeGApps app-release.apk: a74256c6a6fc15ed041dad76054b81bb74c4b6751e587dc88f9c959332f02446 (locally computed; release API does not supply a digest). Signer SHA-256 164b8031908c41ab6dae31d9e61c7db24908eb021e8d22a95edb9b616da2791b.
- aapt confirmed package names, versions, and all previously screened 14 GmsCore privileged requests, including INSTALL_LOCATION_PROVIDER, NETWORK_SCAN and WATCH_APPOPS. Companion requests INSTALL_PACKAGES, DELETE_PACKAGES and INTERACT_ACROSS_USERS. Both request FAKE_PACKAGE_SIGNATURE; FakeGApps modifies package-info results rather than registering this permission. APK verification is not an independent trust-root verification or a guarantee of runtime compatibility. v1 META-INF warnings were emitted, while v2 verification succeeded. Full effective permission classification on the target still remains.
- Next device gate: install official FakeGApps, enable only System Framework scope, validate actual hook load after a supported framework restart. Stock Google certificates cannot prove spoofing works. Functional spoofing needs a non-Google signed microG target and independent verification after a reviewed replacement experiment. No APEX activation or restart is authorized by this research.
- Desktop adb devices list is empty; no direct device experiment performed in this session.

## Device framework milestone and isolated mount probe

- Tester reports FakeGApps 6.6 enabled in Vector with System Framework scope and a successful soft reboot. At 16:07:11 Vector logged loading FakeSignatures and injecting system_server (PID 30184); at 16:07:14 daemon Binder was linked; at 16:07:18 KernelSU boot-completed event ran with safemode false. Earlier ART dex2oat64 execution was denied during FakeGApps installation. Vector's StartingSurfaceController hook still throws NoSuchElementException, but the framework continued to boot. Module class load is not proof that signature spoofing is functional.
- Added tools/apex-isolated-bind-probe.sh: experimental self-bind of the existing factory APK in a disposable mount namespace only. It requires an independent namespace, switches propagation to rslave, inspects mountinfo for shared peer groups, rejects existing overlays, verifies same file identity and unmounts. It neither tests cross-namespace propagation/restart inheritance nor authorizes actual replacement. Device test pending. Activation remains blocked.

### Isolated self-bind result

The device tester ran the shorter inline probe using temporary root, unshare -m, mount -o rslave, a check for shared mount groups, and a self-bind/unmount of the exact stock GMS APK. The terminal returned "APEX bind test PASSED". This verifies that the commands completed in the isolated namespace; it does not verify the full committed probe, a distinct source file, global namespace visibility, or restart inheritance. SELinux was previously observed enforcing, but was not queried in this run. No global replacement was attempted.

Next: validate an isolated distinct-source bind using an existing non-GMS APK, compare file identities inside the isolated namespace and PID 1's root, and confirm restoration. This is a mount capability check only, not a package scan or permission test.

### Isolated distinct-source overlay result

Tester ran unshare -m, verified namespace differed from PID 1, set root propagation rslave and checked for shared peer groups. SELinux reported Enforcing. The installed FakeGApps APK was bound over the exact factory GMS APK path in the disposable namespace. Device and inode numbers matched the source after binding, and unmount succeeded. Output: APEX overlay test PASSED. This verifies isolated distinct-source bind capability, not package-manager readability, labeling, global visibility, restart inheritance, or functional microG replacement. No production activation is authorized.

### Mount namespace access

Tester successfully entered init (PID 1, mnt:[4026532595]), zygote64 (PID 29873, mnt:[4026535745]) and system_server (PID 30184, mnt:[4026535746]) using nsenter -t PID -m -- readlink /proc/self/ns/mnt. This establishes namespace entry under temporary KernelSU, not mount propagation or package visibility.

Proposed restart-inheritance experiment: self-bind the existing stock apex_manifest.pb file onto itself in the init namespace, only after confirming the canonical APEX mount is private and no marker mount exists. Record visibility in init, zygote and system_server before and after the already-tested Vector soft reboot; check kernel boot ID and namespace/process identities. Remove the unchanged-file marker from any namespaces retaining it; a full reboot clears the transient bind if root or cleanup is lost. This is not a GMS APK or permission replacement. Do not run production activation based on this test alone.

### Restart inheritance result

The tester self-bound the stock apex_manifest.pb in init's mount namespace. The marker was absent from the old zygote64 (29873) and system_server (30184). After Vector soft reboot, kernel boot ID remained 65804f26-3942-4729-a7ce-647aee577fac and root remained available. The marker was present in PID 1, new zygote64 (16319), and new system_server (16648), on EROFS device 7:88 with root /apex_manifest.pb. Mount IDs differed as expected. This establishes inheritance of an unchanged-file bind from init across this soft reboot on the tested firmware. The first pre-restart command did not correctly read PID 1 because pidof init returned two processes, but the preceding nsenter output directly confirmed the marker in init. APEX device IDs are boot-specific. Marker cleanup is pending confirmation, including any inherited app namespaces. Actual APK replacement, labels, effective privileged permissions, package scan behavior, rollback, and functional spoofing remain unvalidated.

### Marker removal and rollback planning

Tester scanned readable /proc/<pid>/mountinfo files, entered each namespace with the marker and unmounted it. Final grep reported "Cleanup complete". This confirms no marker in the scanned readable process-leader mountinfo files; it does not exclude inaccessible or detached namespaces or races. No replacement APK was mounted.

Added tools/apex-rollback-plan.py and tests/apex_rollback_plan_test.py. The offline planner compares journaled boot identity and exact source device/root against captured namespace mountinfo, requires stock APEX aliases, rejects foreign/stacked/shared/ancestor/descendant mounts, and lists init-first unmount candidates. Mount IDs are namespace-local and candidates must be revalidated at execution time. No actual unmount or payload deletion is authorized. Actual transaction journal, live namespace revalidation and post-rollback package recovery remain required.

### Staging metadata and verified payload probe

Tester confirmed factory APK owner system:system, mode 0644 and u:object_r:system_file:s0. A temporary copy of FakeGApps was successfully assigned UID/GID 1000:1000, mode 0644 and this SELinux context. This establishes relabel capability; it does not prove package-manager readability after mounting or policy compatibility. Added tools/apex-stage-probe.sh, a narrowly firmware-gated, no-mount staging probe for the exact audited microG APK digest. It verifies source and staged content, restricts staging to a fresh private directory beneath root-owned /data/adb, checks ownership/mode/context, and removes only its own temporary copy. Production mounts must also be read-only to prevent the system-owned payload from being modified. This probe is not a replacement transaction. Host tests simulate label/owner operations; actual device execution pending.

### Staging confirmed and device permission audit

Both downloaded payloads matched the audited SHA-256 digests. Device staging copied both files, set system:system / 0644 / system_file, and reproduced both hashes. The temporary directory was scheduled for cleanup by the shell trap. Actual package replacement remains blocked.

Rechecked android17-release PackageManagerShellCommand.getPrivAppPermissionsString: when a package-specific APEX map exists it returns that map alone, even for PRODUCT APK-in-APEX. AppIdPermissionPolicy resolves per permission with partition fallback, so the shell output must not be treated as a merged list. Added a separate offline audit of exact payload permission inventories, OEM registry, PRODUCT and APEX XML and shell sets. Missing FAKE_PACKAGE_SIGNATURE is recorded (not granted or treated as a privileged permission). Unknown definitions, mismatched maps, explicit denies and unreviewed privileged omissions block evidence acceptance. No activation authorized. AAPT inventory must be produced from the same verified APK using build-tools; the script does not independently attest the inventory file. Device registry and complete independent XML capture remain necessary.

### Captured OEM permission evidence

Full device export SHA-256: 0a779c7170597a8f40ec891e38af9cf05d99a3a16b11409d7de605646da25723. Parsed 3468 registry definitions and the relevant XML. GmsCore requests 55 Android permissions, 14 of which are platform-defined privileged permissions; Companion requests 12 applicable Android permissions, three privileged. Only FAKE_PACKAGE_SIGNATURE is absent from the registry for either package. PRODUCT GMS allowlist: 120 entries; APEX GMS: 137; PRODUCT Companion: 39. No explicit denies for either package in captured XML. Exactly INSTALL_LOCATION_PROVIDER, NETWORK_SCAN and WATCH_APPOPS are missing from both GMS maps; all three are signature|privileged, owned by android. Companion has no missing privileged entries.

The four cmd package get-privapp-permissions/get-privapp-deny-permissions calls in this export returned Failed transaction (2147483646), not permission sets. The strict independent shell reconciliation gate remains unresolved. Do not interpret a failed transaction as an empty deny list. The XML and registry support a candidate, not an activation approval. The export also concatenated a file closing tag with the next section header; parsed using explicit section markers without changing the target XML.

PRODUCT target /product/etc/permissions/privapp-permissions-google-product.xml is 38251 bytes, SHA-256 5ba44d02f01e76509b0062e6ad0254f0dadc6560ae1d01828cc4dcb07abb0204, matching the earlier separate capture. Canonical APEX allowlist is 10209 bytes, SHA-256 fb9c9978ca9c77ced6c89025ceb3c50aad559edde3e3072a4f2b6e16971ee322. Offline candidate adds exactly the three reviewed permission lines to the existing GMS block, preserving all other bytes; resulting 38447-byte XML parses and has SHA-256 9e7cc2bf07a02588a30fb3430603f02fd72df5e36d6e6e225bc2a5e2624860cc. No device overlay or replacement performed.

### Runtime allowlist retry and isolated transaction gate

The retry returned a populated GMS APEX allowlist and a populated PRODUCT Play Store allowlist, with empty deny sets for both. The three reviewed GMS additions are absent from the returned GMS list. The candidate PRODUCT XML digest was independently reproduced from the 38251-byte captured stock file. The next device experiment is a disposable mount namespace transaction with the actual verified microG APK and three-permission XML candidate: validate stock identities, stage privately with matching attributes, bind and remount read-only, verify hashes and alias behavior, then unmount in reverse order and verify restoration. No package-manager mutation or framework restart is part of this probe. The device script delivered for testing has SHA-256 7462dbcde12b53712ed62e099bdd2b4f8aff7c2afebcab27e9431419411d2357 and passed host shell syntax checking. Device execution and integration into the repository remain pending. Production activation and rollback remain blocked.

### Isolated read-only overlay transaction verified on device

The first two probes created the APK bind successfully but Toybox and KernelSU BusyBox both failed to resolve its target in /proc/mounts during bind remount. The v3 native ARM64 helper succeeded. Device output confirms mount ID 19927 changed from rw to ro (APK) and mount ID 19928 changed from rw to ro (PRODUCT permission XML), retaining nosuid,nodev,noatime. Both source roots were in a fresh /adb/degoogle-txn-probe.QkPWDS directory on the data filesystem (254:74). The probe reported that the versioned APEX alias was unchanged and both stock files were restored. These observations validate isolated read-only file bind and rollback, not global or cross-namespace rollback. No package-manager mutation or restart was part of this test. Production activation remains blocked pending package-state preservation, namespace-aware transaction and recovery integration, and actual package-manager acceptance. Do not infer that a full reboot restores package data or registry changes.

### Inherited mount rollback probe

Device probe v4 returned PASS for isolated read-only APK and permission overlay, unchanged versioned alias, and independent restoration of inherited mounts in both disposable namespaces with no package state changed. This validates controlled parent/child namespace rollback, not exhaustive recovery across live Android tasks. Production activation remains blocked until namespace inventory, pinned namespace handling, package-state preservation, and coordinated restart/recovery are integrated and validated.

### Device package-code backup probe passed

On SM-S928W S928WVLU6EZIF the probe reported successful capture of 12 GMS APKs, seven Play Store APKs and one GSF APK, with matching package identity checks and backup hashes. The verified copies and package-state evidence were retained in a private directory under /data/adb. No package data, registry or mount changes were made. This establishes package-code backup capability; application data, encryption-bound credentials, installer integration and restore execution remain unvalidated. Do not represent this as a complete application backup.

### Application-data protection boundary

Stock APK backup succeeded on device. Application data is a different security boundary: AOSP file-based encryption storage classes distinguish /data/user/0 and /data/misc_ce/0 (user CE) from /data/user_de/0 and /data/misc_de/0 (user DE) and ordinary system-DE directories under /data. Never copy CE application data to /data/adb, shared storage or the legacy microG token export. The Android 17 path must not reuse legacy restore_backup (recursive deletion, chown and relabel) or global package registry invalidation. Added an offline-tested fail-closed path/policy planning library, not a data snapshot implementation. The policy helper contract currently checks a hexadecimal key identifier only; full policy comparison, a protected destination, framework quiescence, backup verification, restore and multiuser handling remain necessary. First supported scope is user 0 only, and credentials cannot be promised to survive signer changes or Keystore invalidation.

Reference: https://source.android.com/docs/security/features/encryption/file-based

### Full encryption policy probe passed

On SM-S928W S928WVLU6EZIF, the device probe reported matching full fscrypt policies for each of GMS, Play Store and GSF in both CE and DE storage and the corresponding private vault. Synthetic writes and renames succeeded in both vaults; CE and DE policies were distinct. No application data was read or copied. This validates destination encryption compatibility and the synthetic operations only. Actual application-data capture, consistent framework quiescence, metadata-preserving restoration, package registration and activation remain unverified. Do not infer that Keystore-bound credentials or account sessions can be restored.

### Activation review and device-specific corrections

Independent source review identified risks in Android 17's update-removal, package-scan, account-validation, cache and mount-propagation paths. The live device does not match the assumed shared UID layout: stock and updated GMS have appId 10270 with no sharedUser field, Play Store appId 10277, GSF appId 10302 with com.google.uid.shared. Only user 0 exists. Therefore a GMS shared-user change and consequent authenticator UID change are not established on this firmware; account/Keystore preservation remains unverified. Keep GSF unchanged until its replacement/provider behavior has been resolved. Do not reuse legacy PM update uninstall or global registry/cache invalidation.

The root-only connection confirmed SELinux Enforcing. Full fscrypt policies of the active GMS and Play Store update code directories match /data/adb; all are on the same filesystem. The exact factory parser-cache entries observed were PrebuiltGmsCoreVic@362204000-528--639838696 and Phonesky-16-974646576 beneath the current 40-hex cache directory; GSF also has its own distinct entry. Added read-only strict code directory and cache planning, with no live mutation or new activation entrypoint. The AOSP cache mtime comparison uses the backing APEX timestamp, so an APK bind cannot be assumed to invalidate it. A complete plan still needs safe quiescence, exact journaled code/cache relocation, the correct APEX versus PRODUCT permission handling, propagation-aware mount integration, and actual package scan/return validation.

### Integrated read-only activation preflight

Transferred the assembled preflight directly to the tested device and verified SHA-256 01d3446159c75ed5f95b16308cba656426793d5e1dae424462c187d1f31f83b5. Initial execution exposed a Linux argument-size failure when passing a large package dump to external printf; corrected the freshness check to capture and compare private files. The corrected run verified owner-only user configuration, all three current stock APK backups and package identities, GMS and Play Store code and CE/DE policy compatibility, and exactly the two expected parser cache targets. GSF was untouched. No framework restart, application data move, package mutation, or cache removal occurred. These results validate preflight only; live activation remains gated.

### Native rename and narrowed experimental scope

The exact repository source for apex-rename-noreplace.c (SHA-256 84210c22dc140b876abfdce64f4f73e4a9592d036312ef37a5fcf2b7664ae4bc) was compiled as a freestanding ARM64 static executable (SHA-256 8777dfef24933ee3dda2df1a256b352241680d61145b8a63d7739fe0b688dd2e). On-device synthetic directory moves in private CE, DE and /data/adb storage all passed, including rejection of replacement, exact dev:inode:uid:gid:mode and SELinux-label preservation, round trip, and sentinel checks. No installed app directory was moved. Narrowed the experimental batch to GMS and Play Store CE/DE (four directories); GSF remains stock pending provider-compatibility analysis. Reject unexpected GSF recovery records in these vaults. This is not yet a complete activation or recovery coordinator.

### Worker integration for a supervised GMS-only test

Scope is unchanged: SM-S928W S928WVLU6EZIF, owner 0, GMS appId 10270, GMS only. Store and GSF are never moved, reinstalled or masked; the global package cache and registry are never cleared. All results below come from host fixture tests; no device command was run.

- tools/apex-platform.sh implements the coordinator callbacks. Quiescence requires zygote stopped, no system_server, no UID 10270 process and no open fd/cwd under GMS code or data, on the journaled boot. Start is idempotent and requires one stable system_server PID for the settle window; a PID change fails. Binds are made and sealed read-only in PID 1's namespace through the journaled primitives. The microG check requires the canonical APEX code path, versionCode 252432036, appId 10270, no sharedUser, PRIVILEGED, no UPDATED_SYSTEM_APP, the three reviewed grants, a non-stock signer, the payload hash through init's view, the "Expected better ... reverting to system" and "signature changed; retaining data" log lines and none of the forbidden lines, an unchanged Google account count and unchanged GSF/Store identity.
- Parser cache rule: while any bind row exists the stock GMS entry must be byte-identical to the pre-activation fingerprint. With no binds, a non-stock entry is renamed into the code vault (never deleted) and absence is accepted.
- Unbind is namespace-aware: every task namespace (all threads) and every namespace pinned only by an open descriptor is entered, non-init first and init last (journaled), then a fresh inventory must show zero rows everywhere. An nsfs bind mount pinning a namespace no task or descriptor reaches fails the whole step. Residual: nsfs pins visible only inside a descriptor-only namespace are not inspected.
- Stock restoration after any start uses PackageInstaller sessions streamed from the root-private, hash-verified update APKs with the recorded installer; the old code directory is never returned. Data return requires the restored update identity and file hashes, then moves replacement data to separate quarantine slots before returning the exact original inodes.
- Full reboot: binds and temporary root are lost. Once root is available again, the journal records REBOOTED with the interrupted phase and resumes at the matching restore step; a reboot before anything moved closes as ABORTED after verifying stock. Unsupported window: a reboot during data return after a replacement directory was already quarantined for that class stops with BLOCKED and retained evidence.
- Lifecycle: mutating work runs in a setsid supervisor that leaves the app cgroup and sets oom_score_adj -1000, with an independent watchdog. If the supervisor disappears mid-transaction, or keeps the framework stopped past 900 s, the watchdog runs one journal-driven recovery. A failed unmount keeps the framework stopped (no lazy unmount, no destructive fallback); a reboot then clears the binds safely while the cache rule holds.
- App: assets/root/apex-worker.sh is assembled from tools/apex-worker.parts (Gradle task and tools/apex-worker-assemble.sh produce identical bytes). The app reads `status` (read-only) on every refresh and, when a transaction exists, replaces the legacy actions with a card offering only the journal-driven `restore`. Activation is not reachable from the app: `activate --supervised-gms-only-test <apk-backup> <payload> <helpers>` refuses any other firmware, non-enforcing SELinux, airplane mode off, an unverified stock backup, the wrong rename helper or microG hash, or an APEX allowlist candidate that is not the pinned stock XML plus exactly the three reviewed lines inside the GMS block. A refused preflight can be cleaned with `discard-unstarted`, which only removes empty staging.
- Known limitation: microG's deflated native libraries are not extracted for a non-updated system app, so Cronet, Conscrypt, maps and vision features fail. Status reports NATIVE_LIBS_UNAVAILABLE while active.
- Not pinned in source: hashes of the policy and remount helpers (only the rename helper hash was recorded from a device build); the worker records and re-verifies the hashes of the private copies made at activation.
- Retained after restoration: the old update code directory, quarantined microG and temporary-stock data and any set-aside cache entry stay in the private vaults. No cleanup command exists yet.
- Unverified: every Samsung PackageManager log line and dumpsys format above, the account outcome, Keystore-bound sessions, the cgroup escape and the watchdog on the device. Do not claim working microG or credential preservation until the supervised run shows them.
