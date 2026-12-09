// SPDX-License-Identifier: GPL-3.0-or-later

package io.github.frerol.doxapdf.doxa_platform

import kotlin.test.Test
import kotlin.test.assertEquals

/** Regression coverage for FR-FILE-008. */
internal class DocumentStateTest {
    @Test
    fun documentsProviderKeepsModificationTimeInMilliseconds() {
        val columns = mapOf("_size" to 4_096L, "last_modified" to 1_700_000_000_123L)

        assertEquals(
            PlatformDocumentState(size = 4_096L, lastModified = 1_700_000_000_123L),
            documentStateFromColumns(columns::get),
        )
    }

    @Test
    fun mediaStoreConvertsModificationTimeFromSecondsToMilliseconds() {
        val columns = mapOf("_size" to 4_096L, "date_modified" to 1_700_000_000L)

        assertEquals(
            PlatformDocumentState(size = 4_096L, lastModified = 1_700_000_000_000L),
            documentStateFromColumns(columns::get),
        )
    }

    @Test
    fun missingModificationColumnReturnsPartialState() {
        val columns = mapOf("_size" to 4_096L)

        assertEquals(
            PlatformDocumentState(size = 4_096L, lastModified = -1L),
            documentStateFromColumns(columns::get),
        )
    }

    @Test
    fun temporaryWriteGrantFromAnotherAppAllowsSaving() {
        // "Open with" from a file manager: a MediaStore URI with a write grant
        // that is not persistable, and no DocumentsContract flags.
        assertEquals(
            null,
            writeRestrictionFor(
                persistedWrite = false,
                temporaryWrite = { true },
                flags = { null },
                opensForWrite = { true },
            ),
        )
        assertEquals(
            "permissionLost",
            writeRestrictionFor(
                persistedWrite = false,
                temporaryWrite = { false },
                flags = { null },
                opensForWrite = { true },
            ),
        )
        assertEquals(
            "readOnly",
            writeRestrictionFor(
                persistedWrite = false,
                temporaryWrite = { true },
                flags = { null },
                opensForWrite = { false },
            ),
        )
    }
}
