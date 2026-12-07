package dev.degoogle.app.security

import android.content.pm.PackageManager
import android.os.Build
import dev.degoogle.app.domain.CapabilityResult
import dev.degoogle.app.domain.CapabilityStatus
import dev.degoogle.app.microg.MicrogPackages
import java.security.MessageDigest

/**
 * Verifica a capacidade funcional usada pelo FakeGApps, a partir do processo
 * do aplicativo. A mera presença do APK ou do módulo LSPosed não prova que o
 * PackageManager está retornando a assinatura spoofada.
 */
object SignatureSpoofingEvaluation {
    private const val GMS = MicrogPackages.GMS
    private const val STORE = MicrogPackages.VENDING

    /** Certificado Android/Google embutido pelo FakeGApps. */
    const val FAKEGAPPS_CERT_SHA256 =
        "f0fd6c5b410f25cb25c3b53346c8972fae30f8ee7411df910480ad6b2d60db83"

    /** Certificado oficial de release do microG GmsCore. */
    const val MICROG_CERT_SHA256 =
        "9bd06727e62796c0130eb6dab39b73157451582cbd138e86c468acc395d14165"

    fun evaluate(
        gmsDigests: List<String>?,
        storeDigests: List<String>?,
        backendResult: CapabilityResult? = null,
        gmsArchiveDigests: List<String>? = null,
        storeArchiveDigests: List<String>? = null,
    ): CapabilityResult {
        fun googleOnly(digests: List<String>?): Boolean =
            digests?.size == 1 && digests[0].equals(FAKEGAPPS_CERT_SHA256, ignoreCase = true)
        fun nonGoogleArchive(digests: List<String>?): Boolean =
            !digests.isNullOrEmpty() && digests.none { it.equals(FAKEGAPPS_CERT_SHA256, ignoreCase = true) }

        val gmsSpoofed = googleOnly(gmsDigests)
        val storeSpoofed = googleOnly(storeDigests)
        val bothArchivesDiffer = nonGoogleArchive(gmsArchiveDigests) && nonGoogleArchive(storeArchiveDigests)

        if (gmsSpoofed && storeSpoofed && bothArchivesDiffer) {
            return CapabilityResult.pass(
                "PackageManager returned Google signatures for both packages, unlike their APK archive signatures",
            )
        }
        if (gmsSpoofed && storeSpoofed) {
            return CapabilityResult.warn(
                "Google signatures alone cannot distinguish stock Google apps from spoofed replacements",
            )
        }
        if (gmsDigests.isNullOrEmpty() || storeDigests.isNullOrEmpty()) {
            return CapabilityResult.unknown(
                "GMS/Play Store signatures could not be read via PackageManager",
            )
        }
        if (gmsSpoofed || storeSpoofed || gmsDigests.any { it.equals(MICROG_CERT_SHA256, ignoreCase = true) }) {
            return CapabilityResult.warn(
                "Partial signature evidence; functional spoofing has not been demonstrated for both packages",
            )
        }
        if (backendResult != null && backendResult.status in setOf(CapabilityStatus.PASS, CapabilityStatus.WARN)) {
            return CapabilityResult.warn("Backend reported possible spoofing support; functional verification pending",
                backendResult.evidence)
        }
        return CapabilityResult.fail(
            "PackageManager does not return the expected Google signatures",
            "gms=${gmsDigests.joinToString()}; store=${storeDigests.joinToString()}",
        )
    }

    fun sha256(data: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }
}

class SignatureSpoofingProbe(
    private val packageManager: PackageManager,
) {
    fun check(backendResult: CapabilityResult? = null): CapabilityResult = runCatching {
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            @Suppress("DEPRECATION")
            PackageManager.GET_SIGNATURES
        }
        SignatureSpoofingEvaluation.evaluate(
            gmsDigests = readDigests(MicrogPackages.GMS, flags),
            storeDigests = readDigests(MicrogPackages.VENDING, flags),
            backendResult = backendResult,
            gmsArchiveDigests = readArchiveDigests(MicrogPackages.GMS, flags),
            storeArchiveDigests = readArchiveDigests(MicrogPackages.VENDING, flags),
        )
    }.getOrElse { error ->
        CapabilityResult.unknown(
            "could not run functional verification: ${error.javaClass.simpleName}",
        )
    }

    private fun readArchiveDigests(packageName: String, flags: Int): List<String>? = runCatching {
        @Suppress("DEPRECATION")
        val path = packageManager.getApplicationInfo(packageName, 0).sourceDir
        @Suppress("DEPRECATION")
        val archive = packageManager.getPackageArchiveInfo(path, flags) ?: return null
        if (archive.packageName != packageName) return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            archive.signingInfo?.apkContentsSigners?.map { SignatureSpoofingEvaluation.sha256(it.toByteArray()) }
        } else {
            @Suppress("DEPRECATION")
            archive.signatures?.map { SignatureSpoofingEvaluation.sha256(it.toByteArray()) }
        }
    }.getOrNull()

    private fun readDigests(packageName: String, flags: Int): List<String>? {
        val info = try {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, flags)
        } catch (_: PackageManager.NameNotFoundException) {
            return null
        }

        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = info.signingInfo ?: return null
            signingInfo.apkContentsSigners
        } else {
            @Suppress("DEPRECATION")
            info.signatures
        }
        return signatures?.map { SignatureSpoofingEvaluation.sha256(it.toByteArray()) }.orEmpty()
    }
}
