package ai.luma.android.core

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.ContextCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileOutputStream

/// 本机相册里的一条：图片或视频。字段与 iOS `MobileLocalAsset` 对齐，
/// 图库页把主机条目和本机条目按拍摄时间混排到同一条时间线上。
data class LocalAsset(
    val id: Long,
    val uri: Uri,
    val name: String,
    val capturedAtMs: Long,
    val isVideo: Boolean,
    val durationMs: Int,
    val width: Int,
    val height: Int,
    val bucketID: Long,
    val bucketName: String,
    /// 拍摄坐标：端侧识别用来反查地名；没定位、坐标为 0 或越界的条目留空。
    val latitude: Double? = null,
    val longitude: Double? = null,
)

/// MediaStore 读取：不落库、不做视觉索引，只把系统相册里的条目读出来。
class LocalGallery(private val context: Context) {

    companion object {
        /// Android 13 起按媒体类型授权；更早的版本读存储权限。
        fun permissions(): Array<String> = if (Build.VERSION.SDK_INT >= 33) {
            arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
        } else if (Build.VERSION.SDK_INT <= 28) {
            // Android 9 及更早：编辑副本要写公共 Pictures/Luma。
            arrayOf(
                Manifest.permission.READ_EXTERNAL_STORAGE,
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
            )
        } else {
            arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }

        fun hasPermission(context: Context): Boolean =
            permissions().all {
                ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
            }
    }

    suspend fun load(limit: Int = 2000): List<LocalAsset> = withContext(Dispatchers.IO) {
        if (!hasPermission(context)) return@withContext emptyList()
        val items = mutableListOf<LocalAsset>()
        items += queryImages(limit)
        items += queryVideos(limit)
        items.sortedByDescending { it.capturedAtMs }
    }

    private fun queryImages(limit: Int): List<LocalAsset> {
        val projection = arrayOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.DATE_TAKEN,
            MediaStore.Images.Media.DATE_ADDED,
            MediaStore.Images.Media.WIDTH,
            MediaStore.Images.Media.HEIGHT,
            MediaStore.Images.Media.BUCKET_ID,
            MediaStore.Images.Media.BUCKET_DISPLAY_NAME,
            MediaStore.Images.Media.LATITUDE,
            MediaStore.Images.Media.LONGITUDE,
        )
        val result = mutableListOf<LocalAsset>()
        runCatching {
            context.contentResolver.query(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                projection, null, null,
                "${MediaStore.Images.Media.DATE_TAKEN} DESC",
            )?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
                val nameCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DISPLAY_NAME)
                val takenCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_TAKEN)
                val addedCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_ADDED)
                val widthCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.WIDTH)
                val heightCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.HEIGHT)
                val bucketCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.BUCKET_ID)
                val bucketNameCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.BUCKET_DISPLAY_NAME)
                // 坐标列在老设备上可能缺失，取不到就当没有定位。
                val latitudeCol = cursor.getColumnIndex(MediaStore.Images.Media.LATITUDE)
                val longitudeCol = cursor.getColumnIndex(MediaStore.Images.Media.LONGITUDE)
                while (cursor.moveToNext() && result.size < limit) {
                    val id = cursor.getLong(idCol)
                    val taken = cursor.getLong(takenCol).takeIf { it > 0 }
                        ?: cursor.getLong(addedCol) * 1000
                    result += LocalAsset(
                        id = id,
                        uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id),
                        name = cursor.getString(nameCol) ?: "照片",
                        capturedAtMs = taken,
                        isVideo = false,
                        durationMs = 0,
                        width = cursor.getInt(widthCol),
                        height = cursor.getInt(heightCol),
                        bucketID = cursor.getLong(bucketCol),
                        bucketName = cursor.getString(bucketNameCol) ?: "相机",
                        latitude = validCoordinate(cursor, latitudeCol, 90.0),
                        longitude = validCoordinate(cursor, longitudeCol, 180.0),
                    )
                }
            }
        }
        return result
    }

    /// 坐标列可能为空、为 0（很多相机没写入）或越界，这几种都当「没有定位」。
    private fun validCoordinate(cursor: android.database.Cursor, column: Int, limit: Double): Double? {
        if (column < 0 || cursor.isNull(column)) return null
        val value = cursor.getDouble(column)
        return value.takeIf { it != 0.0 && it >= -limit && it <= limit }
    }

    private fun queryVideos(limit: Int): List<LocalAsset> {
        val projection = arrayOf(
            MediaStore.Video.Media._ID,
            MediaStore.Video.Media.DISPLAY_NAME,
            MediaStore.Video.Media.DATE_TAKEN,
            MediaStore.Video.Media.DATE_ADDED,
            MediaStore.Video.Media.DURATION,
            MediaStore.Video.Media.WIDTH,
            MediaStore.Video.Media.HEIGHT,
            MediaStore.Video.Media.BUCKET_ID,
            MediaStore.Video.Media.BUCKET_DISPLAY_NAME,
        )
        val result = mutableListOf<LocalAsset>()
        runCatching {
            context.contentResolver.query(
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                projection, null, null,
                "${MediaStore.Video.Media.DATE_TAKEN} DESC",
            )?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media._ID)
                val nameCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.DISPLAY_NAME)
                val takenCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.DATE_TAKEN)
                val addedCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.DATE_ADDED)
                val durationCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.DURATION)
                val widthCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.WIDTH)
                val heightCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.HEIGHT)
                val bucketCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.BUCKET_ID)
                val bucketNameCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.BUCKET_DISPLAY_NAME)
                while (cursor.moveToNext() && result.size < limit) {
                    val id = cursor.getLong(idCol)
                    val taken = cursor.getLong(takenCol).takeIf { it > 0 }
                        ?: cursor.getLong(addedCol) * 1000
                    result += LocalAsset(
                        id = id,
                        uri = ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id),
                        name = cursor.getString(nameCol) ?: "视频",
                        capturedAtMs = taken,
                        isVideo = true,
                        durationMs = cursor.getInt(durationCol),
                        width = cursor.getInt(widthCol),
                        height = cursor.getInt(heightCol),
                        bucketID = cursor.getLong(bucketCol),
                        bucketName = cursor.getString(bucketNameCol) ?: "视频",
                    )
                }
            }
        }
        return result
    }

    suspend fun thumbnail(asset: LocalAsset, size: Int = 320): Bitmap? = withContext(Dispatchers.IO) {
        runCatching {
            if (Build.VERSION.SDK_INT >= 29) {
                context.contentResolver.loadThumbnail(asset.uri, android.util.Size(size, size), null)
            } else {
                val id = asset.id
                if (asset.isVideo) {
                    MediaStore.Video.Thumbnails.getThumbnail(
                        context.contentResolver, id, MediaStore.Video.Thumbnails.MINI_KIND, null,
                    )
                } else {
                    MediaStore.Images.Thumbnails.getThumbnail(
                        context.contentResolver, id, MediaStore.Images.Thumbnails.MINI_KIND, null,
                    )
                }
            }
        }.getOrNull()
    }

    /// 把编辑后的画面另存为本机相册里的新副本，原图一个像素都不动。
    /// Android 10+ 走 MediaStore 的 Pictures/Luma（IS_PENDING 两段式写入）；
    /// Android 8 / 9 写公共 Pictures/Luma 目录，再主动通知媒体库扫描。
    /// 返回是否写入成功，任何异常都收敛成 false。
    suspend fun saveEditedCopy(bitmap: Bitmap, displayName: String): Boolean = withContext(Dispatchers.IO) {
        val fileName = if (displayName.endsWith(".jpg", ignoreCase = true)) displayName else "$displayName.jpg"
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                saveThroughMediaStore(bitmap, fileName)
            } else {
                saveThroughPublicPictures(bitmap, fileName)
            }
        } catch (error: Exception) {
            false
        }
    }

    private fun saveThroughMediaStore(bitmap: Bitmap, fileName: String): Boolean {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Luma")
            // 写入完成前先标记 pending，避免相册里闪出一张半截图。
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: return false
        var written = false
        try {
            val stream = resolver.openOutputStream(uri) ?: return false
            stream.use { out ->
                written = bitmap.compress(Bitmap.CompressFormat.JPEG, 95, out)
            }
            if (!written) return false
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            // 解除 pending 失败也算没存成，finally 会把这条记录清掉。
            written = runCatching { resolver.update(uri, values, null, null) > 0 }.getOrDefault(false)
            return written
        } finally {
            // 失败时清掉这条空记录，别在相册里留残影。
            if (!written) runCatching { resolver.delete(uri, null, null) }
        }
    }

    private fun saveThroughPublicPictures(bitmap: Bitmap, fileName: String): Boolean {
        @Suppress("DEPRECATION")
        val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "Luma")
        if (!dir.exists() && !dir.mkdirs()) return false
        val file = uniqueFile(dir, fileName)
        val written = runCatching {
            FileOutputStream(file).use { out -> bitmap.compress(Bitmap.CompressFormat.JPEG, 95, out) }
        }.getOrDefault(false)
        if (!written) {
            runCatching { file.delete() }
            return false
        }
        // 旧系统不会自动收录新文件，主动让媒体库扫一遍。
        MediaScannerConnection.scanFile(context, arrayOf(file.absolutePath), arrayOf("image/jpeg"), null)
        return true
    }

    /// 同名文件已存在时补一个序号，别让新副本盖掉上一张。
    private fun uniqueFile(dir: File, fileName: String): File {
        val dot = fileName.lastIndexOf('.')
        val base = if (dot > 0) fileName.substring(0, dot) else fileName
        val extension = if (dot > 0) fileName.substring(dot) else ""
        var candidate = File(dir, fileName)
        var index = 1
        while (candidate.exists()) {
            candidate = File(dir, "$base-$index$extension")
            index++
        }
        return candidate
    }
}