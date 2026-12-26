package dev.calorietracker.calorie_tracker

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/// Where a shortcut of the app icon starts (res/xml/shortcuts.xml). Android
/// starts those with FLAG_ACTIVITY_CLEAR_TASK, which would finish a running
/// MainActivity, and its engine with everything typed in the app. So this
/// one takes the start, in a task of its own (taskAffinity "",
/// AndroidManifest.xml), and hands it on: it notes the shortcut, brings
/// MainActivity up as it is, or starts it, and is gone before it shows.
class ShortcutActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        PickedShortcut.pick(intent?.getStringExtra("shortcut"))
        startActivity(
            Intent(Intent.ACTION_MAIN)
                .setClass(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        finish()
    }
}

/// The shortcut of the app icon that was picked, until Dart takes it
/// (MainActivity's SHORTCUTS_CHANNEL), once. Kept here and not in
/// MainActivity's intent: any app can start that activity, and Android hands
/// one it recreates its old intent again. Main thread only.
internal object PickedShortcut {
    private var id: String? = null

    val waits: Boolean get() = id != null

    fun pick(shortcut: String?) {
        id = shortcut
    }

    fun take(): String? = id.also { id = null }
}
