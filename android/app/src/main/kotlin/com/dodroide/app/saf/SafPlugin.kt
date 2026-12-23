package com.dodroide.app.saf

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Environment
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Play Store–compliant Storage Access Framework (SAF) plugin.
 * Uses direct ContentResolver queries on Dispatchers.IO for fast directory listing.
 */
class SafPlugin(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingJsonResult: MethodChannel.Result? = null
    private var pendingAttachmentResult: MethodChannel.Result? = null
    private var pendingCameraFile: File? = null
    private var pendingAllowRoot: Boolean = false

    companion object {
        const val CHANNEL_NAME = "com.dodroide.app/saf"
        const val REQUEST_CODE_PICK_TREE = 4101
        const val REQUEST_CODE_PICK_JSON = 4102
        const val REQUEST_CODE_PICK_ATTACHMENT = 4103
        const val REQUEST_CODE_PICK_IMAGE = 4104
        const val REQUEST_CODE_CAPTURE_IMAGE = 4105
        private const val MAX_JSON_BYTES = 1024 * 1024 // 1 MB
        private const val MAX_ATTACHMENT_BYTES = 15 * 1024 * 1024 // 15 MB
        private const val MAX_IMAGE_DIM = 1600
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickDirectory" -> {
                if (pendingPickResult != null) {
                    result.error("SAF_BUSY", "Directory picker is already open.", null)
                    return
                }
                pendingAllowRoot = call.argument<Boolean>("allowRoot") ?: false
                pendingPickResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
                    )
                }
                activity.startActivityForResult(intent, REQUEST_CODE_PICK_TREE)
            }
            "hasPersistedPermission" -> {
                val uriStr = call.argument<String>("uri")
                if (uriStr.isNullOrBlank()) {
                    result.success(false)
                    return
                }
                val target = Uri.parse(uriStr)
                val granted = activity.contentResolver.persistedUriPermissions.any {
                    it.uri == target && it.isReadPermission && it.isWritePermission
                }
                result.success(granted)
            }
            "ensureDirectory" -> runIo(result) {
                val treeUri = requireTreeUri(call)
                val relativePath = call.argument<String>("relativePath") ?: ""
                ensureDirDoc(treeUri, relativePath)
                true
            }
            "listEntries" -> runIo(result) {
                val treeUri = requireTreeUri(call)
                val relativePath = call.argument<String>("relativePath") ?: ""
                listDirFast(treeUri, relativePath)
            }
            "readFileBytes" -> runIo(result) {
                val treeUri = requireTreeUri(call)
                val relativePath = requireArg(call, "relativePath")
                val doc = findDoc(treeUri, relativePath)
                    ?: throw IllegalStateException("File not found: $relativePath")
                activity.contentResolver.openInputStream(doc.uri)?.use { it.readBytes() }
                    ?: throw IllegalStateException("Unable to open input stream: $relativePath")
            }
            "writeFileBytes" -> runIo(result) {
                val treeUri = requireTreeUri(call)
                val relativePath = requireArg(call, "relativePath")
                val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                val doc = findOrCreateFile(treeUri, relativePath)
                var written = false
                var lastErr: Exception? = null
                for (mode in arrayOf("rwt", "wt", "w")) {
                    try {
                        val stream = activity.contentResolver.openOutputStream(doc.uri, mode)
                            ?: continue
                        stream.use { out ->
                            out.write(bytes)
                            out.flush()
                        }
                        written = true
                        break
                    } catch (e: Exception) {
                        lastErr = e
                    }
                }
                if (!written) {
                    throw lastErr ?: IllegalStateException("Unable to open output stream: $relativePath")
                }
                // Verify file is readable and non-null after write.
                val verifyExists = activity.contentResolver.openInputStream(doc.uri)?.use {
                    if (bytes.isNotEmpty()) it.read() >= 0 else true
                } ?: false
                if (!verifyExists) {
                    throw IllegalStateException("Post-write verification failed for $relativePath")
                }
                true
            }
            "deletePath" -> runIo(result) {
                val treeUri = requireTreeUri(call)
                val relativePath = requireArg(call, "relativePath")
                val doc = findDoc(treeUri, relativePath)
                doc?.delete() ?: false
            }
            "movePath" -> runIo(result) {
                val treeUri = requireTreeUri(call)
                val fromPath = requireArg(call, "fromPath")
                val toPath = requireArg(call, "toPath")
                val src = findDoc(treeUri, fromPath)
                    ?: throw IllegalStateException("Source not found: $fromPath")
                if (src.isFile) {
                    val bytes = activity.contentResolver.openInputStream(src.uri)?.use { it.readBytes() }
                        ?: throw IllegalStateException("Cannot read source: $fromPath")
                    val dest = findOrCreateFile(treeUri, toPath)
                    activity.contentResolver.openOutputStream(dest.uri, "wt")?.use {
                        it.write(bytes)
                        it.flush()
                    }
                    src.delete()
                } else {
                    val newName = toPath.trim('/').substringAfterLast('/')
                    src.renameTo(newName)
                }
            }
            "pickJsonFile" -> {
                if (pendingJsonResult != null) {
                    result.error("SAF_BUSY", "File picker is already open.", null)
                    return
                }
                pendingJsonResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/json", "text/plain", "*/*"))
                }
                activity.startActivityForResult(intent, REQUEST_CODE_PICK_JSON)
            }
            "pickAttachmentFile" -> {
                if (pendingAttachmentResult != null) {
                    result.error("SAF_BUSY", "Attachment picker is already open.", null)
                    return
                }
                pendingAttachmentResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                }
                activity.startActivityForResult(intent, REQUEST_CODE_PICK_ATTACHMENT)
            }
            "pickImageFromGallery" -> {
                if (pendingAttachmentResult != null) {
                    result.error("SAF_BUSY", "Image picker is already open.", null)
                    return
                }
                pendingAttachmentResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "image/*"
                }
                activity.startActivityForResult(intent, REQUEST_CODE_PICK_IMAGE)
            }
            "captureCameraPhoto" -> {
                if (pendingAttachmentResult != null) {
                    result.error("SAF_BUSY", "Camera capture is already open.", null)
                    return
                }
                try {
                    val cameraDir = File(activity.cacheDir, "camera").apply { mkdirs() }
                    val photoFile = File(cameraDir, "capture_${System.currentTimeMillis()}.jpg")
                    val photoUri = FileProvider.getUriForFile(
                        activity,
                        "${activity.packageName}.fileprovider",
                        photoFile
                    )
                    pendingCameraFile = photoFile
                    pendingAttachmentResult = result
                    val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                        putExtra(MediaStore.EXTRA_OUTPUT, photoUri)
                        addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    activity.startActivityForResult(intent, REQUEST_CODE_CAPTURE_IMAGE)
                } catch (e: Exception) {
                    pendingCameraFile = null
                    pendingAttachmentResult = null
                    result.error("CAMERA_ERROR", e.message ?: "Could not open camera.", null)
                }
            }
            "exists" -> runIo(result) {
                val treeUri = requireTreeUri(call)
                val relativePath = call.argument<String>("relativePath") ?: ""
                findDoc(treeUri, relativePath) != null
            }
            "getFreeSpaceBytes" -> runIo(result) {
                val path = call.argument<String>("path")
                    ?: activity.getExternalFilesDir(null)?.absolutePath
                    ?: Environment.getDataDirectory().absolutePath
                StatFs(path).availableBytes
            }
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == REQUEST_CODE_PICK_ATTACHMENT || requestCode == REQUEST_CODE_PICK_IMAGE) {
            val result = pendingAttachmentResult ?: return false
            pendingAttachmentResult = null
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result.success(null)
                return true
            }
            val uri = data.data!!
            val isImagePick = requestCode == REQUEST_CODE_PICK_IMAGE
            runIo(result) {
                val (name, rawMime) = queryDisplayNameAndMime(uri)
                val mime = rawMime ?: inferMimeType(name)
                val rawBytes = readBoundedBytes(uri, MAX_ATTACHMENT_BYTES)
                val finalBytes = if (isImagePick || mime.startsWith("image/")) {
                    downscaleImageIfNeeded(rawBytes)
                } else {
                    rawBytes
                }
                mapOf(
                    "name" to name,
                    "mimeType" to (if (isImagePick || mime.startsWith("image/")) "image/jpeg" else mime),
                    "bytes" to finalBytes
                )
            }
            return true
        }
        if (requestCode == REQUEST_CODE_CAPTURE_IMAGE) {
            val result = pendingAttachmentResult ?: return false
            val photoFile = pendingCameraFile
            pendingAttachmentResult = null
            pendingCameraFile = null
            if (resultCode != Activity.RESULT_OK || photoFile == null || !photoFile.exists()) {
                photoFile?.delete()
                result.success(null)
                return true
            }
            runIo(result) {
                val rawBytes = photoFile.readBytes()
                val name = photoFile.name
                photoFile.delete()
                val finalBytes = downscaleImageIfNeeded(rawBytes)
                mapOf(
                    "name" to name,
                    "mimeType" to "image/jpeg",
                    "bytes" to finalBytes
                )
            }
            return true
        }
        if (requestCode == REQUEST_CODE_PICK_JSON) {
            val result = pendingJsonResult ?: return false
            pendingJsonResult = null
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result.success(null)
                return true
            }
            val uri = data.data!!
            runIo(result) {
                activity.contentResolver.openInputStream(uri)?.use { stream ->
                    val buffer = ByteArray(MAX_JSON_BYTES + 1)
                    var total = 0
                    while (total < buffer.size) {
                        val read = stream.read(buffer, total, buffer.size - total)
                        if (read <= 0) break
                        total += read
                    }
                    if (total > MAX_JSON_BYTES) {
                        throw IllegalStateException("JSON file exceeds 1 MB limit.")
                    }
                    String(buffer, 0, total, Charsets.UTF_8)
                } ?: throw IllegalStateException("Unable to read selected file.")
            }
            return true
        }
        if (requestCode != REQUEST_CODE_PICK_TREE) return false
        val result = pendingPickResult ?: return false
        pendingPickResult = null

        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            result.error("SAF_CANCELLED", "Folder selection cancelled.", null)
            return true
        }

        val uri = data.data!!
        val docId = DocumentsContract.getTreeDocumentId(uri)
        if (!pendingAllowRoot && isRootStorageDocId(docId)) {
            result.error(
                "SAF_ROOT_REJECTED",
                "Cannot select the root storage folder. Choose a specific project folder.",
                null
            )
            return true
        }

        try {
            val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            activity.contentResolver.takePersistableUriPermission(uri, flags)
            val treeDoc = DocumentFile.fromTreeUri(activity, uri)
            result.success(
                mapOf(
                    "uri" to uri.toString(),
                    "displayName" to (treeDoc?.name ?: docId.substringAfterLast('/'))
                )
            )
        } catch (e: SecurityException) {
            result.error("SAF_PERMISSION_DENIED", e.message, null)
        }
        return true
    }

    fun dispose() {
        pendingPickResult = null
        pendingJsonResult = null
        pendingAttachmentResult = null
        pendingCameraFile?.delete()
        pendingCameraFile = null
    }

    private fun queryDisplayNameAndMime(uri: Uri): Pair<String, String?> {
        var name = uri.lastPathSegment?.substringAfterLast('/') ?: "attachment"
        activity.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) {
                    cursor.getString(idx)?.let { if (it.isNotBlank()) name = it }
                }
            }
        }
        val mime = activity.contentResolver.getType(uri)
        return name to mime
    }

    private fun readBoundedBytes(uri: Uri, maxBytes: Int): ByteArray {
        return activity.contentResolver.openInputStream(uri)?.use { stream ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(16 * 1024)
            var total = 0
            while (true) {
                val read = stream.read(buf)
                if (read <= 0) break
                total += read
                if (total > maxBytes) {
                    throw IllegalStateException("File exceeds ${maxBytes / (1024 * 1024)} MB limit.")
                }
                out.write(buf, 0, read)
            }
            out.toByteArray()
        } ?: throw IllegalStateException("Unable to read selected file.")
    }

    private fun downscaleImageIfNeeded(bytes: ByteArray): ByteArray {
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            val maxEdge = maxOf(bounds.outWidth, bounds.outHeight)
            if (maxEdge <= 0) return bytes
            var sample = 1
            while (maxEdge / sample > MAX_IMAGE_DIM * 2) sample *= 2
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts) ?: return bytes
            val scale = if (maxOf(decoded.width, decoded.height) > MAX_IMAGE_DIM) {
                MAX_IMAGE_DIM.toFloat() / maxOf(decoded.width, decoded.height).toFloat()
            } else {
                1f
            }
            val finalBmp = if (scale < 1f) {
                Bitmap.createScaledBitmap(
                    decoded,
                    (decoded.width * scale).toInt().coerceAtLeast(1),
                    (decoded.height * scale).toInt().coerceAtLeast(1),
                    true
                )
            } else {
                decoded
            }
            val out = ByteArrayOutputStream()
            finalBmp.compress(Bitmap.CompressFormat.JPEG, 85, out)
            if (finalBmp !== decoded) finalBmp.recycle()
            decoded.recycle()
            out.toByteArray()
        } catch (_: Exception) {
            bytes
        }
    }

    private fun inferMimeType(fileName: String): String {
        val ext = fileName.substringAfterLast('.', "").lowercase()
        if (ext.isEmpty()) return "text/plain"
        val textExts = setOf(
            "dart", "ts", "tsx", "js", "jsx", "mjs", "cjs", "json", "yaml", "yml",
            "toml", "md", "txt", "kt", "kts", "java", "py", "rb", "go", "rs", "c",
            "h", "cpp", "hpp", "css", "scss", "html", "xml", "svg", "sh", "sql", "env",
            "gitignore", "gradle", "properties", "csv", "log"
        )
        if (textExts.contains(ext)) return "text/plain"
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
    }

    private fun isRootStorageDocId(docId: String): Boolean {
        val cleaned = docId.trim().trimEnd('/')
        return cleaned.isEmpty() || cleaned == "primary:" || cleaned.endsWith(":")
    }

    private fun requireTreeUri(call: MethodCall): Uri {
        val uriStr = requireArg(call, "treeUri")
        return Uri.parse(uriStr)
    }

    private fun requireArg(call: MethodCall, name: String): String {
        return call.argument<String>(name)
            ?: throw IllegalArgumentException("Missing argument: $name")
    }

    private fun <T> runIo(result: MethodChannel.Result, block: () -> T) {
        scope.launch {
            try {
                val value = block()
                withContext(Dispatchers.Main) { result.success(value) }
            } catch (e: SecurityException) {
                withContext(Dispatchers.Main) {
                    result.error("SAF_PERMISSION_DENIED", e.message, null)
                }
            } catch (e: Exception) {
                withContext(Dispatchers.Main) {
                    result.error("SAF_IO_ERROR", e.message ?: e.javaClass.simpleName, null)
                }
            }
        }
    }

    private fun listDirFast(treeUri: Uri, relativePath: String): List<Map<String, Any>> {
        val targetDoc = findDoc(treeUri, relativePath) ?: return emptyList()
        val parentDocId = DocumentsContract.getDocumentId(targetDoc.uri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )
        val prefix = relativePath.trim('/').let { if (it.isEmpty()) "" else "$it/" }
        val entries = mutableListOf<Map<String, Any>>()

        activity.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
            val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
            val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)

            while (cursor.moveToNext()) {
                val name = if (nameIdx >= 0) cursor.getString(nameIdx) ?: continue else continue
                val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) ?: "" else ""
                val isDir = mime == DocumentsContract.Document.MIME_TYPE_DIR
                val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else 0L
                val mod = if (modIdx >= 0 && !cursor.isNull(modIdx)) cursor.getLong(modIdx) else 0L
                entries.add(
                    mapOf(
                        "name" to name,
                        "relativePath" to "$prefix$name",
                        "isDirectory" to isDir,
                        "sizeBytes" to size,
                        "modifiedMs" to mod
                    )
                )
            }
        }
        return entries
    }

    private fun ensureDirDoc(treeUri: Uri, relativePath: String): DocumentFile {
        var current = DocumentFile.fromTreeUri(activity, treeUri)
            ?: throw IllegalStateException("Invalid SAF tree URI.")
        val segments = relativePath.split('/').filter { it.isNotBlank() }
        for (segment in segments) {
            val existing = current.findFile(segment)
            current = if (existing != null && existing.isDirectory) {
                existing
            } else {
                current.createDirectory(segment)
                    ?: throw IllegalStateException("Failed to create directory: $segment")
            }
        }
        return current
    }

    private fun findDoc(treeUri: Uri, relativePath: String): DocumentFile? {
        var current = DocumentFile.fromTreeUri(activity, treeUri) ?: return null
        val segments = relativePath.split('/').filter { it.isNotBlank() }
        for (segment in segments) {
            current = current.findFile(segment) ?: return null
        }
        return current
    }

    private fun findOrCreateFile(treeUri: Uri, relativePath: String): DocumentFile {
        val cleaned = relativePath.trim('/')
        val parentPath = cleaned.substringBeforeLast('/', "")
        val fileName = cleaned.substringAfterLast('/')
        val parentDoc = ensureDirDoc(treeUri, parentPath)
        val existing = parentDoc.findFile(fileName)
        if (existing != null && existing.isFile) return existing
        val mime = inferMimeType(fileName)
        val created = parentDoc.createFile(mime, fileName)
            ?: parentDoc.createFile("application/octet-stream", fileName)
            ?: throw IllegalStateException("Failed to create file: $fileName")
        // Some OEM DocumentsProviders append .txt/.bin when creating files; fix name if mutated.
        if (created.name != fileName) {
            try {
                val renamedUri = DocumentsContract.renameDocument(
                    activity.contentResolver,
                    created.uri,
                    fileName
                )
                if (renamedUri != null) {
                    return DocumentFile.fromSingleUri(activity, renamedUri) ?: created
                }
            } catch (_: Exception) {}
        }
        return created
    }
}
