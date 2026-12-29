package io.github.ccch1mneyyy.dsh_app.files

import android.content.Intent
import android.net.Uri
import android.test.AndroidTestCase

@Suppress("DEPRECATION")
class FileShareTest : AndroidTestCase() {
    private val file = Uri.parse("content://share/report.md")

    fun testOnlyTheFileRecipientGetsANewTask() {
        for (multiple in listOf(false, true)) {
            val send = Intent(if (multiple) Intent.ACTION_SEND_MULTIPLE else Intent.ACTION_SEND)
                .setType("text/markdown")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (multiple) send.putParcelableArrayListExtra(Intent.EXTRA_STREAM, arrayListOf(file))
            else send.putExtra(Intent.EXTRA_STREAM, file)
            val chooser = Intent.createChooser(send, "Pick a recipient")
            val originalFlags = chooser.flags
            separateFileShareTask(chooser)
            val target = chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
            assertEquals(originalFlags, chooser.flags)
            assertEquals(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION, target.flags)
            assertEquals("text/markdown", target.type)
            assertEquals(file, if (multiple) target.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)!!.single()
                else target.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        }
    }

    fun testTextViewAndIncomingSharesKeepTheirOwnLaunchFlags() {
        val text = Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_TEXT, "note")
        val view = Intent(Intent.ACTION_VIEW, file)
        val incoming = Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, file)
        separateFileShareTask(Intent.createChooser(text, null))
        separateFileShareTask(Intent.createChooser(view, null))
        separateFileShareTask(incoming)
        for (intent in listOf(text, view, incoming)) assertEquals(0, intent.flags)
    }
}
