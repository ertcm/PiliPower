package com.example.piliplus

import android.content.ContentResolver
import android.graphics.BitmapFactory
import android.media.Image
import android.net.Uri
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.LuminanceSource
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader

/** QR only. Frames and picked images stay in memory on this device. */
internal object LoginQrDecoder {
    private val hints = mapOf(DecodeHintType.TRY_HARDER to true)

    private fun decode(source: LuminanceSource): String? {
        for (input in listOf(source, source.invert())) {
            try {
                val result = QRCodeReader().decode(BinaryBitmap(HybridBinarizer(input)), hints)
                return result.text?.takeIf { it.length <= 1536 }
            } catch (_: Exception) {
                // No QR in this frame.
            }
        }
        return null
    }

    fun frame(image: Image): String? {
        val luma = image.planes[0]
        if (luma.pixelStride != 1) return null
        val width = image.width
        val height = image.height
        val stride = luma.rowStride
        val bytes = ByteArray(width * height)
        for (y in 0 until height) {
            luma.buffer.position(y * stride)
            luma.buffer.get(bytes, y * width, width)
        }
        val side = minOf(width, height)
        return decode(PlanarYUVLuminanceSource(
            bytes, width, height, (width - side) / 2, (height - side) / 2, side, side, false
        ))
    }

    fun image(resolver: ContentResolver, uri: Uri): String? {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return null
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
        if (options.outWidth !in 16..32768 || options.outHeight !in 16..32768) return null
        options.inJustDecodeBounds = false
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize.coerceAtLeast(1) > 2048) {
            options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
        }
        val image = resolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, options)
        } ?: return null
        try {
            val w = image.width
            val h = image.height
            if (w.toLong() * h > 4_200_000L) return null
            val pixels = IntArray(w * h)
            image.getPixels(pixels, 0, w, 0, 0, w, h)
            val source = RGBLuminanceSource(w, h, pixels)
            return decode(source) ?: run {
                val side = minOf(w, h)
                decode(source.crop((w - side) / 2, (h - side) / 2, side, side))
            }
        } finally {
            image.recycle()
        }
    }
}
