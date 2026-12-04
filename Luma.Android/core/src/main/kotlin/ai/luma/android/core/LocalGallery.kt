package ai.luma.android.core

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.core.content.ContextCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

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
)

/// MediaStore 读取：不落库、不做视觉索引，只把系统相册里的条目读出来。
class LocalGallery(private val context: Context) {

    companion object {
        /// Android 13 起按媒体类型授权；更早的版本读存储权限。
        fun permissions(): Array<String> = if (Build.VERSION.SDK_INT >= 33) {
            arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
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
                    )
                }
            }
        }
        return result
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
}