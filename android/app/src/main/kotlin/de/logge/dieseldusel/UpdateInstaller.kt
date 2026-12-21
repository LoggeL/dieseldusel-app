package de.logge.dieseldusel

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Installs a verified APK over this app. Android itself insists on the same
 * signature. It asks the user the first time; once this app has installed
 * itself, Android 12 and later apply further updates without a prompt.
 */
class UpdateInstaller(private val activity: Activity) {
    private var pending: MethodChannel.Result? = null
    private var session = -1

    fun install(path: String?, result: MethodChannel.Result) {
        // A prompt that was left unanswered must not block a second attempt.
        finish("CANCELLED", null)
        pending = result
        UpdateStatusReceiver.listener = ::onStatus
        Thread {
            try {
                val apk = File(requireNotNull(path)).canonicalFile
                require(apk.isFile &&
                    apk.path.startsWith(activity.cacheDir.canonicalPath + File.separator))
                val id = write(apk)
                activity.runOnUiThread { if (pending === result) commit(id) else abandon(id) }
            } catch (error: Exception) {
                activity.runOnUiThread {
                    if (pending === result) {
                        finish("FAILED", "Android konnte das Update nicht öffnen. Prüfe den freien Speicher.")
                    }
                }
            }
        }.start()
    }

    fun dispose() {
        UpdateStatusReceiver.listener = null
        pending = null
    }

    private fun write(apk: File): Int {
        val installer = activity.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(
            PackageInstaller.SessionParams.MODE_FULL_INSTALL,
        )
        params.setAppPackageName(activity.packageName)
        params.setSize(apk.length())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                session.openWrite("base.apk", 0, apk.length()).use { output ->
                    apk.inputStream().use { it.copyTo(output) }
                    session.fsync(output)
                }
            }
        } catch (error: Exception) {
            abandon(id)
            throw error
        }
        return id
    }

    /** On the main thread, so that [session] is known before Android answers. */
    private fun commit(id: Int) {
        session = id
        val mutable =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        try {
            val status = PendingIntent.getBroadcast(
                activity,
                id,
                Intent(activity, UpdateStatusReceiver::class.java),
                PendingIntent.FLAG_UPDATE_CURRENT or mutable,
            )
            activity.packageManager.packageInstaller.openSession(id).use {
                it.commit(status.intentSender)
            }
        } catch (error: Exception) {
            finish("FAILED", "Android konnte die Installation nicht öffnen.")
        }
    }

    private fun abandon(id: Int) {
        runCatching { activity.packageManager.packageInstaller.abandonSession(id) }
    }

    private fun onStatus(intent: Intent) {
        // Answers for an abandoned session must not end the current one.
        if (session == -1 || intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1) != session) return
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val prompt = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                try {
                    activity.startActivity(requireNotNull(prompt))
                } catch (error: Exception) {
                    finish("FAILED", "Android konnte die Installation nicht öffnen.")
                }
            }
            PackageInstaller.STATUS_SUCCESS -> {
                pending?.success(null)
                pending = null
                session = -1
            }
            PackageInstaller.STATUS_FAILURE_ABORTED -> finish("CANCELLED", null)
            PackageInstaller.STATUS_FAILURE_STORAGE ->
                finish("STORAGE", "Für das Update ist nicht genug Speicher frei.")
            PackageInstaller.STATUS_FAILURE_CONFLICT,
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE ->
                finish("INCOMPATIBLE", "Dieses Update passt nicht zur installierten App. Deine Daten sind unverändert.")
            PackageInstaller.STATUS_FAILURE_BLOCKED ->
                finish("BLOCKED", "Android hat die Installation blockiert.")
            else -> finish("FAILED", "Android konnte das Update nicht installieren.")
        }
    }

    private fun finish(code: String, message: String?) {
        val result = pending
        val old = session
        pending = null
        session = -1
        if (old != -1) abandon(old)
        result?.error(code, message, null)
    }
}

/** Not exported: only the system answers through the PendingIntent above. */
class UpdateStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        listener?.invoke(intent)
    }

    companion object {
        var listener: ((Intent) -> Unit)? = null
    }
}
