package com.distributor.daily_collection_app

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/** Private, temporary processing only. Never adds a photo to the gallery. */
class FuelOcrChannel(private val context: Context) {
    private val busy = AtomicBoolean(false)
    private val main = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "com.purva.daily_collection/fuel_ocr")
            .setMethodCallHandler { call, result ->
                if (call.method != "readText") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null || bytes.isEmpty() || bytes.size > 12 * 1024 * 1024) {
                    result.error("INVALID_PHOTO", "Please retake the photo.", null)
                    return@setMethodCallHandler
                }
                if (!busy.compareAndSet(false, true)) {
                    result.error("OCR_BUSY", "Reading the previous photo. Please retry.", null)
                    return@setMethodCallHandler
                }
                thread(name = "fuel-photo-ocr") {
                    var file: File? = null
                    try {
                        file = File.createTempFile("fuel-ocr-", ".jpg", context.cacheDir)
                        file.writeBytes(bytes)
                        // fromFilePath applies the photo's EXIF rotation.
                        val image = InputImage.fromFilePath(context, Uri.fromFile(file))
                        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
                        val temp = file
                        recognizer.process(image)
                            .addOnSuccessListener { text -> result.success(text.text) }
                            .addOnFailureListener { result.error("OCR_FAILED", "Could not read the photo. Please retry.", null) }
                            .addOnCompleteListener {
                                recognizer.close()
                                temp.delete()
                                busy.set(false)
                            }
                    } catch (_: Exception) {
                        file?.delete()
                        busy.set(false)
                        main.post { result.error("OCR_FAILED", "Could not read the photo. Please retry.", null) }
                    }
                }
            }
    }
}
