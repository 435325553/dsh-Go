package io.github.ccch1mneyyy.dsh_app.files

import android.content.Intent

/**
 * Keep the chooser in our task so share_plus gets the selection result. Only
 * its file recipient belongs in another task: a receiver can push its own
 * contact picker and home screen, then clear the history underneath them.
 */
@Suppress("DEPRECATION")
internal fun separateFileShareTask(chooser: Intent) {
    if (chooser.action != Intent.ACTION_CHOOSER) return
    val target = chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT) ?: return
    if ((target.action == Intent.ACTION_SEND || target.action == Intent.ACTION_SEND_MULTIPLE) &&
        target.hasExtra(Intent.EXTRA_STREAM)
    ) {
        target.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
}
