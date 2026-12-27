package com.yellowbird.yellowbird

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.widget.ImageView

/**
 * Preserved full-screen YellowBird Splash Screen view matching LaunchImageView.java:
 * renders the Sapkal Knowledge Hub hero artwork centered above the "Powered by YellowBird"
 * footer and layered yellow wave pinned flush to the bottom edge without stretching.
 */
class LaunchImageView(context: Context) : ImageView(context) {
    private val drawPaint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG or Paint.DITHER_FLAG)
    private val splashBitmap: Bitmap?

    init {
        setWillNotDraw(false)
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeResource(resources, R.drawable.splash_screen, options)
        val width = resources.displayMetrics.widthPixels
        val height = resources.displayMetrics.heightPixels
        var sampleSize = 1
        while (options.outWidth / (sampleSize * 2) >= width &&
            options.outHeight / (sampleSize * 2) >= height
        ) {
            sampleSize *= 2
        }
        options.inSampleSize = sampleSize
        options.inJustDecodeBounds = false
        options.inScaled = false
        splashBitmap = BitmapFactory.decodeResource(resources, R.drawable.splash_screen, options)
    }

    override fun onDraw(canvas: Canvas) {
        canvas.drawColor(Color.WHITE)
        val bitmap = splashBitmap ?: return
        if (bitmap.isRecycled) return

        val width = getWidth()
        val height = getHeight()
        if (width <= 0 || height <= 0) return

        val bw = bitmap.width
        val bh = bitmap.height
        if (bw <= 0 || bh <= 0) return

        val footerSrcTop = Math.round(bh * FOOTER_TOP_RATIO)
        val footerSrcH = Math.max(1, bh - footerSrcTop)

        var footerScale = width / bw.toFloat()
        var footerHeight = footerSrcH * footerScale
        if (footerHeight > height * 0.34f) {
            footerScale = (height * 0.34f) / footerSrcH.toFloat()
            footerHeight = footerSrcH * footerScale
        }
        val footerWidth = bw * footerScale
        val footerLeft = (width - footerWidth) / 2f
        val footerTop = height - footerHeight

        val footerSrc = Rect(0, footerSrcTop, bw, bh)
        val footerDst = RectF(footerLeft, footerTop, footerLeft + footerWidth, height.toFloat())

        val heroSrcTop = Math.round(bh * HERO_TOP_RATIO)
        val heroSrcBottom = Math.round(bh * HERO_BOTTOM_RATIO)
        val heroSrcH = Math.max(1, heroSrcBottom - heroSrcTop)

        val availableHeight = Math.max(1f, footerTop * 0.88f)
        val heroScale = Math.min(width / bw.toFloat(), availableHeight / heroSrcH.toFloat())
        val heroDstW = bw * heroScale
        val heroDstH = heroSrcH * heroScale
        val heroLeft = (width - heroDstW) / 2f
        val heroTop = Math.max(0f, (footerTop - heroDstH) * 0.48f)

        val heroSrc = Rect(0, heroSrcTop, bw, heroSrcBottom)
        val heroDst = RectF(heroLeft, heroTop, heroLeft + heroDstW, heroTop + heroDstH)

        canvas.drawBitmap(bitmap, heroSrc, heroDst, drawPaint)
        canvas.drawBitmap(bitmap, footerSrc, footerDst, drawPaint)
    }

    companion object {
        private const val SOURCE_HEIGHT = 4096f
        private const val HERO_TOP_RATIO = 700f / SOURCE_HEIGHT
        private const val HERO_BOTTOM_RATIO = 2550f / SOURCE_HEIGHT
        private const val FOOTER_TOP_RATIO = 3280f / SOURCE_HEIGHT
    }
}
