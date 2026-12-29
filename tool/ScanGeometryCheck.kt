package com.example.piliplus

import kotlin.math.abs

// Compile with ScanGeometry.kt, then run com.example.piliplus.ScanGeometryCheckKt.
fun main() {
    fun close(a: Float, b: Float) = check(abs(a - b) < 0.001f) { "$a != $b" }
    var checks = 0
    for ((w, h) in listOf(1280 to 720, 640 to 480, 720 to 1280, 1080 to 1080)) {
        for (sensor in listOf(0, 90, 180, 270)) {
            val geometry = ScanGeometry(w, h, sensor)
            check(geometry.transform(0, 128, 0) == null)
            check(geometry.transform(128, 0, 0) == null)
            for (turns in 0..3) {
                for ((vw, vh) in listOf(901 to 901, 640 to 640, 1200 to 800, 480 to 720)) {
                    val fit = checkNotNull(geometry.transform(vw, vh, turns))
                    close(fit.rotateDegrees, -90f * turns)
                    val width = vw * fit.scaleX
                    val height = vh * fit.scaleY
                    // A square in sensor pixels must still be square in the preview.
                    val sx = width / (if (sensor % 180 == 0) w else h)
                    val sy = height / (if (sensor % 180 == 0) h else w)
                    close(sx, sy)
                    val dx = (if (turns % 2 == 0) width else height) - vw
                    val dy = (if (turns % 2 == 0) height else width) - vh
                    check(dx > -0.001f && dy > -0.001f)
                    close(minOf(dx, dy), 0f)
                    // LoginQrDecoder.frame reads the central min(w,h) square.
                    if (vw == vh) close(vw / sx, minOf(w, h).toFloat())
                    checks++
                }
            }
        }
    }
    println("$checks scanner preview geometry cases passed")
}
