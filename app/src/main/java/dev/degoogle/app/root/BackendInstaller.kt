package dev.degoogle.app.root

import android.content.Context
import android.util.Log
import java.io.File
import java.security.MessageDigest

/**
 * Copies the root scripts from `assets/root/` to the app filesDir and ensures
 * the content has not been tampered with (compared against the asset on each run).
 */
class BackendInstaller(private val context: Context) {

    companion object {
        private const val TAG = "DeGoogle.Backend"
        private const val ASSET = "root/degoogle.sh"
        private const val FILE_NAME = "degoogle.sh"
        private const val APEX_ASSET = "root/apex-worker.sh"
        private const val APEX_FILE_NAME = "apex-worker.sh"
    }

    /** Path to the installed backend (or null if installation failed). */
    fun ensureInstalled(): File? = install(ASSET, FILE_NAME)

    /** Path to the installed Android 17 GMS APEX worker (or null). */
    fun ensureApexWorkerInstalled(): File? = install(APEX_ASSET, APEX_FILE_NAME)

    private fun install(asset: String, fileName: String): File? = runCatching {
        val target = File(context.filesDir, fileName)
        val assetBytes = context.assets.open(asset).use { it.readBytes() }
        val needWrite = !target.exists() ||
            !target.readBytes().contentEquals(assetBytes)
        if (needWrite) {
            target.writeBytes(assetBytes)
            target.setExecutable(true, false)
            target.setReadable(true, false)
            target.setWritable(true, true)
            Log.i(TAG, "$fileName installed at ${target.absolutePath} (${assetBytes.size} bytes)")
        }
        target
    }.onFailure { Log.e(TAG, "failed to install $fileName", it) }.getOrNull()

    fun sha256(data: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }
}
