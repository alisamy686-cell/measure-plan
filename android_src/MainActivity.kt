package com.archmixdesign.measure_plan

import android.content.Intent
import com.google.ar.core.ArCoreApk
import com.google.ar.core.Config
import com.google.ar.core.Session
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingAr: MethodChannel.Result? = null
    private var pendingSurvey: MethodChannel.Result? = null
    private var pendingPick: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "measureplan/ar").setMethodCallHandler { call, result ->
            when (call.method) {
                "isSupported" -> {
                    val a = try {
                        ArCoreApk.getInstance().checkAvailability(this)
                    } catch (e: Exception) {
                        null
                    }
                    result.success(a != null && (a.isSupported || a.isTransient))
                }
                "measure" -> {
                    if (pendingAr != null) {
                        result.error("BUSY", "A measurement is already running", null)
                    } else {
                        pendingAr = result
                        @Suppress("DEPRECATION")
                        startActivityForResult(Intent(this, ArMeasureActivity::class.java), REQ_AR)
                    }
                }
                "surveyRoom" -> {
                    if (pendingSurvey != null || pendingAr != null) {
                        result.error("BUSY", "An AR screen is already open", null)
                    } else {
                        pendingSurvey = result
                        @Suppress("DEPRECATION")
                        startActivityForResult(Intent(this, ArSurveyActivity::class.java), REQ_SURVEY)
                    }
                }
                "deviceCapabilities" -> {
                    val caps = HashMap<String, Any>()
                    val a = try {
                        ArCoreApk.getInstance().checkAvailability(this)
                    } catch (e: Exception) {
                        null
                    }
                    caps["arcore"] = a != null && (a.isSupported || a.isTransient)
                    caps["arcoreInstalled"] = a == ArCoreApk.Availability.SUPPORTED_INSTALLED
                    var depth = false
                    if (a == ArCoreApk.Availability.SUPPORTED_INSTALLED) {
                        try {
                            val s = Session(this)
                            depth = s.isDepthModeSupported(Config.DepthMode.AUTOMATIC)
                            s.close()
                        } catch (e: Exception) {
                            depth = false
                        }
                    }
                    caps["depth"] = depth
                    caps["model"] = "${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}"
                    result.success(caps)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "measureplan/files").setMethodCallHandler { call, result ->
            when (call.method) {
                "pickText" -> {
                    if (pendingPick != null) {
                        result.error("BUSY", "A file picker is already open", null)
                    } else {
                        pendingPick = result
                        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(i, REQ_PICK)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQ_AR -> {
                val r = pendingAr
                pendingAr = null
                if (resultCode == RESULT_OK && data != null && data.hasExtra("cm")) {
                    r?.success(data.getDoubleExtra("cm", 0.0))
                } else {
                    r?.success(null)
                }
            }
            REQ_SURVEY -> {
                val r = pendingSurvey
                pendingSurvey = null
                r?.success(if (resultCode == RESULT_OK) data?.getStringExtra("survey") else null)
            }
            REQ_PICK -> {
                val r = pendingPick
                pendingPick = null
                val uri = data?.data
                if (resultCode != RESULT_OK || uri == null) {
                    r?.success(null)
                    return
                }
                try {
                    val text = contentResolver.openInputStream(uri)?.use { s ->
                        val bytes = s.readBytes()
                        if (bytes.size > MAX_IMPORT_BYTES) throw IllegalStateException("File is too large")
                        String(bytes, Charsets.UTF_8)
                    }
                    r?.success(text)
                } catch (e: Exception) {
                    r?.error("READ_FAILED", e.message ?: "Could not read the file", null)
                }
            }
        }
    }

    override fun onDestroy() {
        // Never leave a Dart future waiting forever (TECHNICAL_AUDIT N2).
        pendingAr?.success(null)
        pendingAr = null
        pendingPick?.success(null)
        pendingPick = null
        pendingSurvey?.success(null)
        pendingSurvey = null
        super.onDestroy()
    }

    companion object {
        private const val REQ_AR = 4711
        private const val REQ_PICK = 4712
        private const val REQ_SURVEY = 4713
        private const val MAX_IMPORT_BYTES = 50 * 1024 * 1024
    }
}
