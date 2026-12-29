package com.example.piliplus

import java.util.ArrayDeque
import kotlin.math.max

internal data class TvDmMessage(
    val text: String, val color: Int, val type: Int, val own: Boolean, val colorful: Boolean, val count: Int
) {
    var itemId = 0
    var triedAt = -1L
}

/** Bounded priority queue on the render looper. Busy lanes must not force
 * continuous vsync while paused, nor hold up other lanes or ordinary traffic. */
internal class TvDmInbox {
    private val own = ArrayDeque<TvDmMessage>()
    private val ordinary = ArrayDeque<TvDmMessage>()
    val size get() = own.size + ordinary.size

    fun offer(message: TvDmMessage, paused: Boolean) {
        if (message.type !in 0..2 || message.text.isBlank()) return
        if (message.own) {
            if (own.size == 8) own.removeFirst()
            own.addLast(message)
        } else if (!paused && ordinary.size < 96) ordinary.addLast(message)
    }

    fun ready(revision: Long, paused: Boolean): Boolean =
        (!paused && ordinary.isNotEmpty()) || (own.isNotEmpty() && own.any { it.triedAt != revision })

    fun poll(revision: Long, paused: Boolean): TvDmMessage? {
        repeat(own.size) {
            val message = own.removeFirst()
            if (message.triedAt != revision) return message
            own.addLast(message)
        }
        return if (paused) null else ordinary.pollFirst()
    }

    fun retry(message: TvDmMessage, revision: Long) {
        if (!message.own) return
        message.triedAt = revision
        own.addLast(message)
    }

    fun clear() {
        own.clear()
        ordinary.clear()
    }
}

// Logical pixels, independent of the texture resolution. Durations have
// already been adjusted for the player's speed by DanmakuOptions.
internal data class TvDmRules(
    val width: Float, val rows: Int, val scrollMs: Float, val staticMs: Float,
    val fixedVelocity: Boolean, val massive: Boolean, val staticToScroll: Boolean,
    val hideScroll: Boolean, val hideTop: Boolean, val hideBottom: Boolean
) {
    fun pixelsPerMs(itemWidth: Float): Float {
        if (scrollMs < 0f) return -scrollMs
        val distance = if (fixedVelocity) width else width + itemWidth
        return distance / scrollMs.coerceAtLeast(1f)
    }

    // The master switch clears and disposes this session in Flutter.
    // A self-send only bypasses individual type filters.
    fun hidden(type: Int, own: Boolean) = when (type) {
        0 -> hideScroll && !own
        1 -> hideTop && !own
        2 -> hideBottom && !own
        else -> true
    }
}

/** Single writer on the render looper. Never retain a bitmap for a rejected item. */
internal class TvDmTracks<T>(var rules: TvDmRules) {
    class Item<T>(
        val row: Int, val type: Int, val width: Float, val own: Boolean,
        var x: Float, var age: Float, val image: T, val bytes: Int
    ) {
        var itemId = 0
        var overflow = false
    }
    val items = ArrayList<Item<T>>()
    private var bytes = 0
    private var scrollDemandMs = 0f
    // Per session, monotonic even across seeks. A reset (seek, filters,
    // viewport change) can now be distinguished from a normal left-edge exit.
    var scrollAdded = 0
        private set
    var scrollExited = 0
        private set
    var scrollRemoved = 0
        private set
    var blockedFixed = 0
        private set
    var moving = 0
        private set
    var revision = 0L
        private set
    private var lastFrame = 0L
    private var paused = false
    private var tails = arrayOfNulls<Item<T>>(rules.rows)
    private var fixed = BooleanArray(rules.rows)
    private var conflicts = BooleanArray(rules.rows)

    fun clear() {
        scrollRemoved += moving
        items.clear()
        bytes = 0
        moving = 0
        scrollDemandMs = 0f
        revision++
        freeze()
        reindex()
    }

    fun freeze() { lastFrame = 0L }

    private fun visibleStart(width: Float) = max(0f, rules.width - width - 8f)

    fun setPaused(value: Boolean) {
        if (paused == value) return
        paused = value
        freeze()
        // A pause may win the race between admission at x=width and the
        // first moving frame. Reveal the sender's text without advancing time.
        if (value) for (item in items) {
            if (item.own && item.type == 0 && item.age < 150f && item.x > visibleStart(item.width)) {
                item.x = visibleStart(item.width)
            }
        }
        revision++
    }

    fun update(next: TvDmRules) {
        if (rules == next) return
        val oldWidth = rules.width
        rules = next
        revision++
        if (tails.size != next.rows) {
            tails = arrayOfNulls(next.rows)
            fixed = BooleanArray(next.rows)
            conflicts = BooleanArray(next.rows)
        }
        for (i in items.lastIndex downTo 0) {
            val item = items[i]
            // A narrower admission area retires lanes. It must not evict
            // their existing messages, even when no new rows currently fit.
            if (next.hidden(item.type, item.own)) {
                remove(i)
            } else if (item.type == 0) {
                if (oldWidth != next.width) {
                    // Preserve progress over the entire journey, including
                    // the trailing edge after the first glyph crosses x=0.
                    val remaining = (item.x + item.width) / (oldWidth + item.width)
                    item.x = remaining * (next.width + item.width) - item.width
                }
            } else {
                item.x = if (item.overflow) overflowX(item.row, item.width, item.type)
                    else (next.width - item.width) / 2
            }
        }
        reindex()
    }

    private fun remove(i: Int, exited: Boolean = false) {
        val item = items.removeAt(i)
        bytes -= item.bytes
        if (item.type == 0) {
            moving--
            if (exited) scrollExited++ else scrollRemoved++
        }
        revision++
    }

    private fun reindex() {
        fixed.fill(false)
        tails.fill(null)
        for (i in items.indices) {
            val item = items[i]
            if (item.row >= rules.rows) continue
            if (item.type == 0) tails[item.row] = item else fixed[item.row] = true
        }
    }

    // No per-frame text measurement, allocations or wall-clock jumps on resume.
    fun advance(frameNanos: Long) {
        if (paused) return
        val ms = if (lastFrame == 0L) 0f else max(0L, frameNanos - lastFrame) / 1_000_000f
        lastFrame = frameNanos
        scrollDemandMs = max(0f, scrollDemandMs - ms)
        val n = items.size
        for (i in items.lastIndex downTo 0) {
            val item = items[i]
            // Never spend the initial visible interval of a self-send on a
            // missed vsync or a stalled surface. Keep normal timing untouched.
            val elapsed = if (item.own && item.age < 500f) ms.coerceAtMost(250f) else ms
            item.age += elapsed
            if (item.type == 0) {
                item.x -= elapsed * rules.pixelsPerMs(item.width)
                if (item.x + item.width <= 0f) remove(i, exited = true)
            } else if (item.age >= rules.staticMs) remove(i)
        }
        if (n != items.size) reindex()
    }

    private fun fits(row: Int, width: Float, start: Float): Boolean {
        if (fixed[row] && !rules.massive) return false
        val last = tails[row] ?: return true
        val right = last.x + last.width
        // A wider item moves faster. Check both entry and exit for collisions.
        return right <= start && (rules.fixedVelocity || rules.scrollMs < 0 ||
            width <= last.width ||
            right * (rules.width + width) <= start * (rules.width + last.width))
    }

    private fun overflowX(row: Int, width: Float, type: Int): Float {
        val center = (rules.width - width) / 2
        val fixedItem = items.firstOrNull { it.row == row && it.type != 0 && !it.overflow }
            ?: return center
        val right = (rules.width + fixedItem.width) / 2 + 8f
        if (right + width > rules.width) return center
        // On a one-row viewport a top and a bottom send share the same
        // physical row. Use both sides of the original centered text.
        val opposite = items.firstOrNull {
            it.row == row && it.overflow && it.type != 0 && it.type != type
        }
        return if (opposite != null && opposite.x >= rules.width / 2)
            rules.width - right - width else right
    }

    private fun fixedRow(bottom: Boolean, left: Float, own: Boolean): Int {
        // Fixed comments should not continually evict every rolling line in
        // a mixed burst. A static-only scene can still use the entire area.
        if (!own && !rules.massive && rules.rows > 1 && (moving > 0 || scrollDemandMs > 0) &&
            fixed.count { it } >= (rules.rows + 1) / 2) return -1
        // Prefer an empty row. If all lanes are busy, test every moving
        // glyph once, including long tails and self-sends in the same lane.
        for (i in fixed.indices) {
            val row = if (bottom) fixed.lastIndex - i else i
            if (!fixed[row] && (rules.massive || tails[row] == null)) return row
        }
        conflicts.fill(false)
        val right = rules.width - left
        for (i in items.indices) {
            val item = items[i]
            if (item.type != 0 || item.row >= rules.rows || fixed[item.row] || conflicts[item.row]) continue
            // Already passed, or still to the right when the fixed item expires.
            if (item.x + item.width <= left) continue
            if (item.x - rules.pixelsPerMs(item.width) * rules.staticMs >= right) continue
            conflicts[item.row] = true
        }
        for (i in fixed.indices) {
            val row = if (bottom) fixed.lastIndex - i else i
            if (!fixed[row] && !conflicts[row]) return row
        }
        return -1
    }

    private fun Item<T>.canYield(): Boolean = !own && type == 0 && x >= rules.width

    private fun reserve(size: Int, own: Boolean): Boolean {
        val limit = 20 * 1024 * 1024
        if (size !in 0..limit) return false
        if (items.size < 256 && bytes + size <= limit) return true
        if (!own) return false
        // Own messages may displace queued glyphs, but never an on-screen one.
        var available = limit - bytes
        for (i in items.lastIndex downTo 0) {
            val item = items[i]
            if (item.canYield()) {
                available += item.bytes
                if (available >= size) {
                    for (j in items.lastIndex downTo i) {
                        if (items[j].canYield()) remove(j)
                    }
                    reindex()
                    return true
                }
            }
        }
        return false
    }

    fun add(source: Int, width: Float, own: Boolean, size: Int, raster: () -> T): Boolean {
        if (rules.rows == 0 || rules.hidden(source, own) || !width.isFinite() || width <= 0) return false
        val left = (rules.width - width) / 2
        val start = if (own && paused) visibleStart(width) else rules.width
        var row = -1
        var type = source
        var overflow = false
        if (type != 0) {
            if (left >= 0 || !rules.staticToScroll) row = fixedRow(type == 2, left, own)
            if (row < 0) {
                blockedFixed++
                if (rules.staticToScroll && !rules.hideScroll &&
                    (!own || tails.indices.any { fits(it, width, start) })) {
                    type = 0
                } else if (own) {
                    // One extra self-send per edge. Leave every existing
                    // glyph and its lifetime intact, including rolling tails.
                    if (items.any { it.overflow && it.type == type }) return false
                    row = if (type == 2) fixed.lastIndex else 0
                    overflow = true
                } else return false
            }
        }
        if (type == 0) {
            scrollDemandMs = 1200f
            row = tails.indices.firstOrNull { fits(it, width, start) } ?: when {
                own -> {
                    if (items.any { it.overflow && it.type == 0 }) return false
                    overflow = true
                    0
                }
                rules.massive -> items.size % rules.rows
                else -> return false
            }
        }
        if (!reserve(size, own)) return false
        val x = if (type == 0) start else if (overflow) overflowX(row, width, type) else left
        val item = Item(row, type, width, own, x, 0f, raster(), size)
        item.overflow = overflow
        items.add(item)
        revision++
        if (type == 0) {
            moving++
            scrollAdded++
        }
        bytes += size
        if (type == 0) tails[row] = item else fixed[row] = true
        return true
    }
}
