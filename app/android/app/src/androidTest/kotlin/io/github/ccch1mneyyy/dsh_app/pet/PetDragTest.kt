@file:Suppress("DEPRECATION")

package io.github.ccch1mneyyy.dsh_app.pet

import android.os.SystemClock
import android.test.InstrumentationTestCase
import android.view.MotionEvent
import android.view.View

/** Synthetic gestures on an unattached view. No overlay window or permission is needed. */
class PetDragTest : InstrumentationTestCase() {
    fun testPetFlingRight() = drag(companion = false, direction = 1)
    fun testCompanionFlingLeft() = drag(companion = true, direction = -1)

    fun testPetMovesEvenWithoutIntermediateMove() = drag(companion = false, direction = -1, steps = listOf(0, 6))
    fun testCompanionCrossesSlopOnRelease() = drag(companion = true, direction = 1, steps = listOf(0, 0, 6))
    fun testShortReleaseStillPokes() = drag(companion = true, direction = 1, steps = listOf(0, 0))

    private fun drag(companion: Boolean, direction: Int, steps: List<Int> = (0..6).toList()) {
        var drop = WindowPos(0, 0)
        var speed: Float? = null
        var starts = 0
        var pokes = 0
        instrumentation.runOnMainSync {
            val context = instrumentation.targetContext
            val view = PetView(context, object : PetView.Listener {
                override fun onDragStart() { starts++ }
                override fun onDrag(dx: Int, dy: Int) { drop = WindowPos(dx, dy) }
                override fun onDragEnd(velocityX: Float) { speed = velocityX }
                override fun onDragCancel() {}
                override fun onPoke(leftHalf: Boolean, x: Float, y: Float) { pokes++ }
                override fun onTap(leftHalf: Boolean) {}
                override fun onLongPress(rawX: Float?, rawY: Float?) {}
                override fun onMenuMove(rawX: Float, rawY: Float) {}
                override fun onMenuEnd(rawX: Float, rawY: Float, cancelled: Boolean) {}
                override fun onShownChanged(shown: Boolean) {}
                override fun onBlendEnd() {}
            })
            if (companion) view.setCompanion(View(context), CompanionFloatGeometry(320, 320))
            val down = SystemClock.uptimeMillis()
            for ((index, step) in steps.withIndex()) {
                val action = when (index) {
                    0 -> MotionEvent.ACTION_DOWN
                    steps.lastIndex -> MotionEvent.ACTION_UP
                    else -> MotionEvent.ACTION_MOVE
                }
                val raw = 500f + direction * step * 40f
                // The window catches up after an animation. The finger still moves forward
                // on screen, while its position within the moving view heads the other way.
                val local = 160f + direction * (3 - step) * 28f
                val event = MotionEvent.obtain(down, down + index * 12L, action, raw, 120f + step * 8, 0)
                try {
                    event.offsetLocation(local - raw, 0f)
                    view.onTouchEvent(event)
                    assertEquals(local, event.x, 0.01f)
                } finally {
                    event.recycle()
                }
            }
        }
        if (steps.last() == 0) {
            assertEquals(1, pokes)
            assertEquals(0, starts)
            assertNull(speed)
            return
        }
        assertEquals(0, pokes)
        assertEquals(1, starts)
        assertEquals("release speed $speed", WindowPos(direction * 240, 48), drop)
        assertNotNull(speed)
        if (steps.size == 7) {
            assertTrue("fling followed the moving window ($speed)", direction * speed!! >= EdgeSnap.FLING_PX_PER_S)
        }
    }
}
