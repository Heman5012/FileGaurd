package com.example.fileguard

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.Settings
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

class PhoneStorageHelper(private val activity: Activity) {
    companion object {
        const val CHANNEL = "com.example.fileguard/phone_storage"
        const val SETTINGS_REQUEST_CODE = 9003
        private const val BUFFER_SIZE = 65536
    }

    private var pendingPermissionResult: MethodChannel.Result? = null
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun handleMethodCall(method: String, arguments: Any?, result: MethodChannel.Result): Boolean {
        return when (method) {
            "hasAllFilesAccess" -> {
                result.success(hasAllFilesAccess())
                true
            }
            "requestAllFilesAccess" -> {
                requestAllFilesAccess(result)
                true
            }
            "getInternalStorageRoot" -> {
                result.success(Environment.getExternalStorageDirectory().absolutePath)
                true
            }
            "getAvailableSpaceBytes" -> {
                val args = arguments as? Map<*, *>
                val path = args?.get("path") as? String
                if (path.isNullOrEmpty()) {
                    result.success(0L)
                } else {
                    result.success(getAvailableSpaceBytes(path))
                }
                true
            }
            "moveLocalFileToVault" -> {
                val args = arguments as? Map<*, *>
                val srcPath = args?.get("srcPath") as? String
                val destPath = args?.get("destPath") as? String
                if (srcPath.isNullOrEmpty() || destPath.isNullOrEmpty()) {
                    result.success(mapOf("status" to "failed", "error" to "Missing srcPath or destPath"))
                } else {
                    moveLocalFileToVault(srcPath, destPath, result)
                }
                true
            }
            else -> false
        }
    }

    private fun hasAllFilesAccess(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            true
        }
    }

    private fun requestAllFilesAccess(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            result.success(true)
            return
        }
        if (Environment.isExternalStorageManager()) {
            result.success(true)
            return
        }
        if (pendingPermissionResult != null) {
            result.success(false)
            return
        }

        pendingPermissionResult = result
        val appSpecificIntent = Intent(
            Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
            Uri.parse("package:${activity.packageName}")
        )
        try {
            activity.startActivityForResult(appSpecificIntent, SETTINGS_REQUEST_CODE)
        } catch (_: Exception) {
            try {
                val fallbackIntent = Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
                activity.startActivityForResult(fallbackIntent, SETTINGS_REQUEST_CODE)
            } catch (_: Exception) {
                pendingPermissionResult = null
                result.success(false)
            }
        }
    }

    fun onActivityResult(requestCode: Int): Boolean {
        if (requestCode != SETTINGS_REQUEST_CODE) return false
        val result = pendingPermissionResult
        pendingPermissionResult = null
        result?.success(hasAllFilesAccess())
        return true
    }

    private fun getAvailableSpaceBytes(path: String): Long {
        return try {
            val stat = StatFs(path)
            stat.availableBytes
        } catch (_: Exception) {
            0L
        }
    }

    private fun moveLocalFileToVault(
        srcPath: String,
        destPath: String,
        result: MethodChannel.Result
    ) {
        executor.execute {
            val outcome = executeMove(File(srcPath), File(destPath))
            mainHandler.post { result.success(outcome) }
        }
    }

    private fun executeMove(srcFile: File, destFile: File): Map<String, String> {
        if (!srcFile.exists() || !srcFile.isFile) {
            return mapOf("status" to "failed", "error" to "Source file not found")
        }
        try {
            destFile.parentFile?.mkdirs()
            val srcDigest = MessageDigest.getInstance("SHA-256")
            var srcSize = 0L

            FileInputStream(srcFile).use { inStream ->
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
                if (destFile.exists()) destFile.delete()
                return mapOf("status" to "failed", "error" to "Verification mismatch (size or SHA-256)")
            }

            val deleted = try {
                srcFile.delete()
            } catch (_: Exception) {
                false
            }

            return if (deleted) {
                mapOf("status" to "moved")
            } else {
                mapOf(
                    "status" to "copied_kept",
                    "reason" to "Could not delete original file"
                )
            }
        } catch (e: Exception) {
            if (destFile.exists()) {
                destFile.delete()
            }
            return mapOf("status" to "failed", "error" to (e.message ?: "Move failed"))
        }
    }
}
