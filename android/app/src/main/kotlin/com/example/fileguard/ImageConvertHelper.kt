package com.example.fileguard

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class ImageConvertHelper(private val context: Context) {
    companion object {
        const val CHANNEL = "com.example.fileguard/image_convert"
        private const val TAG = "FileGuardImage"
        private const val MAX_DIM = 2000
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun handleMethodCall(method: String, arguments: Any?, result: MethodChannel.Result): Boolean {
        if (method != "convertToUprightJpeg") return false
        val args = arguments as? Map<*, *>
        val srcPath = args?.get("path") as? String
        if (srcPath.isNullOrEmpty()) {
            result.error("missing_file", "No image file path was provided.", null)
            return true
        }
        executor.execute {
            val outcome = convert(File(srcPath))
            mainHandler.post {
                if (outcome.first != null) {
                    result.success(outcome.first)
                } else {
                    result.error(outcome.second ?: "decode_error", outcome.third ?: "Could not read image.", null)
                }
            }
        }
        return true
    }

    private fun convert(srcFile: File): Triple<String?, String?, String?> {
        val ext = srcFile.extension.lowercase()
        val size = if (srcFile.exists()) srcFile.length() else -1L
        if (!srcFile.exists() || !srcFile.isFile || size <= 0L) {
            Log.e(TAG, "Missing or empty image: path=${srcFile.absolutePath}, ext=$ext, size=$size")
            return Triple(null, "missing_file", "Selected image file is missing or empty.")
        }

        val supported = setOf("jpg", "jpeg", "png", "webp", "heic", "heif")
        if (ext.isNotEmpty() && ext !in supported) {
            Log.e(TAG, "Unsupported image format: path=${srcFile.absolutePath}, ext=$ext, size=$size")
            return Triple(
                null,
                "unsupported_format",
                "Unsupported image format (.$ext). Use JPG, PNG, WEBP, or HEIC/HEIF."
            )
        }

        var bitmap: Bitmap? = null
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val source = ImageDecoder.createSource(srcFile)
                bitmap = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    val w = info.size.width
                    val h = info.size.height
                    val maxSide = maxOf(w, h)
                    if (maxSide > MAX_DIM) {
                        val scale = MAX_DIM.toDouble() / maxSide.toDouble()
                        decoder.setTargetSize(
                            (w * scale).toInt().coerceAtLeast(1),
                            (h * scale).toInt().coerceAtLeast(1)
                        )
                    }
                }
            } else {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(srcFile.absolutePath, bounds)
                var sample = 1
                val maxSide = maxOf(bounds.outWidth, bounds.outHeight)
                while (maxSide / sample > MAX_DIM) {
                    sample *= 2
                }
                val opts = BitmapFactory.Options().apply { inSampleSize = sample }
                bitmap = BitmapFactory.decodeFile(srcFile.absolutePath, opts)
            }

            if (bitmap == null) {
                Log.e(TAG, "Bitmap decode returned null: path=${srcFile.absolutePath}, ext=$ext, size=$size")
                return Triple(null, "decode_error", "Could not decode image (.$ext).")
            }

            val outDir = File(context.cacheDir, "face_converted").apply { mkdirs() }
            val outFile = File(outDir, "upright_${System.currentTimeMillis()}_${System.nanoTime()}.jpg")
            FileOutputStream(outFile).use { out ->
                if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 92, out)) {
                    throw IllegalStateException("JPEG compression failed")
                }
            }
            return Triple(outFile.absolutePath, null, null)
        } catch (e: Exception) {
            Log.e(
                TAG,
                "Failed to convert image: path=${srcFile.absolutePath}, ext=$ext, size=$size, error=${e.javaClass.simpleName}: ${e.message}",
                e
            )
            return Triple(
                null,
                "decode_error",
                "Could not read .$ext image (${e.message ?: e.javaClass.simpleName})."
            )
        } finally {
            bitmap?.recycle()
        }
    }
}
