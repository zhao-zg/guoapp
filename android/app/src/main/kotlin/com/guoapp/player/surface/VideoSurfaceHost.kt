package com.guoapp.player.surface

import android.graphics.ImageFormat
import android.graphics.Rect
import android.hardware.HardwareBuffer
import android.media.ImageReader
import android.os.Build
import android.os.Handler
import android.view.Surface
import androidx.annotation.RequiresApi
import io.flutter.view.TextureRegistry
internal interface VideoSurfaceHost {
    val textureId: Long
    val surface: Surface?
    val handlesCropAndRotation: Boolean
    val tracksFrameDelivery: Boolean
    fun setSize(width: Int, height: Int)
    fun resetCrop()
    fun release()
}

internal class ProducerSurfaceHost(
    textures: TextureRegistry,
    private val onAvailable: () -> Unit,
    private val onCleanup: () -> Unit,
) : VideoSurfaceHost, TextureRegistry.SurfaceProducer.Callback {
    private val producer: TextureRegistry.SurfaceProducer = textures.createSurfaceProducer()

    init {
        producer.setCallback(this)
    }

    override val textureId: Long = producer.id()
    override val surface: Surface?
        get() = producer.surface
    override val handlesCropAndRotation: Boolean = producer.handlesCropAndRotation()
    override val tracksFrameDelivery: Boolean = false

    override fun setSize(width: Int, height: Int) {
        producer.setSize(width, height)
    }

    override fun resetCrop() {}

    override fun onSurfaceAvailable() = onAvailable()

    override fun onSurfaceCleanup() = onCleanup()

    override fun release() {
        producer.setCallback(null)
        producer.release()
    }
}

@RequiresApi(Build.VERSION_CODES.Q)
internal class ImageReaderSurfaceHost(
    textures: TextureRegistry,
    handler: Handler,
    private val onCropChanged: (Double, Double, Double, Double) -> Unit,
    private val onFrameDelivered: () -> Unit,
) : VideoSurfaceHost {
    private val entry: TextureRegistry.ImageTextureEntry = textures.createImageTexture()
    private val reader: ImageReader = createImageReader()
    private val pushedImages = ArrayDeque<android.media.Image>()
    private var released = false
    private var cropDirty = true
    private var expectedWidth = 0
    private var expectedHeight = 0
    private var lastImageWidth = 0
    private var lastImageHeight = 0
    private var lastCropRect: Rect? = null
    private var lastLeft = 0.0
    private var lastTop = 0.0
    private var lastRight = 1.0
    private var lastBottom = 1.0

    init {
        reader.setOnImageAvailableListener({ currentReader ->
            val image = try {
                currentReader.acquireLatestImage()
            } catch (_: IllegalStateException) {
                null
            } ?: return@setOnImageAvailableListener
            if (released) {
                image.close()
                return@setOnImageAvailableListener
            }
            val crop = image.cropRect
            if (cropDirty ||
                image.width != lastImageWidth ||
                image.height != lastImageHeight ||
                crop != lastCropRect
            ) {
                cropDirty = false
                lastImageWidth = image.width
                lastImageHeight = image.height
                lastCropRect = Rect(crop)
                val buffer = image.hardwareBuffer
                val bufferWidth = buffer?.width ?: image.width
                val bufferHeight = buffer?.height ?: image.height
                buffer?.close()
                updateCrop(bufferWidth, bufferHeight, crop)
            }
            entry.pushImage(image)
            onFrameDelivered()
            pushedImages.addLast(image)
            while (pushedImages.size > MAX_IN_FLIGHT_IMAGES) {
                runCatching { pushedImages.removeFirst().close() }
            }
        }, handler)
    }

    override val textureId: Long = entry.id()
    override val surface: Surface
        get() = reader.surface
    override val handlesCropAndRotation: Boolean = false
    override val tracksFrameDelivery: Boolean = true

    override fun setSize(width: Int, height: Int) {
        if (expectedWidth == width && expectedHeight == height) return
        expectedWidth = width
        expectedHeight = height
        cropDirty = true
    }

    override fun resetCrop() {
        expectedWidth = 0
        expectedHeight = 0
        lastImageWidth = 0
        lastImageHeight = 0
        lastCropRect = null
        cropDirty = true
    }

    private fun updateCrop(bufferWidth: Int, bufferHeight: Int, crop: Rect) {
        if (bufferWidth <= 0 || bufferHeight <= 0) return
        var leftPx = crop.left.coerceIn(0, bufferWidth - 1)
        var topPx = crop.top.coerceIn(0, bufferHeight - 1)
        var rightPx = crop.right.coerceIn(leftPx + 1, bufferWidth)
        var bottomPx = crop.bottom.coerceIn(topPx + 1, bufferHeight)
        if (leftPx == 0 && rightPx == bufferWidth && expectedWidth in 1 until bufferWidth) {
            rightPx = expectedWidth
        }
        if (topPx == 0 && bottomPx == bufferHeight && expectedHeight in 1 until bufferHeight) {
            bottomPx = expectedHeight
        }
        val left = if (leftPx > 0) ((leftPx + 1.0) / bufferWidth).coerceIn(0.0, 0.99) else 0.0
        val top = if (topPx > 0) ((topPx + 1.0) / bufferHeight).coerceIn(0.0, 0.99) else 0.0
        val right = if (rightPx < bufferWidth) ((rightPx - 1.0) / bufferWidth).coerceIn(left + 0.01, 1.0) else 1.0
        val bottom = if (bottomPx < bufferHeight) ((bottomPx - 1.0) / bufferHeight).coerceIn(top + 0.01, 1.0) else 1.0
        if (left == lastLeft && top == lastTop && right == lastRight && bottom == lastBottom) {
            return
        }
        lastLeft = left
        lastTop = top
        lastRight = right
        lastBottom = bottom
        onCropChanged(left, top, right, bottom)
    }

    override fun release() {
        if (released) return
        released = true
        reader.setOnImageAvailableListener(null, null)
        entry.release()
        while (pushedImages.isNotEmpty()) {
            runCatching { pushedImages.removeFirst().close() }
        }
        reader.close()
    }

    private fun createImageReader(): ImageReader {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ImageReader.Builder(1, 1)
                .setMaxImages(MAX_READER_IMAGES)
                .setImageFormat(ImageFormat.PRIVATE)
                .setUsage(HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE)
                .build()
        } else {
            ImageReader.newInstance(
                1,
                1,
                ImageFormat.PRIVATE,
                MAX_READER_IMAGES,
                HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE,
            )
        }
    }

    private companion object {
        const val MAX_IN_FLIGHT_IMAGES = 4
        const val MAX_READER_IMAGES = 8
    }
}
