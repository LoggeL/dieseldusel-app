package de.logge.dieseldusel

import android.Manifest
import android.content.ContentValues
import android.content.Intent
import android.provider.OpenableColumns
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

class MainActivity : FlutterActivity() {

    private data class PendingExport(
        val filename: String,
        val content: String,
        val result: MethodChannel.Result,
    )

    private var pendingExport: PendingExport? = null

    private data class PendingBackup(val file: File, val result: MethodChannel.Result)
    private var pendingBackup: PendingBackup? = null

    private var updateInstaller: UpdateInstaller? = null
    private var googleAccess: GoogleAccess? = null

    override fun onDestroy() {
        updateInstaller?.dispose()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val installer = UpdateInstaller(this).also { updateInstaller = it }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "install" -> installer.install(call.argument<String>("path"), result)
                    else -> result.notImplemented()
                }
            }
        val google = GoogleAccess(this).also { googleAccess = it }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, GOOGLE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "token" -> google.token(
                        call.argument<String>("account"),
                        call.argument<Boolean>("interactive") == true,
                        call.argument<Boolean>("choose") == true,
                        result,
                    )
                    "forget" -> google.forget(call.argument<String>("token"), result)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STORAGE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveBackup" -> chooseBackupTarget(call.argument<String>("path"), result)
                    "saveToDownloads" -> {
                        val filename = call.argument<String>("filename") ?: "export.csv"
                        val content = call.argument<String>("content") ?: ""
                        if (
                            Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
                            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
                                PackageManager.PERMISSION_GRANTED
                        ) {
                            if (pendingExport != null) {
                                result.error("EXPORT_BUSY", "Ein Export läuft bereits.", null)
                            } else {
                                pendingExport = PendingExport(filename, content, result)
                                requestPermissions(
                                    arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                                    STORAGE_PERMISSION_REQUEST,
                                )
                            }
                        } else {
                            completeExport(filename, content, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Forward only the path over the channel. The picker lets the user choose
    // a local folder or another document provider without a storage permission.
    private fun chooseBackupTarget(path: String?, result: MethodChannel.Result) {
        if (pendingBackup != null) {
            result.error("EXPORT_BUSY", "Ein Backup läuft bereits.", null)
            return
        }
        try {
            val file = File(requireNotNull(path)).canonicalFile
            require(file.isFile && file.extension == "zip" &&
                file.path.startsWith(cacheDir.canonicalPath + File.separator))
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/zip"
                putExtra(Intent.EXTRA_TITLE, file.name)
            }
            pendingBackup = PendingBackup(file, result)
            startActivityForResult(intent, BACKUP_REQUEST)
        } catch (error: Exception) {
            pendingBackup = null
            result.error("SAVE_FAILED", "Speicherort konnte nicht gewählt werden.", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (googleAccess?.onActivityResult(requestCode, resultCode, data) == true) return
        if (requestCode != BACKUP_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val export = pendingBackup ?: return
        pendingBackup = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            export.result.success(null)
            return
        }
        Thread {
            try {
                val source = export.file
                val output = contentResolver.openOutputStream(uri, "w")
                    ?: throw IOException("Speicherort nicht verfügbar.")
                val count = output.use { out -> source.inputStream().use { it.copyTo(out) } }
                if (count != source.length()) throw IOException("Datei unvollständig.")
                val name = runCatching {
                    contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME),
                        null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
                }.getOrNull()
                runOnUiThread { export.result.success(name ?: source.name) }
            } catch (error: Exception) {
                runOnUiThread {
                    export.result.error("SAVE_FAILED",
                        "Backup unvollständig. Prüfe den freien Speicher und versuche es erneut.", null)
                }
            }
        }.start()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != STORAGE_PERMISSION_REQUEST) return

        val export = pendingExport ?: return
        pendingExport = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            completeExport(export.filename, export.content, export.result)
        } else {
            export.result.error(
                "PERMISSION_DENIED",
                "Ohne Speicherberechtigung kann die Datei nicht in Downloads gespeichert werden.",
                null,
            )
        }
    }

    private fun completeExport(
        filename: String,
        content: String,
        result: MethodChannel.Result,
    ) {
        try {
            result.success(saveToDownloads(filename, content))
        } catch (error: Exception) {
            result.error("SAVE_FAILED", error.message, null)
        }
    }

    private fun saveToDownloads(filename: String, content: String): String {
        val safeFilename = File(filename).name.ifBlank { "export.csv" }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeFilename)
                val mime = if (safeFilename.endsWith(".json")) "application/json" else "text/csv"
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IOException("Die Exportdatei konnte nicht angelegt werden.")
            try {
                val stream = resolver.openOutputStream(uri)
                    ?: throw IOException("Die Exportdatei konnte nicht geöffnet werden.")
                stream.use { it.write(content.toByteArray(Charsets.UTF_8)) }
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                if (resolver.update(uri, values, null, null) <= 0) {
                    throw IOException("Die Exportdatei konnte nicht veröffentlicht werden.")
                }
                "/storage/emulated/0/Download/$safeFilename"
            } catch (error: Exception) {
                resolver.delete(uri, null, null)
                throw error
            }
        } else {
            val downloadsDir = Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOWNLOADS
            )
            if (!downloadsDir.exists() && !downloadsDir.mkdirs()) {
                throw IOException("Der Download-Ordner konnte nicht angelegt werden.")
            }
            val file = File(downloadsDir, safeFilename)
            if (!file.createNewFile()) {
                throw IOException("Eine Datei dieses Namens ist bereits vorhanden.")
            }
            try {
                FileOutputStream(file).use { it.write(content.toByteArray(Charsets.UTF_8)) }
                file.absolutePath
            } catch (error: IOException) {
                file.delete()
                throw error
            }
        }
    }

    companion object {
        private const val STORAGE_CHANNEL = "dieseldusel/storage"
        private const val GOOGLE_CHANNEL = "dieseldusel/google"
        private const val UPDATE_CHANNEL = "dieseldusel/updates"
        private const val STORAGE_PERMISSION_REQUEST = 7001
        private const val BACKUP_REQUEST = 7002
    }
}
