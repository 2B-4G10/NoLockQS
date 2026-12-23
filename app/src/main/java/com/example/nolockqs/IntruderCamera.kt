package com.example.nolockqs

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageFormat
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.hardware.camera2.params.OutputConfiguration
import android.hardware.camera2.params.SessionConfiguration
import android.media.ImageReader
import android.os.Handler
import android.os.SystemClock
import android.util.Size
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executor

/**
 * Takes one photo with the front camera, inside System UI, for the intruder photo
 * ([FeatureSettings.INTRUDER_PHOTO]). System UI holds the camera permission and always counts as
 * in the foreground, so it can take a photo while the phone is locked; the app itself couldn't.
 *
 * Silent: Camera2 plays no shutter sound of its own, the flash stays off and nothing is shown on
 * the screen. Android's own camera-in-use dot still lights up for a moment; that is by design.
 * A few preview frames go to a throwaway reader first, so exposure settles before the shot.
 *
 * Everything runs on [handler]. [onPhoto] gets the JPEG, at most [Reports.MAX_PHOTO_BYTES], or
 * null if no photo could be taken (no front camera, camera busy or blocked by the privacy switch).
 */
class IntruderCamera(
    private val context: Context,
    private val handler: Handler,
    private val log: (String, Throwable?) -> Unit,
) {
    private companion object {
        /** The photo's size stays at or below this many pixels: enough for a face, small to send. */
        const val MAX_PIXELS = 1_300_000
        const val JPEG_QUALITY: Byte = 85

        /** The shot is taken once exposure has settled and at least this many frames came in, or after [SETTLE_MS]. */
        const val MIN_FRAMES = 4
        const val SETTLE_MS = 1500L

        /** Everything is closed after this long, photo or not. */
        const val TIMEOUT_MS = 8000L
    }

    @Volatile
    private var busy = false

    /** Takes a photo unless one is being taken already. */
    @SuppressLint("MissingPermission") // System UI holds android.permission.CAMERA.
    fun capture(onPhoto: (ByteArray?) -> Unit) {
        if (busy) return
        busy = true
        val session = Session(onPhoto)
        try {
            session.start()
        } catch (t: Throwable) {
            log("Could not open the front camera", t)
            session.finish(null)
        }
    }

    private inner class Session(private val onPhoto: (ByteArray?) -> Unit) {
        private val executor = Executor { handler.post(it) }
        private val timeout = Runnable {
            log("The front camera did not deliver a photo in time", null)
            finish(null)
        }
        private var camera: CameraDevice? = null
        private var captureSession: CameraCaptureSession? = null
        private var previewReader: ImageReader? = null
        private var photoReader: ImageReader? = null
        private var done = false
        private var shotTaken = false
        private var frames = 0
        private var startedAt = 0L
        private var jpegOrientation = 0

        @SuppressLint("MissingPermission")
        fun start() {
            handler.postDelayed(timeout, TIMEOUT_MS)
            val manager = context.getSystemService(CameraManager::class.java) ?: error("no camera service")
            val id = manager.cameraIdList.firstOrNull {
                manager.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT
            } ?: error("no front camera")
            val characteristics = manager.getCameraCharacteristics(id)
            val map = characteristics.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP) ?: error("no stream map")
            // The lock screen is upright: the sensor's own orientation turns the photo upright.
            jpegOrientation = characteristics.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0
            val photoSize = pickSize(map.getOutputSizes(ImageFormat.JPEG), MAX_PIXELS)
            val previewSize = pickSize(map.getOutputSizes(ImageFormat.YUV_420_888), 640 * 480)
            previewReader = ImageReader.newInstance(previewSize.width, previewSize.height, ImageFormat.YUV_420_888, 2).apply {
                setOnImageAvailableListener({ reader -> reader.acquireLatestImage()?.close() }, handler)
            }
            photoReader = ImageReader.newInstance(photoSize.width, photoSize.height, ImageFormat.JPEG, 1).apply {
                setOnImageAvailableListener({ reader -> onJpeg(reader) }, handler)
            }
            manager.openCamera(id, executor, object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    camera = device
                    if (done) device.close() else startSession(device)
                }

                override fun onDisconnected(device: CameraDevice) {
                    camera = device
                    finish(null)
                }

                override fun onError(device: CameraDevice, error: Int) {
                    camera = device
                    log("The front camera reported error $error", null)
                    finish(null)
                }
            })
        }

        private fun startSession(device: CameraDevice) {
            val preview = previewReader!!.surface
            val photo = photoReader!!.surface
            val outputs = listOf(OutputConfiguration(preview), OutputConfiguration(photo))
            device.createCaptureSession(
                SessionConfiguration(SessionConfiguration.SESSION_REGULAR, outputs, executor, object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(session: CameraCaptureSession) {
                        captureSession = session
                        if (done) return
                        val request = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                            addTarget(preview)
                            quiet()
                        }.build()
                        startedAt = SystemClock.elapsedRealtime()
                        session.setRepeatingRequest(request, settleCallback(device, session, photo), handler)
                    }

                    override fun onConfigureFailed(session: CameraCaptureSession) {
                        captureSession = session
                        log("The front camera could not be set up", null)
                        finish(null)
                    }
                }),
            )
        }

        /** Waits for exposure to settle on the preview frames, then takes the shot. */
        private fun settleCallback(device: CameraDevice, session: CameraCaptureSession, photo: android.view.Surface) =
            object : CameraCaptureSession.CaptureCallback() {
                override fun onCaptureCompleted(session0: CameraCaptureSession, request: CaptureRequest, result: TotalCaptureResult) {
                    if (shotTaken || done) return
                    frames++
                    val ae = result.get(CaptureResult.CONTROL_AE_STATE)
                    val settled = ae == null || ae == CaptureResult.CONTROL_AE_STATE_CONVERGED ||
                        ae == CaptureResult.CONTROL_AE_STATE_FLASH_REQUIRED || ae == CaptureResult.CONTROL_AE_STATE_LOCKED
                    val waitedLongEnough = SystemClock.elapsedRealtime() - startedAt >= SETTLE_MS
                    if (!(frames >= MIN_FRAMES && settled) && !waitedLongEnough) return
                    shotTaken = true
                    runCatching {
                        session.stopRepeating()
                        val still = device.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply {
                            addTarget(photo)
                            quiet()
                            set(CaptureRequest.JPEG_ORIENTATION, jpegOrientation)
                            set(CaptureRequest.JPEG_QUALITY, JPEG_QUALITY)
                        }.build()
                        session.capture(still, null, handler)
                    }.onFailure {
                        log("The front camera could not take the photo", it)
                        finish(null)
                    }
                }
            }

        /** Never the flash, nor a screen flash: auto exposure without it, and auto focus where there is one. */
        private fun CaptureRequest.Builder.quiet() {
            set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
            set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
            set(CaptureRequest.FLASH_MODE, CaptureRequest.FLASH_MODE_OFF)
            set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
        }

        private fun onJpeg(reader: ImageReader) {
            val image = reader.acquireLatestImage() ?: return
            val bytes = image.use {
                val buffer = it.planes[0].buffer
                ByteArray(buffer.remaining()).also { array -> buffer.get(array) }
            }
            finish(shrink(bytes))
        }

        fun finish(photo: ByteArray?) {
            if (done) return
            done = true
            handler.removeCallbacks(timeout)
            runCatching { captureSession?.close() }
            runCatching { camera?.close() }
            runCatching { previewReader?.close() }
            runCatching { photoReader?.close() }
            busy = false
            runCatching { onPhoto(photo) }.onFailure { log("Could not pass the photo on", it) }
        }
    }

    /** The largest size with at most [maxPixels], or the smallest there is. */
    private fun pickSize(sizes: Array<Size>?, maxPixels: Int): Size {
        val all = sizes?.takeIf { it.isNotEmpty() } ?: error("no output sizes")
        return all.filter { it.width.toLong() * it.height <= maxPixels }.maxByOrNull { it.width.toLong() * it.height }
            ?: all.minBy { it.width.toLong() * it.height }
    }

    /**
     * Keeps the photo small enough for the broadcast to the app. Re-encoding drops the EXIF
     * orientation, so the pixels are turned upright first.
     */
    private fun shrink(jpeg: ByteArray): ByteArray? {
        if (jpeg.size <= Reports.MAX_PHOTO_BYTES) return jpeg
        var sample = 2
        while (sample <= 8) {
            val bitmap = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, BitmapFactory.Options().apply { inSampleSize = sample })
                ?: return null
            val upright = PhotoOrientation.rotate(bitmap, PhotoOrientation.degrees(jpeg))
            val out = ByteArrayOutputStream()
            upright.compress(Bitmap.CompressFormat.JPEG, 80, out)
            upright.recycle()
            if (out.size() <= Reports.MAX_PHOTO_BYTES) return out.toByteArray()
            sample *= 2
        }
        return null
    }
}
