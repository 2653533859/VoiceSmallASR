package com.voicesmallasr.vsasr_app

import android.opengl.EGL14
import android.opengl.EGLConfig
import android.view.Surface
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import kotlin.math.max
import kotlin.math.roundToInt

/** 仅替换视频输出。音轨、字幕、时间轴和解码状态仍由同一个播放器管理。 */
class SoftwareOutput(private val engine: FlutterEngine) {
    private external fun create(player: Long): Long
    private external fun connect(ptr: Long, surface: Surface?)
    private external fun destroy(ptr: Long)

    private val textures = mutableMapOf<Long, Output>()
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "vsasr/software_output")

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "needsFallback" -> result.success(!supportsPlayerContext())
                    "create" -> {
                        System.loadLibrary("player_output")
                        val handle = requireNotNull(call.argument<Number>("handle")).toLong()
                        require(handle != 0L)
                        val output = Output(handle)
                        val id = output.producer.id()
                        textures[id] = output
                        result.success(id)
                    }
                    "resize" -> {
                        val id = call.argument<Number>("id")?.toLong()
                        textures[id]?.resize(
                            requireNotNull(call.argument("width")),
                            requireNotNull(call.argument("height")),
                        )
                        result.success(null)
                    }
                    "dispose" -> {
                        textures.remove((call.arguments as Number).toLong())?.close()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("OUTPUT", e.message, null)
            } catch (e: UnsatisfiedLinkError) {
                result.error("OUTPUT", e.message, null)
            }
        }
    }

    // 与当前 libmpv Android GLES 路径使用相同的 EGL_CONTEXT_FLAGS_KHR。
    // 部分驱动能创建普通 GLES 上下文，却会拒绝该属性。先探测，避免无音轨视频
    // 在输出失败后直接结束。无关的探测失败仍交给原始后端处理。
    private fun supportsPlayerContext(): Boolean {
        val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        if (display == EGL14.EGL_NO_DISPLAY || !EGL14.eglInitialize(display, null, 0, null, 0)) return true
        try {
            val config = arrayOfNulls<EGLConfig>(1)
            val attrs = intArrayOf(
                EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
                EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT, EGL14.EGL_NONE,
            )
            if (!EGL14.eglChooseConfig(display, attrs, 0, config, 0, 1, IntArray(1), 0) ||
                config[0] == null) return true
            val flags = intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, 0x30FC, 0, EGL14.EGL_NONE)
            val context = EGL14.eglCreateContext(display, config[0], EGL14.EGL_NO_CONTEXT, flags, 0)
            if (context == EGL14.EGL_NO_CONTEXT) return EGL14.eglGetError() != EGL14.EGL_BAD_ATTRIBUTE
            EGL14.eglDestroyContext(display, context)
            return true
        } finally {
            EGL14.eglTerminate(display)
        }
    }

    private inner class Output(handle: Long) : TextureRegistry.SurfaceProducer.Callback {
        val producer = engine.renderer.createSurfaceProducer()
        private var ptr = create(handle)

        init {
            if (ptr == 0L) {
                producer.release()
                error("无法创建播放器软件输出")
            }
            producer.setCallback(this)
        }

        fun resize(width: Int, height: Int) {
            if (ptr == 0L || width <= 0 || height <= 0) return
            // 仅限制软件输出的像素开销，不改源视频或导出尺寸。
            val scale = minOf(1.0, 1920.0 / max(width, height))
            producer.setSize(max(1, (width * scale).roundToInt()), max(1, (height * scale).roundToInt()))
            onSurfaceAvailable()
        }

        override fun onSurfaceAvailable() {
            if (ptr != 0L) connect(ptr, producer.surface)
        }

        override fun onSurfaceCleanup() {
            if (ptr != 0L) connect(ptr, null)
        }

        fun close() {
            val old = ptr
            ptr = 0
            if (old == 0L) return
            connect(old, null)
            producer.release()
            destroy(old)
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        textures.values.forEach { it.close() }
        textures.clear()
    }
}
