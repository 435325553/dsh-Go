package io.github.ccch1mneyyy.dsh_app.runtime

import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermission.OWNER_EXECUTE
import java.security.MessageDigest

/** A missing execute bit on the bundled wrapper breaks both normal and safe starts. */
internal fun restoreEngineShimMode(rootfs: File, expectedSha256: String?): Boolean {
    if (expectedSha256.isNullOrEmpty()) return false
    val path = "usr/local/bin/dsh"
    val shim = File(rootfs, path)
    if (!shim.isFile || shim.canonicalFile != File(rootfs.canonicalFile, path)) return false

    // canExecute() can also reflect a mount policy. Only fix a missing mode bit.
    if (OWNER_EXECUTE in Files.getPosixFilePermissions(shim.toPath())) return false
    val hash = MessageDigest.getInstance("SHA-256")
    shim.inputStream().use { input ->
        val buffer = ByteArray(8192)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            hash.update(buffer, 0, count)
        }
    }
    val digest = hash.digest().joinToString("") { "%02x".format(it) }
    return digest == expectedSha256 && shim.setExecutable(true, true)
}
