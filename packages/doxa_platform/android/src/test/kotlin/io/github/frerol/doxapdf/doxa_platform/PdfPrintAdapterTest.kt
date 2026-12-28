// SPDX-License-Identifier: GPL-3.0-or-later

package io.github.frerol.doxapdf.doxa_platform

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.OutputStream
import kotlin.io.path.createTempFile
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

internal class PdfPrintAdapterTest {
    @Test
    fun streamsTheWholeFileAndStopsWhenCancelledDuringWriting() {
        val bytes = ByteArray(3 * DEFAULT_BUFFER_SIZE) { (it % 251).toByte() }
        val file = createTempFile().toFile()
        try {
            file.writeBytes(bytes)
            val complete = ByteArrayOutputStream()
            copyPrintPdf(file, complete) { false }
            assertContentEquals(bytes, complete.toByteArray())

            val partial = ByteArrayOutputStream()
            copyPrintPdf(file, partial) { partial.size() > 0 }
            assertTrue(partial.size() in 1 until bytes.size)
            assertContentEquals(bytes.copyOf(partial.size()), partial.toByteArray())
        } finally {
            file.delete()
        }
    }

    @Test
    fun surfacesBrokenSpoolWrites() {
        val file = createTempFile().toFile()
        try {
            file.writeText("Print data")
            val destination = object : OutputStream() {
                override fun write(value: Int) = throw IOException("Spool closed")
            }
            assertFailsWith<IOException> { copyPrintPdf(file, destination) { false } }
        } finally {
            file.delete()
        }
    }
}
