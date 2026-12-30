package com.example.fileguard

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// local_auth needs FlutterFragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    private val credentialChannel = "com.example.fileguard/device_credential"
    private val credentialRequestCode = 9001
    private var pendingCredentialResult: MethodChannel.Result? = null
    private lateinit var safMoveHelper: SafMoveHelper
    private lateinit var phoneStorageHelper: PhoneStorageHelper
    private lateinit var imageConvertHelper: ImageConvertHelper

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        safMoveHelper = SafMoveHelper(this)
        phoneStorageHelper = PhoneStorageHelper(this)
        imageConvertHelper = ImageConvertHelper(this)
        // Blocks screenshots and hides the preview in recent apps.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, credentialChannel)
            .setMethodCallHandler { call, result ->
                if (call.method == "authenticateDeviceCredential") {
                    val reason = call.argument<String>("reason")
                        ?: "Enter your phone lock screen password to unlock FileGuard"
                    authenticateWithDeviceCredential(reason, result)
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SafMoveHelper.CHANNEL)
            .setMethodCallHandler { call, result ->
                if (!safMoveHelper.handleMethodCall(call.method, call.arguments, result)) {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PhoneStorageHelper.CHANNEL)
            .setMethodCallHandler { call, result ->
                if (!phoneStorageHelper.handleMethodCall(call.method, call.arguments, result)) {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ImageConvertHelper.CHANNEL)
            .setMethodCallHandler { call, result ->
                if (!imageConvertHelper.handleMethodCall(call.method, call.arguments, result)) {
                    result.notImplemented()
                }
            }
    }

    private fun authenticateWithDeviceCredential(reason: String, result: MethodChannel.Result) {
        val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        if (!keyguard.isDeviceSecure) {
            result.success(false)
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            var replied = false
            val executor = ContextCompat.getMainExecutor(this)
            val prompt = BiometricPrompt(
                this,
                executor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(
                        authResult: BiometricPrompt.AuthenticationResult
                    ) {
                        if (!replied) {
                            replied = true
                            result.success(true)
                        }
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                        if (!replied) {
                            replied = true
                            result.success(false)
                        }
                    }
                }
            )
            val info = BiometricPrompt.PromptInfo.Builder()
                .setTitle("Unlock FileGuard")
                .setDescription(reason)
                .setAllowedAuthenticators(BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                .build()
            prompt.authenticate(info)
        } else {
            if (pendingCredentialResult != null) {
                result.success(false)
                return
            }
            @Suppress("DEPRECATION")
            val intent: Intent? = keyguard.createConfirmDeviceCredentialIntent(
                "Unlock FileGuard",
                reason
            )
            if (intent == null) {
                result.success(false)
                return
            }
            pendingCredentialResult = result
            @Suppress("DEPRECATION")
            startActivityForResult(intent, credentialRequestCode)
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == credentialRequestCode) {
            pendingCredentialResult?.success(resultCode == Activity.RESULT_OK)
            pendingCredentialResult = null
            return
        }
        if (safMoveHelper.onActivityResult(requestCode, resultCode, data)) {
            return
        }
        if (phoneStorageHelper.onActivityResult(requestCode)) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
