import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

@JS('__omniAttachVideo')
external void _omniAttachVideo(
  web.HTMLVideoElement video,
  String srcUrl,
  String format,
);

@JS('__omniDetachVideo')
external void _omniDetachVideo(web.HTMLVideoElement video);

/// Native HTML5 `<video>` + `hls.js` player surface for Flutter Web preview.
/// Enables seamless playback of proxied HLS (`.m3u8`) and MP4 streams in Chrome.
class WebVideoSurface extends StatefulWidget {
  const WebVideoSurface({
    super.key,
    required this.url,
    required this.format,
    required this.playbackRate,
    required this.playing,
    this.skipTrigger = 0,
    this.skipSeconds = 85,
  });

  final String url;
  final String format;
  final double playbackRate;
  final bool playing;
  final int skipTrigger;
  final double skipSeconds;

  @override
  State<WebVideoSurface> createState() => _WebVideoSurfaceState();
}

class _WebVideoSurfaceState extends State<WebVideoSurface> {
  static int _nextViewId = 0;
  late final String _viewType;
  late final web.HTMLVideoElement _video;

  @override
  void initState() {
    super.initState();
    _viewType = 'omni-web-video-${_nextViewId++}';
    _video = web.HTMLVideoElement()
      ..controls = true
      ..autoplay = true
      ..playsInline = true
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.backgroundColor = '#000000'
      ..style.objectFit = 'contain';

    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int _) => _video,
    );

    _attachSource();
  }

  void _attachSource() {
    _video.playbackRate = widget.playbackRate;
    _omniAttachVideo(_video, widget.url, widget.format);
  }

  @override
  void didUpdateWidget(WebVideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.format != widget.format) {
      _attachSource();
    }
    if (oldWidget.playbackRate != widget.playbackRate) {
      _video.playbackRate = widget.playbackRate;
    }
    if (oldWidget.playing != widget.playing) {
      if (widget.playing) {
        _video.play();
      } else {
        _video.pause();
      }
    }
    if (oldWidget.skipTrigger != widget.skipTrigger) {
      _video.currentTime = _video.currentTime + widget.skipSeconds;
    }
  }

  @override
  void dispose() {
    _omniDetachVideo(_video);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView(viewType: _viewType);
  }
}
