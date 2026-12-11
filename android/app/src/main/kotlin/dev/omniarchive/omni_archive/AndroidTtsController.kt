package dev.omniarchive.omni_archive

import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Native Android TextToSpeech bridge for OmniArchive's Novel Reader.
 *
 * Uses Android's official [TextToSpeech] API with media audio attributes so
 * playback works reliably over speakers, earbuds, and Bluetooth, supports all
 * installed Android TTS engines (Google, Xiaomi, Huawei, Samsung, MultiTTS,
 * TTS Server, SherpaTTS, etc.), and streams utterance completion events back
 * to Dart for paragraph highlighting and auto-next-chapter reading.
 */
class AndroidTtsController(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "dev.omniarchive/tts"
    }

    private val channel = MethodChannel(messenger, CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())

    private var tts: TextToSpeech? = null
    private var currentEngine: String? = null
    private var selectedVoiceName: String? = null
    private var ready = false
    private var initializing = false
    private var disposed = false
    private var initEpoch = 0
    private var initTimeoutRunnable: Runnable? = null
    private val initWaiters = mutableListOf<(TextToSpeech?, String?) -> Unit>()

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ping" -> result.success("android-tts")
            "listEngines" -> result.success(queryInstalledEngines())
            "listVoices" -> {
                val engine = call.argument<String>("engine")?.takeIf { it.isNotBlank() }
                ensureEngine(engine) { instance, error ->
                    if (instance == null) {
                        result.error("TTS_INIT", error ?: "系统语音引擎初始化失败", null)
                        return@ensureEngine
                    }
                    try {
                        val voices = instance.voices.orEmpty()
                            .filter { v ->
                                val tag = v.locale?.toLanguageTag()?.lowercase(Locale.ROOT) ?: ""
                                tag.startsWith("zh") || tag.startsWith("cmn") || tag.startsWith("yue")
                            }
                            .ifEmpty { instance.voices.orEmpty().take(24) }
                            .map { v ->
                                mapOf(
                                    "id" to v.name,
                                    "name" to formatVoiceLabel(v.name, v.locale),
                                    "locale" to (v.locale?.toLanguageTag() ?: ""),
                                    "networkRequired" to v.isNetworkConnectionRequired,
                                )
                            }
                        result.success(voices)
                    } catch (e: Throwable) {
                        result.success(emptyList<Map<String, Any>>())
                    }
                }
            }
            "setEngine" -> {
                val engine = call.argument<String>("engine")?.takeIf { it.isNotBlank() }
                selectedVoiceName = null
                ensureEngine(engine, forceReinit = true) { instance, error ->
                    if (instance == null) {
                        result.error("TTS_INIT", error ?: "切换语音引擎失败", null)
                    } else {
                        result.success(currentEngine ?: instance.defaultEngine ?: "")
                    }
                }
            }
            "setVoice" -> {
                selectedVoiceName = call.argument<String>("voice")?.takeIf { it.isNotBlank() }
                val instance = tts
                if (instance != null && ready && selectedVoiceName != null) {
                    applyPreferredVoiceOrLocale(instance)
                }
                result.success(true)
            }
            "speak" -> {
                val text = call.argument<String>("text")?.trim().orEmpty()
                val utteranceId = call.argument<String>("utteranceId")?.takeIf { it.isNotBlank() }
                    ?: "utt_${System.currentTimeMillis()}"
                val rate = (call.argument<Number>("rate")?.toFloat() ?: 1.0f).coerceIn(0.5f, 2.5f)
                val pitch = (call.argument<Number>("pitch")?.toFloat() ?: 1.0f).coerceIn(0.6f, 1.6f)
                val engine = call.argument<String>("engine")?.takeIf { it.isNotBlank() }
                val voice = call.argument<String>("voice")?.takeIf { it.isNotBlank() }
                if (voice != null) selectedVoiceName = voice

                if (text.isEmpty()) {
                    result.success(false)
                    return
                }

                ensureEngine(engine) { instance, error ->
                    if (instance == null) {
                        result.error("TTS_INIT", error ?: "系统未安装可用的语音朗读引擎", null)
                        return@ensureEngine
                    }
                    try {
                        applyPreferredVoiceOrLocale(instance)
                        instance.setSpeechRate(rate)
                        instance.setPitch(pitch)
                        val params = Bundle().apply {
                            putInt(TextToSpeech.Engine.KEY_PARAM_STREAM, AudioManager.STREAM_MUSIC)
                            putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, 1.0f)
                        }
                        val status = instance.speak(
                            text,
                            TextToSpeech.QUEUE_FLUSH,
                            params,
                            utteranceId,
                        )
                        if (status == TextToSpeech.SUCCESS) {
                            result.success(true)
                        } else {
                            result.error("TTS_SPEAK", "系统语音引擎拒绝朗读请求（请检查是否已安装中文语音包）", null)
                        }
                    } catch (e: Throwable) {
                        result.error("TTS_SPEAK", e.message ?: "朗读启动失败", null)
                    }
                }
            }
            "stop" -> {
                try {
                    tts?.stop()
                } catch (_: Throwable) {
                }
                result.success(true)
            }
            "openSettings" -> {
                try {
                    val intent = Intent("com.android.settings.TTS_SETTINGS")
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    context.startActivity(intent)
                    result.success(true)
                } catch (_: Throwable) {
                    result.success(false)
                }
            }
            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    private fun queryInstalledEngines(): List<Map<String, String>> {
        return try {
            val pm = context.packageManager
            val services = pm.queryIntentServices(
                Intent(TextToSpeech.Engine.INTENT_ACTION_TTS_SERVICE),
                0,
            )
            services.mapNotNull { info ->
                val pkg = info.serviceInfo?.packageName ?: return@mapNotNull null
                val label = runCatching { info.loadLabel(pm).toString() }.getOrDefault(pkg)
                mapOf("id" to pkg, "name" to label)
            }.distinctBy { it["id"] }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun ensureEngine(
        requestedEngine: String?,
        forceReinit: Boolean = false,
        callback: (TextToSpeech?, String?) -> Unit,
    ) {
        if (disposed) {
            callback(null, "语音引擎已释放")
            return
        }

        val target = requestedEngine ?: currentEngine
        if (!forceReinit && ready && tts != null && (requestedEngine == null || requestedEngine == currentEngine)) {
            callback(tts, null)
            return
        }

        initWaiters.add(callback)
        if (initializing && !forceReinit) return

        shutdownInternal()
        initializing = true
        ready = false
        currentEngine = target
        val epoch = ++initEpoch

        val timeout = Runnable {
            if (initializing && epoch == initEpoch) {
                shutdownInternal()
                completeWaiters(null, "系统语音引擎初始化超时，请在手机「设置 → 文字转语音」检查语音引擎")
            }
        }
        initTimeoutRunnable = timeout
        mainHandler.postDelayed(timeout, 10_000L)

        val listener = TextToSpeech.OnInitListener { status ->
            mainHandler.post {
                if (disposed || epoch != initEpoch) return@post
                initTimeoutRunnable?.let(mainHandler::removeCallbacks)
                initTimeoutRunnable = null
                initializing = false

                val instance = tts
                if (status == TextToSpeech.SUCCESS && instance != null) {
                    configureInstance(instance)
                    ready = true
                    currentEngine = target ?: runCatching { instance.defaultEngine }.getOrNull()
                    completeWaiters(instance, null)
                } else {
                    // If a specific engine failed, fall back to the first available installed engine once.
                    val installed = queryInstalledEngines()
                    val fallback = installed.firstOrNull { it["id"] != target }?.get("id")
                    if (fallback != null && target != null) {
                        initializing = true
                        currentEngine = fallback
                        val nextEpoch = ++initEpoch
                        tts = TextToSpeech(context, { fbStatus ->
                            mainHandler.post {
                                if (disposed || nextEpoch != initEpoch) return@post
                                initializing = false
                                val fb = tts
                                if (fbStatus == TextToSpeech.SUCCESS && fb != null) {
                                    configureInstance(fb)
                                    ready = true
                                    completeWaiters(fb, null)
                                } else {
                                    shutdownInternal()
                                    completeWaiters(
                                        null,
                                        "系统未就绪可用的文字转语音引擎，请前往手机设置安装中文语音包（或 MultiTTS）",
                                    )
                                }
                            }
                        }, fallback)
                    } else {
                        shutdownInternal()
                        completeWaiters(
                            null,
                            "系统未就绪可用的文字转语音引擎，请前往手机设置安装中文语音包（或 MultiTTS）",
                        )
                    }
                }
            }
        }

        tts = try {
            if (target != null) {
                TextToSpeech(context, listener, target)
            } else {
                TextToSpeech(context, listener)
            }
        } catch (e: Throwable) {
            initializing = false
            initTimeoutRunnable?.let(mainHandler::removeCallbacks)
            initTimeoutRunnable = null
            completeWaiters(null, "无法启动系统语音引擎：${e.message ?: "未知错误"}")
            null
        }
    }

    private fun configureInstance(instance: TextToSpeech) {
        try {
            instance.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
        } catch (_: Throwable) {
        }

        applyPreferredVoiceOrLocale(instance)

        instance.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {
                mainHandler.post {
                    if (!disposed) {
                        channel.invokeMethod("onUtteranceStart", utteranceId ?: "")
                    }
                }
            }

            override fun onDone(utteranceId: String?) {
                mainHandler.post {
                    if (!disposed) {
                        channel.invokeMethod("onUtteranceDone", utteranceId ?: "")
                    }
                }
            }

            @Deprecated("Legacy TTS callback")
            override fun onError(utteranceId: String?) {
                mainHandler.post {
                    if (!disposed) {
                        channel.invokeMethod(
                            "onUtteranceError",
                            mapOf("utteranceId" to (utteranceId ?: ""), "code" to -1),
                        )
                    }
                }
            }

            override fun onError(utteranceId: String?, errorCode: Int) {
                mainHandler.post {
                    if (!disposed) {
                        channel.invokeMethod(
                            "onUtteranceError",
                            mapOf("utteranceId" to (utteranceId ?: ""), "code" to errorCode),
                        )
                    }
                }
            }
        })
    }

    private fun applyPreferredVoiceOrLocale(instance: TextToSpeech) {
        val wanted = selectedVoiceName
        if (!wanted.isNullOrBlank()) {
            val match = runCatching {
                instance.voices.orEmpty().firstOrNull { it.name == wanted }
            }.getOrNull()
            if (match != null && runCatching { instance.setVoice(match) }.getOrDefault(-1) == TextToSpeech.SUCCESS) {
                return
            }
        }
        val candidates = listOf(
            Locale.SIMPLIFIED_CHINESE,
            Locale.CHINA,
            Locale.CHINESE,
            Locale.TRADITIONAL_CHINESE,
            Locale.getDefault(),
        )
        for (locale in candidates) {
            val res = runCatching { instance.setLanguage(locale) }.getOrDefault(TextToSpeech.LANG_NOT_SUPPORTED)
            if (res != TextToSpeech.LANG_MISSING_DATA && res != TextToSpeech.LANG_NOT_SUPPORTED) {
                return
            }
        }
    }

    private fun formatVoiceLabel(name: String, locale: Locale?): String {
        val tag = locale?.toLanguageTag() ?: ""
        val clean = name
            .replace("cmn-cn-x-", "中文 ")
            .replace("zh-cn-x-", "中文 ")
            .replace("-local", "（离线）")
            .replace("-network", "（在线）")
        return if (tag.isNotEmpty() && !clean.contains(tag, ignoreCase = true)) {
            "$clean · $tag"
        } else {
            clean
        }
    }

    private fun completeWaiters(instance: TextToSpeech?, error: String?) {
        val copy = initWaiters.toList()
        initWaiters.clear()
        copy.forEach { it(instance, error) }
    }

    private fun shutdownInternal() {
        ready = false
        try {
            tts?.stop()
            tts?.shutdown()
        } catch (_: Throwable) {
        }
        tts = null
    }

    fun dispose() {
        disposed = true
        initEpoch++
        initTimeoutRunnable?.let(mainHandler::removeCallbacks)
        initTimeoutRunnable = null
        completeWaiters(null, "语音引擎已关闭")
        shutdownInternal()
        channel.setMethodCallHandler(null)
    }
}
