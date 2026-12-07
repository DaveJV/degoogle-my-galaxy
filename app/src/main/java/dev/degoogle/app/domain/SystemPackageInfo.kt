package dev.degoogle.app.domain

import dev.degoogle.app.root.RootExecutor
import kotlinx.serialization.Serializable

/** Complete package location without assuming a firmware layout. */
@Serializable
data class SystemPackageInfo(
    val packageName: String,
    val activeCodePath: String? = null,
    val originalSystemPath: String? = null,
    val targetDirectory: String? = null,
    val baseApk: String? = null,
    val splitApks: List<String> = emptyList(),
    val hasDataUpdate: Boolean = false,
    val backingPartition: String? = null,
    val filesystemType: String? = null,
    val resolvedRealPath: String? = null,
    val apexEvidence: Boolean = false,
) {
    val hasApexEvidence: Boolean get() = apexEvidence || listOf(activeCodePath, originalSystemPath, targetDirectory).any { it?.startsWith("/apex/") == true }

    /** A target is safe only under approved roots and without path traversal. */
    val safeTarget: Boolean
        get() {
            val target = targetDirectory ?: return false
            if (target.contains("..") || target.contains('\\')) return false
            if (!PackageLocator.isAllowedSystemPath(target)) return false
            if (target.startsWith("/apex/") && packageName != "com.google.android.gms") return false
            val parent = target.substringBeforeLast('/', "")
            return parent.endsWith("/app") || parent.endsWith("/priv-app")
        }

    companion object {
        val ALLOWED_SYSTEM_ROOTS = listOf(
            "/system", "/system_ext", "/product", "/vendor", "/odm", "/oem",
            "/my_product", "/mi_ext",
        )
    }
}

/**
 * Parser and locator small enough for fixture-based tests. The locator
 * uses argv only; packageName is never passed through a concatenated shell command.
 */
class PackageLocator(
    private val executor: RootExecutor,
    private val allowedSystemRoots: List<String> = SystemPackageInfo.ALLOWED_SYSTEM_ROOTS,
) {
    suspend fun locate(packageName: String): SystemPackageInfo {
        val pmResult = executor.execute(listOf("pm", "path", packageName))
        val paths = parsePmPaths(pmResult.stdout)
        val active = paths.firstOrNull()
        val dumpsys = executor.execute(listOf("dumpsys", "package", packageName)).stdout
        val realPaths = paths.associateWith { path ->
            executor.execute(listOf("readlink", "-f", path)).stdout.trim().takeIf(String::isNotBlank) ?: path
        }
        val packagesXml = executor.execute(listOf("cat", "/data/system/packages.xml")).stdout
        val fsType = active?.let {
            executor.execute(listOf("stat", "-f", "-c", "%T", it)).stdout.trim().takeIf(String::isNotBlank)
        }
        val partition = active?.let {
            executor.execute(listOf("df", "-P", it)).stdout.lineSequence().lastOrNull()
                ?.trim()?.split(Regex("\\s+"))?.firstOrNull()
        }
        val info = parse(
            packageName = packageName,
            pmPathOutput = pmResult.stdout,
            dumpsysOutput = dumpsys,
            realPaths = realPaths,
            backingPartition = partition,
            filesystemType = fsType,
            allowedSystemRoots = allowedSystemRoots,
            packagesXml = packagesXml,
        )
        var resolvedInfo = info
        if (resolvedInfo.hasDataUpdate && resolvedInfo.originalSystemPath == null) {
            var candidate: String? = null
            for (root in allowedSystemRoots) {
                candidate = executor.execute(listOf("find", root, "-type", "f", "-name", "base.apk"))
                    .stdout.lineSequence().map(String::trim)
                    .firstOrNull { path -> isAllowedSystemPath(path, allowedSystemRoots) && dumpsys.contains(path) }
                if (candidate != null) break
            }
            if (candidate != null) {
                val candidateTarget = candidate.substringBeforeLast('/')
                resolvedInfo = resolvedInfo.copy(
                    originalSystemPath = candidate,
                    targetDirectory = candidateTarget,
                )
            }
        }
        val target = resolvedInfo.targetDirectory ?: return resolvedInfo
        if (target.startsWith("/apex/") && resolvedInfo.hasDataUpdate) {
            val original = resolvedInfo.originalSystemPath ?: return resolvedInfo.copy(targetDirectory = null)
            val verified = executor.execute(
                listOf("nsenter", "--mount=/proc/1/ns/mnt", "--", "readlink", "-f", original),
            )
            val exists = executor.execute(
                listOf("nsenter", "--mount=/proc/1/ns/mnt", "--", "test", "-f", original),
            ).succeeded
            if (!verified.succeeded || verified.stdout.trim() != original || !exists) {
                return resolvedInfo.copy(originalSystemPath = null, targetDirectory = null)
            }
        }
        val globalTarget = executor.execute(
            listOf("nsenter", "--mount=/proc/1/ns/mnt", "--", "readlink", "-f", target),
        ).stdout.trim()
        val parent = target.substringBeforeLast('/', "")
        return if (globalTarget == target && isAllowedSystemPath(globalTarget, allowedSystemRoots) &&
            (parent.endsWith("/app") || parent.endsWith("/priv-app"))
        ) {
            resolvedInfo
        } else {
            resolvedInfo.copy(targetDirectory = null)
        }
    }

    companion object {
        fun parse(
            packageName: String,
            pmPathOutput: String,
            dumpsysOutput: String = "",
            realPaths: Map<String, String> = emptyMap(),
            backingPartition: String? = null,
            filesystemType: String? = null,
            allowedSystemRoots: List<String> = SystemPackageInfo.ALLOWED_SYSTEM_ROOTS,
            packagesXml: String = "",
        ): SystemPackageInfo {
            val paths = parsePmPaths(pmPathOutput)
            val active = paths.firstOrNull()
            val updatedSystemApp = dumpsysOutput.contains("UPDATED_SYSTEM_APP")
            val systemCodePath = Regex("systemCodePath=([^\\s]+)")
                .find(dumpsysOutput)?.groupValues?.get(1)
                ?.takeIf { updatedSystemApp && isAllowedSystemPath(it, allowedSystemRoots) }
            val updatedPackageTag = Regex("<updated-package\\b[^>]*>").findAll(packagesXml)
                .firstOrNull { tag -> Regex("\\bname=\"${Regex.escape(packageName)}\"").containsMatchIn(tag.value) }
                ?.value
            val updatedPackagePath = updatedPackageTag?.let {
                Regex("\\bcodePath=\"([^\"]+)\"").find(it)?.groupValues?.get(1)
            }
                ?.takeIf { isAllowedSystemPath(it, allowedSystemRoots) }
                ?.let { if (it.endsWith(".apk")) it else "$it/base.apk" }
            val apexStockPath = if (
                packageName == "com.google.android.gms" && updatedSystemApp &&
                active?.startsWith("/data/app/") == true &&
                dumpsysOutput.lineSequence().any { it.trim() == "apexModuleName=com.google.android.gmssystem" }
            ) {
                dumpsysOutput.lineSequence().map(String::trim)
                    .filter { it.startsWith("codePath=/apex/com.google.android.gmssystem/priv-app/") }
                    .map { it.removePrefix("codePath=") }
                    .filter { !it.endsWith(".apk") && isAllowedSystemPath(it, allowedSystemRoots) }
                    .distinct().toList().singleOrNull()?.let { "$it/PrebuiltGmsCoreVic.apk" }
            } else null
            val original = paths.firstOrNull { isAllowedSystemPath(it, allowedSystemRoots) }
                ?: apexStockPath ?: systemCodePath ?: updatedPackagePath
            val base = paths.firstOrNull { it.substringAfterLast('/') == "base.apk" } ?: original ?: active
            val target = (original ?: active)?.substringBeforeLast('/', missingDelimiterValue = "")
                ?.takeIf(String::isNotBlank)
            val splits = paths.filterNot { it == base }
            val hasDataUpdate = paths.any(::isDataAppPath) && updatedSystemApp &&
                dumpsysOutput.contains("codePath=/data/app/")
            return SystemPackageInfo(
                packageName = packageName,
                activeCodePath = active,
                originalSystemPath = original,
                targetDirectory = target,
                baseApk = base,
                splitApks = splits,
                hasDataUpdate = hasDataUpdate,
                backingPartition = backingPartition,
                filesystemType = filesystemType,
                resolvedRealPath = active?.let { realPaths[it] ?: it },
                apexEvidence = dumpsysOutput.lineSequence().map(String::trim).any {
                    (it.startsWith("apexModuleName=") && it.substringAfter('=').isNotBlank() &&
                        it.substringAfter('=') !in setOf("null", "none")) ||
                        it.startsWith("codePath=/apex/") || it.startsWith("systemCodePath=/apex/")
                },
            )
        }

        fun parsePmPaths(output: String): List<String> = output.lineSequence()
            .map(String::trim)
            .filter { it.startsWith("package:") }
            .map { it.removePrefix("package:") }
            .filter { it.isNotBlank() && !it.contains('\u0000') }
            .toList()

        fun isDataAppPath(path: String): Boolean = path.startsWith("/data/app/")

        fun isAllowedSystemPath(path: String, roots: List<String> = SystemPackageInfo.ALLOWED_SYSTEM_ROOTS): Boolean {
            if (path.contains("..") || path.contains('\\')) return false
            if (path.startsWith("/apex/")) {
                return Regex("""^/apex/com[.]google[.]android[.]gmssystem/priv-app/PrebuiltGmsCoreVic(@[0-9]+)?(/[A-Za-z0-9_.-]+[.]apk)?$""").matches(path)
            }
            return roots.any { root ->
                path.startsWith("$root/") && path != root && path != "$root/app" && path != "$root/priv-app"
            }
        }
    }
}
