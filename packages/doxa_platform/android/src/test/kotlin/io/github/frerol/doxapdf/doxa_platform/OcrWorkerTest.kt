// SPDX-License-Identifier: GPL-3.0-or-later

package io.github.frerol.doxapdf.doxa_platform

import java.io.IOException
import java.io.InputStream
import kotlin.io.path.createTempDirectory
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse

/** Models on disk for Tesseract (FR-UTIL-001, ADR-0007). */
internal class OcrWorkerTest {
    private val directory = createTempDirectory("doxa-ocr").toFile()
    private val target = directory.resolve("tessdata/por.traineddata")
    private val model = ByteArray(200_000) { (it % 251).toByte() }

    @AfterTest
    fun deleteFiles() {
        directory.deleteRecursively()
    }

    @Test
    fun replacesAModelThatIsShorterOrFromAnotherVersion() {
        val older = model.copyOf().also { it[150_000] = -1 }
        for (installed in listOf(null, model.copyOf(1000), model + 1, older)) {
            target.parentFile!!.mkdirs()
            installed?.let(target::writeBytes)
            installModel(target) { model.inputStream() }
            assertContentEquals(model, target.readBytes())
        }
    }

    @Test
    fun aCopyThatFailsLeavesNoModel() {
        val failing = object : InputStream() {
            override fun read(): Int = throw IOException("No space")
        }
        assertFailsWith<IOException> { installModel(target) { failing } }
        assertFalse(target.exists())
        assertEquals(emptyList(), target.parentFile!!.list()!!.toList())
    }
}
