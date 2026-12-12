package ai.luma.android.tv

import ai.luma.android.tv.theme.*
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import com.hierynomus.msdtyp.AccessMask
import com.hierynomus.msfscc.FileAttributes
import com.hierynomus.mssmb2.SMB2CreateDisposition
import com.hierynomus.mssmb2.SMB2ShareAccess
import com.hierynomus.smbj.SMBClient
import com.hierynomus.smbj.SmbConfig
import com.hierynomus.smbj.auth.AuthenticationContext
import com.hierynomus.smbj.connection.Connection
import com.hierynomus.smbj.session.Session
import com.hierynomus.smbj.share.DiskShare
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import java.io.IOException
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.util.concurrent.TimeUnit

data class SmbEntry(
    val name: String,
    val path: String,
    val directory: Boolean,
    val size: Long,
)

/// 只读 SMB 访问：Android 没有系统级挂载，这里用 smbj 直接连共享。
class SmbAccess(
    val host: String,
    val shareName: String,
    private val user: String,
    private val password: String,
    /// 图片归档这种小文件用更短的超时：NAS 休眠时不把播放线程拖住。
    private val timeoutSeconds: Int = 15,
) {
    private var client: SMBClient? = null
    private var connection: Connection? = null
    private var session: Session? = null
    private var share: DiskShare? = null

    @Synchronized
    private fun shareOrOpen(): DiskShare {
        share?.let { return it }
        val config = SmbConfig.builder()
            .withTimeout(timeoutSeconds.toLong(), TimeUnit.SECONDS)
            .withSoTimeout(timeoutSeconds.toLong() * 2, TimeUnit.SECONDS)
            .build()
        val freshClient = SMBClient(config)
        val conn = freshClient.connect(host)
        val auth = if (user.isBlank()) {
            AuthenticationContext.anonymous()
        } else {
            AuthenticationContext(user, password.toCharArray(), null)
        }
        val freshSession = conn.authenticate(auth)
        val disk = freshSession.connectShare(shareName) as? DiskShare
            ?: throw IOException("「$shareName」不是磁盘共享")
        client = freshClient
        connection = conn
        session = freshSession
        share = disk
        return disk
    }

    fun list(path: String): List<SmbEntry> {
        val disk = shareOrOpen()
        return disk.list(path.trim('/'))
            .asSequence()
            .filter { it.fileName != "." && it.fileName != ".." }
            .map { info ->
                val isDir = (info.fileAttributes and FileAttributes.FILE_ATTRIBUTE_DIRECTORY.value) != 0L
                SmbEntry(
                    name = info.fileName,
                    path = if (path.isBlank()) info.fileName else "${path.trim('/')}/${info.fileName}",
                    directory = isDir,
                    size = info.endOfFile,
                )
            }
            .sortedWith(compareByDescending<SmbEntry> { it.directory }.thenBy { it.name.lowercase() })
            .toList()
    }

    fun size(path: String): Long =
        shareOrOpen().getFileInformation(path.trim('/')).standardInformation.endOfFile

    fun open(path: String): com.hierynomus.smbj.share.File = shareOrOpen().openFile(
        path.trim('/'),
        setOf(AccessMask.GENERIC_READ),
        null,
        SMB2ShareAccess.ALL,
        SMB2CreateDisposition.FILE_OPEN,
        null,
    )

    // 图片归档：写入 / 读取 / 建目录。只给新增的 NAS 冷归档用，不影响原来的只读播放。

    fun exists(path: String): Boolean =
        runCatching { shareOrOpen().fileExists(path.trim('/')) }.getOrDefault(false)

    fun read(path: String): ByteArray? = runCatching {
        open(path).use { it.inputStream.use { input -> input.readBytes() } }
    }.getOrNull()

    /// 失败直接抛出，让调用方拿到原因写进诊断日志，而不是只知道「没成功」。
    fun write(path: String, bytes: ByteArray) {
        val normalized = path.trim('/')
        ensureDirs(normalized.substringBeforeLast('/', ""))
        shareOrOpen().openFile(
            normalized,
            setOf(AccessMask.GENERIC_WRITE),
            null,
            SMB2ShareAccess.ALL,
            SMB2CreateDisposition.FILE_OVERWRITE_IF,
            null,
        ).use { file -> file.outputStream.use { it.write(bytes) } }
    }

    fun ensureDirs(path: String) {
        val disk = shareOrOpen()
        var current = ""
        path.trim('/').split('/').filter { it.isNotBlank() }.forEach { part ->
            current = if (current.isEmpty()) part else "$current/$part"
            if (!runCatching { disk.folderExists(current) }.getOrDefault(false)) {
                runCatching { disk.mkdir(current) }
            }
        }
    }

    @Synchronized
    fun close() {
        runCatching { share?.close() }
        runCatching { session?.close() }
        runCatching { connection?.close() }
        runCatching { client?.close() }
        share = null
        session = null
        connection = null
        client = null
    }
}

/// ExoPlayer 直接读 SMB：按 DataSpec 的 offset 做随机读，不落地、不建代理端口。
@OptIn(UnstableApi::class)
class SmbDataSource(private val access: SmbAccess) : BaseDataSource(true) {

    private var file: com.hierynomus.smbj.share.File? = null
    private var uri: Uri? = null
    private var startPosition = 0L
    private var length = 0L
    private var bytesRead = 0L

    override fun open(dataSpec: DataSpec): Long {
        transferInitializing(dataSpec)
        val path = dataSpec.uri.path.orEmpty().trim('/')
        if (path.isEmpty()) throw IOException("SMB 路径为空")
        val total = access.size(path)
        val handle = access.open(path)
        file = handle
        uri = dataSpec.uri
        startPosition = dataSpec.position
        length = if (dataSpec.length == C.LENGTH_UNSET.toLong()) {
            (total - startPosition).coerceAtLeast(0)
        } else {
            dataSpec.length
        }
        bytesRead = 0
        transferStarted(dataSpec)
        return length
    }

    override fun read(buffer: ByteArray, offset: Int, readLength: Int): Int {
        if (readLength == 0) return 0
        if (length - bytesRead <= 0) return C.RESULT_END_OF_INPUT
        val want = minOf(readLength.toLong(), length - bytesRead).toInt()
        val handle = file ?: return C.RESULT_END_OF_INPUT
        val read = handle.read(buffer, startPosition + bytesRead, offset, want)
        if (read <= 0) return C.RESULT_END_OF_INPUT
        bytesRead += read
        bytesTransferred(read)
        return read
    }

    override fun getUri(): Uri? = uri

    override fun close() {
        val handle = file
        file = null
        uri = null
        runCatching { handle?.close() }
        transferEnded()
    }
}

class SmbDataSourceFactory(private val access: SmbAccess) : DataSource.Factory {
    override fun createDataSource(): DataSource = SmbDataSource(access)
}

/// 扫本机所在 /24 网段里开着 445 的主机，够 TV 上一键找到 NAS。
suspend fun discoverSmbHosts(): List<String> = withContext(Dispatchers.IO) {
    val prefix = localSubnetPrefix() ?: return@withContext emptyList()
    coroutineScope {
        (1..254).map { last ->
            async { val ip = "$prefix.$last"; if (portOpen(ip)) ip else null }
        }.awaitAll().filterNotNull()
    }
}

private fun portOpen(ip: String): Boolean = runCatching {
    Socket().use { socket ->
        socket.connect(InetSocketAddress(ip, 445), 350)
        true
    }
}.getOrDefault(false)

private fun localSubnetPrefix(): String? = runCatching {
    NetworkInterface.getNetworkInterfaces().toList()
        .asSequence()
        .filter { it.isUp && !it.isLoopback && !it.name.startsWith("rmnet") }
        .flatMap { it.inetAddresses.toList().asSequence() }
        .filterIsInstance<java.net.Inet4Address>()
        .firstOrNull { it.isSiteLocalAddress }
        ?.hostAddress
        ?.split('.')
        ?.take(3)
        ?.joinToString(".")
}.getOrNull()

private val VIDEO_SUFFIXES = setOf(
    "mp4", "mkv", "avi", "ts", "m2ts", "mov", "wmv", "flv", "webm", "m4v", "mpg", "mpeg", "rmvb",
)

fun SmbEntry.isVideo(): Boolean =
    !directory && name.substringAfterLast('.', "").lowercase() in VIDEO_SUFFIXES