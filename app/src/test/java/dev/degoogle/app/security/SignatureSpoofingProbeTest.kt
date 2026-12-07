package dev.degoogle.app.security

import dev.degoogle.app.domain.CapabilityStatus
import org.junit.Assert.assertEquals
import org.junit.Test

class SignatureSpoofingProbeTest {

    @Test
    fun stockGoogleIsNotProofOfSpoofing() {
        val google = listOf(SignatureSpoofingEvaluation.FAKEGAPPS_CERT_SHA256)
        assertEquals(CapabilityStatus.WARN,
            SignatureSpoofingEvaluation.evaluate(google, google,
                gmsArchiveDigests = google, storeArchiveDigests = google).status)
        assertEquals(CapabilityStatus.WARN,
            SignatureSpoofingEvaluation.evaluate(google, google).status)
    }

    @Test
    fun officialMicrogSignatureIsNotSpoofing() {
        assertEquals(CapabilityStatus.WARN,
            SignatureSpoofingEvaluation.evaluate(
                listOf(SignatureSpoofingEvaluation.MICROG_CERT_SHA256), listOf("companion")).status)
    }

    @Test
    fun backendPassCannotSubstituteForFunctionalEvidence() {
        val backend = dev.degoogle.app.domain.CapabilityResult.pass("permission granted")
        assertEquals(CapabilityStatus.WARN,
            SignatureSpoofingEvaluation.evaluate(listOf("other"), listOf("other"), backend).status)
        assertEquals(CapabilityStatus.UNKNOWN,
            SignatureSpoofingEvaluation.evaluate(null, null, backend).status)
    }

    @Test
    fun `duas assinaturas FakeGApps passam na prova funcional`() {
        val result = SignatureSpoofingEvaluation.evaluate(
            gmsDigests = listOf(SignatureSpoofingEvaluation.FAKEGAPPS_CERT_SHA256),
            storeDigests = listOf(SignatureSpoofingEvaluation.FAKEGAPPS_CERT_SHA256),
            gmsArchiveDigests = listOf(SignatureSpoofingEvaluation.MICROG_CERT_SHA256),
            storeArchiveDigests = listOf("companion-cert"),
        )

        assertEquals(CapabilityStatus.PASS, result.status)
    }

    @Test
    fun `assinatura stock não passa como spoofada`() {
        val result = SignatureSpoofingEvaluation.evaluate(
            gmsDigests = listOf("stock-gms"),
            storeDigests = listOf("stock-store"),
        )

        assertEquals(CapabilityStatus.FAIL, result.status)
    }

    @Test
    fun `assinatura ausente permanece unknown`() {
        val result = SignatureSpoofingEvaluation.evaluate(null, emptyList())

        assertEquals(CapabilityStatus.UNKNOWN, result.status)
    }
}
