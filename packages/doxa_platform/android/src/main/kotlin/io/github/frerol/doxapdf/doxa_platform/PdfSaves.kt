// SPDX-License-Identifier: GPL-3.0-or-later

package io.github.frerol.doxapdf.doxa_platform

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract.Document
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.OsConstants
import java.io.File
import java.io.FileNotFoundException
import java.io.InputStream
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

/** Serializes document writes and verification on a worker. */
internal class PdfSaves(private val context: Context) {
    private val resolver = context.contentResolver
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun canWrite(uri: String, callback: (Result<Boolean>) -> Unit) = perform(callback) {
        try {
            writeRestriction(contentUri(uri)) == null
        } catch (_: SecurityException) {
            false
        }
    }

    fun writeBack(uri: String, tempPath: String, callback: (Result<Unit>) -> Unit) = perform(callback) {
        val target = contentUri(uri)
        writeRestriction(target)?.let { throw FlutterError(it) }

        File(tempPath).inputStream().use { source ->
            val backup = File.createTempFile("saf-recovery-", ".pdf", context.cacheDir)
            try {
                openInput(target).use { input ->
                    backup.outputStream().use { input.copyTo(it) }
                }
            } catch (error: Exception) {
                backup.delete()
                throw error
            }

            try {
                writeAndVerify(target, source)
            } catch (error: Exception) {
                throw FlutterError(
                    saveError(error).code,
                    details = mapOf("recoveryPath" to backup.absolutePath),
                )
            }
            backup.delete()
            Unit
        }
    }

    fun saveCopy(uri: Uri, tempPath: String, callback: (Result<String?>) -> Unit) = perform(callback) {
        val target = contentUri(uri.toString())
        File(tempPath).inputStream().use { writeAndVerify(target, it) }
        target.toString()
    }

    /**
     * The size and last change of [uri], or null when the provider no longer
     * has it (FR-FILE-008). An unavailable query fails the probe.
     * A lost grant fails with permissionLost.
     */
    fun documentState(uri: String, callback: (Result<PlatformDocumentState?>) -> Unit) =
        perform(callback) {
            try {
                // Providers expose different metadata columns for the same file.
                val cursor = resolver.query(contentUri(uri), null, null, null, null)
                    ?: throw FlutterError("failed")
                cursor.use {
                    if (!cursor.moveToFirst()) return@use null
                    documentStateFromColumns { column ->
                        val index = cursor.getColumnIndex(column)
                        if (index < 0) null else cursor.getString(index)?.toLongOrNull()
                    }
                }
            } catch (_: FileNotFoundException) {
                null
            }
        }

    fun close() {
        worker.shutdown()
    }

    private fun writeRestriction(uri: Uri): String? = writeRestrictionFor(
        persistedWrite = resolver.persistedUriPermissions.any {
            it.isWritePermission && grantCovers(it.uri.toString(), uri.toString())
        },
        temporaryWrite = {
            context.checkCallingOrSelfUriPermission(uri, Intent.FLAG_GRANT_WRITE_URI_PERMISSION) ==
                PackageManager.PERMISSION_GRANTED
        },
        flags = { documentFlags(uri) },
        opensForWrite = { opensForWrite(uri) },
    )

    /**
     * The DocumentsContract flags of [uri], or null when its provider has
     * none: MediaStore rejects a query for the flags column (#291).
     */
    private fun documentFlags(uri: Uri): Int? = try {
        resolver.query(uri, null, null, null, null)?.use { cursor ->
            val column = cursor.getColumnIndex(Document.COLUMN_FLAGS)
            if (cursor.moveToFirst() && column >= 0 && !cursor.isNull(column)) cursor.getInt(column) else null
        }
    } catch (_: IllegalArgumentException) {
        null
    }

    /** Opens [uri] with "rw", which neither truncates nor writes, and closes it. */
    private fun opensForWrite(uri: Uri): Boolean = try {
        resolver.openFileDescriptor(uri, "rw")?.use { true } ?: false
    } catch (error: SecurityException) {
        throw error
    } catch (_: Exception) {
        false
    }

    private fun writeAndVerify(uri: Uri, source: InputStream) {
        val expected = MessageDigest.getInstance("SHA-256")
        // Only success after closing the output and independently reading back
        // the bytes. A provider may ignore the truncate flag or buffer writes.
        val output = resolver.openOutputStream(uri, "wt") ?: throw FlutterError("failed")
        output.use { DigestInputStream(source, expected).copyTo(it) }
        val actual = MessageDigest.getInstance("SHA-256")
        openInput(uri).use { input ->
            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
            while (true) {
                val count = input.read(buffer)
                if (count == -1) break
                actual.update(buffer, 0, count)
            }
        }
        if (!expected.digest().contentEquals(actual.digest())) throw FlutterError("mismatch")
    }

    private fun openInput(uri: Uri): InputStream =
        resolver.openInputStream(uri) ?: throw FlutterError("failed")

    private fun <T> perform(callback: (Result<T>) -> Unit, action: () -> T) {
        worker.execute {
            val result = runCatching(action).recoverCatching { throw saveError(it) }
            main.post { callback(result) }
        }
    }
}

/** Reads the available metadata for an existing row (FR-FILE-008). */
internal fun documentStateFromColumns(readLong: (String) -> Long?): PlatformDocumentState =
    PlatformDocumentState(
        size = readLong(OpenableColumns.SIZE) ?: -1,
        lastModified = readLong(Document.COLUMN_LAST_MODIFIED)
            ?: readLong(MediaStore.MediaColumns.DATE_MODIFIED)?.let { it * 1_000 }
            ?: -1,
    )

/**
 * Null when a document with these [flags] (null when the provider gave
 * none) can be written, else "readOnly". Some providers write documents
 * without FLAG_SUPPORTS_WRITE (the media provider behind the picker's
 * Recent and Documents roots, on Android 16), so a missing flag is
 * checked with [opensForWrite].
 */
/**
 * Null when the document can be written, else why not. Another app's
 * "Open with" grants write access only while the grant lasts, without a
 * persistable grant (#291): it counts as long as it does.
 */
internal fun writeRestrictionFor(
    persistedWrite: Boolean,
    temporaryWrite: () -> Boolean,
    flags: () -> Int?,
    opensForWrite: () -> Boolean,
): String? {
    if (!persistedWrite && !temporaryWrite()) return "permissionLost"
    return writeVerdict(flags(), opensForWrite)
}

internal fun writeVerdict(flags: Int?, opensForWrite: () -> Boolean): String? = when {
    flags != null && flags and Document.FLAG_SUPPORTS_WRITE != 0 -> null
    opensForWrite() -> null
    else -> "readOnly"
}

internal fun contentUri(value: String): Uri = Uri.parse(value).also {
    if (it.scheme != "content" || it.authority.isNullOrEmpty()) throw FlutterError("failed")
}

internal fun saveError(error: Throwable): FlutterError {
    if (error is FlutterError) return error
    for (cause in generateSequence(error) { it.cause }) {
        if (cause is SecurityException) return FlutterError("permissionLost")
        // Binder/provider I/O may retain the errno only in the exception message.
        val errno = (cause as? ErrnoException)?.errno
        val message = cause.message.orEmpty()
        if (errno == OsConstants.ENOSPC || errno == OsConstants.EDQUOT ||
            "ENOSPC" in message || "EDQUOT" in message
        ) return FlutterError("noSpace")
        if (errno == OsConstants.EROFS || "EROFS" in message) return FlutterError("readOnly")
    }
    return FlutterError("failed")
}
