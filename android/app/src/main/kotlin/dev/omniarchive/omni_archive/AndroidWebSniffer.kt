package dev.omniarchive.omni_archive

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import kotlinx.coroutines.CompletableDeferred
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Headless Android WebView video stream sniffer (Kazumi / TVBox style).
 *
 * Silently loads an episode HTML play page offscreen, blocks heavy static
 * assets (images/fonts/CSS/trackers) for speed, and intercepts the first real
 * `.m3u8` / `.mp4` / `.flv` / `.mkv` stream request together with its live
 * `Referer` / `User-Agent` / `Cookie` / `Origin` headers — then tears down the
 * WebView immediately so it never leaks memory or plays audio in background.
 */
object AndroidWebSniffer {

    private const val DEFAULT_UA =
        "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"

    private val mainHandler = Handler(Looper.getMainLooper())

    private val videoPattern = Regex(
        """(?i)(\.m3u8(\?|$|#)|\.mp4(\?|$|#)|\.flv(\?|$|#)|\.mkv(\?|$|#)|\.webm(\?|$|#)|/hls/|playlist\.m3u8|index\.m3u8|chunklist\.m3u8|mime=video)""",
    )

    private val ignorePattern = Regex(
        """(?i)(\.(?:png|jpe?g|gif|webp|svg|ico|css|woff2?|ttf|otf|eot)(\?|$|#)|google-analytics|googletagmanager|hm\.baidu|doubleclick|cnzz\.com|51\.la|googlesyndication|adservice)""",
    )

    private val wrapperPagePattern = Regex(
        """(?i)(\.html?(\?|$|#)|\.js(\?|$|#)|\.php\?.*url=.*https?://)""",
    )

    @SuppressLint("SetJavaScriptEnabled")
    suspend fun sniff(
        context: Context,
        pageUrl: String,
        extraHeaders: Map<String, String> = emptyMap(),
        timeoutMs: Long = 14_000L,
    ): String {
        val cleanUrl = pageUrl.trim()
        if (cleanUrl.isEmpty()) return ""

        val deferred = CompletableDeferred<String>()
        val finished = AtomicBoolean(false)
        val appContext = context.applicationContext
        val safeTimeout = timeoutMs.coerceIn(4_000L, 22_000L)

        mainHandler.post {
            var webView: WebView? = null
            var timeoutRunnable: Runnable? = null

            fun finishWith(payload: String) {
                if (!finished.compareAndSet(false, true)) return
                mainHandler.post {
                    timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
                    try {
                        webView?.stopLoading()
                        webView?.loadUrl("about:blank")
                        webView?.webViewClient = WebViewClient()
                        webView?.removeAllViews()
                        webView?.destroy()
                    } catch (_: Throwable) {
                    } finally {
                        webView = null
                    }
                }
                deferred.complete(payload)
            }

            try {
                val wv = WebView(appContext)
                webView = wv
                val settings = wv.settings
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.databaseEnabled = true
                settings.mediaPlaybackRequiresUserGesture = false
                settings.mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
                settings.blockNetworkImage = true
                settings.loadsImagesAutomatically = false
                settings.cacheMode = WebSettings.LOAD_NO_CACHE
                val ua = extraHeaders.entries
                    .firstOrNull { it.key.equals("user-agent", ignoreCase = true) }
                    ?.value?.takeIf { it.isNotBlank() }
                    ?: DEFAULT_UA
                settings.userAgentString = ua

                CookieManager.getInstance().setAcceptCookie(true)

                wv.webViewClient = object : WebViewClient() {
                    override fun shouldInterceptRequest(
                        view: WebView?,
                        request: WebResourceRequest?,
                    ): WebResourceResponse? {
                        val reqUrl = request?.url?.toString() ?: return null
                        if (finished.get()) {
                            return WebResourceResponse("text/plain", "utf-8", ByteArrayInputStream(ByteArray(0)))
                        }
                        if (ignorePattern.containsMatchIn(reqUrl)) {
                            return WebResourceResponse("text/plain", "utf-8", ByteArrayInputStream(ByteArray(0)))
                        }
                        if (isCandidateVideoUrl(reqUrl, cleanUrl)) {
                            val hdrs = JSONObject()
                            val reqHeaders = request.requestHeaders ?: emptyMap()
                            var hasReferer = false
                            var hasUa = false
                            for ((k, v) in reqHeaders) {
                                if (k.equals("referer", ignoreCase = true)) hasReferer = true
                                if (k.equals("user-agent", ignoreCase = true)) hasUa = true
                                hdrs.put(k, v)
                            }
                            if (!hasReferer) hdrs.put("Referer", cleanUrl)
                            if (!hasUa) hdrs.put("User-Agent", ua)
                            try {
                                val cookie = CookieManager.getInstance().getCookie(reqUrl)
                                    ?: CookieManager.getInstance().getCookie(cleanUrl)
                                if (!cookie.isNullOrBlank()) {
                                    hdrs.put("Cookie", cookie)
                                }
                            } catch (_: Throwable) {}

                            val out = JSONObject()
                            out.put("playUrl", reqUrl)
                            out.put(
                                "format",
                                if (reqUrl.lowercase().contains("m3u8") || reqUrl.lowercase().contains("/hls/")) {
                                    "hls"
                                } else {
                                    "mp4"
                                },
                            )
                            out.put("headers", hdrs)
                            finishWith(out.toString())
                            return WebResourceResponse("text/plain", "utf-8", ByteArrayInputStream(ByteArray(0)))
                        }
                        return super.shouldInterceptRequest(view, request)
                    }
                }

                timeoutRunnable = Runnable { finishWith("") }
                mainHandler.postDelayed(timeoutRunnable!!, safeTimeout)

                if (extraHeaders.isNotEmpty()) {
                    wv.loadUrl(cleanUrl, extraHeaders)
                } else {
                    wv.loadUrl(cleanUrl)
                }
            } catch (_: Throwable) {
                finishWith("")
            }
        }

        return deferred.await()
    }

    private fun isCandidateVideoUrl(reqUrl: String, pageUrl: String): Boolean {
        if (!reqUrl.startsWith("http://") && !reqUrl.startsWith("https://")) return false
        if (reqUrl == pageUrl) return false
        if (wrapperPagePattern.containsMatchIn(reqUrl)) return false
        return videoPattern.containsMatchIn(reqUrl)
    }
}
