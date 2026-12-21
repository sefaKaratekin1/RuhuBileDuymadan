package com.ruhubileduymadan.ruhu_bile_duymadan

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val methodChannelName = "com.ruhubileduymadan/audio"
    private val eventChannelName = "com.ruhubileduymadan/audio_stream"

    private val reqRecordAudio = 1001
    private val reqPickFile = 1002

    private var eventSink: EventChannel.EventSink? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingPickFileResult: MethodChannel.Result? = null

    private lateinit var audioEngine: UltrasonicAudioEngine

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        audioEngine = UltrasonicAudioEngine(
            onPcmChunk = { bytes ->
                eventSink?.success(bytes)
            },
            onError = { message ->
                eventSink?.error("AUDIO_ERROR", message, null)
            }
        )

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName)
            .setMethodCallHandler { call, result ->
                handleMethodCall(call, result)
            }
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "requestMicrophonePermission" -> requestMicPermission(result)
            "getDeviceName" -> {
                val model = Build.MODEL?.trim().orEmpty()
                result.success(if (model.isNotEmpty()) model else "Android Telefon")
            }

            "startListening" -> {
                val hasPerm = Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                    checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                    PackageManager.PERMISSION_GRANTED
                if (!hasPerm) {
                    result.error("PERMISSION_DENIED", "Mikrofon izni verilmedi.", null)
                    return
                }
                val started = audioEngine.startListening(UltrasonicAudioEngine.DEFAULT_SAMPLE_RATE)
                result.success(started)
            }

            "stopListening" -> {
                audioEngine.stopListening()
                result.success(null)
            }

            "playPcm" -> {
                val pcmBytes = call.argument<ByteArray>("pcmBytes")
                val sampleRate = call.argument<Int>("sampleRate")
                    ?: UltrasonicAudioEngine.DEFAULT_SAMPLE_RATE
                if (pcmBytes == null) {
                    result.error("INVALID_ARGS", "pcmBytes eksik.", null)
                    return
                }
                audioEngine.playPcm(pcmBytes, sampleRate) { outcome ->
                    outcome.onSuccess {
                        result.success(true)
                    }.onFailure { err ->
                        result.error("PLAY_ERROR", err.message ?: "Oynatma hatası.", null)
                    }
                }
            }

            "pickFile" -> openDocumentPicker(result)

            "saveFile" -> {
                val name = call.argument<String>("name") ?: "alinan_dosya.bin"
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null) {
                    result.error("INVALID_ARGS", "Dosya verisi eksik.", null)
                    return
                }
                try {
                    val savedLocation = saveReceivedFile(name, bytes)
                    result.success(savedLocation)
                } catch (t: Throwable) {
                    result.error("SAVE_ERROR", t.message ?: "Dosya kaydedilemedi.", null)
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun requestMicPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            result.success(true)
            return
        }
        val granted = checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        if (granted) {
            result.success(true)
            return
        }
        pendingPermissionResult?.success(false)
        pendingPermissionResult = result
        requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), reqRecordAudio)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqRecordAudio) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    private fun openDocumentPicker(result: MethodChannel.Result) {
        pendingPickFileResult?.success(null)
        pendingPickFileResult = result

        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, reqPickFile)
        } catch (t: Throwable) {
            pendingPickFileResult = null
            result.error("PICKER_ERROR", t.message ?: "Dosya seçici açılamadı.", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode != reqPickFile) return
        val callback = pendingPickFileResult ?: return
        pendingPickFileResult = null

        if (resultCode != Activity.RESULT_OK) {
            callback.success(null)
            return
        }

        val uri: Uri = data?.data ?: run {
            callback.success(null)
            return
        }

        try {
            val fileName = resolveDisplayName(uri)
            val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
            if (bytes == null) {
                callback.error("READ_ERROR", "Dosya okunamadı.", null)
                return
            }
            callback.success(
                hashMapOf<String, Any>(
                    "name" to fileName,
                    "bytes" to bytes
                )
            )
        } catch (t: Throwable) {
            callback.error("READ_ERROR", t.message ?: "Dosya okunamadı.", null)
        }
    }

    private fun resolveDisplayName(uri: Uri): String {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        val name = cursor.getString(idx)
                        if (!name.isNullOrBlank()) return name
                    }
                }
            }
        return uri.lastPathSegment?.substringAfterLast('/') ?: "dosya.bin"
    }

    private fun saveReceivedFile(rawName: String, bytes: ByteArray): String {
        val safeName = rawName.replace(Regex("[\\\\/:*?\"<>|]"), "_").ifBlank { "alinan_dosya.bin" }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeName)
                put(MediaStore.Downloads.MIME_TYPE, "application/octet-stream")
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/RuhuBileDuymadan")
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            if (uri != null) {
                contentResolver.openOutputStream(uri)?.use { out ->
                    out.write(bytes)
                }
                return "İndirilenler/RuhuBileDuymadan/$safeName"
            }
        }

        val dir = getExternalFilesDir(Environment.DIRECTORY_DOCUMENTS) ?: filesDir
        val appDir = File(dir, "RuhuBileDuymadan").apply { mkdirs() }
        val target = File(appDir, safeName)
        FileOutputStream(target).use { it.write(bytes) }
        return target.absolutePath
    }

    override fun onDestroy() {
        if (::audioEngine.isInitialized) {
            audioEngine.release()
        }
        super.onDestroy()
    }
}
