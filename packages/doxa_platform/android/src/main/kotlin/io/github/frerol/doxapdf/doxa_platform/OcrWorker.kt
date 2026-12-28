// SPDX-License-Identifier: GPL-3.0-or-later

package io.github.frerol.doxapdf.doxa_platform

import android.content.ComponentCallbacks2
import android.content.Context
import android.content.res.Configuration
import android.util.Log
import com.googlecode.tesseract.android.TessBaseAPI
import java.io.File
import java.io.InputStream
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Runs Tesseract on its own thread (ADR-0007). The engine stays loaded
 * between the pages of a job, and goes when idle or when memory is short.
 */
internal class OcrWorker(private val context: Context) : OcrApi, ComponentCallbacks2 {
    private val worker = Executors.newSingleThreadScheduledExecutor()
    private val lock = Any()

    // Used only on the worker thread.
    private var engine: TessBaseAPI? = null
    private var idle: ScheduledFuture<*>? = null
    private var modelsInstalled = false

    // Guarded by lock, so that stop() never reaches a recycled engine.
    private var running: TessBaseAPI? = null
    private var runningId = 0L

    @Volatile
    private var stoppedId = 0L

    init {
        context.registerComponentCallbacks(this)
    }

    override fun recognise(
        id: Long,
        pixels: ByteArray,
        width: Long,
        height: Long,
        callback: (Result<List<PlatformOcrWord>>) -> Unit,
    ) {
        try {
            worker.execute {
                idle?.cancel(false)
                callback(
                    try {
                        Result.success(recogniseNow(id, pixels, width.toInt(), height.toInt()))
                    } catch (error: StoppedException) {
                        Result.failure(FlutterError("stopped"))
                    } catch (error: Throwable) {
                        // Also a missing native library or no memory: this
                        // page fails, the app goes on.
                        Log.w(TAG, "Recognition failed", error)
                        Result.failure(FlutterError("failed"))
                    },
                )
                idle = worker.schedule(::release, IDLE_SECONDS, TimeUnit.SECONDS)
            }
        } catch (error: RejectedExecutionException) {
            callback(Result.failure(FlutterError("stopped")))
        }
    }

    override fun stop(id: Long) = synchronized(lock) {
        stoppedId = maxOf(stoppedId, id)
        if (runningId <= stoppedId) running?.stop()
        Unit
    }

    private fun recogniseNow(id: Long, pixels: ByteArray, width: Int, height: Int): List<PlatformOcrWord> {
        require(width > 0 && height > 0 && pixels.size.toLong() == width.toLong() * height)
        checkRunning(id)
        val api = engine ?: load().also { engine = it }
        try {
            api.setImage(pixels, width, height, 1, width)
            synchronized(lock) {
                checkRunning(id)
                runningId = id
                running = api
            }
            try {
                // The only recognition call of the wrapper that stop() ends.
                api.getHOCRText(0)
            } finally {
                synchronized(lock) { running = null }
            }
            checkRunning(id)
            return words(api, width, height)
        } finally {
            api.clear()
        }
    }

    private fun checkRunning(id: Long) {
        if (id <= stoppedId) throw StoppedException()
    }

    private fun words(api: TessBaseAPI, width: Int, height: Int): List<PlatformOcrWord> {
        val iterator = api.resultIterator ?: return emptyList()
        try {
            val level = TessBaseAPI.PageIteratorLevel.RIL_WORD
            iterator.begin()
            return buildList {
                do {
                    val text = iterator.getUTF8Text(level)?.trim().orEmpty()
                    val box = iterator.getBoundingRect(level)
                    if (text.isNotEmpty() && box != null && box.intersect(0, 0, width, height)) {
                        add(
                            PlatformOcrWord(
                                text = text,
                                confidence = iterator.confidence(level).toDouble(),
                                left = box.left.toLong(),
                                top = box.top.toLong(),
                                width = box.width().toLong(),
                                height = box.height().toLong(),
                            ),
                        )
                    }
                } while (iterator.next(level))
            }
        } finally {
            iterator.delete()
        }
    }

    private fun load(): TessBaseAPI {
        val root = File(context.noBackupFilesDir, "tesseract")
        for (language in LANGUAGES.takeUnless { modelsInstalled }.orEmpty()) {
            val name = "tessdata/$language.traineddata"
            installModel(File(root, name)) { context.assets.open(name) }
        }
        modelsInstalled = true
        // Starting a recognition clears a stop that came just before it; the
        // progress callback repeats it.
        val api = TessBaseAPI {
            synchronized(lock) { if (runningId <= stoppedId) running?.stop() }
        }
        try {
            check(api.init(root.path, LANGUAGES.joinToString("+"), TessBaseAPI.OEM_LSTM_ONLY)) {
                "Tesseract did not start"
            }
            api.setPageSegMode(TessBaseAPI.PageSegMode.PSM_AUTO)
        } catch (error: Throwable) {
            api.recycle()
            throw error
        }
        return api
    }

    private fun release() {
        idle?.cancel(false)
        idle = null
        engine?.recycle()
        engine = null
    }

    override fun onTrimMemory(level: Int) {
        try {
            worker.execute(::release)
        } catch (error: RejectedExecutionException) {
            // Closed: already released.
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) = Unit

    @Deprecated("Android calls onTrimMemory instead")
    override fun onLowMemory() = Unit

    fun close() {
        context.unregisterComponentCallbacks(this)
        stop(Long.MAX_VALUE)
        worker.execute(::release)
        worker.shutdown()
    }

    private class StoppedException : Exception()

    private companion object {
        const val TAG = "DoxaOcr"
        const val IDLE_SECONDS = 30L
        val LANGUAGES = listOf("por", "eng")
    }
}

/**
 * Copies a bundled model to [target], unless it already holds the same bytes:
 * Tesseract reads files, not assets. A copy that was cut short, or an older
 * model from before an app update, is replaced.
 */
internal fun installModel(target: File, open: () -> InputStream) {
    if (target.isFile && open().use { bundled -> target.inputStream().use { sameBytes(bundled, it) } }) return
    target.parentFile?.mkdirs()
    val pending = File(target.path + ".part")
    try {
        open().use { input -> pending.outputStream().use { input.copyTo(it) } }
        check(pending.renameTo(target)) { "Could not install ${target.name}" }
    } finally {
        pending.delete()
    }
}

private fun sameBytes(a: InputStream, b: InputStream): Boolean {
    val left = a.buffered(BUFFER)
    val right = b.buffered(BUFFER)
    while (true) {
        val byte = left.read()
        if (byte != right.read()) return false
        if (byte < 0) return true
    }
}

private const val BUFFER = 64 * 1024
