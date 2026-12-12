package dev.omniarchive.omni_archive

import android.app.Activity
import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Display
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Exposes `dev.omniarchive/frame_rate` to Flutter for reading supported display
 * refresh rates and persisting user selection (HighRefreshRateController votes).
 */
internal class FrameRateChannelHandler(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, DisplayManager.DisplayListener {

    companion object {
        const val CHANNEL = "dev.omniarchive/frame_rate"
    }

    private val context: Context = activity.applicationContext
    private val channel = MethodChannel(messenger, CHANNEL)
    private val manager = context.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private var disposed = false

    init {
        channel.setMethodCallHandler(this)
        manager.registerDisplayListener(this, mainHandler)
    }

    @Suppress("DEPRECATION")
    private fun display(): Display =
        if (Build.VERSION.SDK_INT >= 30) {
            activity.display ?: activity.windowManager.defaultDisplay
        } else {
            activity.windowManager.defaultDisplay
        }

    private fun mode(value: Display.Mode) = RefreshRatePolicy.Mode(
        value.modeId,
        value.physicalWidth,
        value.physicalHeight,
        value.refreshRate,
    )

    private fun info(): Map<String, Any> {
        val d = display()
        val prefs = context.getSharedPreferences(
            HighRefreshRateController.PREFS_NAME,
            Context.MODE_PRIVATE,
        )
        return mapOf(
            "target" to prefs.getFloat(HighRefreshRateController.KEY_TARGET, 0f).toDouble(),
            "current" to d.mode.refreshRate.toDouble(),
            "rates" to RefreshRatePolicy.rates(
                mode(d.mode),
                d.supportedModes.map(::mode),
            ).map { it.toDouble() },
        )
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "info" -> result.success(info())
                "set" -> {
                    val rate = call.argument<Number>("target")?.toFloat()
                        ?: error("请选择刷新率")
                    val d = display()
                    val supported = RefreshRatePolicy.rates(
                        mode(d.mode),
                        d.supportedModes.map(::mode),
                    )
                    require(
                        rate == 0f ||
                            rate == -1f ||
                            (rate.isFinite() && supported.any { kotlin.math.abs(it - rate) < 0.5f }),
                    ) { "当前屏幕不支持此刷新率，请重新选择" }
                    val ok = context.getSharedPreferences(
                        HighRefreshRateController.PREFS_NAME,
                        Context.MODE_PRIVATE,
                    ).edit().putFloat(HighRefreshRateController.KEY_TARGET, rate).commit()
                    check(ok) { "刷新率设置未保存，请重试" }
                    result.success(info())
                }
                else -> result.notImplemented()
            }
        } catch (error: Throwable) {
            result.error("frame_rate", error.message ?: "刷新率读取失败", null)
        }
    }

    override fun onDisplayAdded(displayId: Int) {
        if (!disposed) channel.invokeMethod("changed", null)
    }

    override fun onDisplayRemoved(displayId: Int) {
        if (!disposed) channel.invokeMethod("changed", null)
    }

    override fun onDisplayChanged(displayId: Int) {
        if (!disposed && runCatching { display().displayId }.getOrNull() == displayId) {
            channel.invokeMethod("changed", null)
        }
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        manager.unregisterDisplayListener(this)
        channel.setMethodCallHandler(null)
    }
}
