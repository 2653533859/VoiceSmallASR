package com.voicesmallasr.vsasr_app

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract.Document
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.Executors

/** 系统文档选择器只授予所选文件的读权限。临时工作文件可随系统缓存一起清除。 */
class MediaDocuments(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "vsasr/media_documents")
    private val resolver = activity.contentResolver
    private val links = activity.getSharedPreferences("media_documents", Context.MODE_PRIVATE)
    private val root = File(activity.cacheDir, "media_documents")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var extensions = emptySet<String>()
    private var deferAccess = false
    private val staged = mutableMapOf<File, Uri>()
    private val previews = mutableSetOf<File>()

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> {
                    if (pending != null) {
                        result.error("busy", "文件选择器已打开", null)
                        return@setMethodCallHandler
                    }
                    extensions = call.argument<List<String>>("extensions").orEmpty().toSet()
                    deferAccess = call.argument<Boolean>("deferAccess") == true
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, call.argument<Boolean>("multiple") == true)
                        if ("vtimeline" !in extensions) {
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("audio/*", "video/*"))
                        }
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    }
                    pending = result
                    try {
                        activity.startActivityForResult(intent, REQUEST)
                    } catch (e: Exception) {
                        pending = null
                        result.error("picker", "无法启动系统文件选择器", null)
                    }
                }
                "discard" -> background(result) {
                    discard()
                    true
                }
                "accept" -> background(result) {
                    val file = File(requireNotNull(call.argument<String>("path")))
                    val uri = staged[file] ?: return@background false
                    val source = info(uri) ?: throw IOException()
                    if (file != target(uri, source.name)) throw IOException()
                    val dest = call.argument<String>("copyTo")
                    if (dest == null) {
                        link(uri, source, file)
                    } else {
                        // 直接流到应用内的库，不先生成等大的缓存，也不保留原片授权。
                        val copy = File(dest).canonicalFile
                        if (copy.parentFile?.parentFile?.parentFile != activity.filesDir.canonicalFile ||
                            copy.name != file.name || copy.exists()) throw IOException()
                        cache(uri, source, copy)
                    }
                    staged.remove(file)
                    previews.remove(file)
                    true
                }
                "duration", "cover", "preview" -> background(result) {
                    val path = File(requireNotNull(call.argument<String>("path"))).canonicalFile
                    readMetadata(path, call.argument<Number>("timeUs")?.toLong(), call.method == "preview")
                }
                "check", "restore" -> background(result) {
                    val path = File(call.arguments as String)
                    val key = path.parentFile?.name ?: return@background false
                    // 重新定位时仅凭本次临时授权核对文件指纹。片库扫描不能把
                    // 未确认的候选文件当作已授权的原片。
                    val preview = if (call.method == "restore") staged[path] else null
                    val uri = preview ?: links.getString(key, null)?.let(Uri::parse)
                        ?: return@background false
                    if (preview == null && !hasGrant(uri)) return@background false
                    val source = info(uri) ?: return@background false
                    if (path != target(uri, source.name)) return@background false
                    if (call.method == "restore") {
                        if (preview != null && !path.exists()) previews.add(path)
                        cache(uri, source, path)
                    }
                    true
                }
                else -> result.notImplemented()
            }
        }
    }

    fun onResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != REQUEST) return false
        val result = pending ?: return true
        pending = null
        if (code != Activity.RESULT_OK || data == null) {
            result.success(emptyList<String>())
            return true
        }
        val selected = linkedSetOf<Uri>()
        data.data?.let(selected::add)
        data.clipData?.let { clip ->
            for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let(selected::add)
        }
        val allowed = extensions
        val defer = deferAccess
        background(result) {
            if (defer) discard()
            val documents = selected.map { uri ->
                if (uri.scheme != "content") throw IOException()
                val source = info(uri) ?: throw IOException()
                if (source.name.substringAfterLast('.', "").lowercase() !in allowed) {
                    throw IllegalArgumentException("请选择支持的音视频或剪辑工程")
                }
                uri to source
            }
            documents.map { (uri, source) ->
                val file = target(uri, source.name)
                // 入库和重新定位都先等用户确认，避免给取消或校验不符的文件持久授权。
                if (defer) staged[file] = uri else link(uri, source, file)
                file.path
            }
        }
        return true
    }

    // 不为封面恢复已经清掉的工作文件，也不读取授权已失效的缓存。
    private fun readMetadata(file: File, timeUs: Long?, preview: Boolean): Any? {
        val parent = file.parentFile ?: return null
        if (!file.isFile) return null
        if (parent.parentFile == root.canonicalFile) {
            val uri = links.getString(parent.name, null)?.let(Uri::parse) ?: return null
            if (!hasGrant(uri) || file != target(uri, file.name).canonicalFile) return null
        } else if (parent.parentFile?.parentFile != activity.filesDir.canonicalFile) {
            return null
        }
        val reader = MediaMetadataRetriever()
        try {
            reader.setDataSource(file.path)
            if (timeUs == null) {
                return reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            }
            // 旧系统无法直接取缩小帧，避免为一张卡片解码整张 4K 位图。
            if (Build.VERSION.SDK_INT < 27 ||
                reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) != "yes") return null
            val frame = if (preview) {
                reader.getScaledFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST, 320, 180)
            } else {
                reader.getScaledFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 640, 360)
            } ?: return null
            try {
                val output = ByteArrayOutputStream()
                if (!frame.compress(Bitmap.CompressFormat.JPEG, 85, output)) return null
                return output.toByteArray()
            } finally {
                frame.recycle()
            }
        } finally {
            reader.release()
        }
    }

    private fun discard() {
        // 只删除为本次校验创建的工作文件，不动已存在的缓存和原片。
        previews.forEach { it.delete() }
        previews.clear()
        staged.clear()
    }

    private fun link(uri: Uri, source: Source, file: File) {
        val newGrant = !hasGrant(uri)
        if (newGrant) resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        try {
            cache(uri, source, file, selected = true)
            links.edit().putString(file.parentFile!!.name, uri.toString()).apply()
        } catch (e: Exception) {
            if (newGrant) runCatching {
                resolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            throw e
        }
    }

    private fun hasGrant(uri: Uri) = resolver.persistedUriPermissions.any {
        it.uri == uri && it.isReadPermission
    }

    private data class Source(val name: String, val size: Long, val modified: Long)
    private fun info(uri: Uri): Source? {
        val columns = arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED)
        return resolver.query(uri, columns, null, null, null)?.use { row ->
            if (!row.moveToFirst()) return@use null
            val name = row.getString(row.getColumnIndexOrThrow(Document.COLUMN_DISPLAY_NAME))
                ?.trim()?.replace('/', '_')?.replace('\\', '_')
            if (name.isNullOrEmpty() || name == "." || name == ".." || '\u0000' in name) return@use null
            // 云端文档可能没有大小或修改时间，列的顺序也由提供方决定。
            fun number(column: String): Long {
                val i = row.getColumnIndex(column)
                return if (i < 0 || row.isNull(i)) -1 else row.getLong(i)
            }
            Source(name, number(Document.COLUMN_SIZE), number(Document.COLUMN_LAST_MODIFIED))
        }
    }

    private fun target(uri: Uri, name: String): File {
        val key = MessageDigest.getInstance("SHA-256").digest(uri.toString().toByteArray())
            .joinToString("") { "%02x".format(it) }
        return File(File(root, key), name)
    }

    // 每个文档有独立的稳定路径。先完整写入同目录临时文件，失败时不覆盖旧文件。
    private fun cache(uri: Uri, source: Source, file: File, selected: Boolean = false) {
        val dir = requireNotNull(file.parentFile)
        val sizeMatches = if (source.size > 0) file.length() == source.size else !selected
        val timeMatches = if (source.modified > 0) file.lastModified() == source.modified else !selected
        if (file.isFile && file.length() > 0 && sizeMatches && timeMatches) return
        if (!dir.isDirectory && !dir.mkdirs()) throw IOException()
        val temp = File.createTempFile("read-", ".part", dir)
        try {
            resolver.openInputStream(uri)?.use { input ->
                temp.outputStream().buffered().use { output -> input.copyTo(output, 256 * 1024) }
            } ?: throw IOException()
            if (temp.length() == 0L || (source.size > 0 && temp.length() != source.size)) throw IOException()
            if (source.modified > 0) temp.setLastModified(source.modified)
            if (!temp.renameTo(file)) throw IOException()
        } finally {
            temp.delete()
        }
    }

    private fun background(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            try {
                val response = block()
                main.post { result.success(response) }
            } catch (e: Exception) {
                val message = when (e) {
                    is SecurityException -> "文件读取授权已失效，请通过系统文件选择器重新选择原文件"
                    is IllegalArgumentException -> "请选择支持的音视频或剪辑工程"
                    else -> "无法读取媒体，请检查文件是否仍可用及本机剩余空间"
                }
                main.post { result.error("media", message, null) }
            }
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pending?.success(emptyList<String>())
        pending = null
        worker.execute { discard() }
        worker.shutdown()
    }

    private companion object { const val REQUEST = 0x4d11 }
}
