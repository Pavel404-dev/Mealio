package com.mealio.app

import android.app.Activity
import android.os.CancellationSignal
import androidx.core.content.ContextCompat
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Explicit account picker only. The API validates the ID token and its nonce. */
internal class GoogleCredentialChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "tarelino/google")
    private var pending: MethodChannel.Result? = null
    private var signal: CancellationSignal? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "signIn" -> signIn(call.argument("webClientId"), call.argument("nonce"), result)
                "cancel" -> {
                    cancel()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun signIn(clientId: String?, nonce: String?, result: MethodChannel.Result) {
        if (pending != null || clientId.isNullOrBlank() || nonce.isNullOrBlank() ||
            activity.isFinishing || activity.isDestroyed) {
            result.error("unavailable", null, null)
            return
        }
        pending = result
        val cancellation = CancellationSignal()
        signal = cancellation
        try {
            val option = GetSignInWithGoogleOption.Builder(clientId).setNonce(nonce).build()
            val request = GetCredentialRequest.Builder().addCredentialOption(option).build()
            CredentialManager.create(activity).getCredentialAsync(
                activity, request, cancellation, ContextCompat.getMainExecutor(activity),
                object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                    override fun onResult(response: GetCredentialResponse) {
                        if (pending !== result) return
                        val credential = response.credential
                        val token = if (credential is CustomCredential &&
                            credential.type == GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL
                        ) {
                            try {
                                GoogleIdTokenCredential.createFrom(credential.data).idToken
                            } catch (_: Exception) {
                                null
                            }
                        } else null
                        finish(result, token)
                    }

                    override fun onError(e: GetCredentialException) {
                        finish(result, cancelled = e is GetCredentialCancellationException)
                    }
                },
            )
        } catch (_: Exception) {
            // Provider exceptions can contain account details. Expose only fixed statuses.
            finish(result)
        }
    }

    private fun finish(result: MethodChannel.Result, token: String? = null, cancelled: Boolean = false) {
        if (pending !== result) return
        pending = null
        signal = null
        when {
            cancelled -> result.success(null)
            token.isNullOrBlank() -> result.error("unavailable", null, null)
            else -> result.success(token)
        }
    }

    private fun cancel() {
        val cancellation = signal
        pending?.let { finish(it, cancelled = true) }
        cancellation?.cancel()
    }

    fun close() {
        channel.setMethodCallHandler(null)
        cancel()
    }
}
