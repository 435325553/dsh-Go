@file:Suppress("DEPRECATION")

package io.github.ccch1mneyyy.dsh_app.diagnostics

import android.test.AndroidTestCase

class AppStorageTest : AndroidTestCase() {
    fun testOwnAppStorageIsAvailableWithoutUsageAccess() {
        val bytes = DiagnosticsPlugin.appStorage(context)
        assertTrue(bytes.getValue("appBytes") > 0)
        assertTrue(bytes.getValue("cacheBytes") >= 0)
        assertTrue(bytes.getValue("dataBytes") >= bytes.getValue("cacheBytes"))
    }
}
