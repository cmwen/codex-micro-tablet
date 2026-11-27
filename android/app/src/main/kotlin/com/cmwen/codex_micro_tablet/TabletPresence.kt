package com.cmwen.codex_micro_tablet

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.FaceDetector
import android.os.SystemClock
import android.util.Size
import android.view.Surface
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraState
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LiveData
import androidx.lifecycle.Observer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Front-camera analysis only. Flutter receives presence booleans, never images. */
internal class TabletPresence(
    private val activity: MainActivity,
    messenger: BinaryMessenger,
) {
    companion object {
        const val REQUEST_PERMISSION = 432
        private const val SAMPLE_INTERVAL_MS = 250L
    }

    private val channel = MethodChannel(messenger, "codex_micro/presence")
    private val executor = ContextCompat.getMainExecutor(activity)
    private val analysisExecutor = Executors.newSingleThreadExecutor()
    private val cameraManager = activity.getSystemService(CameraManager::class.java)
    private var permissionResult: MethodChannel.Result? = null
    @Volatile private var scan: Scan? = null

    private inner class Scan(val generation: Int) {
        var provider: ProcessCameraProvider? = null
        var analysis: ImageAnalysis? = null
        var cameraState: LiveData<CameraState>? = null
        val observer = Observer<CameraState> { state ->
            if (state.error != null) fail(this, "Front camera unavailable")
        }
        var lastSample = -SAMPLE_INTERVAL_MS
        var detector: FrameDetector? = null
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermission" -> when {
                    !hasFrontCamera() -> result.success("No front camera available")
                    hasPermission() -> result.success(null)
                    permissionResult != null -> result.success("Camera permission request in progress")
                    else -> {
                        permissionResult = result
                        activity.requestPermissions(arrayOf(Manifest.permission.CAMERA), REQUEST_PERMISSION)
                    }
                }
                "start" -> {
                    val generation = call.argument<Int>("generation")
                    val error = when {
                        generation == null -> "Missing presence session"
                        !hasPermission() -> "Enable camera permission in Android settings"
                        !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED) ->
                            "Camera is available while the tablet app is visible"
                        !hasFrontCamera() -> "No front camera available"
                        else -> {
                            start(generation)
                            null
                        }
                    }
                    result.success(error)
                }
                "stop" -> {
                    stop()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun hasFrontCamera(): Boolean = runCatching {
        val manager = cameraManager ?: return false
        manager.cameraIdList.any { id ->
            val characteristics = manager.getCameraCharacteristics(id)
            characteristics.get(CameraCharacteristics.LENS_FACING) ==
                CameraCharacteristics.LENS_FACING_FRONT
        }
    }.getOrDefault(false)

    private fun hasPermission() =
        activity.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

    fun onPermissionResult() {
        permissionResult?.success(if (hasPermission()) null else "Camera permission was declined")
        permissionResult = null
    }

    private fun start(generation: Int) {
        stop()
        val session = Scan(generation)
        scan = session
        val future = ProcessCameraProvider.getInstance(activity)
        future.addListener({
            if (scan === session) {
                try {
                    val provider = future.get()
                    val analysis = ImageAnalysis.Builder()
                        .setResolutionSelector(
                            ResolutionSelector.Builder()
                                .setResolutionStrategy(
                                    ResolutionStrategy(Size(640, 480), ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER)
                                )
                                .build()
                        )
                        .setTargetRotation(displayRotation())
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        .build()
                    session.provider = provider
                    session.analysis = analysis
                    analysis.setAnalyzer(analysisExecutor) { image -> analyze(session, image) }
                    val camera = provider.bindToLifecycle(activity, CameraSelector.DEFAULT_FRONT_CAMERA, analysis)
                    session.cameraState = camera.cameraInfo.cameraState
                    session.cameraState?.observe(activity, session.observer)
                } catch (_: Exception) {
                    fail(session, "Could not open the front camera")
                }
            }
        }, executor)
    }

    private fun displayRotation() = activity.window.decorView.display?.rotation ?: Surface.ROTATION_0

    private fun analyze(session: Scan, image: ImageProxy) {
        try {
            val now = SystemClock.elapsedRealtime()
            if (scan !== session || now - session.lastSample < SAMPLE_INTERVAL_MS) return
            session.lastSample = now
            val rotation = image.imageInfo.rotationDegrees
            val sideways = rotation == 90 || rotation == 270
            val width = (if (sideways) image.height else image.width) and 1.inv()
            val height = if (sideways) image.width else image.height
            val detector = session.detector?.takeIf { it.width == width && it.height == height }
                ?: FrameDetector(width, height).also { session.detector = it }
            val present = detector.detect(image, rotation)
            executor.execute {
                if (scan === session) {
                    session.analysis?.targetRotation = displayRotation()
                    channel.invokeMethod("sample", mapOf(
                        "generation" to session.generation,
                        "present" to present,
                    ))
                }
            }
        } catch (_: Exception) {
            executor.execute { fail(session, "Face detection was interrupted") }
        } finally {
            image.close()
        }
    }

    private class FrameDetector(val width: Int, val height: Int) {
        private val pixels = IntArray(width * height)
        private val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.RGB_565)
        private val detector = FaceDetector(width, height, 3)
        private val faces = arrayOfNulls<FaceDetector.Face>(3)

        fun detect(image: ImageProxy, rotation: Int): Boolean {
            // The Y plane alone is enough. Walk its strides in display orientation.
            val plane = image.planes[0]
            val buffer = plane.buffer
            val x = plane.pixelStride
            val y = plane.rowStride
            val right = (image.width - 1) * x
            val bottom = (image.height - 1) * y
            val (origin, nextColumn, nextRow) = when (rotation) {
                90 -> Triple(bottom, -y, x)
                180 -> Triple(bottom + right, -x, -y)
                270 -> Triple(right, y, -x)
                else -> Triple(0, x, y)
            }
            var rowStart = buffer.position() + origin
            var pixel = 0
            repeat(height) {
                var offset = rowStart
                repeat(width) {
                    val luma = buffer.get(offset).toInt() and 0xff
                    pixels[pixel++] = (0xff shl 24) or (luma * 0x010101)
                    offset += nextColumn
                }
                rowStart += nextRow
            }
            bitmap.setPixels(pixels, 0, width, 0, 0, width, height)
            val count = detector.findFaces(bitmap, faces)
            val minEyeDistance = minOf(width, height) * 0.07f
            return (0 until count).any { index ->
                val face = faces[index]
                face != null && face.confidence() >= FaceDetector.Face.CONFIDENCE_THRESHOLD &&
                    face.eyesDistance() >= minEyeDistance
            }
        }
    }

    private fun fail(session: Scan, message: String) {
        if (scan !== session) return
        stop()
        channel.invokeMethod("unavailable", mapOf("generation" to session.generation, "message" to message))
    }

    fun stop() {
        val session = scan ?: return
        scan = null
        session.cameraState?.removeObserver(session.observer)
        session.analysis?.let {
            it.clearAnalyzer()
            session.provider?.unbind(it)
        }
    }

    fun close() {
        stop()
        analysisExecutor.shutdown()
        permissionResult?.success("Camera permission request ended")
        permissionResult = null
        channel.setMethodCallHandler(null)
    }
}
