package io.github.ccch1mneyyy.dsh_app.runtime

import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import java.security.MessageDigest
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class EngineShimTest {
    @get:Rule val temp = TemporaryFolder()

    private val script = "#!/bin/sh\nprintf ready\n"
    private val expected = MessageDigest.getInstance("SHA-256").digest(script.toByteArray())
        .joinToString("") { "%02x".format(it) }

    private fun install(base: File): File {
        val shim = File(base, "usr/local/bin/dsh")
        shim.parentFile!!.mkdirs()
        shim.writeText(script)
        Files.setPosixFilePermissions(shim.toPath(), PosixFilePermissions.fromString("rw-r-----"))
        return shim
    }

    @Test fun restoresOnlyOwnerExecutionForTheOriginalEngineShim() {
        val root = temp.newFolder("rootfs")
        val shim = install(root)
        assertTrue(restoreEngineShimMode(root, expected))
        assertEquals("rwxr-----", PosixFilePermissions.toString(Files.getPosixFilePermissions(shim.toPath())))
        assertEquals(script, shim.readText())
        assertFalse(restoreEngineShimMode(root, expected))
    }

    @Test fun leavesReplacementsLinksAndOlderInstallationsAlone() {
        val root = temp.newFolder("rootfs")
        val shim = install(root)
        assertFalse(restoreEngineShimMode(root, null))
        assertFalse(shim.canExecute())
        shim.appendText("# custom\n")
        assertFalse(restoreEngineShimMode(root, expected))
        assertFalse(shim.canExecute())
        assertTrue(shim.delete())
        assertFalse(restoreEngineShimMode(root, expected))
        val outside = install(temp.newFolder("other"))
        Files.createSymbolicLink(shim.toPath(), outside.toPath())
        assertFalse(restoreEngineShimMode(root, expected))
        assertTrue(shim.delete())
        assertTrue(shim.parentFile!!.delete())
        Files.createSymbolicLink(shim.parentFile!!.toPath(), outside.parentFile!!.toPath())
        assertFalse(restoreEngineShimMode(root, expected))
        assertFalse(outside.canExecute())
    }
}
