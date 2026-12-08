package dev.degoogle.app.root

import dev.degoogle.app.domain.ApexAction
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ApexWorkerRunnerTest {

    private class FakeExecutor(private val result: RootResult) : RootExecutor {
        val recorded = mutableListOf<List<String>>()
        override suspend fun execute(command: List<String>): RootResult {
            recorded += command
            return result
        }
        override suspend fun execute(command: List<String>, env: Map<String, String>): RootResult = execute(command)
        override suspend fun isRootAvailable(): Boolean = true
    }

    @Test
    fun `status uses fixed argv and parses protocol`() = runTest {
        val exec = FakeExecutor(RootResult.Ok(0, "APEX_WORKER_SCHEMA=1\nAPEX_SCOPE=SUPPORTED\nAPEX_TXN=PRESENT\nAPEX_PHASE=REBOOTED\nAPEX_ACTION=RESTORE_REQUIRED\n", ""))
        val status = ApexWorkerRunner(exec, "/data/x/apex-worker.sh").status()!!
        assertEquals(listOf("sh", "/data/x/apex-worker.sh", "status"), exec.recorded.single())
        assertEquals(ApexAction.RESTORE_REQUIRED, status.action)
    }

    @Test
    fun `failed status is not treated as no transaction`() = runTest {
        assertNull(ApexWorkerRunner(FakeExecutor(RootResult.Ok(1, "", "denied")), "w").status())
    }

    @Test
    fun `restore requires explicit launch acknowledgement`() = runTest {
        val launched = FakeExecutor(RootResult.Ok(0, "APEX_LAUNCHED=restore\n", ""))
        assertTrue(ApexWorkerRunner(launched, "w").restore().succeeded)
        assertEquals(listOf("sh", "w", "restore"), launched.recorded.single())
        assertFalse(ApexWorkerRunner(FakeExecutor(RootResult.Ok(0, "", "")), "w").restore().succeeded)
        assertFalse(ApexWorkerRunner(FakeExecutor(RootResult.Ok(1, "", "FAIL: worker already running")), "w").restore().succeeded)
    }
}
