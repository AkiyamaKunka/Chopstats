package dev.calorietracker.calorie_tracker

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// The app icon's shortcut that waits for Dart (ShortcutActivity.kt), on the
/// JVM. Run with `./gradlew :app:testDebugUnitTest` from app/android.
class PickedShortcutTest {
    @After
    fun forget() {
        PickedShortcut.take()
    }

    @Test
    fun nothingWaitsAtAStartByTheIconItself() {
        assertFalse(PickedShortcut.waits)
        assertNull(PickedShortcut.take())
    }

    @Test
    fun handedOutOnce() {
        PickedShortcut.pick("photos")
        assertTrue(PickedShortcut.waits)
        assertEquals("photos", PickedShortcut.take())
        assertFalse(PickedShortcut.waits)
        assertNull(PickedShortcut.take())
    }

    @Test
    fun theNewestTakesThePlaceOfOneStillWaiting() {
        PickedShortcut.pick("photos")
        PickedShortcut.pick("usual")
        assertEquals("usual", PickedShortcut.take())
        assertNull(PickedShortcut.take())
    }

    @Test
    fun aStartWithoutOneLeavesNothingWaiting() {
        PickedShortcut.pick("text")
        PickedShortcut.pick(null)
        assertFalse(PickedShortcut.waits)
        assertNull(PickedShortcut.take())
    }
}
