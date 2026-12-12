package ai.luma.android.tv.cinema

import android.content.Context
import okhttp3.Interceptor
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody

/// 本机 Coil 缓存未命中时，先问 NAS 有没有冷归档；命中就直接把字节交给 Coil，
/// 不再走公网，Coil 仍会把结果写回本机热缓存。
class NasServeInterceptor(context: Context) : Interceptor {

    private val app = context.applicationContext

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val url = request.url.toString()
        if (!TvNasArchive.enabled(app)) return chain.proceed(request)
        val bytes = TvNasArchive.read(app, url)
        if (bytes != null) {
            return Response.Builder()
                .request(request)
                .protocol(Protocol.HTTP_1_1)
                .code(200)
                .message("OK")
                .body(bytes.toResponseBody(null))
                .build()
        }
        return chain.proceed(request)
    }
}