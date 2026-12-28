// SPDX-License-Identifier: GPL-3.0-or-later

package io.github.frerol.doxapdf.doxa_platform

import android.graphics.pdf.PdfRenderer
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import java.io.File
import java.io.OutputStream
import java.util.concurrent.Executors

internal class PdfPrintAdapter(
    private val file: File,
    private val jobName: String,
) : PrintDocumentAdapter() {
    private val worker = Executors.newSingleThreadExecutor()

    override fun onLayout(
        oldAttributes: PrintAttributes?,
        newAttributes: PrintAttributes?,
        cancellation: CancellationSignal,
        callback: LayoutResultCallback,
        extras: Bundle?,
    ) {
        worker.execute {
            val result = runCatching {
                if (cancellation.isCanceled) return@runCatching null
                val fd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                val renderer = try {
                    PdfRenderer(fd)
                } catch (error: Exception) {
                    fd.close()
                    throw error
                }
                renderer.use {
                    PrintDocumentInfo.Builder(jobName)
                        .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                        .setPageCount(it.pageCount)
                        .build()
                }
            }
            when {
                cancellation.isCanceled -> callback.onLayoutCancelled()
                result.isFailure -> callback.onLayoutFailed(null)
                else -> callback.onLayoutFinished(result.getOrThrow()!!, oldAttributes != newAttributes)
            }
        }
    }

    override fun onWrite(
        pages: Array<out PageRange>,
        destination: ParcelFileDescriptor,
        cancellation: CancellationSignal,
        callback: WriteResultCallback,
    ) {
        worker.execute {
            val result = runCatching {
                ParcelFileDescriptor.AutoCloseOutputStream(destination).use {
                    copyPrintPdf(file, it) { cancellation.isCanceled }
                }
            }
            // The spooler selects the requested ranges from the complete PDF.
            when {
                cancellation.isCanceled -> callback.onWriteCancelled()
                result.isFailure -> callback.onWriteFailed(null)
                else -> callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
            }
        }
    }

    override fun onFinish() {
        worker.execute { file.delete() }
        worker.shutdown()
    }

    fun abandon() {
        worker.shutdown()
    }
}

internal fun copyPrintPdf(file: File, output: OutputStream, cancelled: () -> Boolean) {
    if (cancelled()) return
    file.inputStream().use { input ->
        val block = ByteArray(DEFAULT_BUFFER_SIZE)
        while (!cancelled()) {
            val count = input.read(block)
            if (count == -1) break
            if (cancelled()) break
            output.write(block, 0, count)
        }
    }
}
