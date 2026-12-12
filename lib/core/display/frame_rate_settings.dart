import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../widgets/liquid_glass_ui.dart';
import '../theme/archive_design.dart';

/// Display refresh rate snapshot returned by native `HighRefreshRateController`.
class DisplayRateInfo {
  const DisplayRateInfo(this.target, this.current, this.rates);

  factory DisplayRateInfo.fromMap(Map<dynamic, dynamic> value) =>
      DisplayRateInfo(
        (value['target'] as num).toDouble(),
        (value['current'] as num).toDouble(),
        (value['rates'] as List).cast<num>().map((n) => n.toDouble()).toList(),
      );

  /// `0` = auto high refresh rate, `-1` = system default, `>0` = explicit Hz.
  final double target;
  final double current;
  final List<double> rates;
}

/// Manages Android display refresh rate selection (aligned with Wenku8_Flutter's
/// `FrameRateSettings`, using `dev.omniarchive/frame_rate`).
class FrameRateSettings extends ChangeNotifier {
  FrameRateSettings({
    this.channel = const MethodChannel('dev.omniarchive/frame_rate'),
  }) {
    if (isSupported) {
      channel.setMethodCallHandler((call) async {
        if (call.method == 'changed') {
          if (busy) {
            _pending = true;
          } else if (hasListeners) {
            await load();
          }
        }
      });
    }
  }

  static final shared = FrameRateSettings();

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final MethodChannel channel;
  DisplayRateInfo? info;
  bool busy = false;
  bool _disposed = false;
  bool _pending = false;
  String? error;

  Future<void> load() => _request('info');
  Future<void> select(double target) => _request('set', {'target': target});

  Future<void> _request(String method, [Map<String, Object>? arguments]) async {
    if (!isSupported || busy || _disposed) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final value = await channel.invokeMapMethod<dynamic, dynamic>(
        method,
        arguments,
      );
      if (!_disposed && value != null) {
        info = DisplayRateInfo.fromMap(value);
      }
    } catch (failure) {
      if (!_disposed) {
        error = failure is PlatformException
            ? (failure.message ?? '刷新率读取失败，请重试')
            : '刷新率读取失败，请重试';
      }
    } finally {
      busy = false;
      if (!_disposed) {
        notifyListeners();
        if (_pending) {
          _pending = false;
          unawaited(load());
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (isSupported) {
      channel.setMethodCallHandler(null);
    }
    super.dispose();
  }
}

String displayRateLabel(double rate) =>
    '${(rate - rate.round()).abs() < 0.15 ? rate.round() : rate.toStringAsFixed(1)} Hz';

/// Wenku8_Flutter-aligned refresh rate picker card for SettingsPage.
class FrameRateOptions extends StatefulWidget {
  const FrameRateOptions({super.key, this.settings});

  final FrameRateSettings? settings;

  @override
  State<FrameRateOptions> createState() => _FrameRateOptionsState();
}

class _FrameRateOptionsState extends State<FrameRateOptions>
    with WidgetsBindingObserver {
  late final FrameRateSettings _settings =
      widget.settings ?? FrameRateSettings.shared;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (FrameRateSettings.isSupported) {
      unawaited(_settings.load());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && FrameRateSettings.isSupported) {
      unawaited(_settings.load());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!FrameRateSettings.isSupported) {
      return ArchivePanel(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Icon(CupertinoIcons.speedometer, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '屏幕刷新率',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '桌面与浏览器端自动跟随系统显示刷新率；在 Android 手机端可手动锁定 60/90/120Hz 或开启自动高刷。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return AnimatedBuilder(
      animation: _settings,
      builder: (context, _) {
        final info = _settings.info;
        final scheme = Theme.of(context).colorScheme;
        return ArchivePanel(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(CupertinoIcons.speedometer, size: 20),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      '帧率偏好',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (info != null)
                    ArchiveCode('当前 ${displayRateLabel(info.current)}'),
                ],
              ),
              const SizedBox(height: 12),
              if (info != null) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    LiquidGlassPill(
                      key: const ValueKey('frame-rate-auto'),
                      label: '自动高刷',
                      selected: info.target == 0,
                      onTap: () {
                        if (!_settings.busy) unawaited(_settings.select(0));
                      },
                    ),
                    LiquidGlassPill(
                      key: const ValueKey('frame-rate-system'),
                      label: '系统调度',
                      selected: info.target == -1,
                      onTap: () {
                        if (!_settings.busy) unawaited(_settings.select(-1));
                      },
                    ),
                    for (final rate in info.rates)
                      LiquidGlassPill(
                        key: ValueKey('frame-rate-${rate.round()}'),
                        label: displayRateLabel(rate),
                        selected: (info.target - rate).abs() < 0.4,
                        onTap: () {
                          if (!_settings.busy) {
                            unawaited(_settings.select(rate));
                          }
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '屏幕模式 ${displayRateLabel(info.current)} · 高帧率适合滚动与翻页，较低帧率更省电。省电模式与温控可能限制系统实际刷新率。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.55,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ] else if (_settings.busy) ...[
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: WenkuShimmerBar(width: 180, height: 14, radius: 6),
                ),
              ] else ...[
                Text(
                  '高帧率适合滚动与翻页，默认启用自动高刷。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (_settings.error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _settings.error!,
                  style: TextStyle(fontSize: 12, color: scheme.error),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: LiquidGlassPill(
                    label: '重新读取',
                    selected: false,
                    onTap: () {
                      if (!_settings.busy) unawaited(_settings.load());
                    },
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
