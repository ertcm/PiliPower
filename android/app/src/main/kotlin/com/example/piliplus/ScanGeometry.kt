package com.example.piliplus

/** Camera2 buffer dimensions before rotation. No Android dependencies. */
internal class ScanGeometry(val width: Int, val height: Int, sensorDegrees: Int) {
    // TextureView already rotates the buffer according to SENSOR_ORIENTATION.
    private val swapped = sensorDegrees % 180 != 0
    private val uprightWidth = if (swapped) height else width
    private val uprightHeight = if (swapped) width else height

    data class Transform(val scaleX: Float, val scaleY: Float, val rotateDegrees: Float)

    /** Undo the implicit stretch to view bounds, then center-crop at uniform scale. */
    fun transform(viewWidth: Int, viewHeight: Int, displayTurns: Int): Transform? {
        if (viewWidth <= 0 || viewHeight <= 0) return null
        val sideways = displayTurns % 2 != 0
        val fill = maxOf(
            viewWidth.toFloat() / (if (sideways) uprightHeight else uprightWidth),
            viewHeight.toFloat() / (if (sideways) uprightWidth else uprightHeight),
        )
        return Transform(
            fill * uprightWidth / viewWidth,
            fill * uprightHeight / viewHeight,
            -90f * displayTurns,
        )
    }
}
