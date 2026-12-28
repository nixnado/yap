package com.yapdictate.android.camera

import android.content.Context
import android.util.Log
import android.util.Size
import android.view.OrientationEventListener
import android.view.Surface
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.MeteringPoint
import androidx.camera.core.Preview
import androidx.camera.core.SurfaceRequest
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.guava.await
import java.io.File
import java.util.concurrent.Executors

/** The camera itself: what it sees, how near, and the taking of a picture. Main thread only. */
class Eye(private val context: Context, private val owner: LifecycleOwner, private val analyzer: ImageAnalysis.Analyzer) {
    var surface by mutableStateOf<SurfaceRequest?>(null)
        private set
    var isBroken by mutableStateOf(false)
        private set
    var isFront by mutableStateOf(false)
        private set
    var hasFront by mutableStateOf(false)
        private set
    var hasFlash by mutableStateOf(false)
        private set
    /** Off, by itself, or always: one of [ImageCapture]'s. */
    var flash by mutableIntStateOf(ImageCapture.FLASH_MODE_OFF)
        private set
    var near by mutableFloatStateOf(1f)
        private set
    /** How far out and how far in it goes. */
    var reach by mutableStateOf(1f..1f)
        private set

    private var provider: ProcessCameraProvider? = null
    private var camera: Camera? = null
    private val capture = ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY).build()
    private val preview = Preview.Builder().build().also { p -> p.setSurfaceProvider { surface = it } }
    // The usual size is too coarse for a code across a table.
    private val reading = ImageAnalysis.Builder().setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
        .setResolutionSelector(ResolutionSelector.Builder().setResolutionStrategy(ResolutionStrategy(Size(1280, 960), ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER)).build()).build()
    private val behind = Executors.newSingleThreadExecutor()

    /** The page stays as it is when the phone is turned, but a picture is upright either way. */
    private val turning = object : OrientationEventListener(context) {
        override fun onOrientationChanged(degrees: Int) {
            if (degrees == ORIENTATION_UNKNOWN) return
            val now = when (degrees) { in 45..134 -> Surface.ROTATION_270; in 135..224 -> Surface.ROTATION_180; in 225..314 -> Surface.ROTATION_90; else -> Surface.ROTATION_0 }
            if (capture.targetRotation != now) capture.targetRotation = now
        }
    }

    suspend fun open() {
        if (provider != null) return
        try {
            provider = ProcessCameraProvider.getInstance(context).await()
            reading.setAnalyzer(behind, analyzer)
            turning.enable()
            look()
        } catch (e: Exception) {
            if (e is kotlin.coroutines.cancellation.CancellationException) throw e
            Log.w(TAG, "no camera: ${e.javaClass.simpleName}")
            isBroken = true
        }
    }

    private fun look() {
        val p = provider ?: return
        hasFront = p.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA)
        isFront = isFront && hasFront || !p.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)
        p.unbindAll()
        camera?.cameraInfo?.zoomState?.removeObservers(owner)
        val c = p.bindToLifecycle(owner, if (isFront) CameraSelector.DEFAULT_FRONT_CAMERA else CameraSelector.DEFAULT_BACK_CAMERA, preview, capture, reading)
        camera = c
        hasFlash = c.cameraInfo.hasFlashUnit()
        c.cameraInfo.zoomState.observe(owner) { z -> near = z.zoomRatio; reach = z.minZoomRatio..z.maxZoomRatio }
    }

    fun turnRound() {
        isFront = !isFront
        runCatching(::look).onFailure { isBroken = true }
    }

    fun nextFlash() {
        flash = when (flash) { ImageCapture.FLASH_MODE_OFF -> ImageCapture.FLASH_MODE_AUTO; ImageCapture.FLASH_MODE_AUTO -> ImageCapture.FLASH_MODE_ON; else -> ImageCapture.FLASH_MODE_OFF }
        capture.flashMode = flash
    }

    fun zoom(to: Float) { camera?.cameraControl?.setZoomRatio(to.coerceIn(reach.start, reach.endInclusive)) }

    fun focus(at: MeteringPoint) { camera?.cameraControl?.startFocusAndMetering(FocusMeteringAction.Builder(at).build()) }

    /** What's in front of it into [file]. Where it was taken isn't written in it. */
    suspend fun take(file: File): Boolean {
        val done = CompletableDeferred<Boolean>()
        // In a mirror you'd see yourself the other way round, and that's what the picture was of.
        val about = ImageCapture.Metadata().apply { isReversedHorizontal = isFront }
        capture.takePicture(ImageCapture.OutputFileOptions.Builder(file).setMetadata(about).build(), ContextCompat.getMainExecutor(context), object : ImageCapture.OnImageSavedCallback {
            override fun onImageSaved(result: ImageCapture.OutputFileResults) { done.complete(true) }
            override fun onError(e: ImageCaptureException) { Log.w(TAG, "not taken: ${e.imageCaptureError}"); done.complete(false) }
        })
        return done.await()
    }

    fun close() {
        turning.disable()
        reading.clearAnalyzer()
        provider?.unbindAll()
        behind.shutdown()
    }

    private companion object { const val TAG = "YapEye" }
}
