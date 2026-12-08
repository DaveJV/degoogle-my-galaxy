package dev.degoogle.app.domain

/** What the app may offer for an Android 17 GMS APEX transaction. */
enum class ApexAction {
    /** No transaction, or it already finished (restored/aborted). */
    NONE,

    /** microG is active; returning to stock Google services is optional. */
    RESTORE_OPTIONAL,

    /** A transaction was interrupted (for example by a full reboot). */
    RESTORE_REQUIRED,

    /** The detached root worker is still running. */
    WAIT,

    /** State is unreadable; never offer a mutating action. */
    BLOCKED,
}

/**
 * Read-only status reported by `apex-worker.sh status`. Unknown or missing
 * values fail closed to [ApexAction.BLOCKED] so the UI never offers an action
 * the worker did not explicitly allow.
 */
data class ApexTransactionStatus(
    val present: Boolean,
    val phase: String?,
    val scopeSupported: Boolean,
    val bootChanged: Boolean,
    val running: Boolean,
    val lastResult: String?,
    val action: ApexAction,
    val nativeLibsUnavailable: Boolean,
) {
    /** The worker blocked on its last attempt; evidence is retained on device. */
    val lastAttemptBlocked: Boolean get() = lastResult?.startsWith("BLOCKED:") == true

    /** A restore may be requested; the worker revalidates everything itself. */
    val offersRestore: Boolean
        get() = scopeSupported && (action == ApexAction.RESTORE_REQUIRED || action == ApexAction.RESTORE_OPTIONAL)

    /** Legacy mask/rollback actions do not apply while this transaction exists. */
    val supersedesLegacyActions: Boolean get() = present && action != ApexAction.NONE

    companion object {
        val NONE = ApexTransactionStatus(
            present = false,
            phase = null,
            scopeSupported = false,
            bootChanged = false,
            running = false,
            lastResult = null,
            action = ApexAction.NONE,
            nativeLibsUnavailable = false,
        )

        private val RESTING = setOf("ABORTED", "RESTORED")
        private val INTERRUPTED = setOf(
            "PREPARED", "QUIESCING", "QUIESCED", "PRESERVING", "PRESERVED", "BINDING", "BOUND",
            "STARTING", "ABORTING", "ABORT_STARTING", "REBOOTED",
            "RESTORE_QUIESCING", "RESTORE_UNBINDING", "RESTORE_FACTORY_START", "RESTORE_INSTALLING",
            "RESTORE_STOCK_VERIFIED", "RESTORE_DATA_QUIESCING", "RESTORE_DATA_RETURNING",
            "RESTORE_FINAL_START",
        )
        private val KNOWN = RESTING + INTERRUPTED + "ACTIVE" + "NEW"

        /** Only phase/action pairs the worker can legitimately report. */
        private fun consistent(phase: String, action: ApexAction): Boolean = when (action) {
            ApexAction.NONE -> phase in RESTING
            ApexAction.RESTORE_OPTIONAL -> phase == "ACTIVE"
            ApexAction.RESTORE_REQUIRED -> phase in INTERRUPTED
            ApexAction.WAIT -> phase in KNOWN
            ApexAction.BLOCKED -> true
        }

        /** Worker missing or unreadable: hide legacy actions and offer nothing. */
        val UNAVAILABLE = NONE.copy(present = true, action = ApexAction.BLOCKED)

        fun parse(stdout: String): ApexTransactionStatus? {
            val values = stdout.lineSequence()
                .map(String::trim)
                .filter { it.startsWith("APEX_") && '=' in it }
                .associate { it.substringBefore('=') to it.substringAfter('=') }
            if (values["APEX_WORKER_SCHEMA"] != "1") return null
            val scope = values["APEX_SCOPE"] == "SUPPORTED"
            return when (values["APEX_TXN"]) {
                "NONE" -> NONE.copy(scopeSupported = scope)
                "PRESENT" -> {
                    val phase = values["APEX_PHASE"]?.takeIf { it in KNOWN }
                    val action = values["APEX_ACTION"]
                        ?.let { raw -> ApexAction.entries.firstOrNull { it.name == raw } }
                        ?.takeIf { phase != null && consistent(phase, it) }
                        ?: ApexAction.BLOCKED
                    ApexTransactionStatus(
                        present = true,
                        phase = phase,
                        scopeSupported = scope,
                        bootChanged = values["APEX_BOOT_CHANGED"] == "1",
                        running = values["APEX_RUNNING"] == "1",
                        lastResult = values["APEX_RESULT"]?.takeIf(String::isNotBlank),
                        action = action,
                        nativeLibsUnavailable = values["APEX_LIMITATION"] == "NATIVE_LIBS_UNAVAILABLE",
                    )
                }
                else -> NONE.copy(present = true, scopeSupported = scope, action = ApexAction.BLOCKED)
            }
        }
    }
}
