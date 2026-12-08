package dev.degoogle.app.root

import dev.degoogle.app.domain.ApexTransactionStatus

/**
 * App-facing calls to the assembled Android 17 GMS APEX worker. Only the
 * read-only status and the journal-driven restore are exposed; activation is
 * reserved for the supervised device test and is never invoked by the app.
 */
class ApexWorkerRunner(
    private val executor: RootExecutor,
    private val workerPath: String,
) {
    /** Null when the worker could not run or spoke an unknown protocol. */
    suspend fun status(): ApexTransactionStatus? {
        val result = executor.execute(listOf("sh", workerPath, "status"))
        if (!result.succeeded) return null
        return ApexTransactionStatus.parse(result.stdout)
    }

    /**
     * Starts the detached restore supervisor. Stopping the framework will end
     * this app process; progress is read back through [status] afterwards.
     */
    suspend fun restore(): RootResult {
        val result = executor.execute(listOf("sh", workerPath, "restore"))
        return if (result.succeeded && result.stdout.lineSequence().any { it.trim() == "APEX_LAUNCHED=restore" }) {
            result
        } else {
            RootResult.Error(
                message = "APEX restore was not started",
                stderr = result.stderr.ifBlank { "exit=${result.exitCode}" },
            )
        }
    }
}
