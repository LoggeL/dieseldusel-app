package de.logge.dieseldusel

import android.Manifest
import android.content.ContentValues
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

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STORAGE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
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
        private const val STORAGE_PERMISSION_REQUEST = 7001
    }
}
