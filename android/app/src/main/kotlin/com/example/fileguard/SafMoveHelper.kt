package com.example.fileguard

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

class SafMoveHelper(private val activity: Activity) {
    companion object {
        const val CHANNEL = "com.example.fileguard/saf_move"
        const val PICK_REQUEST_CODE = 9002
        private const val BUFFER_SIZE = 65536
    }

    private var pendingPickResult: MethodChannel.Result? = null
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun handleMethodCall(method: String, arguments: Any?, result: MethodChannel.Result): Boolean {
        return when (method) {
            "pickDocumentsForMove" -> {
                pickDocumentsForMove(result)
                true
            }
            "moveDocumentToVault" -> {
                val args = arguments as? Map<*, *>
                val uriString = args?.get("uri") as? String
                val destPath = args?.get("destPath") as? String
                if (uriString.isNullOrEmpty() || destPath.isNullOrEmpty()) {
                    result.success(mapOf("status" to "failed", "error" to "Missing uri or destPath"))
                } else {
                    moveDocumentToVault(uriString, destPath, result)
                }
                true
            }
            else -> false
        }
    }

    private fun pickDocumentsForMove(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("already_active", "Document picker is already active", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )
        }
        pendingPickResult = result
        try {
            activity.startActivityForResult(intent, PICK_REQUEST_CODE)
        } catch (e: Exception) {
            pendingPickResult = null
            result.error("picker_error", e.message ?: "Could not open document picker", null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_REQUEST_CODE) return false
        val result = pendingPickResult
        pendingPickResult = null
        if (result == null) return true

        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(emptyList<Map<String, String>>())
            return true
        }

        val items = mutableListOf<Map<String, String>>()
        val clipData = data.clipData
        if (clipData != null) {
            for (i in 0 until clipData.itemCount) {
                val uri = clipData.getItemAt(i).uri ?: continue
                items.add(mapOf("uri" to uri.toString(), "name" to queryDisplayName(uri)))
            }
        } else {
            val uri = data.data
            if (uri != null) {
                items.add(mapOf("uri" to uri.toString(), "name" to queryDisplayName(uri)))
            }
        }
        result.success(items)
        return true
    }

    private fun queryDisplayName(uri: Uri): String {
        val resolver = activity.contentResolver
        try {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) {
                            val name = cursor.getString(idx)
                            if (!name.isNullOrBlank()) return name
                        }
                    }
                }
        } catch (_: Exception) {
            // Fall back to URI segment below.
        }
        return uri.lastPathSegment?.substringAfterLast('/')?.ifBlank { "imported_file" }
            ?: "imported_file"
    }

    private fun moveDocumentToVault(
        uriString: String,
        destPath: String,
        result: MethodChannel.Result
    ) {
        executor.execute {
            val outcome = executeMove(activity.contentResolver, Uri.parse(uriString), File(destPath))
            mainHandler.post { result.success(outcome) }
        }
    }

    private fun executeMove(
        resolver: ContentResolver,
        uri: Uri,
        destFile: File
    ): Map<String, String> {
        try {
            destFile.parentFile?.mkdirs()
            val srcDigest = MessageDigest.getInstance("SHA-256")
            var srcSize = 0L

            val input = resolver.openInputStream(uri)
                ?: return mapOf("status" to "failed", "error" to "Could not open source file")

            input.use { inStream ->
                FileOutputStream(destFile).use { outStream ->
                    val buffer = ByteArray(BUFFER_SIZE)
                    while (true) {
                        val read = inStream.read(buffer)
                        if (read <= 0) break
                        outStream.write(buffer, 0, read)
                        srcDigest.update(buffer, 0, read)
                        srcSize += read
                    }
                    outStream.fd.sync()
                }
            }

            val destDigest = MessageDigest.getInstance("SHA-256")
            var destSize = 0L
            FileInputStream(destFile).use { copyStream ->
                val buffer = ByteArray(BUFFER_SIZE)
                while (true) {
                    val read = copyStream.read(buffer)
                    if (read <= 0) break
                    destDigest.update(buffer, 0, read)
                    destSize += read
                }
            }

            if (srcSize != destSize || !MessageDigest.isEqual(srcDigest.digest(), destDigest.digest())) {
                destFile.delete()
                return mapOf("status" to "failed", "error" to "Verification mismatch (size or SHA-256)")
            }

            val deleted = try {
                DocumentsContract.deleteDocument(resolver, uri)
            } catch (_: Exception) {
                false
            }

            return if (deleted) {
                mapOf("status" to "moved")
            } else {
                mapOf(
                    "status" to "copied_kept",
                    "reason" to "Source storage does not allow deletion"
                )
            }
        } catch (e: Exception) {
            if (destFile.exists()) {
                destFile.delete()
            }
            return mapOf("status" to "failed", "error" to (e.message ?: "Copy failed"))
        }
    }
}
