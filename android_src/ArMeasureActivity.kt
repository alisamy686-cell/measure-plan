package com.archmixdesign.measure_plan

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PointF
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.GLSurfaceView
import android.opengl.Matrix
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
import com.google.ar.core.Coordinates2d
import com.google.ar.core.DepthPoint
import com.google.ar.core.Frame
import com.google.ar.core.Plane
import com.google.ar.core.Point
import com.google.ar.core.Pose
import com.google.ar.core.Session
import com.google.ar.core.TrackingState
import com.google.ar.core.exceptions.CameraNotAvailableException
import com.google.ar.core.exceptions.UnavailableDeviceNotCompatibleException
import com.google.ar.core.exceptions.UnavailableUserDeclinedInstallationException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.Locale
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.sqrt

/**
 * Point-to-point AR tape measure (ARCore). Aim the crosshair, tap "+ Point" twice,
 * then "Use" to send the distance (cm) back to Flutter.
 */
class ArMeasureActivity : Activity(), GLSurfaceView.Renderer {
    private lateinit var glView: GLSurfaceView
    private lateinit var overlay: OverlayView
    private lateinit var status: TextView
    private lateinit var useBtn: Button

    private var session: Session? = null
    private var installRequested = false
    private val bg = BackgroundRenderer()
    @Volatile private var viewW = 0
    @Volatile private var viewH = 0
    @Volatile private var displayChanged = true

    private val anchors = mutableListOf<Anchor>()
    @Volatile private var addRequested = false
    @Volatile private var undoRequested = false
    @Volatile private var finalCm: Double? = null
    @Volatile private var final3d: Double? = null
    @Volatile private var finalH: Double? = null
    // Wall lengths are horizontal: by default the height difference between
    // the two points is ignored (TECHNICAL_AUDIT N1). Toggle for slopes/heights.
    @Volatile private var horizontal = true
    private lateinit var modeBtn: Button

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
            setRenderer(this@ArMeasureActivity)
            renderMode = GLSurfaceView.RENDERMODE_CONTINUOUSLY
        }
        root.addView(glView, match, match)
        overlay = OverlayView(this)
        root.addView(overlay, match, match)

        status = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 17f
            gravity = Gravity.CENTER
            setBackgroundColor(0x99000000.toInt())
            setPadding(32, 72, 32, 28)
            text = "Move the phone slowly to detect surfaces…"
        }
        root.addView(status, FrameLayout.LayoutParams(match, wrap, Gravity.TOP))

        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setBackgroundColor(0x99000000.toInt())
            setPadding(16, 16, 16, 56)
        }
        fun btn(t: String, f: () -> Unit): Button = Button(this).apply {
            text = t
            setOnClickListener { f() }
        }.also { bar.addView(it, LinearLayout.LayoutParams(0, wrap, 1f)) }

        btn("Cancel") { setResult(RESULT_CANCELED); finish() }
        btn("Undo") { undoRequested = true }
        btn("+ Point") { addRequested = true }
        modeBtn = btn("Level") {
            horizontal = !horizontal
            modeBtn.text = if (horizontal) "Level" else "Direct"
        }
        useBtn = btn("Use") { finalCm?.let { done(it) } }
        useBtn.isEnabled = false
        root.addView(bar, FrameLayout.LayoutParams(match, wrap, Gravity.BOTTOM))
        setContentView(root)
    }

    private fun done(cm: Double) {
        val data = Intent().putExtra("cm", cm)
        final3d?.let { data.putExtra("cm3d", it) }
        finalH?.let { data.putExtra("cmHorizontal", it) }
        data.putExtra("horizontal", horizontal)
        setResult(RESULT_OK, data)
        finish()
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
                cfg.planeFindingMode = Config.PlaneFindingMode.HORIZONTAL_AND_VERTICAL
                cfg.updateMode = Config.UpdateMode.LATEST_CAMERA_IMAGE
                if (s.isDepthModeSupported(Config.DepthMode.AUTOMATIC)) {
                    cfg.depthMode = Config.DepthMode.AUTOMATIC
                }
                s.configure(cfg)
                session = s
            } catch (e: UnavailableUserDeclinedInstallationException) {
                fail("Google Play Services for AR is required"); return
            } catch (e: UnavailableDeviceNotCompatibleException) {
                fail("This phone does not support AR measuring"); return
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
        session?.close()
        session = null
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(code: Int, perms: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, perms, results)
        if (results.isEmpty() || results[0] != PackageManager.PERMISSION_GRANTED) {
            fail("Camera permission is required for AR measuring")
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
        if (cam.trackingState != TrackingState.TRACKING) {
            post("Tracking lost – move the phone slowly", false, emptyList(), null, null)
            return
        }

        val hit = frame.hitTest(viewW / 2f, viewH / 2f).firstOrNull { h ->
            when (val t = h.trackable) {
                is Plane -> t.isPoseInPolygon(h.hitPose)
                is Point -> t.orientationMode == Point.OrientationMode.ESTIMATED_SURFACE_NORMAL
                is DepthPoint -> true
                else -> false
            }
        }

        if (undoRequested) {
            undoRequested = false
            if (anchors.isNotEmpty()) anchors.removeAt(anchors.size - 1).detach()
        }
        if (addRequested) {
            addRequested = false
            if (hit != null && anchors.size < 2) anchors.add(hit.createAnchor())
        }

        val view = FloatArray(16)
        val proj = FloatArray(16)
        val vp = FloatArray(16)
        cam.getViewMatrix(view, 0)
        cam.getProjectionMatrix(proj, 0, 0.05f, 100f)
        Matrix.multiplyMM(vp, 0, proj, 0, view, 0)

        val pts = anchors.mapNotNull { project(vp, it.pose) }
        var live: PointF? = null
        val msg: String
        var result: Double? = null
        val mode = if (horizontal) "level" else "direct"
        when (anchors.size) {
            0 -> msg = if (hit != null) "Aim the circle at the first point, then tap + Point"
                       else "Looking for a surface… aim at the floor or a wall"
            1 -> if (hit != null) {
                live = PointF(viewW / 2f, viewH / 2f)
                msg = String.format(Locale.US, "%.1f cm (%s)  –  tap + Point at the end",
                    dist(anchors[0].pose, hit.hitPose, horizontal), mode)
            } else {
                msg = "Aim at a surface for the second point"
            }
            else -> {
                val d3 = dist(anchors[0].pose, anchors[1].pose, false)
                val dh = dist(anchors[0].pose, anchors[1].pose, true)
                final3d = d3
                finalH = dh
                result = if (horizontal) dh else d3
                msg = String.format(Locale.US, "%.1f cm (%s)  ·  direct %.1f  ·  level %.1f\nCamera = check only. Tap Use, or Undo",
                    result, mode, d3, dh)
            }
        }
        post(msg, hit != null, pts, live, result)
    }

    private fun post(msg: String, hasHit: Boolean, pts: List<PointF>, live: PointF?, result: Double?) {
        finalCm = result
        runOnUiThread {
            status.text = msg
            useBtn.isEnabled = result != null
            overlay.hasHit = hasHit
            overlay.points = pts
            overlay.live = live
            overlay.invalidate()
        }
    }

    /** Distance in cm. ARCore's world y axis points up (gravity aligned), so
     *  the level (horizontal) distance ignores it. */
    private fun dist(a: Pose, b: Pose, level: Boolean): Double {
        val dx = a.tx() - b.tx()
        val dy = if (level) 0f else a.ty() - b.ty()
        val dz = a.tz() - b.tz()
        return sqrt((dx * dx + dy * dy + dz * dz).toDouble()) * 100.0
    }

    private fun project(vp: FloatArray, p: Pose): PointF? {
        val v = floatArrayOf(p.tx(), p.ty(), p.tz(), 1f)
        val o = FloatArray(4)
        Matrix.multiplyMV(o, 0, vp, 0, v, 0)
        if (o[3] <= 0f) return null
        return PointF((o[0] / o[3] + 1f) / 2f * viewW, (1f - o[1] / o[3]) / 2f * viewH)
    }
}

class OverlayView(ctx: Context) : View(ctx) {
    var points: List<PointF> = emptyList()
    var live: PointF? = null
    var hasHit = false
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    override fun onDraw(c: Canvas) {
        super.onDraw(c)
        val cx = width / 2f
        val cy = height / 2f
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 5f
        paint.color = if (hasHit) Color.GREEN else Color.WHITE
        c.drawCircle(cx, cy, 30f, paint)
        c.drawLine(cx - 14f, cy, cx + 14f, cy, paint)
        c.drawLine(cx, cy - 14f, cx, cy + 14f, paint)

        paint.color = Color.YELLOW
        paint.strokeWidth = 7f
        val all = points + listOfNotNull(live)
        for (i in 0 until all.size - 1) {
            c.drawLine(all[i].x, all[i].y, all[i + 1].x, all[i + 1].y, paint)
        }
        paint.style = Paint.Style.FILL
        for (p in points) c.drawCircle(p.x, p.y, 14f, paint)
    }
}

/** Draws the camera image as a full-screen quad. */
class BackgroundRenderer {
    var textureId = -1
        private set
    private var program = 0
    private var posAttr = 0
    private var texAttr = 0
    private val quad = floatBuffer(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f))
    private val tex = floatBuffer(FloatArray(8))

    fun create() {
        val t = IntArray(1)
        GLES20.glGenTextures(1, t, 0)
        textureId = t[0]
        val target = GLES11Ext.GL_TEXTURE_EXTERNAL_OES
        GLES20.glBindTexture(target, textureId)
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)

        program = GLES20.glCreateProgram()
        GLES20.glAttachShader(program, shader(GLES20.GL_VERTEX_SHADER, VS))
        GLES20.glAttachShader(program, shader(GLES20.GL_FRAGMENT_SHADER, FS))
        GLES20.glLinkProgram(program)
        posAttr = GLES20.glGetAttribLocation(program, "a_Position")
        texAttr = GLES20.glGetAttribLocation(program, "a_TexCoord")
    }

    fun draw(frame: Frame) {
        if (frame.hasDisplayGeometryChanged()) {
            quad.position(0)
            tex.position(0)
            frame.transformCoordinates2d(
                Coordinates2d.OPENGL_NORMALIZED_DEVICE_COORDINATES, quad,
                Coordinates2d.TEXTURE_NORMALIZED, tex
            )
        }
        if (frame.timestamp == 0L) return
        quad.position(0)
        tex.position(0)
        GLES20.glDisable(GLES20.GL_DEPTH_TEST)
        GLES20.glDepthMask(false)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textureId)
        GLES20.glUseProgram(program)
        GLES20.glVertexAttribPointer(posAttr, 2, GLES20.GL_FLOAT, false, 0, quad)
        GLES20.glVertexAttribPointer(texAttr, 2, GLES20.GL_FLOAT, false, 0, tex)
        GLES20.glEnableVertexAttribArray(posAttr)
        GLES20.glEnableVertexAttribArray(texAttr)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        GLES20.glDisableVertexAttribArray(posAttr)
        GLES20.glDisableVertexAttribArray(texAttr)
        GLES20.glDepthMask(true)
        GLES20.glEnable(GLES20.GL_DEPTH_TEST)
    }

    private fun shader(type: Int, src: String): Int {
        val s = GLES20.glCreateShader(type)
        GLES20.glShaderSource(s, src)
        GLES20.glCompileShader(s)
        return s
    }

    companion object {
        private const val VS = """
            attribute vec4 a_Position;
            attribute vec2 a_TexCoord;
            varying vec2 v_TexCoord;
            void main() { gl_Position = a_Position; v_TexCoord = a_TexCoord; }
        """
        private const val FS = """#extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 v_TexCoord;
            uniform samplerExternalOES sTexture;
            void main() { gl_FragColor = texture2D(sTexture, v_TexCoord); }
        """

        private fun floatBuffer(a: FloatArray): FloatBuffer =
            ByteBuffer.allocateDirect(a.size * 4).order(ByteOrder.nativeOrder())
                .asFloatBuffer().apply { put(a); position(0) }
    }
}
