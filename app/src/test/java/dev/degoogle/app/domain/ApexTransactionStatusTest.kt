package dev.degoogle.app.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ApexTransactionStatusTest {

    private fun present(phase: String, action: String, extra: String = "") = """
        APEX_WORKER_SCHEMA=1
        APEX_SCOPE=SUPPORTED
        APEX_TXN=PRESENT
        APEX_PHASE=$phase
        APEX_BOOT_CHANGED=1
        APEX_RUNNING=0
        APEX_RESULT=BLOCKED:$phase
        APEX_ACTION=$action
        $extra
    """.trimIndent()

    @Test
    fun `no transaction offers nothing and keeps legacy actions`() {
        val status = ApexTransactionStatus.parse("APEX_WORKER_SCHEMA=1\nAPEX_SCOPE=SUPPORTED\nAPEX_TXN=NONE\nAPEX_ACTION=NONE\n")!!
        assertFalse(status.present)
        assertFalse(status.offersRestore)
        assertFalse(status.supersedesLegacyActions)
    }

    @Test
    fun `interrupted transaction after full reboot offers restore`() {
        val status = ApexTransactionStatus.parse(present("RESTORE_INSTALLING", "RESTORE_REQUIRED"))!!
        assertEquals(ApexAction.RESTORE_REQUIRED, status.action)
        assertTrue(status.bootChanged)
        assertTrue(status.lastAttemptBlocked)
        assertTrue(status.offersRestore)
        assertTrue(status.supersedesLegacyActions)
    }

    @Test
    fun `active microG reports native library limitation and optional restore`() {
        val status = ApexTransactionStatus.parse(
            present("ACTIVE", "RESTORE_OPTIONAL", "APEX_LIMITATION=NATIVE_LIBS_UNAVAILABLE"),
        )!!
        assertTrue(status.nativeLibsUnavailable)
        assertTrue(status.offersRestore)
    }

    @Test
    fun `running worker and unknown values never offer an action`() {
        assertFalse(ApexTransactionStatus.parse(present("RESTORE_UNBINDING", "WAIT"))!!.offersRestore)
        val unknown = ApexTransactionStatus.parse(present("RESTORE_UNBINDING", "DELETE_EVERYTHING"))!!
        assertEquals(ApexAction.BLOCKED, unknown.action)
        assertFalse(unknown.offersRestore)
        val badPhase = ApexTransactionStatus.parse(present("../../x", "RESTORE_REQUIRED"))!!
        assertEquals(ApexAction.BLOCKED, badPhase.action)
        val corrupt = ApexTransactionStatus.parse("APEX_WORKER_SCHEMA=1\nAPEX_TXN=CORRUPT\nAPEX_ACTION=BLOCKED\n")!!
        assertTrue(corrupt.supersedesLegacyActions)
        assertFalse(corrupt.offersRestore)
    }

    @Test
    fun `unsupported firmware never offers restore`() {
        val status = ApexTransactionStatus.parse(
            present("RESTORE_INSTALLING", "RESTORE_REQUIRED").replace("APEX_SCOPE=SUPPORTED", "APEX_SCOPE=UNSUPPORTED"),
        )!!
        assertFalse(status.offersRestore)
        assertTrue(status.supersedesLegacyActions)
    }

    @Test
    fun `unknown protocol is rejected`() {
        assertNull(ApexTransactionStatus.parse("APEX_TXN=PRESENT\nAPEX_ACTION=RESTORE_REQUIRED\n"))
        assertNull(ApexTransactionStatus.parse("APEX_WORKER_SCHEMA=2\nAPEX_TXN=NONE\n"))
    }

    @Test
    fun `phase and action must be a pair the worker can report`() {
        assertEquals(ApexAction.BLOCKED, ApexTransactionStatus.parse(present("RESTORED", "RESTORE_REQUIRED"))!!.action)
        assertEquals(ApexAction.BLOCKED, ApexTransactionStatus.parse(present("RESTORE_INSTALLING", "RESTORE_OPTIONAL"))!!.action)
        assertEquals(ApexAction.BLOCKED, ApexTransactionStatus.parse(present("FUTURE_PHASE", "RESTORE_REQUIRED"))!!.action)
        assertEquals(ApexAction.RESTORE_REQUIRED, ApexTransactionStatus.parse(present("ABORT_STARTING", "RESTORE_REQUIRED"))!!.action)
        assertEquals(ApexAction.NONE, ApexTransactionStatus.parse(present("RESTORED", "NONE"))!!.action)
        val staged = ApexTransactionStatus.parse(present("NEW", "NONE"))!!
        assertEquals(ApexAction.BLOCKED, staged.action)
        assertTrue(staged.supersedesLegacyActions)
        assertTrue(ApexTransactionStatus.parse(present("NEW", "BLOCKED"))!!.supersedesLegacyActions)
    }

    @Test
    fun `unavailable worker hides legacy actions and offers nothing`() {
        assertTrue(ApexTransactionStatus.UNAVAILABLE.supersedesLegacyActions)
        assertFalse(ApexTransactionStatus.UNAVAILABLE.offersRestore)
    }
}
