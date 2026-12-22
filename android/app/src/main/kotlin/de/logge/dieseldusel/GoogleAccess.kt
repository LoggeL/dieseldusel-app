package de.logge.dieseldusel

import android.accounts.Account
import android.app.Activity
import android.content.Intent
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.AuthorizationResult
import com.google.android.gms.auth.api.identity.ClearTokenRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.Scope
import io.flutter.plugin.common.MethodChannel

/**
 * Access tokens for the files this app creates in the user's Google Drive.
 * Play services keep the permission; the app never sees a password and does
 * not store anything itself.
 */
class GoogleAccess(private val activity: Activity) {
    private var pending: MethodChannel.Result? = null
    private val client get() = Identity.getAuthorizationClient(activity)

    fun token(account: String?, interactive: Boolean, choose: Boolean, result: MethodChannel.Result) {
        val request = AuthorizationRequest.builder().setRequestedScopes(listOf(Scope(DRIVE_FILE)))
        if (choose) {
            request.setPrompt(AuthorizationRequest.Prompt.SELECT_ACCOUNT)
        } else if (account != null) {
            request.setAccount(Account(account, "com.google"))
        }
        client.authorize(request.build())
            .addOnSuccessListener { answer ->
                val intent = answer.pendingIntent
                when {
                    !answer.hasResolution() || intent == null -> deliver(answer, result)
                    !interactive -> result.error("SIGN_IN_REQUIRED", null, null)
                    pending != null -> result.error("BUSY", null, null)
                    else -> try {
                        pending = result
                        activity.startIntentSenderForResult(
                            intent.intentSender, REQUEST, null, 0, 0, 0,
                        )
                    } catch (error: Exception) {
                        pending = null
                        result.error("FAILED", null, null)
                    }
                }
            }
            .addOnFailureListener { fail(it, result) }
    }

    fun forget(token: String?, result: MethodChannel.Result) {
        if (token == null) return result.success(null)
        client.clearToken(ClearTokenRequest.builder().setToken(token).build())
            .addOnCompleteListener { result.success(null) }
    }

    /** False if the answer belongs to somebody else. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val result = pending ?: return true
        pending = null
        try {
            deliver(client.getAuthorizationResultFromIntent(data), result)
        } catch (error: ApiException) {
            if (resultCode != Activity.RESULT_OK &&
                error.statusCode != CommonStatusCodes.DEVELOPER_ERROR &&
                error.statusCode != CommonStatusCodes.NETWORK_ERROR
            ) {
                result.error("CANCELLED", null, null)
            } else {
                fail(error, result)
            }
        }
        return true
    }

    private fun deliver(answer: AuthorizationResult, result: MethodChannel.Result) {
        val token = answer.accessToken
        when {
            // Google lets people sign in but leave the box for Drive empty.
            !answer.grantedScopes.contains(DRIVE_FILE) -> result.error("DENIED", null, null)
            token == null -> result.error("FAILED", null, null)
            else -> result.success(token)
        }
    }

    private fun fail(error: Exception, result: MethodChannel.Result) {
        val code = when ((error as? ApiException)?.statusCode) {
            CommonStatusCodes.CANCELED -> "CANCELLED"
            CommonStatusCodes.SIGN_IN_REQUIRED, CommonStatusCodes.RESOLUTION_REQUIRED -> "SIGN_IN_REQUIRED"
            CommonStatusCodes.NETWORK_ERROR, CommonStatusCodes.TIMEOUT -> "NETWORK"
            CommonStatusCodes.DEVELOPER_ERROR -> "NOT_REGISTERED"
            CommonStatusCodes.API_NOT_CONNECTED -> "UNAVAILABLE"
            else -> "FAILED"
        }
        result.error(code, null, null)
    }

    private companion object {
        const val DRIVE_FILE = "https://www.googleapis.com/auth/drive.file"
        const val REQUEST = 7003
    }
}
