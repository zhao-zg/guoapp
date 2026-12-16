package com.buliao

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.text.TextPaint
import android.view.Choreographer
import android.view.View
import kotlin.math.abs
import kotlin.math.min

data class DanmakuItemKt(
    val id: String,
    val text: String,
    val timeMs: Long,
    val count: Int = 1,
)

data class DanmakuStyleKt(
    val scale: Float = 1f,
    val color: Int = 0xFFFFFFFF.toInt(),
    val opacity: Float = 1f,
    val bold: Boolean = true,
    val stroke: Float = 0f,
    val shadow: Float = 3f,
    val coverage: Float = 0.5f,
    val speed: Float = 1f,
)

data class DanmakuGeometry(
    val videoWidth: Int = 0,
    val videoHeight: Int = 0,
    val fit: String = "auto",
)

private const val DANMAKU_MAX_ROWS = 64
private const val DANMAKU_LIFETIME_MS = 8000L
private const val DANMAKU_WINDOW_MS = 30000L
private const val MAX_VISIBLE_FLIGHTS = 24

class DanmakuOverlayView(context: Context) : View(context), Choreographer.FrameCallback {

    private var items: List<DanmakuItemKt> = emptyList()
    private var style: DanmakuStyleKt = DanmakuStyleKt()
    private var geometry: DanmakuGeometry = DanmakuGeometry()
    private var rate: Float = 1f

    private var anchorTimeMs: Long = 0L
    private var anchorPositionMs: Long = 0L
    private var anchorRate: Float = 1f
    private var anchorMoving: Boolean = false

    private var videoWidth: Float = 0f
    private var videoHeight: Float = 0f
    private var videoTop: Float = 0f
    private var danmakuWidth: Float = 0f
    private var danmakuHeight: Float = 0f
    private var rowHeight: Float = 0f
    private var rows: Int = 0
    private var fontSize: Float = 20f
    private var dpr: Float = 1f

    private val lifetimeMs: Float
        get() = DANMAKU_LIFETIME_MS / style.speed.coerceAtLeast(0.1f)

    private data class Flight(
        val item: DanmakuItemKt,
        val lane: Int,
        val width: Float,
    )

    private var flights: List<Flight> = emptyList()
    private val spriteCache = mutableMapOf<String, Bitmap>()
    private val destination = RectF()

    private val textPaint = TextPaint(Paint.ANTI_ALIAS_FLAG)
    private val strokePaint = TextPaint(Paint.ANTI_ALIAS_FLAG)
    private val shadowPaint = Paint(Paint.ANTI_ALIAS_FLAG)

    private var choreographer: Choreographer? = null
    private var isRunning = false
    private var disposed = false

    fun updateDanmaku(
        newItems: List<DanmakuItemKt>,
        newStyle: DanmakuStyleKt,
        newGeometry: DanmakuGeometry,
        newRate: Float,
    ) {
        if (disposed) return
        val itemsChanged = items != newItems
        val styleChanged = style != newStyle
        val geometryChanged = geometry != newGeometry
        val nextRate = if (newRate.isFinite() && newRate > 0) newRate else 1f
        val rateChanged = rate != nextRate
        if (rateChanged) {
            anchorPositionMs = currentPositionMs()
            anchorTimeMs = System.nanoTime()
            anchorRate = nextRate
        }
        items = newItems
        style = newStyle
        geometry = newGeometry
        rate = nextRate
        recalculateGeometry()
        if (styleChanged) {
            spriteCache.clear()
        }
        if (itemsChanged || styleChanged || geometryChanged || rateChanged) {
            planFlights()
        }
        startAnimation()
        invalidate()
    }

    fun updatePosition(positionMs: Long) {
        if (disposed || items.isEmpty()) return
        val expected = anchorPositionMs + if (anchorMoving) {
            (System.nanoTime() - anchorTimeMs) * anchorRate / 1_000_000f
        } else 0f
        val drift = abs(positionMs - expected) > 600
        if (drift) {
            anchorTimeMs = System.nanoTime()
            anchorPositionMs = positionMs
            anchorRate = rate
            anchorMoving = true
        }
    }

    fun dispose() {
        disposed = true
        stopAnimation()
        spriteCache.values.forEach { it.recycle() }
        spriteCache.clear()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        choreographer = Choreographer.getInstance()
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        stopAnimation()
    }

    private fun startAnimation() {
        if (isRunning || disposed || choreographer == null) return
        isRunning = true
        choreographer?.postFrameCallback(this)
    }

    private fun stopAnimation() {
        isRunning = false
        choreographer?.removeFrameCallback(this)
    }

    override fun doFrame(frameTimeNanos: Long) {
        if (!isRunning || disposed) return
        invalidate()
        choreographer?.postFrameCallback(this)
    }

    private fun recalculateGeometry() {
        val viewWidth = width.toFloat()
        val viewHeight = height.toFloat()
        if (viewWidth <= 0 || viewHeight <= 0) return
        dpr = context.resources.displayMetrics.density.coerceAtMost(2.5f).coerceAtLeast(1f)

        val w = viewWidth / dpr
        val h = viewHeight / dpr

        val vw = if (geometry.videoWidth > 0) geometry.videoWidth.toFloat() else 0f
        val vh = if (geometry.videoHeight > 0) geometry.videoHeight.toFloat() else 0f
        val aspect = if (vw > 0 && vh > 0) vw / vh else 9f / 16f

        val shownW: Float
        val shownH: Float
        when (geometry.fit) {
            "stretch" -> { shownW = w; shownH = h }
            "crop" -> {
                if (aspect < 1f) { shownW = h * aspect; shownH = h }
                else { shownW = w; shownH = w / aspect }
            }
            "fitWidth" -> { shownW = w; shownH = w / aspect }
            "fitHeight" -> { shownH = h; shownW = h * aspect }
            "original" -> {
                shownW = vw / dpr; shownH = vh / dpr
            }
            "ratio4x3" -> {
                val r = if (aspect < 1f) 4f / 3f else 3f / 4f
                if (aspect < 1f) { shownW = h * r; shownH = h } else { shownW = w; shownH = w / r }
            }
            "ratio16x9" -> {
                val r = if (aspect < 1f) 16f / 9f else 9f / 16f
                if (aspect < 1f) { shownW = h * r; shownH = h } else { shownW = w; shownH = w / r }
            }
            else -> {
                if (aspect < 1f) { shownW = h * aspect; shownH = h } else { shownW = w; shownH = w / aspect }
            }
        }

        videoWidth = min(w, shownW)
        videoHeight = min(h, shownH)
        videoTop = (h - videoHeight) / 2f
        danmakuWidth = videoWidth
        danmakuHeight = videoHeight

        fontSize = (if (danmakuWidth < 600f) 16f else 20f) * style.scale
        rowHeight = fontSize * 1.5f
        rows = ((danmakuHeight * style.coverage - 8f) / rowHeight).toInt().coerceIn(0, DANMAKU_MAX_ROWS)
    }

    private fun planFlights() {
        if (items.isEmpty() || danmakuWidth <= 0 || rows < 1) {
            flights = emptyList()
            return
        }
        val lanes = arrayOfNulls<Flight?>(rows)
        val sorted = items.sortedBy { it.timeMs }
        val seen = mutableSetOf<String>()
        val result = mutableListOf<Flight>()
        var activeStart = 0

        for (item in sorted) {
            if (item.id.isEmpty() || item.text.trim().isEmpty() || item.timeMs < 0 || !seen.add(item.id)) continue
            while (activeStart < result.size && item.timeMs - result[activeStart].item.timeMs >= lifetimeMs) {
                activeStart++
            }
            if (result.size - activeStart >= MAX_VISIBLE_FLIGHTS) continue

            val displayText = if (item.count > 1) "${item.text} ×${item.count}" else item.text
            val bitmap = bakeSprite(item.id, displayText)
            val textWidth = if (bitmap != null) bitmap.width.toFloat() / dpr else measureTextWidth(displayText) / dpr
            val size = textWidth

            var lane = -1
            for (i in lanes.indices) {
                val prev = lanes[i] ?: continue
                val gap = item.timeMs - prev.item.timeMs
                if (gap >= lifetimeMs) { lane = i; break }
                val prevW = prev.width
                if ((danmakuWidth + prevW) * gap / lifetimeMs - prevW >= 24f &&
                    danmakuWidth - (danmakuWidth + size) * (lifetimeMs - gap) / lifetimeMs >= 24f
                ) { lane = i; break }
            }
            if (lane < 0) { lane = lanes.indexOfFirst { it == null } }
            if (lane < 0) continue

            val flight = Flight(item, lane, size)
            lanes[lane] = flight
            result.add(flight)
        }
        flights = result
    }

    private fun measureTextWidth(text: String): Float {
        textPaint.textSize = fontSize * dpr
        return textPaint.measureText(text)
    }

    private fun bakeSprite(id: String, text: String): Bitmap? {
        spriteCache[id]?.let { return it }
        try {
            textPaint.textSize = fontSize * dpr
            textPaint.color = style.color
            textPaint.alpha = (style.opacity * 255).toInt().coerceIn(0, 255)
            textPaint.isFakeBoldText = style.bold

            strokePaint.textSize = fontSize * dpr
            strokePaint.style = Paint.Style.STROKE
            strokePaint.strokeWidth = style.stroke * dpr
            strokePaint.strokeJoin = Paint.Join.ROUND
            strokePaint.color = Color.BLACK
            strokePaint.alpha = (style.opacity * 255).toInt().coerceIn(0, 255)

            val textW = textPaint.measureText(text)
            val textH = fontSize * dpr * 1.2f
            val padding = 4f * dpr
            val bmpW = (textW + padding * 2).toInt().coerceIn(1, 4096)
            val bmpH = (textH + padding * 2).toInt().coerceIn(1, 512)

            val bitmap = Bitmap.createBitmap(bmpW, bmpH, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)

            if (style.shadow > 0) {
                shadowPaint.color = Color.BLACK
                shadowPaint.alpha = (style.opacity * 80).toInt().coerceIn(0, 255)
                canvas.drawText(text, padding, textH - padding, shadowPaint)
            }

            if (style.stroke > 0) {
                canvas.drawText(text, padding, textH - padding, strokePaint)
            }

            canvas.drawText(text, padding, textH - padding, textPaint)

            spriteCache[id] = bitmap
            return bitmap
        } catch (_: Exception) {
            return null
        }
    }

    private fun evictOutOfWindow(now: Long) {
        if (spriteCache.isEmpty()) return
        val active = HashSet<String>()
        for (flight in flights) {
            val progress = (now - flight.item.timeMs).toFloat() / lifetimeMs
            if (progress >= 0 && progress <= 1.1f) {
                active.add(flight.item.id)
            }
        }
        val iterator = spriteCache.iterator()
        while (iterator.hasNext()) {
            val entry = iterator.next()
            if (entry.key !in active) {
                entry.value.recycle()
                iterator.remove()
            }
        }
    }

    private fun currentPositionMs(): Long {
        if (anchorTimeMs == 0L) return anchorPositionMs
        val elapsed = if (anchorMoving) {
            ((System.nanoTime() - anchorTimeMs) * anchorRate / 1_000_000f).toLong()
        } else 0L
        return (anchorPositionMs + elapsed).coerceAtLeast(0L)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        if (flights.isEmpty() || danmakuWidth <= 0) return

        val now = currentPositionMs()
        if (spriteCache.size > 256) evictOutOfWindow(now)

        val laneHeight = rowHeight
        val lifetime = lifetimeMs

        canvas.save()
        canvas.scale(dpr, dpr)
        for (flight in flights) {
            val progress = (now - flight.item.timeMs).toFloat() / lifetime
            if (progress < 0 || progress > 1f) continue

            val sprite = spriteCache[flight.item.id] ?: continue
            val spriteW = sprite.width.toFloat() / dpr
            val spriteH = sprite.height.toFloat() / dpr

            val totalDistance = danmakuWidth + flight.width
            val x = danmakuWidth - totalDistance * progress
            val y = videoTop + flight.lane * laneHeight + (laneHeight - spriteH) / 2f
            destination.set(x, y, x + spriteW, y + spriteH)
            canvas.drawBitmap(sprite, null, destination, null)
        }
        canvas.restore()
    }
}
