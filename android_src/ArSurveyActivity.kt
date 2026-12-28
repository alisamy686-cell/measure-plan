package com.archmixdesign.measure_plan

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.PointF
import android.opengl.GLES20
import android.opengl.GLSurfaceView
import android.opengl.Matrix
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import com.google.ar.core.Anchor
import com.google.ar.core.ArCoreApk
import com.google.ar.core.Config
import com.google.ar.core.Frame
import com.google.ar.core.Plane
import com.google.ar.core.Pose
import com.google.ar.core.Session
import com.google.ar.core.TrackingState
import com.google.ar.core.exceptions.CameraNotAvailableException
import com.google.ar.core.exceptions.UnavailableDeviceNotCompatibleException
import com.google.ar.core.exceptions.UnavailableUserDeclinedInstallationException
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.abs
import kotlin.math.sqrt

/**
 * AR room survey (V2 D4). One ARCore session per room.
 * 1. Lock the floor once (a detected horizontal plane facing up).
 * 2. Aim the reticle at each floor corner and tap "Add point": the centre
 *    ray is intersected with the floor plane (also beyond the detected
 *    patch, which is flagged), 15 frames are averaged and their spread kept.
 * 3. "Close room" within 25 cm of P1 (or any time with ≥ 3 points), then
 *    "Confirm". One JSON result goes back to Flutter; raw metres are kept.
 * Quality is a rule, never a percentage: HIGH / VERIFY / LOW.
 */
class ArSurveyActivity : Activity(), GLSurfaceView.Renderer {
    private lateinit var glView: GLSurfaceView
    private lateinit var overlay: SurveyOverlay
    private lateinit var status: TextView
    private lateinit var lockBtn: Button
    private lateinit var addBtn: Button
    private lateinit var closeBtn: Button
    private lateinit var confirmBtn: Button

    private var session: Session? = null
    private var installRequested = false
    private val bg = BackgroundRenderer()
    @Volatile private var viewW = 0
    @Volatile private var viewH = 0
    @Volatile private var displayChanged = true
    private var depthSupported = false

    // requests from the UI thread, handled on the GL thread
    @Volatile private var lockRequested = false
    @Volatile private var addRequested = false
    @Volatile private var undoRequested = false
    @Volatile private var resetRequested = false
    @Volatile private var closeRequested = false
    @Volatile private var confirmRequested = false

    // GL-thread state
    private var floor: Plane? = null
    private var floorY = 0f
    private var floorPlaneId = ""
    private var drift = 0f
    private var closed = false
    private var trackingInterrupted = false
    private val points = mutableListOf<SurveyPoint>()
    private val anchors = mutableListOf<Anchor>()
    private var capture: MutableList<FloatArray>? = null
    private var captureOnPlane = true
    private var captureLostTracking = false
    private val warnings = mutableListOf<String>()
    private var seq = 0

    private class SurveyPoint(
        val id: String, val seq: Int, val x: Float, val y: Float, val z: Float,
        val t: Long, val planeId: String, val onPlane: Boolean, val spreadCm: Double,
        val distM: Double, val quality: String, val driftCm: Double,
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val match = ViewGroup.LayoutParams.MATCH_PARENT
        val wrap = ViewGroup.LayoutParams.WRAP_CONTENT

        val root = FrameLayout(this)
        glView = GLSurfaceView(this).apply {
            preserveEGLContextOnPause = true
            setEGLContextClientVersion(2)
            setEGLConfigChooser(8, 8, 8, 8, 16, 0)
            setRenderer(this@ArSurveyActivity)
            renderMode = GLSurfaceView.RENDERMODE_CONTINUOUSLY
        }
        root.addView(glView, match, match)
        overlay = SurveyOverlay(this)
        root.addView(overlay, match, match)

        status = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 16f
            gravity = Gravity.CENTER
            setBackgroundColor(0xCC121212.toInt())
            setPadding(32, 72, 32, 28)
            text = "Move the phone slowly over the floor…"
        }
        root.addView(status, FrameLayout.LayoutParams(match, wrap, Gravity.TOP))

        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(0xCC121212.toInt())
            setPadding(12, 12, 12, 48)
        }
        fun row(): LinearLayout = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }.also { panel.addView(it) }
        fun btn(r: LinearLayout, t: String, gold: Boolean = false, f: () -> Unit): Button = Button(this).apply {
            text = t
            isAllCaps = false
            if (gold) {
                setBackgroundColor(GOLD)
                setTextColor(BLACK)
            }
            setOnClickListener { f() }
        }.also { r.addView(it, LinearLayout.LayoutParams(0, wrap, 1f).apply { setMargins(6, 6, 6, 6) }) }

        val r1 = row()
        btn(r1, "Cancel") { setResult(RESULT_CANCELED); finish() }
        btn(r1, "Reset") { resetRequested = true }
        btn(r1, "Undo point") { undoRequested = true }
        val r2 = row()
        lockBtn = btn(r2, "Lock floor", gold = true) { lockRequested = true }
        addBtn = btn(r2, "Add point", gold = true) { addRequested = true }
        closeBtn = btn(r2, "Close room") { closeRequested = true }
        confirmBtn = btn(r2, "Confirm", gold = true) { confirmRequested = true }
        addBtn.visibility = View.GONE
        closeBtn.visibility = View.GONE
        confirmBtn.visibility = View.GONE
        root.addView(panel, FrameLayout.LayoutParams(match, wrap, Gravity.BOTTOM))
        setContentView(root)
    }

    private fun fail(msg: String) {
        Toast.makeText(this, msg, Toast.LENGTH_LONG).show()
        setResult(RESULT_CANCELED)
        finish()
    }

    override fun onResume() {
        super.onResume()
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.CAMERA), 1)
            return
        }
        if (session == null) {
            try {
                if (ArCoreApk.getInstance().requestInstall(this, !installRequested) ==
                    ArCoreApk.InstallStatus.INSTALL_REQUESTED
                ) {
                    installRequested = true
                    return
                }
                val s = Session(this)
                val cfg = Config(s)
                cfg.focusMode = Config.FocusMode.AUTO
                cfg.planeFindingMode = Config.PlaneFindingMode.HORIZONTAL
                cfg.updateMode = Config.UpdateMode.LATEST_CAMERA_IMAGE
                depthSupported = s.isDepthModeSupported(Config.DepthMode.AUTOMATIC)
                if (depthSupported) cfg.depthMode = Config.DepthMode.AUTOMATIC
                s.configure(cfg)
                session = s
            } catch (e: UnavailableUserDeclinedInstallationException) {
                fail("Google Play Services for AR is required"); return
            } catch (e: UnavailableDeviceNotCompatibleException) {
                fail("This phone does not support AR"); return
            } catch (e: Exception) {
                fail("AR is not available: ${e.message}"); return
            }
        }
        try {
            session?.resume()
        } catch (e: CameraNotAvailableException) {
            session = null
            fail("Camera is not available"); return
        }
        glView.onResume()
        displayChanged = true
    }

    override fun onPause() {
        super.onPause()
        glView.onPause()
        session?.pause()
    }

    override fun onDestroy() {
        for (a in anchors) a.detach()
        anchors.clear()
        session?.close()
        session = null
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(code: Int, perms: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, perms, results)
        if (results.isEmpty() || results[0] != PackageManager.PERMISSION_GRANTED) {
            fail("Camera permission is required for the AR survey")
        }
    }

    // ------------------------------------------------------------------ GL
    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        GLES20.glClearColor(0f, 0f, 0f, 1f)
        bg.create()
    }

    override fun onSurfaceChanged(gl: GL10?, width: Int, height: Int) {
        GLES20.glViewport(0, 0, width, height)
        viewW = width
        viewH = height
        displayChanged = true
    }

    override fun onDrawFrame(gl: GL10?) {
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT or GLES20.GL_DEPTH_BUFFER_BIT)
        val s = session ?: return
        if (viewW == 0) return
        if (displayChanged) {
            @Suppress("DEPRECATION")
            s.setDisplayGeometry(windowManager.defaultDisplay.rotation, viewW, viewH)
            displayChanged = false
        }
        s.setCameraTextureName(bg.textureId)
        val frame: Frame = try { s.update() } catch (e: Exception) { return }
        bg.draw(frame)
        val cam = frame.camera

        if (resetRequested) {
            resetRequested = false
            for (a in anchors) a.detach()
            anchors.clear()
            points.clear()
            closed = false
            capture = null
            trackingInterrupted = false
            warnings.clear()
            seq = 0
        }
        if (undoRequested) {
            undoRequested = false
            if (closed) {
                closed = false
            } else if (points.isNotEmpty()) {
                points.removeAt(points.size - 1)
                anchors.removeAt(anchors.size - 1).detach()
            }
        }

        if (cam.trackingState != TrackingState.TRACKING) {
            if (points.isNotEmpty()) trackingInterrupted = true
            if (capture != null) captureLostTracking = true
            ui("Tracking lost – move the phone slowly, keep the floor in view", null)
            return
        }

        val view = FloatArray(16)
        val proj = FloatArray(16)
        val vp = FloatArray(16)
        cam.getViewMatrix(view, 0)
        cam.getProjectionMatrix(proj, 0, 0.05f, 100f)
        Matrix.multiplyMM(vp, 0, proj, 0, view, 0)

        // ---- floor lock
        if (floor == null) {
            val hit = frame.hitTest(viewW / 2f, viewH / 2f).firstOrNull { h ->
                val t = h.trackable
                t is Plane && t.type == Plane.Type.HORIZONTAL_UPWARD_FACING && t.isPoseInPolygon(h.hitPose)
            }
            if (lockRequested) {
                lockRequested = false
                if (hit != null) {
                    val p = hit.trackable as Plane
                    floor = p
                    floorY = hit.hitPose.ty()
                    floorPlaneId = Integer.toHexString(System.identityHashCode(p))
                }
            }
            if (floor == null) {
                ui(if (hit != null) "Floor found. Tap Lock floor." else "Aim at the floor and move slowly until it is found…",
                    if (hit != null) project(vp, hit.hitPose.tx(), hit.hitPose.ty(), hit.hitPose.tz()) else null)
                return
            }
        }
        val fl = floor!!
        drift = (fl.subsumedBy ?: fl).centerPose.ty() - floorY
        val driftWarn = abs(drift) > 0.02f

        // ---- centre ray ∩ floor plane
        val ray = centreRay(vp)
        var target: FloatArray? = null
        var reject: String? = null
        if (ray == null) {
            reject = "Aim lower – the centre does not reach the floor"
        } else {
            val (o, d) = ray
            if (d[1] >= -1e-4f) {
                reject = "Aim lower – the centre does not reach the floor"
            } else {
                val t = (floorY - o[1]) / d[1]
                if (t <= 0f) {
                    reject = "Aim lower – the centre does not reach the floor"
                } else {
                    val p = floatArrayOf(o[0] + d[0] * t, floorY, o[2] + d[2] * t)
                    val cp = cam.pose
                    val dist = sqrt(sq(p[0] - cp.tx()) + sq(p[1] - cp.ty()) + sq(p[2] - cp.tz()))
                    if (dist > 6f) reject = "Too far (more than 6 m) – move closer" else target = p
                }
            }
        }
        val onPlane = target != null && (fl.subsumedBy ?: fl).isPoseInPolygon(Pose.makeTranslation(target[0], target[1], target[2]))

        // ---- capture (15 frames)
        val cap = capture
        if (cap != null) {
            if (target == null) {
                capture = null
                toast(reject ?: "Point rejected")
            } else {
                cap.add(target)
                captureOnPlane = captureOnPlane && onPlane
                if (cap.size >= 15) {
                    capture = null
                    finishCapture(cap, cam.pose, driftWarn)
                }
            }
        } else if (addRequested) {
            addRequested = false
            when {
                closed -> toast("The room is closed. Undo to add more points.")
                target == null -> toast(reject ?: "Point rejected")
                else -> {
                    capture = mutableListOf()
                    captureOnPlane = true
                    captureLostTracking = false
                }
            }
        }

        if (closeRequested) {
            closeRequested = false
            if (points.size >= 3) closed = true else toast("Add at least 3 corners first.")
        }
        if (confirmRequested) {
            confirmRequested = false
            if (closed && points.size >= 3) {
                val json = result(driftWarn)
                runOnUiThread {
                    setResult(RESULT_OK, Intent().putExtra("survey", json))
                    finish()
                }
                return
            }
        }

        // ---- overlay + status
        val screen = anchors.mapNotNull { a ->
            val p = a.pose
            project(vp, p.tx(), p.ty(), p.tz())
        }
        val reticle = target?.let { project(vp, it[0], it[1], it[2]) }
        var nearStart = false
        val msg = StringBuilder()
        if (capture != null) {
            msg.append("Hold still… ${capture!!.size}/15")
        } else if (closed) {
            msg.append(String.format(Locale.US, "Room closed · %d corners · %.2f m². Confirm, or Undo.", points.size, area()))
        } else if (target == null) {
            msg.append(reject)
        } else {
            val last = points.lastOrNull()
            if (last == null) {
                msg.append("Aim at the first floor corner and tap Add point")
            } else {
                val len = sqrt(sq(target[0] - last.x) + sq(target[2] - last.z)) * 100
                msg.append(String.format(Locale.US, "Wall %d: %.1f cm", points.size, len))
                val first = points.first()
                if (points.size >= 3 && sqrt(sq(target[0] - first.x) + sq(target[2] - first.z)) <= 0.25f) {
                    nearStart = true
                    msg.append("\nClose room? You are near P1.")
                }
            }
            if (!onPlane) msg.append("\nBeyond the detected floor – check this point")
        }
        if (driftWarn) msg.append(String.format(Locale.US, "\nFloor moved %.1f cm – results need checking", abs(drift) * 100))
        ui(msg.toString(), reticle, screen, nearStart)
    }

    private fun finishCapture(cap: List<FloatArray>, cam: Pose, driftWarn: Boolean) {
        var mx = 0.0; var mz = 0.0
        for (p in cap) { mx += p[0]; mz += p[2] }
        mx /= cap.size; mz /= cap.size
        var spread = 0.0
        for (p in cap) spread = maxOf(spread, sqrt(sq((p[0] - mx).toFloat()) + sq((p[2] - mz).toFloat())).toDouble())
        val spreadCm = spread * 100
        if (spreadCm > 5.0) {
            toast(String.format(Locale.US, "Point rejected: unsteady (%.1f cm). Hold the phone still.", spreadCm))
            return
        }
        if (captureLostTracking) {
            toast("Point rejected: tracking was lost while capturing.")
            return
        }
        val x = mx.toFloat(); val z = mz.toFloat()
        val dist = sqrt(sq(x - cam.tx()) + sq(floorY - cam.ty()) + sq(z - cam.tz())).toDouble()
        val quality = when {
            spreadCm > 3.0 || trackingInterrupted -> "low"
            captureOnPlane && spreadCm <= 1.0 && dist <= 3.0 && !driftWarn -> "high"
            else -> "verify"
        }
        val s = session ?: return
        anchors.add(s.createAnchor(Pose.makeTranslation(x, floorY, z)))
        seq += 1
        points.add(SurveyPoint("p$seq", seq, x, floorY, z, System.currentTimeMillis(), floorPlaneId,
            captureOnPlane, spreadCm, dist, quality, (drift * 100).toDouble()))
        trackingInterrupted = false
    }

    private fun area(): Double {
        var a = 0.0
        for (i in points.indices) {
            val p = points[i]; val q = points[(i + 1) % points.size]
            a += p.x * q.z - q.x * p.z
        }
        return abs(a) / 2
    }

    private fun result(driftWarn: Boolean): String {
        val pts = JSONArray()
        for (p in points) {
            pts.put(JSONObject().apply {
                put("id", p.id); put("seq", p.seq)
                put("x", p.x.toDouble()); put("y", p.y.toDouble()); put("z", p.z.toDouble())
                put("t", p.t); put("tracking", "TRACKING"); put("planeId", p.planeId)
                put("onPlane", p.onPlane); put("depthConfidence", JSONObject.NULL)
                put("spreadCm", p.spreadCm); put("distanceM", p.distM)
                put("quality", p.quality); put("driftCm", p.driftCm); put("confirmed", true)
            })
        }
        if (driftWarn) warnings.add(String.format(Locale.US, "Floor height moved %.1f cm during the survey", abs(drift) * 100))
        return JSONObject().apply {
            put("version", 1)
            put("units", "m")
            put("floorY", floorY.toDouble())
            put("points", pts)
            put("warnings", JSONArray(warnings))
            put("device", JSONObject().apply {
                put("model", "${Build.MANUFACTURER} ${Build.MODEL}")
                put("depth", depthSupported)
            })
            put("capturedAt", System.currentTimeMillis())
        }.toString()
    }

    /** Ray through the screen centre in world space: origin and direction. */
    private fun centreRay(vp: FloatArray): Pair<FloatArray, FloatArray>? {
        val inv = FloatArray(16)
        if (!Matrix.invertM(inv, 0, vp, 0)) return null
        val near = FloatArray(4)
        val far = FloatArray(4)
        Matrix.multiplyMV(near, 0, inv, 0, floatArrayOf(0f, 0f, -1f, 1f), 0)
        Matrix.multiplyMV(far, 0, inv, 0, floatArrayOf(0f, 0f, 1f, 1f), 0)
        if (near[3] == 0f || far[3] == 0f) return null
        val o = floatArrayOf(near[0] / near[3], near[1] / near[3], near[2] / near[3])
        val f = floatArrayOf(far[0] / far[3], far[1] / far[3], far[2] / far[3])
        val d = floatArrayOf(f[0] - o[0], f[1] - o[1], f[2] - o[2])
        val l = sqrt(sq(d[0]) + sq(d[1]) + sq(d[2]))
        if (l == 0f) return null
        return Pair(o, floatArrayOf(d[0] / l, d[1] / l, d[2] / l))
    }

    private fun sq(v: Float) = v * v

    private fun project(vp: FloatArray, x: Float, y: Float, z: Float): PointF? {
        val o = FloatArray(4)
        Matrix.multiplyMV(o, 0, vp, 0, floatArrayOf(x, y, z, 1f), 0)
        if (o[3] <= 0f) return null
        return PointF((o[0] / o[3] + 1f) / 2f * viewW, (1f - o[1] / o[3]) / 2f * viewH)
    }

    private fun toast(m: String) = runOnUiThread { Toast.makeText(this, m, Toast.LENGTH_SHORT).show() }

    private fun ui(msg: String, reticle: PointF?, pts: List<PointF> = emptyList(), nearStart: Boolean = false) {
        val locked = floor != null
        val n = points.size
        val isClosed = closed
        runOnUiThread {
            status.text = msg
            lockBtn.visibility = if (locked) View.GONE else View.VISIBLE
            addBtn.visibility = if (locked && !isClosed) View.VISIBLE else View.GONE
            closeBtn.visibility = if (locked && !isClosed && n >= 3) View.VISIBLE else View.GONE
            closeBtn.setBackgroundColor(if (nearStart) GOLD else 0xFF333333.toInt())
            closeBtn.setTextColor(if (nearStart) BLACK else Color.WHITE)
            confirmBtn.visibility = if (isClosed) View.VISIBLE else View.GONE
            overlay.reticle = reticle
            overlay.points = pts
            overlay.closed = isClosed
            overlay.locked = locked
            overlay.invalidate()
        }
    }

    companion object {
        const val GOLD = 0xFFB8913A.toInt()
        const val GOLD_LIGHT = 0xFFE5CB88.toInt()
        const val BLACK = 0xFF121212.toInt()
    }
}

/** Native overlay: confirmed lines gold, preview pale gold, reticle. */
class SurveyOverlay(ctx: Context) : View(ctx) {
    var points: List<PointF> = emptyList()
    var reticle: PointF? = null
    var closed = false
    var locked = false
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    override fun onDraw(c: Canvas) {
        super.onDraw(c)
        val cx = width / 2f
        val cy = height / 2f
        paint.style = Paint.Style.STROKE
        paint.pathEffect = null
        paint.strokeWidth = 7f
        paint.color = ArSurveyActivity.GOLD
        for (i in 0 until points.size - 1) {
            c.drawLine(points[i].x, points[i].y, points[i + 1].x, points[i + 1].y, paint)
        }
        if (closed && points.size >= 3) {
            c.drawLine(points.last().x, points.last().y, points.first().x, points.first().y, paint)
        }
        val r = reticle
        if (!closed && r != null && points.isNotEmpty()) {
            paint.color = ArSurveyActivity.GOLD_LIGHT
            paint.strokeWidth = 5f
            paint.pathEffect = DashPathEffect(floatArrayOf(24f, 16f), 0f)
            c.drawLine(points.last().x, points.last().y, r.x, r.y, paint)
            paint.pathEffect = null
        }
        paint.style = Paint.Style.FILL
        for ((i, p) in points.withIndex()) {
            paint.color = if (i == 0) ArSurveyActivity.GOLD else Color.WHITE
            c.drawCircle(p.x, p.y, if (i == 0) 16f else 12f, paint)
        }
        // reticle at the screen centre
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 4f
        paint.color = if (r != null) ArSurveyActivity.GOLD_LIGHT else Color.WHITE
        c.drawCircle(cx, cy, 28f, paint)
        c.drawLine(cx - 12f, cy, cx + 12f, cy, paint)
        c.drawLine(cx, cy - 12f, cx, cy + 12f, paint)
        if (!locked && r != null) {
            paint.style = Paint.Style.FILL
            paint.color = ArSurveyActivity.GOLD
            c.drawCircle(r.x, r.y, 10f, paint)
        }
    }
}
