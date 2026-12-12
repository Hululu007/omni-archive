package dev.omniarchive.omni_archive

import android.content.Context
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.os.Bundle
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.URLEncoder
import java.nio.charset.Charset
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

class MainActivity : FlutterActivity() {
    companion object {
        private const val JS_CHANNEL = "dev.omniarchive/js_runtime"
    }

    private val jsScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var ttsController: AndroidTtsController? = null
    private var refreshRate: HighRefreshRateController? = null
    private var frameRateHandler: FrameRateChannelHandler? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        refreshRate = HighRefreshRateController(this)
    }

    override fun onResume() {
        super.onResume()
        refreshRate?.start()
    }

    override fun onPause() {
        refreshRate?.stop()
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) refreshRate?.refresh()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        refreshRate?.refresh()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AndroidJsRuntime.initCacheDir(applicationContext.cacheDir)
        ttsController?.dispose()
        ttsController = AndroidTtsController(
            applicationContext,
            flutterEngine.dartExecutor.binaryMessenger,
        )
        frameRateHandler?.dispose()
        frameRateHandler = FrameRateChannelHandler(
            this,
            flutterEngine.dartExecutor.binaryMessenger,
        )

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, JS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ping" -> result.success("quickjs-android")
                    "decodeGbk" -> {
                        try {
                            val b64 = call.argument<String>("dataBase64") ?: ""
                            val bytes = Base64.decode(b64, Base64.DEFAULT)
                            result.success(String(bytes, Charset.forName("GB18030")))
                        } catch (e: Throwable) {
                            result.success("")
                        }
                    }
                    "encodeGbkUrl" -> {
                        try {
                            val text = call.argument<String>("text") ?: ""
                            result.success(URLEncoder.encode(text, "GB18030"))
                        } catch (e: Throwable) {
                            result.success("")
                        }
                    }
                    "decryptTvBoxAes" -> {
                        try {
                            val raw = call.argument<String>("raw") ?: ""
                            result.success(decryptTvBoxAesHex(raw))
                        } catch (e: Throwable) {
                            result.success("")
                        }
                    }
                    "sniffVideo" -> {
                        val url = call.argument<String>("url") ?: ""
                        @Suppress("UNCHECKED_CAST")
                        val hdrMap = (call.argument<Map<String, Any?>>("headers") ?: emptyMap())
                            .mapNotNull { (k, v) -> v?.toString()?.let { k to it } }
                            .toMap()
                        val timeoutMs = (call.argument<Number>("timeoutMs")?.toLong()) ?: 14_000L
                        jsScope.launch {
                            try {
                                val out = AndroidWebSniffer.sniff(
                                    applicationContext,
                                    url,
                                    hdrMap,
                                    timeoutMs,
                                )
                                withContext(Dispatchers.Main) {
                                    result.success(out)
                                }
                            } catch (e: Throwable) {
                                withContext(Dispatchers.Main) {
                                    result.success("")
                                }
                            }
                        }
                    }
                    "getSystemProxy" -> {
                        var host = System.getProperty("http.proxyHost")?.trim()
                        var port = System.getProperty("http.proxyPort")?.trim()
                        if (host.isNullOrEmpty() || port.isNullOrEmpty()) {
                            try {
                                val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                                val proxyInfo = cm?.defaultProxy
                                if (proxyInfo != null && !proxyInfo.host.isNullOrEmpty() && proxyInfo.port > 0) {
                                    host = proxyInfo.host
                                    port = proxyInfo.port.toString()
                                }
                            } catch (_: Throwable) {}
                        }
                        if (!host.isNullOrEmpty() && !port.isNullOrEmpty()) {
                            result.success("$host:$port")
                        } else {
                            result.success("")
                        }
                    }
                    "runVenera", "runHpp", "evalLegadoJs" -> {
                        val payloadJson = call.argument<String>("payload") ?: "{}"
                        jsScope.launch {
                            try {
                                val output = when (call.method) {
                                    "runVenera" -> AndroidJsRuntime.runVenera(payloadJson)
                                    "runHpp" -> AndroidJsRuntime.runHpp(payloadJson)
                                    "evalLegadoJs" -> AndroidJsRuntime.evalLegadoJs(payloadJson)
                                    else -> ""
                                }
                                withContext(Dispatchers.Main) {
                                    result.success(output)
                                }
                            } catch (e: Throwable) {
                                val msg = e.message?.takeIf { it.isNotBlank() }
                                    ?: e.javaClass.simpleName
                                withContext(Dispatchers.Main) {
                                    result.error("JS_RUNTIME_ERROR", msg, null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        refreshRate?.stop()
        refreshRate = null
        frameRateHandler?.dispose()
        frameRateHandler = null
        ttsController?.dispose()
        ttsController = null
        jsScope.cancel()
        super.onDestroy()
    }

    /**
     * Decrypts TVBox/影视仓 `2423...2324...` AES-128-CBC hex-wrapped JSON configs.
     * Format: `2423` ("$#") + hex(key) + `2324` ("#$") + hex(ciphertext) + hex(16-byte iv)
     */
    private fun decryptTvBoxAesHex(rawInput: String): String {
        val hex = rawInput.trim().lowercase()
        if (!hex.startsWith("2423")) return ""
        val sep = hex.indexOf("2324", startIndex = 4)
        if (sep < 0 || sep + 4 >= hex.length) return ""
        val keyStr = String(hexToBytes(hex.substring(4, sep)), Charsets.UTF_8)
        val keyBytes = keyStr.padEnd(16, '0').toByteArray(Charsets.UTF_8).copyOf(16)
        val payloadHex = hex.substring(sep + 4)
        if (payloadHex.length <= 32) return ""
        val ivHex = payloadHex.substring(payloadHex.length - 32)
        val cipherHex = payloadHex.substring(0, payloadHex.length - 32)
        val ivStr = String(hexToBytes(ivHex), Charsets.UTF_8)
        val ivBytes = ivStr.padEnd(16, '0').toByteArray(Charsets.UTF_8).copyOf(16)
        val cipherBytes = hexToBytes(cipherHex)
        val cipher = Cipher.getInstance("AES/CBC/PKCS5Padding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(keyBytes, "AES"), IvParameterSpec(ivBytes))
        return String(cipher.doFinal(cipherBytes), Charsets.UTF_8).trim()
    }

    private fun hexToBytes(hex: String): ByteArray {
        val clean = hex.filter { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }
        val len = clean.length / 2
        val out = ByteArray(len)
        for (i in 0 until len) {
            out[i] = clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
        return out
    }
}
