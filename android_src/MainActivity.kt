package com.measureplan.measure_plan

import android.content.Intent
import com.google.ar.core.ArCoreApk
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "measureplan/ar")
            .setMethodCallHandler { call, result ->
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
                        if (pending != null) {
                            result.error("BUSY", "A measurement is already running", null)
                        } else {
                            pending = result
                            @Suppress("DEPRECATION")
                            startActivityForResult(Intent(this, ArMeasureActivity::class.java), REQ_AR)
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
        if (requestCode == REQ_AR) {
            val r = pending
            pending = null
            if (resultCode == RESULT_OK && data != null && data.hasExtra("cm")) {
                r?.success(data.getDoubleExtra("cm", 0.0))
            } else {
                r?.success(null)
            }
        }
    }

    companion object {
        private const val REQ_AR = 4711
    }
}
