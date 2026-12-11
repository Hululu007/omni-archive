package dev.omniarchive.omni_archive

import android.util.Base64
import com.dokar.quickjs.QuickJs
import com.dokar.quickjs.binding.asyncFunction
import com.dokar.quickjs.binding.function
import com.dokar.quickjs.quickJs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okhttp3.ConnectionPool
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.Dispatcher
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import org.jsoup.Jsoup
import org.jsoup.nodes.Element
import org.jsoup.nodes.TextNode
import java.io.File
import java.net.URI
import java.nio.charset.Charset
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Native Android QuickJS + OkHttp + Jsoup runtime engine.
 *
 * Executes Venera `.js` ComicSources, HGhub HPP 1.0 `.js` Video/Anime plugins,
 * and Legado `@js:` snippets 100% on-device with zero external server.
 */
object AndroidJsRuntime {

    private const val DEFAULT_UA =
        "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"

    private data class CachedScript(val text: String, val atMs: Long)

    @Volatile
    private var scriptDiskDir: File? = null

    private val scriptCache = ConcurrentHashMap<String, CachedScript>()
    private val kvStorage = ConcurrentHashMap<String, String>()
    private val hostCookies = ConcurrentHashMap<String, ConcurrentHashMap<String, String>>()

    fun initCacheDir(cacheRoot: File) {
        try {
            val dir = File(cacheRoot, "omni_js_scripts")
            if (!dir.exists()) dir.mkdirs()
            scriptDiskDir = dir
        } catch (_: Throwable) {}
    }

    private val okHttpClient: OkHttpClient = OkHttpClient.Builder()
        .dispatcher(Dispatcher().apply {
            maxRequests = 64
            maxRequestsPerHost = 12
        })
        .connectionPool(ConnectionPool(16, 5, TimeUnit.MINUTES))
        .connectTimeout(6, TimeUnit.SECONDS)
        .readTimeout(10, TimeUnit.SECONDS)
        .writeTimeout(10, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .cookieJar(object : CookieJar {
            override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
                val bag = hostCookies.getOrPut(url.host) { ConcurrentHashMap() }
                for (c in cookies) {
                    if (c.name.isNotEmpty()) {
                        bag[c.name] = c.value
                    }
                }
            }

            override fun loadForRequest(url: HttpUrl): List<Cookie> {
                val bag = hostCookies[url.host] ?: return emptyList()
                return bag.entries.mapNotNull { (k, v) ->
                    try {
                        Cookie.Builder()
                            .name(k)
                            .value(v)
                            .domain(url.host)
                            .path("/")
                            .build()
                    } catch (_: Throwable) {
                        null
                    }
                }
            }
        })
        .build()

    // =========================================================================
    // Public Entry Points (invoked from MainActivity MethodChannel)
    // =========================================================================

    suspend fun runVenera(payloadJson: String): String {
        val req = JSONObject(payloadJson)
        val inlineScript = req.optString("script", "")
        val remoteUrl = req.optString("remoteScriptUrl", "")
        val action = req.optString("action", "explore")
        val paramsJson = req.optJSONObject("params")?.toString() ?: "{}"
        val timeoutMs = if (action == "chapter") 60_000L else 30_000L

        return withTimeout(timeoutMs) {
            val scriptText = resolveScript(inlineScript, remoteUrl, isHpp = false)
            val clsMatch = Regex("""class\s+([A-Za-z0-9_${'$'}]+)\s+extends\s+ComicSource""")
                .find(scriptText)
                ?: throw IllegalArgumentException("漫画源脚本未声明 `class ... extends ComicSource`")
            val className = clsMatch.groupValues[1]

            executeInQuickJs { domStore ->
                var resolvedJson: String? = null
                var rejectedErr: String? = null
                function("__finish") { args ->
                    resolvedJson = args.firstOrNull()?.toString() ?: "{}"
                }
                function("__fail") { args ->
                    rejectedErr = args.firstOrNull()?.toString() ?: "Venera JS 执行异常"
                }
                evaluate<Any?>(JsBootstrapScripts.COMMON_POLYFILLS)
                evaluate<Any?>(JsBootstrapScripts.VENERA_PRELUDE)
                evaluate<Any?>(scriptText)
                val actionEsc = JSONObject.quote(action)
                val runner = """
                    (async function() {
                      try {
                        var __inst = new $className();
                        var __data = await __runVeneraAction(__inst, $actionEsc, $paramsJson);
                        __finish(JSON.stringify(__data));
                      } catch (e) {
                        __fail((e && e.message) ? String(e.message) : String(e));
                      }
                    })()
                """.trimIndent()
                evaluate<Any?>(runner)
                domStore.clear()
                if (rejectedErr != null) {
                    throw IllegalStateException(rejectedErr)
                }
                resolvedJson ?: throw IllegalStateException("Venera 插件未返回数据")
            }
        }
    }

    suspend fun runHpp(payloadJson: String): String = withTimeout(30_000L) {
        val req = JSONObject(payloadJson)
        val pluginId = req.optString("pluginId", "hpp")
        val inlineScript = req.optString("script", "")
        val remoteUrl = req.optString("remoteScriptUrl", "")
        val action = req.optString("action", "home")
        val paramsJson = req.optJSONObject("params")?.toString() ?: "{}"
        val defaultHeadersJson = req.optJSONObject("defaultHeaders")?.toString() ?: "{}"

        val rawScript = resolveScript(inlineScript, remoteUrl, isHpp = true)
        val transformed = rawScript
            .replace(Regex("""export\s+const\s+meta\s*="""), "var meta =")
            .replace(Regex("""export\s+default\s+function"""), "var __hpp_factory = function")
            .replace(Regex("""export\s+default\s+"""), "var __hpp_factory = ")

        executeInQuickJs { domStore ->
            var resolvedJson: String? = null
            var rejectedErr: String? = null
            function("__finish") { args ->
                resolvedJson = args.firstOrNull()?.toString() ?: "{}"
            }
            function("__fail") { args ->
                rejectedErr = args.firstOrNull()?.toString() ?: "HGhub 插件执行异常"
            }
            evaluate<Any?>(JsBootstrapScripts.COMMON_POLYFILLS)
            evaluate<Any?>(JsBootstrapScripts.HPP_PRELUDE)
            evaluate<Any?>(transformed)
            val pluginIdEsc = JSONObject.quote(pluginId)
            val actionEsc = JSONObject.quote(action)
            val runner = """
                (async function() {
                  try {
                    if (typeof __hpp_factory !== 'function') {
                      throw new Error('插件未导出默认工厂函数 export default function(hg)');
                    }
                    var __loaded = {
                      meta: (typeof meta !== 'undefined' ? meta : {}),
                      factory: __hpp_factory
                    };
                    var __data = await __runHppAction(__loaded, $pluginIdEsc, $defaultHeadersJson, $actionEsc, $paramsJson);
                    __finish(JSON.stringify(__data));
                  } catch (e) {
                    __fail((e && e.message) ? String(e.message) : String(e));
                  }
                })()
            """.trimIndent()
            evaluate<Any?>(runner)
            domStore.clear()
            if (rejectedErr != null) {
                throw IllegalStateException(rejectedErr)
            }
            resolvedJson ?: throw IllegalStateException("HGhub 插件未返回数据")
        }
    }

    suspend fun evalLegadoJs(payloadJson: String): String = withTimeout(18_000L) {
        val req = JSONObject(payloadJson)
        val script = req.optString("script", "")
        val resultVal = req.optString("result", "")
        val baseUrl = req.optString("baseUrl", "")
        val keyVal = req.optString("key", "")
        val pageVal = req.optInt("page", 1)
        val sourceJson = req.optJSONObject("source")?.toString() ?: "{}"

        if (script.isBlank()) return@withTimeout resultVal

        executeInQuickJs { domStore ->
            evaluate<Any?>(JsBootstrapScripts.COMMON_POLYFILLS)
            evaluate<Any?>(JsBootstrapScripts.LEGADO_PRELUDE)
            val resultEsc = JSONObject.quote(resultVal)
            val baseEsc = JSONObject.quote(baseUrl)
            val keyEsc = JSONObject.quote(keyVal)
            val preludeBindings = """
                  var result = $resultEsc;
                  var baseUrl = $baseEsc;
                  var key = $keyEsc;
                  var page = $pageVal;
                  var source = $sourceJson;
                  if (source && typeof source.getKey !== 'function') {
                    source.getKey = function() { return source.bookSourceUrl || baseUrl || ''; };
                  }
            """.trimIndent()
            val code = """
                (function() {
                  $preludeBindings
                  var __out = (function() {
                    $script
                  })();
                  if (__out === undefined || __out === null) {
                    return result == null ? '' : String(result);
                  }
                  return typeof __out === 'string' ? __out : JSON.stringify(__out);
                })()
            """.trimIndent()
            val out = try {
                evaluate<String>(code)
            } catch (_: Throwable) {
                // Retry as expression (common in Legado `@js: "https://..." + result`)
                val exprCode = """
                    (function() {
                      $preludeBindings
                      var __out = ($script);
                      if (__out === undefined || __out === null) return '';
                      return typeof __out === 'string' ? __out : JSON.stringify(__out);
                    })()
                """.trimIndent()
                evaluate<String>(exprCode)
            }
            domStore.clear()
            out
        }
    }

    // =========================================================================
    // QuickJS Isolated Context Builder
    // =========================================================================

    private suspend fun <T> executeInQuickJs(
        block: suspend QuickJs.(MutableMap<Int, Element>) -> T
    ): T = quickJs(Dispatchers.IO) {
        val domStore = HashMap<Int, Element>()
        var nextDomId = 1

        asyncFunction("__nativeHttp") { args ->
            val raw = args.firstOrNull()?.toString() ?: "{}"
            withContext(Dispatchers.IO) { performHttp(raw) }
        }

        asyncFunction("__nativeSleep") { args ->
            val ms = args.firstOrNull()?.toString()?.toDoubleOrNull()?.toLong() ?: 0L
            if (ms > 0L) {
                delay(ms.coerceIn(1L, 3500L))
            }
            "ok"
        }

        function("__nativeHttpSync") { args ->
            val raw = args.firstOrNull()?.toString() ?: "{}"
            performHttp(raw)
        }

        function("__nativeCrypto") { args ->
            val raw = args.firstOrNull()?.toString() ?: "{}"
            performCrypto(raw)
        }

        function("__domParse") { args ->
            val html = args.firstOrNull()?.toString() ?: ""
            val doc = Jsoup.parse(html)
            val id = nextDomId++
            domStore[id] = doc
            id
        }

        function("__domOp") { args ->
            val raw = args.firstOrNull()?.toString() ?: "{}"
            performDomOp(raw, domStore) { el ->
                val id = nextDomId++
                domStore[id] = el
                id
            }
        }

        function("__storageOp") { args ->
            val raw = args.firstOrNull()?.toString() ?: "{}"
            performStorageOp(raw)
        }

        function("__cookieOp") { args ->
            val raw = args.firstOrNull()?.toString() ?: "{}"
            performCookieOp(raw)
        }

        block(domStore)
    }

    // =========================================================================
    // Script Fetching with Persistent 7-Day Disk Cache & Fast Mirror Fallback
    // =========================================================================

    private val scriptFetchClient: OkHttpClient by lazy {
        okHttpClient.newBuilder()
            .connectTimeout(4, TimeUnit.SECONDS)
            .readTimeout(6, TimeUnit.SECONDS)
            .build()
    }

    private fun scriptCacheFile(url: String): File? {
        val dir = scriptDiskDir ?: return null
        val digest = MessageDigest.getInstance("SHA-256").digest(url.toByteArray(Charsets.UTF_8))
        val hex = digest.joinToString("") { "%02x".format(it) }.take(24)
        return File(dir, "$hex.js")
    }

    private suspend fun resolveScript(
        inlineScript: String,
        remoteUrl: String,
        isHpp: Boolean
    ): String = withContext(Dispatchers.IO) {
        if (inlineScript.trim().length > 20) return@withContext inlineScript
        val trimmedUrl = remoteUrl.trim()
        if (trimmedUrl.isEmpty()) {
            throw IllegalArgumentException("插件缺少本地脚本或远程脚本 URL")
        }
        val now = System.currentTimeMillis()
        val cached = scriptCache[trimmedUrl]
        if (cached != null && now - cached.atMs < 24 * 60 * 60 * 1000L) {
            return@withContext cached.text
        }

        // Check 7-day persistent disk cache so cold starts need ZERO GitHub/CDN fetches!
        val diskFile = scriptCacheFile(trimmedUrl)
        if (diskFile != null && diskFile.exists() &&
            now - diskFile.lastModified() < 7L * 24 * 60 * 60 * 1000L
        ) {
            try {
                val diskText = diskFile.readText(Charsets.UTF_8)
                if (diskText.trim().length > 20) {
                    scriptCache[trimmedUrl] = CachedScript(diskText, now)
                    return@withContext diskText
                }
            } catch (_: Throwable) {}
        }

        val candidates = buildMirrorUrls(trimmedUrl, isHpp)
        var lastError = "无法拉取远程脚本"
        for (url in candidates) {
            try {
                val request = Request.Builder()
                    .url(url)
                    .header("User-Agent", DEFAULT_UA)
                    .get()
                    .build()
                scriptFetchClient.newCall(request).execute().use { resp ->
                    if (resp.isSuccessful) {
                        val text = resp.body?.string() ?: ""
                        if (text.trim().length > 20) {
                            scriptCache[trimmedUrl] = CachedScript(text, System.currentTimeMillis())
                            try {
                                diskFile?.writeText(text, Charsets.UTF_8)
                            } catch (_: Throwable) {}
                            return@withContext text
                        }
                    }
                    lastError = "HTTP ${resp.code} ($url)"
                }
            } catch (e: Throwable) {
                lastError = "${e.message ?: e.javaClass.simpleName} ($url)"
            }
        }
        // Fallback to stale disk cache if all mirrors temporarily failed offline
        if (diskFile != null && diskFile.exists()) {
            try {
                val stale = diskFile.readText(Charsets.UTF_8)
                if (stale.trim().length > 20) return@withContext stale
            } catch (_: Throwable) {}
        }
        throw IllegalStateException("拉取插件脚本失败：$lastError")
    }

    private fun buildMirrorUrls(url: String, isHpp: Boolean): List<String> {
        val list = ArrayList<String>()
        fun add(u: String) {
            if (u.isNotEmpty() && !list.contains(u)) list.add(u)
        }
        add(url)
        if (isHpp && url.contains("/subs/plugins/")) {
            add(url.replace("/subs/plugins/", "/plugins/"))
        }

        val jsdRegex = Regex(
            """^https?://(?:cdn|fastly|gcore|testingcf)\.jsdelivr\.net/gh/([^/]+)/([^/@]+)@([^/]+)/(.+)$""",
            RegexOption.IGNORE_CASE
        )
        val rawGhRegex = Regex(
            """^https?://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$""",
            RegexOption.IGNORE_CASE
        )

        val jsd = jsdRegex.find(url)
        if (jsd != null) {
            val (owner, repo, ref, path) = jsd.destructured
            add("https://fastly.jsdelivr.net/gh/$owner/$repo@$ref/$path")
            add("https://testingcf.jsdelivr.net/gh/$owner/$repo@$ref/$path")
            add("https://gcore.jsdelivr.net/gh/$owner/$repo@$ref/$path")
            add("https://jsd.onmicrosoft.cn/gh/$owner/$repo@$ref/$path")
            add("https://raw.githubusercontent.com/$owner/$repo/$ref/$path")
        } else {
            val raw = rawGhRegex.find(url)
            if (raw != null) {
                val (owner, repo, ref, path) = raw.destructured
                add("https://fastly.jsdelivr.net/gh/$owner/$repo@$ref/$path")
                add("https://jsd.onmicrosoft.cn/gh/$owner/$repo@$ref/$path")
                add("https://testingcf.jsdelivr.net/gh/$owner/$repo@$ref/$path")
                add("https://gcore.jsdelivr.net/gh/$owner/$repo@$ref/$path")
            }
        }
        return list
    }

    // =========================================================================
    // Native OkHttp Bridge
    // =========================================================================

    private fun performHttp(rawJson: String): String {
        val out = JSONObject()
        try {
            val req = JSONObject(rawJson)
            val method = req.optString("method", "GET").uppercase()
            val rawUrl = req.optString("url", "").trim()
            val url = sanitizeUrl(rawUrl)
            val binary = req.optBoolean("binary", false)
            val headersObj = req.optJSONObject("headers")
            val bodyB64 = if (req.isNull("bodyBase64")) null else req.optString("bodyBase64", "")
            val timeoutMs = req.optLong("timeoutMs", 10_000L).coerceIn(2_500L, 20_000L)

            val builder = Request.Builder().url(url)
            var contentType: String? = null
            var hasUa = false
            if (headersObj != null) {
                val keys = headersObj.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    val v = headersObj.optString(k, "")
                    if (k.equals("user-agent", ignoreCase = true)) hasUa = true
                    if (k.equals("content-type", ignoreCase = true)) contentType = v
                    if (!k.equals("content-length", ignoreCase = true) &&
                        !k.equals("host", ignoreCase = true)
                    ) {
                        builder.header(k, v)
                    }
                }
            }
            if (!hasUa) builder.header("User-Agent", DEFAULT_UA)

            if (method == "GET" || method == "HEAD") {
                builder.method(method, null)
            } else {
                val bytes = if (!bodyB64.isNullOrEmpty()) {
                    Base64.decode(bodyB64, Base64.DEFAULT)
                } else {
                    ByteArray(0)
                }
                val mediaType = (contentType ?: "application/x-www-form-urlencoded; charset=utf-8")
                    .toMediaTypeOrNull()
                builder.method(method, bytes.toRequestBody(mediaType))
            }

            val client = if (timeoutMs != 10_000L) {
                okHttpClient.newBuilder()
                    .readTimeout(timeoutMs, TimeUnit.MILLISECONDS)
                    .build()
            } else {
                okHttpClient
            }

            client.newCall(builder.build()).execute().use { resp ->
                val respBytes = resp.body?.bytes() ?: ByteArray(0)
                val respHeaders = JSONObject()
                for (name in resp.headers.names()) {
                    respHeaders.put(name.lowercase(), resp.headers.values(name).joinToString(", "))
                }
                out.put("status", resp.code)
                out.put("url", resp.request.url.toString())
                out.put("headers", respHeaders)
                if (binary) {
                    out.put("bodyBase64", Base64.encodeToString(respBytes, Base64.NO_WRAP))
                } else {
                    val ct = resp.header("Content-Type") ?: ""
                    out.put("body", decodeSmartCharset(respBytes, ct))
                }
            }
        } catch (e: Throwable) {
            out.put("status", 0)
            out.put("error", e.message ?: e.javaClass.simpleName)
        }
        return out.toString()
    }

    private fun sanitizeUrl(raw: String): String {
        if (raw.isEmpty()) return raw
        val sb = StringBuilder(raw.length + 16)
        for (ch in raw) {
            when (ch) {
                ' ' -> sb.append("%20")
                '"' -> sb.append("%22")
                '<' -> sb.append("%3C")
                '>' -> sb.append("%3E")
                '{' -> sb.append("%7B")
                '}' -> sb.append("%7D")
                '|' -> sb.append("%7C")
                '\\' -> sb.append("%5C")
                '^' -> sb.append("%5E")
                '`' -> sb.append("%60")
                '\n', '\r' -> {}
                else -> sb.append(ch)
            }
        }
        return sb.toString()
    }

    private fun decodeSmartCharset(bytes: ByteArray, contentType: String): String {
        val lowerCt = contentType.lowercase()
        if (lowerCt.contains("gbk") || lowerCt.contains("gb2312") || lowerCt.contains("gb18030")) {
            return try {
                String(bytes, Charset.forName("GB18030"))
            } catch (_: Throwable) {
                String(bytes, Charsets.UTF_8)
            }
        }
        val utf8 = String(bytes, Charsets.UTF_8)
        val head = utf8.take(1200).lowercase()
        if (head.contains("charset=gbk") ||
            head.contains("charset=\"gbk\"") ||
            head.contains("charset=gb2312") ||
            head.contains("charset=\"gb2312\"") ||
            head.contains("charset=gb18030")
        ) {
            return try {
                String(bytes, Charset.forName("GB18030"))
            } catch (_: Throwable) {
                utf8
            }
        }
        return utf8
    }

    // =========================================================================
    // Native Jsoup DOM Bridge
    // =========================================================================

    private fun performDomOp(
        rawJson: String,
        domStore: Map<Int, Element>,
        register: (Element) -> Int
    ): String {
        val req = JSONObject(rawJson)
        val id = req.optInt("id", -1)
        val op = req.optString("op", "")
        val arg = req.optString("arg", "")
        val el = domStore[id] ?: return "null"

        return when (op) {
            "select" -> {
                val arr = JSONArray()
                if (arg.isNotBlank()) {
                    try {
                        for (hit in el.select(arg)) arr.put(register(hit))
                    } catch (_: Throwable) {}
                }
                arr.toString()
            }
            "selectFirst" -> {
                val hit = if (arg.isNotBlank()) {
                    try { el.selectFirst(arg) } catch (_: Throwable) { null }
                } else null
                if (hit != null) register(hit).toString() else "null"
            }
            "text" -> JSONObject.quote(el.text())
            "html" -> JSONObject.quote(el.html())
            "outerHtml" -> JSONObject.quote(el.outerHtml())
            "tag" -> JSONObject.quote(el.tagName())
            "attr" -> {
                if (el.hasAttr(arg)) JSONObject.quote(el.attr(arg)) else "null"
            }
            "attrs" -> {
                val obj = JSONObject()
                for (a in el.attributes()) {
                    obj.put(a.key, a.value)
                }
                obj.toString()
            }
            "parent" -> {
                val p = el.parent()
                if (p != null && p.tagName() != "#root") register(p).toString() else "null"
            }
            "children" -> {
                val arr = JSONArray()
                for (c in el.children()) arr.put(register(c))
                arr.toString()
            }
            "prev" -> {
                val p = el.previousElementSibling()
                if (p != null) register(p).toString() else "null"
            }
            "next" -> {
                val n = el.nextElementSibling()
                if (n != null) register(n).toString() else "null"
            }
            "nodes" -> {
                val arr = JSONArray()
                for (node in el.childNodes()) {
                    val obj = JSONObject()
                    when (node) {
                        is TextNode -> {
                            obj.put("type", "text")
                            obj.put("text", node.text())
                        }
                        is Element -> {
                            obj.put("type", "element")
                            obj.put("text", node.text())
                            obj.put("id", register(node))
                        }
                        else -> {
                            obj.put("type", "other")
                            obj.put("text", "")
                        }
                    }
                    arr.put(obj)
                }
                arr.toString()
            }
            else -> "null"
        }
    }

    // =========================================================================
    // Native JCA Crypto & Charset Bridge
    // =========================================================================

    private fun performCrypto(rawJson: String): String {
        val req = JSONObject(rawJson)
        val op = req.optString("op", "")
        return when (op) {
            "uuid" -> UUID.randomUUID().toString()
            "gbkEncode" -> {
                val data = req.optString("data", "")
                val bytes = data.toByteArray(Charset.forName("GB18030"))
                Base64.encodeToString(bytes, Base64.NO_WRAP)
            }
            "gbkDecode" -> {
                val bytes = Base64.decode(req.optString("dataBase64", ""), Base64.DEFAULT)
                String(bytes, Charset.forName("GB18030"))
            }
            "digest" -> {
                val rawAlg = req.optString("alg", "SHA-256").uppercase()
                val jcaAlg = when (rawAlg.replace("-", "")) {
                    "MD5" -> "MD5"
                    "SHA1" -> "SHA-1"
                    "SHA256" -> "SHA-256"
                    "SHA512" -> "SHA-512"
                    else -> rawAlg
                }
                val data = Base64.decode(req.optString("dataBase64", ""), Base64.DEFAULT)
                val out = MessageDigest.getInstance(jcaAlg).digest(data)
                Base64.encodeToString(out, Base64.NO_WRAP)
            }
            "hmac" -> {
                val rawAlg = req.optString("alg", "sha256").uppercase().replace("-", "")
                val jcaAlg = when (rawAlg) {
                    "MD5" -> "HmacMD5"
                    "SHA1" -> "HmacSHA1"
                    "SHA512" -> "HmacSHA512"
                    else -> "HmacSHA256"
                }
                val key = Base64.decode(req.optString("keyBase64", ""), Base64.DEFAULT)
                val data = Base64.decode(req.optString("dataBase64", ""), Base64.DEFAULT)
                val mac = Mac.getInstance(jcaAlg)
                mac.init(SecretKeySpec(key, jcaAlg))
                Base64.encodeToString(mac.doFinal(data), Base64.NO_WRAP)
            }
            "aesDecrypt", "aesEncrypt" -> {
                val mode = req.optString("mode", "cbc").uppercase()
                val pad = if (req.optString("padding", "pkcs7").equals("nopadding", ignoreCase = true)) {
                    "NoPadding"
                } else {
                    "PKCS5Padding"
                }
                val data = Base64.decode(req.optString("dataBase64", ""), Base64.DEFAULT)
                val key = Base64.decode(req.optString("keyBase64", ""), Base64.DEFAULT)
                val ivB64 = req.optString("ivBase64", "")
                val cipher = Cipher.getInstance("AES/$mode/$pad")
                val cipherMode = if (op == "aesEncrypt") Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE
                val keySpec = SecretKeySpec(key, "AES")
                if (mode == "ECB" || ivB64.isEmpty()) {
                    cipher.init(cipherMode, keySpec)
                } else {
                    val iv = Base64.decode(ivB64, Base64.DEFAULT)
                    cipher.init(cipherMode, keySpec, IvParameterSpec(iv))
                }
                Base64.encodeToString(cipher.doFinal(data), Base64.NO_WRAP)
            }
            else -> ""
        }
    }

    // =========================================================================
    // Storage & CookieJar Bridge
    // =========================================================================

    private fun performStorageOp(rawJson: String): String {
        val req = JSONObject(rawJson)
        val op = req.optString("op", "")
        val fullKey = "${req.optString("ns", "default")}::${req.optString("key", "")}"
        return when (op) {
            "get" -> kvStorage[fullKey] ?: ""
            "set" -> {
                kvStorage[fullKey] = req.optString("value", "")
                "ok"
            }
            "delete" -> {
                kvStorage.remove(fullKey)
                "ok"
            }
            else -> ""
        }
    }

    private fun performCookieOp(rawJson: String): String {
        val req = JSONObject(rawJson)
        val op = req.optString("op", "")
        val host = try {
            URI(req.optString("url", "")).host ?: ""
        } catch (_: Throwable) {
            ""
        }
        if (host.isEmpty()) return if (op == "get") "[]" else "ok"

        return when (op) {
            "get" -> {
                val bag = hostCookies[host]
                val arr = JSONArray()
                if (bag != null) {
                    for ((k, v) in bag) {
                        arr.put(JSONObject().put("name", k).put("value", v).put("domain", host))
                    }
                }
                arr.toString()
            }
            "set" -> {
                val bag = hostCookies.getOrPut(host) { ConcurrentHashMap() }
                val arr = req.optJSONArray("cookies")
                if (arr != null) {
                    for (i in 0 until arr.length()) {
                        val c = arr.optJSONObject(i) ?: continue
                        val name = c.optString("name", "")
                        if (name.isNotEmpty()) bag[name] = c.optString("value", "")
                    }
                }
                "ok"
            }
            "delete" -> {
                hostCookies.remove(host)
                "ok"
            }
            else -> "ok"
        }
    }
}
