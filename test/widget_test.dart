import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omni_archive/core/models/media_mode.dart';
import 'package:omni_archive/core/state/app_controller.dart';
import 'package:omni_archive/features/reader/novel_reader_page.dart';
import 'package:omni_archive/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _setPhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'top-left 4-mode switcher morphs between 3D Bookshelf (Novel/Manga) and 3D Optical Disc Rack (Video/Anime)',
    (tester) async {
      _setPhoneViewport(tester);
      final controller = AppController();
      await controller.initialize();

      await tester.pumpWidget(OmniArchiveApp(controller: controller));
      await tester.pumpAndSettle();

      // Default mode: Novel -> 3D Bookshelf + GlassDock says '书架'
      // Top-left masthead shows ONLY 小说 / 漫画 / 影视 / 动漫 with zero extra badges/subtitles.
      expect(controller.mode, MediaMode.novel);
      expect(find.text('小说'), findsOneWidget);
      expect(find.text('漫画'), findsOneWidget);
      expect(find.text('影视'), findsOneWidget);
      expect(find.text('动漫'), findsOneWidget);
      expect(find.text('轻读文库'), findsNothing);
      expect(find.text('BOOK'), findsNothing);
      expect(find.text('DISC'), findsNothing);
      expect(
        find.byKey(const ValueKey('archive-book-carousel-3d')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('archive-disc-carousel-3d')),
        findsNothing,
      );
      expect(find.text('书架'), findsOneWidget);

      // Direct 1-tap switch to Video (影视) right from the top-left bar
      await tester.tap(find.byKey(const ValueKey('mode-option-video')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(controller.mode, MediaMode.video);
      expect(find.text('影像碟库'), findsNothing);
      expect(
        find.byKey(const ValueKey('archive-disc-carousel-3d')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('archive-book-carousel-3d')),
        findsNothing,
      );
      expect(find.text('碟架'), findsOneWidget);

      // Direct 1-tap switch to Anime (动漫) -> still 3D Optical Disc Rack
      await tester.tap(find.byKey(const ValueKey('mode-option-anime')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(controller.mode, MediaMode.anime);
      expect(find.text('番剧映室'), findsNothing);
      expect(
        find.byKey(const ValueKey('archive-disc-carousel-3d')),
        findsOneWidget,
      );

      // Direct 1-tap switch to Manga (漫画) -> back to 3D Bookshelf
      await tester.tap(find.byKey(const ValueKey('mode-option-manga')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(controller.mode, MediaMode.manga);
      expect(find.text('漫画绘卷'), findsNothing);
      expect(
        find.byKey(const ValueKey('archive-book-carousel-3d')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Source Hub loads 4-protocol template, configures Wenku8, and resets OSS clean',
    (tester) async {
      _setPhoneViewport(tester);
      final controller = AppController();
      await controller.initialize();

      await tester.pumpWidget(OmniArchiveApp(controller: controller));
      await tester.pumpAndSettle();

      // Open Source Hub via GlassDock tab 2 ('源库')
      await tester.tap(find.byKey(const ValueKey('glass-dock-tab-2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('数据源与插件中心'), findsOneWidget);
      expect(controller.sourceRepository.allSources, isEmpty);

      // Configure Wenku8 source
      await tester.tap(find.byKey(const ValueKey('btn-config-wenku8')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('wenku8-url-input')),
        'https://relay.example.invalid/wenku8',
      );
      await tester.tap(find.byKey(const ValueKey('wenku8-save-btn')));
      await tester.pumpAndSettle();

      expect(controller.sourceRepository.allSources, hasLength(1));
      expect(find.text('WENKU8'), findsOneWidget);

      // Load offline 4-protocol template
      await tester.tap(find.byKey(const ValueKey('btn-load-template')));
      await tester.pumpAndSettle();
      expect(
        controller.sourceRepository.allSources.length,
        greaterThanOrEqualTo(4),
      );

      // Reset back to Open-Source Clean state
      await tester.tap(find.byKey(const ValueKey('btn-reset-oss')));
      await tester.pumpAndSettle();
      expect(controller.sourceRepository.allSources, isEmpty);
    },
  );

  testWidgets(
    'Opening a novel leads to dossier detail and archival novel reader',
    (tester) async {
      _setPhoneViewport(tester);
      final controller = AppController();
      await controller.initialize();

      await tester.pumpWidget(OmniArchiveApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('archive-book-open-bar')));
      await tester.pumpAndSettle();

      expect(find.text('简介'), findsOneWidget);
      expect(find.text('目录'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('detail-primary-action')));
      await tester.pumpAndSettle();

      expect(find.text('第一章 奶白灯光下的旧档案室'), findsOneWidget);
    },
  );

  testWidgets(
    'Opening an anime optical disc goes directly to single-page player with source switcher & episode grid',
    (tester) async {
      _setPhoneViewport(tester);
      final controller = AppController();
      await controller.initialize();
      await controller.setMode(MediaMode.anime);

      await tester.pumpWidget(OmniArchiveApp(controller: controller));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byKey(const ValueKey('archive-disc-open-bar')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Single-page watch experience (大师兄影视 style): directly in player with
      // playback controls, cross-source switcher, synopsis toggle, speed & fullscreen,
      // and zero danmaku UI!
      expect(find.text('跳过片头 +85s'), findsOneWidget);
      expect(find.text('切换播放源'), findsOneWidget);
      expect(find.text('简介'), findsOneWidget);
      expect(find.byKey(const ValueKey('player-progress-slider')), findsOneWidget);
      expect(find.byKey(const ValueKey('player-fullscreen-toggle')), findsOneWidget);
      expect(find.byKey(const ValueKey('player-speed-btn')), findsOneWidget);
      expect(find.text('弹幕设置与发送'), findsNothing);

      // Open playback speed sheet and select 1.5x
      await tester.tap(find.byKey(const ValueKey('player-speed-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.text('1.5x'), findsOneWidget);
      await tester.tap(find.text('1.5x'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.text('倍速 1.5x'), findsAtLeastNWidgets(1));
    },
  );

  testWidgets(
    'Novel reader uses Wenku8 floating GlassDock and switches cleanly to horizontal paged mode',
    (tester) async {
      _setPhoneViewport(tester);
      final controller = AppController();
      await controller.initialize();

      await tester.pumpWidget(OmniArchiveApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('archive-book-open-bar')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('detail-primary-action')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('reader-liquid-dock')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('reader-settings-entry')));
      await tester.pumpAndSettle();

      // Verify Wenku8 4-tab floating liquid-glass settings dialog
      expect(find.text('阅读设置'), findsOneWidget);
      expect(find.text('排版'), findsOneWidget);
      expect(find.text('操作'), findsOneWidget);
      expect(find.text('书签'), findsOneWidget);
      expect(find.text('听书'), findsOneWidget);
      expect(find.text('段落间距'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('reader-mode-paged')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('操作'));
      await tester.pumpAndSettle();
      expect(find.text('专注阅读 · 隐藏控件'), findsOneWidget);

      await tester.tap(find.text('书签'));
      await tester.pumpAndSettle();
      expect(find.text('将当前位置存成书签'), findsOneWidget);

      await tester.tap(find.text('听书'));
      await tester.pumpAndSettle();
      expect(find.text('朗读语速'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tts-play-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('暂停听书'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '360dp narrow Android viewport with 1.15x font scale has zero overflow across all tabs & modes',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 1.15;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final controller = AppController();
      await controller.initialize();

      await tester.pumpWidget(OmniArchiveApp(controller: controller));
      await tester.pumpAndSettle();

      // Cycle all 4 top-left modes on narrow 360dp viewport
      for (final mode in MediaMode.values) {
        await tester.tap(find.byKey(ValueKey('mode-option-${mode.name}')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(tester.takeException(), isNull);
      }

      // Cycle all 4 bottom dock tabs (发现 / 书架 / 源库 / 设置)
      for (var tab = 0; tab < 4; tab++) {
        await tester.tap(find.byKey(ValueKey('glass-dock-tab-$tab')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(tester.takeException(), isNull);
      }

      // Verify Source Hub top redundant explanation box was removed
      await tester.tap(find.byKey(const ValueKey('glass-dock-tab-2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.text('SUPPORTED FORMATS / 全生态导入格式'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Shelf starts empty across all 4 modes and persists collected items across restarts',
    (tester) async {
      _setPhoneViewport(tester);
      final controller = AppController();
      await controller.initialize();

      for (final mode in MediaMode.values) {
        expect(controller.shelfItemsForMode(mode), isEmpty);
      }

      await tester.pumpWidget(OmniArchiveApp(controller: controller));
      await tester.pumpAndSettle();

      // Switch to Shelf tab (tab 1) and verify empty state
      await tester.tap(find.byKey(const ValueKey('glass-dock-tab-1')));
      await tester.pumpAndSettle();
      expect(find.text('个人书架还是空的'), findsOneWidget);

      // Collect a novel and verify it persists to a fresh controller instance
      controller.toggleInShelf('sample_nv_1');
      await tester.pumpAndSettle();
      expect(controller.shelfItemsForMode(MediaMode.novel), hasLength(1));

      final controller2 = AppController();
      await controller2.initialize();
      expect(controller2.shelfItemsForMode(MediaMode.novel), hasLength(1));
      expect(controller2.shelfItemsForMode(MediaMode.novel).first.id, 'sample_nv_1');
    },
  );

  testWidgets(
    'NovelReaderPage edge & text taps immediately toggle chrome with zero SelectableText swallowing',
    (tester) async {
      _setPhoneViewport(tester);
      final controller = AppController();
      await controller.initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: NovelReaderPage(
            controller: controller,
            itemId: 'sample_nv_1',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Chrome starts visible (ReaderChromeLayer Offstage is false)
      Offstage headerOffstage() => tester.widget<Offstage>(
        find.descendant(
          of: find.byKey(const ValueKey('reader-chrome-header')),
          matching: find.byType(Offstage),
        ),
      );

      expect(headerOffstage().offstage, isFalse);

      // Tap LEFT edge (x = 12, y = 420) -> hides chrome immediately
      await tester.tapAt(const Offset(12, 420));
      await tester.pumpAndSettle();
      expect(headerOffstage().offstage, isTrue);

      // Tap RIGHT edge (x = 400, y = 420 on 412dp screen) -> reveals chrome immediately
      await tester.tapAt(const Offset(400, 420));
      await tester.pumpAndSettle();
      expect(headerOffstage().offstage, isFalse);

      // Tap CENTER directly over paragraph text -> hides chrome immediately
      await tester.tapAt(const Offset(206, 320));
      await tester.pumpAndSettle();
      expect(headerOffstage().offstage, isTrue);

      // Tap CENTER directly over paragraph text again -> reveals chrome immediately
      await tester.tapAt(const Offset(206, 320));
      await tester.pumpAndSettle();
      expect(headerOffstage().offstage, isFalse);
    },
  );
}
