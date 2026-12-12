package ai.luma.android.tv.input

/// 手机接力：电视上打长串（网址 / Cookie / 密钥）太苦，电视起一个只监听局域网的小网页，
/// 手机扫码打开、打完字实时回填到电视上的输入台。
///
/// 和「搜刮配置」页那套 portal 是同一思路，但这里只服务**一个字段**：
/// 页面只有一块文本域，输入即同步（200ms 防抖），点保存会顺带确认。
/// 校验结果会回显到手机页，不再出现「电视报错、手机以为成功」。

import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import kotlin.concurrent.thread

internal class TvInputRelay {

    /// 每个输入台会话一个随机 token，不再用固定值；二维码和页面拿到的是同一个。
    private val token: String = java.util.UUID.randomUUID().toString().replace("-", "").take(10)

    @Volatile
    private var server: ServerSocket? = null

    @Volatile
    private var port: Int = 0

    /// 手机上打出来的最新值；电视端轮询它回填。
    @Volatile
    var value: String? = null
        private set

    /// 每次手机上发生输入 / 保存 +1，电视端据此判断有没有新值。
    @Volatile
    var version: Int = 0
        private set

    /// 手机上按回车 / 点保存 +1：电视端据此自动确认（开关关了就不理）。
    @Volatile
    var commitVersion: Int = 0
        private set

    @Volatile
    private var label: String = ""

    @Volatile
    private var hint: String = ""

    @Volatile
    private var initial: String = ""

    @Volatile
    private var snippets: List<String> = emptyList()

    @Volatile
    private var history: List<String> = emptyList()

    @Volatile
    private var validator: ((String) -> String?)? = null

    val running: Boolean get() = server != null

    fun start(
        fieldLabel: String,
        fieldHint: String,
        current: String,
        quick: List<String> = emptyList(),
        recent: List<String> = emptyList(),
        validate: ((String) -> String?)? = null,
    ): String? {
        label = fieldLabel
        hint = fieldHint
        initial = current
        snippets = quick
        history = recent
        validator = validate
        value = null
        version = 0
        commitVersion = 0
        if (server != null) return url()
        val socket = runCatching { ServerSocket(0) }.getOrNull() ?: return null
        port = socket.localPort
        server = socket
        thread(name = "TvInputRelay", isDaemon = true) {
            while (server != null) {
                val client = runCatching { socket.accept() }.getOrNull() ?: break
                runCatching { handle(client) }
                runCatching { client.close() }
            }
        }
        return url()
    }

    fun stop() {
        val current = server ?: return
        server = null
        runCatching { current.close() }
    }

    fun url(): String? {
        val ip = localIpv4() ?: return null
        return "http://$ip:$port/t?k=$token"
    }

    private fun handle(client: Socket) {
        client.soTimeout = 5_000
        val input = client.getInputStream()
        val requestLine = readAsciiLine(input) ?: return
        val parts = requestLine.split(' ')
        if (parts.size < 2) return
        val method = parts[0]
        val path = parts[1]
        var contentLength = 0
        while (true) {
            val line = readAsciiLine(input) ?: break
            if (line.isEmpty()) break
            if (line.startsWith("Content-Length:", ignoreCase = true)) {
                contentLength = line.substringAfter(':').trim().toIntOrNull() ?: 0
            }
        }
        val query = path.substringAfter('?', "")
        val params = parseForm(query)
        if (params["k"] != token) {
            respond(client, 403, errorHtml("链接已失效，请在电视上重新打开手机接力。"))
            return
        }
        when {
            method == "GET" && path.startsWith("/t") -> respond(client, 200, pageHtml())
            method == "POST" && path.startsWith("/live") -> {
                val body = readBytes(input, contentLength).toString(Charsets.UTF_8)
                val incoming = parseForm(body)["value"]
                if (incoming != null) {
                    value = incoming
                    version += 1
                }
                respondJson(client, validationJson(incoming))
            }

            method == "POST" && path.startsWith("/save") -> {
                val body = readBytes(input, contentLength).toString(Charsets.UTF_8)
                val incoming = parseForm(body)["value"]
                if (incoming != null) {
                    value = incoming
                    version += 1
                }
                val error = validationError(incoming)
                if (error == null) {
                    if (incoming != null) commitVersion += 1
                    respond(client, 200, doneHtml())
                } else {
                    respond(client, 200, errorHtml(error))
                }
            }

            // 手机按回车 / 点保存：值 + 确认信号一起送达，电视上直接「完成」。
            method == "POST" && path.startsWith("/commit") -> {
                val body = readBytes(input, contentLength).toString(Charsets.UTF_8)
                val incoming = parseForm(body)["value"]
                if (incoming != null) {
                    value = incoming
                    version += 1
                }
                val error = validationError(incoming)
                if (error == null) {
                    if (incoming != null) commitVersion += 1
                    respondJson(client, "{\"error\":null}")
                } else {
                    respondJson(client, validationJson(incoming, strict = true))
                }
            }

            else -> respond(client, 404, errorHtml("没有这个页面"))
        }
    }

    private fun validationError(value: String?): String? {
        if (value == null) return "没有收到内容"
        return runCatching { validator?.invoke(value) }.getOrNull()
    }

    private fun validationJson(value: String?, strict: Boolean = false): String {
        val raw = validationError(value)
        // 手机页打字过程中不要把「还差 N 位」当错误闪红，提交时才严格判。
        val error = if (!strict && raw?.startsWith("还差") == true) null else raw
        return if (error.isNullOrBlank()) "{\"error\":null}" else "{\"error\":\"${jsonEscape(error)}\"}"
    }

    /// 读取一行 ASCII 请求行 / 响应头；用字节流，避免 Content-Length 的字节数被当成字符数。
    private fun readAsciiLine(input: InputStream): String? {
        val bytes = ByteArrayOutputStream()
        while (true) {
            val b = input.read()
            if (b < 0) return if (bytes.size() == 0) null else bytes.toString("UTF-8")
            if (b == '\n'.code) break
            if (b != '\r'.code) bytes.write(b)
        }
        return bytes.toString("UTF-8")
    }

    /// 严格按 Content-Length 读字节，中文与多字节内容不会被截断。
    private fun readBytes(input: InputStream, length: Int): ByteArray {
        if (length <= 0) return ByteArray(0)
        val buffer = ByteArray(length)
        var offset = 0
        while (offset < length) {
            val read = input.read(buffer, offset, length - offset)
            if (read <= 0) break
            offset += read
        }
        return if (offset == length) buffer else buffer.copyOf(offset)
    }

    private fun respond(client: Socket, status: Int, body: String) {
        val bytes = body.toByteArray(Charsets.UTF_8)
        val reason = when (status) {
            200 -> "OK"
            403 -> "Forbidden"
            404 -> "Not Found"
            else -> "OK"
        }
        val header = buildString {
            append("HTTP/1.1 $status $reason\r\n")
            append("Content-Type: text/html; charset=utf-8\r\n")
            append("Content-Length: ${bytes.size}\r\n")
            append("Cache-Control: no-store\r\n")
            append("Connection: close\r\n\r\n")
        }
        client.getOutputStream().apply {
            write(header.toByteArray(Charsets.UTF_8))
            write(bytes)
            flush()
        }
    }

    private fun respondJson(client: Socket, body: String) {
        val bytes = body.toByteArray(Charsets.UTF_8)
        val header = buildString {
            append("HTTP/1.1 200 OK\r\n")
            append("Content-Type: application/json; charset=utf-8\r\n")
            append("Content-Length: ${bytes.size}\r\n")
            append("Cache-Control: no-store\r\n")
            append("Connection: close\r\n\r\n")
        }
        client.getOutputStream().apply {
            write(header.toByteArray(Charsets.UTF_8))
            write(bytes)
            flush()
        }
    }

    private fun parseForm(raw: String): Map<String, String> {
        if (raw.isBlank()) return emptyMap()
        return raw.split('&').mapNotNull { pair ->
            val index = pair.indexOf('=')
            if (index <= 0) return@mapNotNull null
            val key = URLDecoder.decode(pair.substring(0, index), "UTF-8")
            val value = URLDecoder.decode(pair.substring(index + 1), "UTF-8")
            key to value
        }.toMap()
    }

    private fun pageHtml(): String = """
<!doctype html><html lang="zh-CN"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="theme-color" content="#0f1115">
<title>拾光 TV · 扫码输入</title>
<style>
:root{color-scheme:dark}
body{margin:0;background:#0f1115;color:#e8eaf0;font:16px/1.6 -apple-system,system-ui,sans-serif}
main{max-width:560px;margin:0 auto;padding:18px 16px 40px}
h1{font-size:18px;margin:4px 0 2px}
p.sub{color:#8b93a7;font-size:12px;margin:0 0 14px}
textarea{width:100%;box-sizing:border-box;background:#171a21;border:1px solid #2a2f3a;border-radius:12px;color:#e8eaf0;padding:12px;font-size:16px;min-height:148px;resize:vertical;outline:none}
textarea:focus{border-color:#3d7bff}
.row{display:flex;align-items:center;gap:8px;margin-top:10px}
.cap{color:#6f7889;font-size:12px;flex:0 0 auto}
.chips{display:flex;flex-wrap:wrap;gap:8px;flex:1}
.chip{background:#1b202a;border:1px solid #2a2f3a;border-radius:999px;color:#c9d2e4;font-size:13px;padding:7px 12px;max-width:100%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.chip:active{background:#222a37}
button.save{width:100%;margin-top:18px;background:#3d7bff;border:0;color:#fff;font-size:16px;font-weight:600;padding:15px;border-radius:12px}
button.save:disabled{opacity:.6}
.tip{background:#151922;border:1px solid #232936;border-radius:10px;padding:10px 12px;font-size:12px;color:#98a1b5;margin-top:12px;display:flex;gap:8px;align-items:center}
.dot{width:7px;height:7px;border-radius:50%;background:#3b4250;flex:0 0 auto}
.dot.on{background:#6ee7a8}
.err{color:#ff8f8f}
</style></head><body><main>
<h1>${escape(label)}</h1>
<p class="sub">打字这边实时出现；回车或点下面按钮，电视上会自动完成。Shift + 回车换行。</p>
<form id="f" method="post" action="/commit?k=${token}">
<textarea id="v" name="value" placeholder="${escape(hint)}" autofocus>${escape(initial)}</textarea>
<div class="row" id="recentRow" style="display:none"><span class="cap">最近</span><div class="chips" id="recent"></div></div>
<div class="row" id="chipsRow" style="display:none"><span class="cap">片段</span><div class="chips" id="chips"></div></div>
<div class="tip"><span class="dot" id="dot"></span><span id="st">输入即同步</span></div>
<button class="save" type="submit">保存并完成</button>
</form>
<div class="tip">只在你家局域网内传输，配置不会上传。</div>
<script>
const box=document.getElementById('v');
const dot=document.getElementById('dot');
const st=document.getElementById('st');
const form=document.getElementById('f');
const recents=${jsonArray(history)};
const snippets=${jsonArray(snippets)};
function fill(boxId,rowId,items,append){
  if(!items || items.length===0) return;
  const row=document.getElementById(rowId);
  const wrap=document.getElementById(boxId);
  items.forEach(function(s){
    const b=document.createElement('button');
    b.type='button';b.className='chip';b.textContent=s;
    b.addEventListener('click',function(){
      if(append){box.value+=s;}else{box.value=s;}
      box.focus();push();
    });
    wrap.appendChild(b);
  });
  row.style.display='flex';
}
fill('recent','recentRow',recents,false);
fill('chips','chipsRow',snippets,true);
let timer=null;
function showError(message){
  dot.classList.remove('on');
  st.classList.add('err');
  st.textContent=message;
}
function showOk(){
  dot.classList.add('on');
  st.classList.remove('err');
  st.textContent='已同步到电视';
}
function push(){
  fetch('/live?k=${token}',{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:'value='+encodeURIComponent(box.value)})
    .then(function(r){return r.json();})
    .then(function(d){ if(d && d.error){showError(d.error);} else {showOk();} })
    .catch(function(){showError('没连上电视，检查同一个 Wi-Fi');});
}
box.addEventListener('input',function(){clearTimeout(timer);timer=setTimeout(push,200);});
box.addEventListener('keydown',function(e){
  if(e.key==='Enter' && !e.shiftKey && !e.isComposing){e.preventDefault();form.requestSubmit();}
});
form.addEventListener('submit',function(e){
  e.preventDefault();
  const btn=document.querySelector('button.save');
  btn.disabled=true;btn.textContent='发送中…';
  fetch('/commit?k=${token}',{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:'value='+encodeURIComponent(box.value)})
    .then(function(r){return r.json();})
    .then(function(d){
      if(d && d.error){btn.disabled=false;btn.textContent='保存并完成';showError(d.error);}
      else{document.body.innerHTML='<main style="text-align:center;margin-top:22vh"><h1 style="color:#6ee7a8">已发送到电视</h1><p style="color:#98a1b5">电视上会自动完成；如果那边提示格式不对，回电视改一下再提交。</p></main>';}
    })
    .catch(function(){btn.disabled=false;btn.textContent='保存并完成';showError('没连上电视，检查同一个 Wi-Fi');});
});
</script>
</main></body></html>
""".trimIndent()

    private fun doneHtml(): String = """
<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>已发送</title>
<style>body{margin:0;background:#0f1115;color:#e8eaf0;font:16px/1.7 -apple-system,system-ui,sans-serif;display:flex;min-height:100vh;align-items:center;justify-content:center}
main{text-align:center;padding:24px}h1{font-size:20px;margin:0 0 8px;color:#6ee7a8}p{color:#98a1b5;font-size:13px;margin:0}</style>
</head><body><main><h1>已发送到电视</h1><p>电视上会自动完成；如果那边提示格式不对，回电视改一下再提交。</p></main></body></html>
""".trimIndent()

    private fun errorHtml(message: String): String = """
<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>格式不对</title>
<style>body{margin:0;background:#0f1115;color:#e8eaf0;font:16px/1.7 -apple-system,system-ui,sans-serif;display:flex;min-height:100vh;align-items:center;justify-content:center}
main{text-align:center;padding:24px}h1{font-size:20px;margin:0 0 8px;color:#ff8f8f}p{color:#98a1b5;font-size:13px;margin:0}</style>
</head><body><main><h1>电视说格式不对</h1><p>${escape(message)}</p><p style="margin-top:10px">回上一页改一下再提交。</p></main></body></html>
""".trimIndent()

    private fun escape(value: String): String = value
        .replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace("\"", "&quot;")

    private fun jsonEscape(value: String): String = value
        .replace("\\", "\\\\")
        .replace("\"", "\\\"")
        .replace("\n", "\\n")
        .replace("\r", "\\r")

    /// 手机页上的片段 / 最近输入：直接拼 JSON 数组，不引第三方库。
    private fun jsonArray(items: List<String>): String = items
        .filter { it.isNotBlank() }
        .distinct()
        .take(10)
        .joinToString(prefix = "[", postfix = "]") { item ->
            val safe = item
                .replace("\\", "\\\\")
                .replace("\"", "\\\"")
                .replace("\n", "\\n")
                .replace("\r", "\\r")
                .replace("<", "\\u003c")
            "\"$safe\""
        }

    private fun localIpv4(): String? = runCatching {
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback }
            .flatMap { it.inetAddresses.toList() }
            .filterIsInstance<Inet4Address>()
            .firstOrNull { it.isSiteLocalAddress }
            ?.hostAddress
    }.getOrNull()
}