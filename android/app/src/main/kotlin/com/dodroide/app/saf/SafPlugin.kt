package com.dodroide.app.saf

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.os.StatFs
import android.provider.DocumentsContract
import androidx.documentfile.provider.DocumentFile
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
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
    private var pendingAllowRoot: Boolean = false

    companion object {
        const val CHANNEL_NAME = "com.dodroide.app/saf"
        const val REQUEST_CODE_PICK_TREE = 4101
        const val REQUEST_CODE_PICK_JSON = 4102
        private const val MAX_JSON_BYTES = 1024 * 1024 // 1 MB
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
                activity.contentResolver.openOutputStream(doc.uri, "wt")?.use { out ->
                    out.write(bytes)
                    out.flush()
                } ?: throw IllegalStateException("Unable to open output stream: $relativePath")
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
        return parentDoc.createFile("application/octet-stream", fileName)
            ?: throw IllegalStateException("Failed to create file: $fileName")
    }
}
