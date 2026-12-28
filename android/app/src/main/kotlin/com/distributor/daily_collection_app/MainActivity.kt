package com.distributor.daily_collection_app

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.telephony.SmsManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val SMS_CHANNEL = "com.purva.daily_collection/sms"
        private const val REQUEST_SEND_SMS_CODE = 4201
    }

    private var pendingSmsPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        FuelOcrChannel(applicationContext).register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SMS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isSupported" -> {
                        val supported = packageManager.hasSystemFeature(
                            PackageManager.FEATURE_TELEPHONY
                        )
                        result.success(supported)
                    }

                    "hasPermission" -> {
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.SEND_SMS
                        ) == PackageManager.PERMISSION_GRANTED
                        result.success(granted)
                    }

                    "requestPermission" -> {
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.SEND_SMS
                        ) == PackageManager.PERMISSION_GRANTED
                        if (granted) {
                            result.success(true)
                        } else {
                            pendingSmsPermissionResult?.success(false)
                            pendingSmsPermissionResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.SEND_SMS),
                                REQUEST_SEND_SMS_CODE
                            )
                        }
                    }

                    "sendSms" -> {
                        val phone = call.argument<String>("phone")?.trim().orEmpty()
                        val message = call.argument<String>("message")?.trim().orEmpty()
                        if (phone.isEmpty() || message.isEmpty()) {
                            result.error("INVALID_ARGS", "Phone and message are required", null)
                            return@setMethodCallHandler
                        }
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.SEND_SMS
                        ) == PackageManager.PERMISSION_GRANTED
                        if (!granted) {
                            result.error("NO_PERMISSION", "SEND_SMS permission is not granted", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val smsManager: SmsManager? =
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                    getSystemService(SmsManager::class.java)
                                } else {
                                    @Suppress("DEPRECATION")
                                    SmsManager.getDefault()
                                }
                            if (smsManager == null) {
                                result.error("NO_SMS_SERVICE", "SIM / SMS service unavailable", null)
                                return@setMethodCallHandler
                            }
                            val parts = smsManager.divideMessage(message)
                            if (parts.size > 1) {
                                smsManager.sendMultipartTextMessage(
                                    phone,
                                    null,
                                    parts,
                                    null,
                                    null
                                )
                            } else {
                                smsManager.sendTextMessage(
                                    phone,
                                    null,
                                    message,
                                    null,
                                    null
                                )
                            }
                            result.success(
                                mapOf("ok" to true, "parts" to parts.size)
                            )
                        } catch (e: Exception) {
                            result.error(
                                "SMS_FAILED",
                                e.localizedMessage ?: "Failed to send SMS",
                                null
                            )
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (requestCode == REQUEST_SEND_SMS_CODE) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingSmsPermissionResult?.success(granted)
            pendingSmsPermissionResult = null
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }
}
