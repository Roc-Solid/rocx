package dev.rocx.google

import android.app.Activity
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.OutcomeReceiver
import android.util.Log
import dev.rocx.phone.Rocx

/**
 * Google's own account sheet for the app's "Sign in with Google" (D-150): Android's Credential
 * Manager (the framework's `android.credentials`, Android 14 and later; no library), asked for a
 * Google ID token, which Google Play services gives. Built into an app's APK as a dex of its own only
 * when the app asks for it (its android/app.properties' `google`); the shell finds it by name.
 *
 * The request is the one Google's `googleid` library (1.2.1) builds for its `GetGoogleIdOption`,
 * which androidx's Credential Manager hands the framework on Android 14 and later: the credential
 * type and the bundle keys below, read from that library's classes. Any account on the phone
 * (`FILTER_BY_AUTHORIZED_ACCOUNTS` off), never chosen for the person (`AUTO_SELECT` off).
 */
object Google {
    private const val TYPE = "com.google.android.libraries.identity.googleid.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL"
    private const val KEYS = "com.google.android.libraries.identity.googleid."

    /** Whether this phone can show the sheet: Android 14 or later (Credential Manager). */
    @JvmStatic fun available(): Boolean = Build.VERSION.SDK_INT >= 34

    /**
     * The sheet shown over `activity`, asking for an ID token for `clientId` (the server's web
     * client: the token's audience) carrying `nonce`. Its outcome goes to the host
     * (`Rocx.ask("google-signed", …)`): `token`, `cancel` (the person closed it), or `failed` (no
     * Google account on the phone, Google refusing the app's package or key, anything else), on the
     * main thread. Whether it could be shown.
     */
    @JvmStatic fun signIn(activity: Activity, clientId: String, nonce: String): Boolean {
        if (!available()) return false
        return try {
            Sheet.show(activity, clientId, nonce)
            true
        } catch (failure: Exception) {
            Rocx.say(Log.WARN, "Google's sheet couldn't be shown: ${failure.message}")
            false
        }
    }

    /** The option's bundle: what `GetGoogleIdOption` puts in it, with androidx's own two keys. */
    internal fun option(clientId: String, nonce: String): Bundle {
        val data = Bundle()
        data.putString("${KEYS}BUNDLE_KEY_SERVER_CLIENT_ID", clientId)
        data.putString("${KEYS}BUNDLE_KEY_NONCE", nonce)
        data.putBoolean("${KEYS}BUNDLE_KEY_FILTER_BY_AUTHORIZED_ACCOUNTS", false)
        data.putString("${KEYS}BUNDLE_KEY_LINKED_SERVICE_ID", null)
        data.putStringArrayList("${KEYS}BUNDLE_KEY_ID_TOKEN_DEPOSITION_SCOPES", null)
        data.putBoolean("${KEYS}BUNDLE_KEY_REQUEST_VERIFIED_PHONE_NUMBER", false)
        data.putBoolean("${KEYS}BUNDLE_KEY_AUTO_SELECT_ENABLED", false)
        data.putString("${KEYS}BUNDLE_KEY_HOSTED_DOMAIN_FILTER", null)
        data.putBoolean("androidx.credentials.BUNDLE_KEY_IS_AUTO_SELECT_ALLOWED", false)
        data.putInt("androidx.credentials.BUNDLE_KEY_TYPE_PRIORITY_VALUE", 500)
        return data
    }

    internal const val TYPE_ID_TOKEN = TYPE
    internal const val ID_TOKEN = "${KEYS}BUNDLE_KEY_ID_TOKEN"
}

/**
 * The framework's Credential Manager (API 34), in a class of its own: loaded only on a phone that
 * has it, so an older phone never resolves `android.credentials`.
 */
internal object Sheet {
    fun show(activity: Activity, clientId: String, nonce: String) {
        val data = Google.option(clientId, nonce)
        val option = android.credentials.CredentialOption.Builder(Google.TYPE_ID_TOKEN, data, Bundle(data))
            .setIsSystemProviderRequired(true)
            .build()
        val metadata = Bundle()
        metadata.putBoolean("androidx.credentials.BUNDLE_KEY_PREFER_IDENTITY_DOC_UI", false)
        metadata.putBoolean("androidx.credentials.BUNDLE_KEY_PREFER_IMMEDIATELY_AVAILABLE_CREDENTIALS", false)
        val request = android.credentials.GetCredentialRequest.Builder(metadata).addCredentialOption(option).build()
        val manager = activity.getSystemService(android.credentials.CredentialManager::class.java)
            ?: throw IllegalStateException("no Credential Manager")
        val shown = android.os.SystemClock.uptimeMillis()
        manager.getCredential(activity, request, CancellationSignal(), activity.mainExecutor, object : OutcomeReceiver<android.credentials.GetCredentialResponse, android.credentials.GetCredentialException> {
            override fun onResult(response: android.credentials.GetCredentialResponse) {
                val credential = response.credential
                val token = if (credential.type == Google.TYPE_ID_TOKEN) credential.data.getString(Google.ID_TOKEN) else null
                if (token.isNullOrEmpty()) {
                    Rocx.ask("google-signed", "failed\nGoogle's sheet gave a ${credential.type}, not an ID token")
                } else {
                    Rocx.say(Log.INFO, "Google's sheet gave an ID token in ${android.os.SystemClock.uptimeMillis() - shown} ms")
                    Rocx.ask("google-signed", "token\n$token")
                }
            }

            override fun onError(error: android.credentials.GetCredentialException) {
                if (error.type == android.credentials.GetCredentialException.TYPE_USER_CANCELED) {
                    Rocx.ask("google-signed", "cancel\n")
                } else {
                    Rocx.ask("google-signed", "failed\n${error.type.substringAfterLast('.')}: ${error.message}")
                }
            }
        })
    }
}
