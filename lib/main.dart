import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/sources/system_proxy_installer.dart';
import 'core/state/app_controller.dart';
import 'core/theme/archive_motion.dart';
import 'core/theme/archive_theme.dart';
import 'features/shell/home_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  await installAndroidSystemProxy();
  runApp(const OmniArchiveApp());
}

class OmniArchiveApp extends StatefulWidget {
  const OmniArchiveApp({super.key, this.controller});

  final AppController? controller;

  @override
  State<OmniArchiveApp> createState() => _OmniArchiveAppState();
}

class _OmniArchiveAppState extends State<OmniArchiveApp> {
  late final AppController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? AppController();
    unawaited(_controller.initialize());
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => MaterialApp(
        title: '书影馆 · Kura',
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'CN'),
        scrollBehavior: const NovelScrollBehavior(),
        themeMode: _controller.themeMode,
        theme: ArchiveTheme.light(),
        darkTheme: ArchiveTheme.dark(),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [
          Locale('zh', 'CN'),
          Locale('zh', 'TW'),
          Locale('en'),
        ],
        builder: (context, child) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
              statusBarBrightness: dark ? Brightness.dark : Brightness.light,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarDividerColor: Colors.transparent,
              systemNavigationBarIconBrightness:
                  dark ? Brightness.light : Brightness.dark,
            ),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: HomeShell(controller: _controller),
      ),
    );
  }
}
