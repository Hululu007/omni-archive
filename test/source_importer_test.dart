import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:omni_archive/core/models/archive_item.dart';
import 'package:omni_archive/core/models/media_mode.dart';
import 'package:omni_archive/core/models/source_models.dart';
import 'package:omni_archive/core/sources/legado_adapter.dart';
import 'package:omni_archive/core/sources/media_runtime_client.dart';
import 'package:omni_archive/core/sources/source_importer.dart';
import 'package:omni_archive/core/sources/source_repository.dart';
import 'package:omni_archive/core/sources/wenku8_adapter.dart';
import 'package:omni_archive/core/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Wenku8SourceAdapter XML parsing', () {
    test('parses volume and chapter XML structure faithfully', () {
      const xml = '''
<package>
  <volume vid="101">第一卷 序章
    <chapter cid="1001">第一章 雾港</chapter>
    <chapter cid="1002">第二章 码头</chapter>
  </volume>
</package>
''';
      final chapters = Wenku8SourceAdapter.parseChaptersXml(xml);
      expect(chapters, hasLength(2));
      expect(chapters.first.id, '1001');
      expect(chapters.first.title, '第一章 雾港');
      expect(chapters.first.volumeTitle, '第一卷 序章');
    });

    test('parses Wenku8 search result XML and normalizes illustration tags', () {
      const searchXml = '''
<result>
  <item aid="2468">
    <data name="Title" value="月光航线" />
    <data name="Author" value="林见舟" />
    <data name="BookStatus" value="已完结" />
    <data name="Tags" value="轻小说 奇幻" />
  </item>
</result>
''';
      const src = SourceDefinition(
        id: 'wenku8_test',
        name: '轻小说文库',
        protocol: SourceProtocol.wenku8,
        mediaModes: [MediaMode.novel],
        config: {'imageBaseUrl': 'https://img.example.invalid/image'},
      );
      final items = Wenku8SourceAdapter.parseSearchXml(searchXml, source: src);
      expect(items, hasLength(1));
      expect(items.first.title, '月光航线');
      expect(items.first.isComplete, isTrue);
      expect(
        items.first.coverUrl,
        'https://img.example.invalid/image/2/2468/2468s.jpg',
      );

      final body = Wenku8SourceAdapter.normalizeBody(
        '第一段。\n<!--image-->https://img.example.invalid/1.jpg<!--image-->\n第二段。',
      );
      expect(
        Wenku8SourceAdapter.extractIllustrationUrls(body),
        ['https://img.example.invalid/1.jpg'],
      );
    });
  });

  group('SourceImporter auto-detection across all 4 ecosystems', () {
    final importer = SourceImporter();

    test('imports Legado bookSources array and evaluates JSONPath + HTML rules', () {
      const legadoJson = '''
[
  {
    "bookSourceName": "测试小说源",
    "bookSourceUrl": "https://novel.example.invalid",
    "bookSourceGroup": "轻小说",
    "bookSourceType": 0
  },
  {
    "bookSourceName": "测试漫画图源",
    "bookSourceUrl": "https://comic.example.invalid",
    "bookSourceType": 2
  }
]
''';
      final result = importer.parsePayload(legadoJson);
      expect(result.sources, hasLength(2));
      expect(result.sources[0].protocol, SourceProtocol.legado);
      expect(result.sources[0].mediaModes, [MediaMode.novel]);
      expect(result.sources[1].mediaModes, [MediaMode.manga]);

      final sampleJson = {
        'data': {
          'items': [
            {'title': '星尘邮局'},
          ],
        },
      };
      expect(
        LegadoSourceAdapter.evalJsonPath(sampleJson, r'$.data.items[0].title'),
        '星尘邮局',
      );

      final doc = html_parser.parse(
        '<div class="item"><a href="/book/1">  月光航线（精校） </a></div>',
      );
      expect(
        LegadoSourceAdapter.evalHtmlRule(doc.body!, '.item a@text##（精校）##'),
        '月光航线',
      );
      expect(
        LegadoSourceAdapter.evalHtmlRule(doc.body!, '.item a@href'),
        '/book/1',
      );
    });

    test('imports Venera single-file ComicSource JS', () {
      const veneraJs = '''
class DemoComic extends ComicSource {
  name = "Demo Manga";
  key = "demo_manga";
  version = "1.2.0";
  minAppVersion = "1.16.0";
  search = { load: async () => ({ comics: [], maxPage: 1 }) };
  comic = { loadInfo: async () => ({}), loadEp: async () => ({ images: [] }) };
}
''';
      final result = importer.parsePayload(veneraJs);
      expect(result.sources, hasLength(1));
      expect(result.sources.first.protocol, SourceProtocol.veneraJs);
      expect(result.sources.first.mediaModes, [MediaMode.manga]);
      expect(result.sources.first.name, 'Demo Manga');
      expect(result.sources.first.version, '1.2.0');
    });

    test('imports Venera index.json with fileName entries', () {
      const veneraIndex = '''
[
  {
    "name": "CopyManga",
    "fileName": "copy_manga.js",
    "key": "copy_manga",
    "version": "1.0.8",
    "description": "拷贝漫画"
  }
]
''';
      final result = importer.parsePayload(
        veneraIndex,
        originUrl: 'https://raw.example.invalid/venera-configs/main/index.json',
      );
      expect(result.sources, hasLength(1));
      expect(result.sources.first.protocol, SourceProtocol.veneraJs);
      expect(result.sources.first.mediaModes, [MediaMode.manga]);
      expect(
        result.sources.first.config['remoteScriptUrl'],
        'https://raw.example.invalid/venera-configs/main/copy_manga.js',
      );
      expect(result.subscription, isNotNull);
    });

    test('imports HGhub HPP 1.0 manifest with relative plugin URLs & anime/video split', () {
      const manifestJson = '''
{
  "name": "HGhub 影视源",
  "plugins": [
    {
      "id": "anfuns",
      "name": "anfuns",
      "version": "1.0.1",
      "url": "plugins/anfuns.js",
      "description": "anfuns 动漫源：新旧番剧、蓝光无修"
    },
    {
      "id": "4kav",
      "name": "4k-av",
      "version": "1.0.1",
      "url": "plugins/4kav.js",
      "description": "4K 影视源：电影与剧集"
    },
    {
      "id": "mature_demo",
      "name": "adult-demo",
      "version": "1.0.0",
      "url": "plugins/mature_demo.js",
      "description": "成人影视",
      "mature": true
    }
  ]
}
''';
      final result = importer.parsePayload(
        manifestJson,
        originUrl: 'https://cdn.example.invalid/hghub-plugins/subs/vod.json',
      );
      expect(result.sources, hasLength(3));
      expect(result.subscription, isNotNull);

      final anfuns = result.sources.firstWhere((s) => s.id == 'hpp_anfuns');
      expect(anfuns.mediaModes, [MediaMode.anime]);
      expect(
        anfuns.originUrl,
        'https://cdn.example.invalid/hghub-plugins/plugins/anfuns.js',
      );

      final vod = result.sources.firstWhere((s) => s.id == 'hpp_4kav');
      expect(vod.mediaModes, [MediaMode.video]);

      final mature = result.sources.firstWhere(
        (s) => s.id == 'hpp_mature_demo',
      );
      expect(mature.mature, isTrue);
    });

    test('imports HGhub HPP 1.0 single-file JS plugin', () {
      const hppJs = '''
export const meta = {
  id: 'aowu',
  name: '嗷呜动漫',
  version: '1.0.2',
  protocol: 1,
  description: '动漫番剧插件',
  author: 'community',
};
export default function (hg) {
  return { home: {} };
}
''';
      final result = importer.parsePayload(hppJs);
      expect(result.sources, hasLength(1));
      expect(result.sources.first.protocol, SourceProtocol.hghubHpp);
      expect(result.sources.first.mediaModes, [MediaMode.anime]);
      expect(result.sources.first.name, '嗷呜动漫');
    });
  });

  group('SourceRepository personal bundle export & OSS clean separation', () {
    test('exports personal bundle, hides mature sources by default, and resets clean', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = SourceRepository();
      await repo.initialize();

      await repo.upsertWenku8Source(
        name: '轻小说文库',
        transport: 'http_relay',
        baseUrl: 'https://relay.example.invalid/wenku8',
      );
      await repo.importFromText('''
{
  "name": "Mixed",
  "plugins": [
    {"id": "anfuns", "name": "anfuns", "version": "1.0.1", "url": "plugins/anfuns.js", "description": "动漫源"},
    {"id": "r18", "name": "R18", "version": "1.0.0", "url": "plugins/r18.js", "mature": true}
  ]
}
''');

      expect(repo.allSources, hasLength(3));
      // Mature hidden by default
      expect(repo.visibleSources(), hasLength(2));
      await repo.setAllowMature(true);
      expect(repo.visibleSources(), hasLength(3));

      // Export & round-trip into fresh repository
      final exported = repo.exportPersonalBundleJson(includeMature: false);
      await repo.resetToOpenSourceClean();
      expect(repo.allSources, isEmpty);

      final reimported = await repo.importFromText(exported);
      expect(reimported.sources, hasLength(2));
      expect(
        reimported.sources.any((s) => s.protocol == SourceProtocol.wenku8),
        isTrue,
      );
    });

    test('personal preloaded build auto-imports personal_bundle.json on first boot', () async {
      SharedPreferences.setMockInitialValues({});
      const bundleJson = '''
{
  "schema": "omni-archive-bundle/v1",
  "name": "我的自用预置源",
  "sources": [
    {
      "id": "wenku8_personal",
      "name": "轻小说文库（个人配置）",
      "protocol": "wenku8",
      "mediaModes": ["novel"],
      "config": {"transport": "http_relay", "baseUrl": "https://my-relay.example.invalid"}
    },
    {
      "id": "hpp_anfuns",
      "name": "anfuns 动漫",
      "protocol": "hghubHpp",
      "mediaModes": ["anime"],
      "config": {"protocol": 1}
    }
  ]
}
''';
      final fakeBundle = _MemoryAssetBundle({
        SourceBuildConfig.personalBundleAssetPath: bundleJson,
      });

      final personalRepo = SourceRepository(
        assetBundle: fakeBundle,
        enablePersonalPreload: true,
      );
      await personalRepo.initialize();

      expect(personalRepo.personalBundleDetected, isTrue);
      expect(personalRepo.allSources, hasLength(2));
      expect(personalRepo.allSources.every((s) => s.isPersonalPreload), isTrue);

      // Contrast with Open-Source Clean build: starts empty!
      SharedPreferences.setMockInitialValues({});
      final ossRepo = SourceRepository(
        assetBundle: fakeBundle,
        enablePersonalPreload: false,
      );
      await ossRepo.initialize();
      expect(ossRepo.personalBundleDetected, isFalse);
      expect(ossRepo.allSources, isEmpty);
    });

    test('normalizes GitHub blob URLs and auto-activates imported real video sources', () async {
      expect(
        SourceImporter.normalizeImportUrl(
          'https://github.com/CoderL98/hghub-plugins/blob/main/subs/vod.json',
        ),
        'https://raw.githubusercontent.com/CoderL98/hghub-plugins/main/subs/vod.json',
      );

      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.initialize();

      // Initially clean: no live source resolved -> offline sample mode
      expect(controller.resolveDiscoverySource(MediaMode.video), isNull);

      // Import a real HGhub video source -> auto-resolved immediately!
      final imported = await controller.sourceRepository.importFromText('''
{
  "name": "VOD Sub",
  "plugins": [
    {
      "id": "4kav",
      "name": "4k-av",
      "version": "1.0.1",
      "url": "https://cdn.example.org/plugins/4kav.js",
      "description": "4K 影视源"
    }
  ]
}
''');
      controller.activateImportedSources(imported.sources);
      final active = controller.resolveDiscoverySource(MediaMode.video);
      expect(active, isNotNull);
      expect(active!.id, 'hpp_4kav');

      // User can still explicitly switch back to offline samples
      controller.selectDiscoverySource(MediaMode.video, null);
      expect(controller.resolveDiscoverySource(MediaMode.video), isNull);
    });

    test('aggregates and deduplicates same titles across video sources for in-player switching', () {
      const itemA = MediaArchiveItem(
        id: 'a_1',
        numericCode: 50001,
        mode: MediaMode.video,
        title: '沙丘2 [4K]',
        creator: '4k-av',
        sourceId: 'hpp_4kav',
        sourceLabel: '4k-av',
        badge: '4K',
        remoteId: '/vod/dune2',
      );
      const itemB = MediaArchiveItem(
        id: 'b_1',
        numericCode: 50002,
        mode: MediaMode.video,
        title: '沙丘2 (HD中字)',
        creator: 'hdmoli',
        sourceId: 'hpp_hdmoli',
        sourceLabel: 'hdmoli',
        coverUrl: 'https://img.example.org/dune2.jpg',
        remoteId: '/movie/dune-2',
      );
      final merged = MediaRuntimeClient.deduplicateAndMergeItems([
        [itemA],
        [itemB],
      ]);
      expect(merged, hasLength(1));
      expect(merged.first.alternateSources, hasLength(2));
      expect(merged.first.coverUrl, 'https://img.example.org/dune2.jpg');
      expect(
        merged.first.alternateSources.map((s) => s.sourceId),
        containsAll(['hpp_4kav', 'hpp_hdmoli']),
      );
    });

    test('imports TVBox JSONC, direct MacCMS API, Kazumi rules, M3U playlists, Legado v2, and aux rules', () {
      final importer = SourceImporter();

      // 1. TVBox with // comments
      const tvbox = '''
{
  // TVBox sample config
  "sites": [
    {
      "key": "vod_demo",
      "name": "示例影视采集",
      "type": 1,
      "api": "https://vod.example.invalid/api.php/provide/vod/"
    },
    {
      "key": "anime_demo",
      "name": "示例动漫番剧",
      "type": 0,
      "api": "https://anime.example.invalid/api.php/provide/vod/at/xml/"
    },
    {
      "key": "jar_only",
      "name": "Jar 爬虫",
      "type": 3,
      "api": "csp_Demo"
    }
  ]
}
''';
      final tvRes = importer.parsePayload(
        tvbox,
        originUrl: 'https://cfg.example.invalid/tvbox.json',
      );
      expect(tvRes.sources, hasLength(2));
      expect(tvRes.sources[0].protocol, SourceProtocol.macCms);
      expect(tvRes.sources[0].mediaModes, [MediaMode.video, MediaMode.anime]);
      expect(tvRes.sources[1].mediaModes, [MediaMode.anime]);

      // 2. Direct MacCMS v10 API JSON response
      const macCmsResp = '''
{
  "code": 1,
  "class": [{"type_id": 1, "type_name": "电影"}, {"type_id": 4, "type_name": "动漫"}],
  "list": [{"vod_id": 101, "vod_name": "测试影片"}]
}
''';
      final cmsRes = importer.parsePayload(
        macCmsResp,
        originUrl: 'https://cms.example.invalid/api.php/provide/vod/?ac=list',
      );
      expect(cmsRes.sources, hasLength(1));
      expect(cmsRes.sources.first.protocol, SourceProtocol.macCms);
      expect(cmsRes.sources.first.mediaModes, [MediaMode.video, MediaMode.anime]);

      // 3. Kazumi anime rule
      const kazumiJson = '''
{
  "name": "DemoAnime",
  "version": "1.2",
  "baseURL": "https://anime.example.invalid",
  "searchURL": "https://anime.example.invalid/search?q=@keyword",
  "searchList": "//div[@class='card']",
  "searchName": ".//a",
  "searchResult": ".//a/@href",
  "chapterRoads": "//ul[@class='episodes']",
  "chapterResult": ".//a"
}
''';
      final kzRes = importer.parsePayload(kazumiJson);
      expect(kzRes.sources, hasLength(1));
      expect(kzRes.sources.first.protocol, SourceProtocol.kazumi);
      expect(kzRes.sources.first.mediaModes, [MediaMode.anime]);

      // 4. M3U playlist
      const m3u = '''
#EXTM3U
#EXTINF:-1 group-title="电影频道" tvg-logo="https://img.example.invalid/1.png",测试影院 4K
https://stream.example.invalid/live/movie.m3u8
#EXTINF:-1 group-title="番剧",测试动漫台
https://stream.example.invalid/live/anime.m3u8
''';
      final m3uRes = importer.parsePayload(m3u);
      expect(m3uRes.sources, hasLength(1));
      expect(m3uRes.sources.first.protocol, SourceProtocol.m3u);
      expect((m3uRes.sources.first.config['channels'] as List), hasLength(2));

      // 5. Legado 2.0 / 笔书阁 flat fields normalization
      const legadoV2 = '''
{
  "bookSourceName": "笔书阁旧版书源",
  "bookSourceUrl": "https://book.example.invalid",
  "ruleSearchUrl": "/search?q=searchKey&p=searchPage",
  "ruleSearchList": ".result-item",
  "ruleSearchName": "a@text",
  "ruleBookContent": "#content@html"
}
''';
      final v2Res = importer.parsePayload(legadoV2);
      expect(v2Res.sources, hasLength(1));
      expect(v2Res.sources.first.config['searchUrl'], '/search?q={{key}}&p={{page}}');
      expect((v2Res.sources.first.config['ruleContent'] as Map)['content'], '#content@html');

      // 6. Auxiliary rules: replaceRules.json, txtTocRule.json, httpTTS.json
      final repRes = importer.parsePayload(
        '[{"name":"去广告","pattern":"广告.*","replacement":"","isRegex":true}]',
      );
      expect(repRes.replaceRules, hasLength(1));

      final tocRes = importer.parsePayload(
        '[{"name":"自定义分章","rule":"^第\\\\d+回.*"}]',
      );
      expect(tocRes.txtTocRules, hasLength(1));

      final ttsRes = importer.parsePayload(
        '[{"name":"晓晓语音","url":"https://tts.example.invalid/speak?text={{speakText}}","contentType":"audio/mpeg"}]',
      );
      expect(ttsRes.httpTtsConfigs, hasLength(1));

      // 7. jsDelivr mirror fallback + URL extraction + Kazumi index.json
      expect(
        SourceImporter.normalizeImportUrl(
          'https://cdn.jsdelivr.net/gh/handahao666-boop/venera_comic_source@main/index.json这个源',
        ),
        'https://cdn.jsdelivr.net/gh/handahao666-boop/venera_comic_source@main/index.json',
      );
      final mirrors = SourceImporter.candidateFetchUrls(
        'https://cdn.jsdelivr.net/gh/handahao666-boop/venera_comic_source@main/index.json',
      );
      expect(mirrors, contains('https://fastly.jsdelivr.net/gh/handahao666-boop/venera_comic_source@main/index.json'));
      expect(mirrors, contains('https://jsd.onmicrosoft.cn/gh/handahao666-boop/venera_comic_source@main/index.json'));
      expect(mirrors, contains('https://raw.githubusercontent.com/handahao666-boop/venera_comic_source/main/index.json'));

      final kzIndex = importer.parsePayload(
        '[{"name":"AGE","version":"1.6","useNativePlayer":true,"antiCrawlerEnabled":false}]',
        originUrl: 'https://raw.githubusercontent.com/Predidit/KazumiRules/main/index.json',
      );
      expect(kzIndex.nestedRuleUrls, hasLength(1));
      expect(
        kzIndex.nestedRuleUrls.first.url,
        'https://raw.githubusercontent.com/Predidit/KazumiRules/main/AGE.json',
      );
    });
  });
}

class _MemoryAssetBundle extends CachingAssetBundle {
  _MemoryAssetBundle(this._files);
  final Map<String, String> _files;

  @override
  Future<ByteData> load(String key) async {
    final content = _files[key];
    if (content == null) {
      throw StateError('Asset not found: $key');
    }
    final bytes = Uint8List.fromList(utf8.encode(content));
    return ByteData.sublistView(bytes);
  }
}
