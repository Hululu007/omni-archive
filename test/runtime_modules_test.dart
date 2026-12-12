import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:omni_archive/core/models/archive_item.dart';
import 'package:omni_archive/core/models/media_mode.dart';
import 'package:omni_archive/core/models/source_models.dart';
import 'package:omni_archive/core/player/danmaku_engine.dart';
import 'package:omni_archive/core/reader/novel_tts_service.dart';
import 'package:omni_archive/core/reader/text_processing_service.dart';
import 'package:omni_archive/core/reader/tts_platform.dart';
import 'package:omni_archive/core/sources/extended_source_adapters.dart';
import 'package:omni_archive/core/sources/feed_cache_service.dart';
import 'package:omni_archive/core/sources/html_xpath.dart';
import 'package:omni_archive/core/sources/local_library_service.dart';
import 'package:omni_archive/core/sources/media_runtime_client.dart';
import 'package:omni_archive/core/sources/native_direct_runtime.dart';
import 'package:omni_archive/core/sources/public_catalog_service.dart';
import 'package:omni_archive/core/sources/remote_image_headers.dart';
import 'package:omni_archive/core/sources/source_health_service.dart';
import 'package:omni_archive/core/sources/wenku8_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('SourceHealthService circuit-breaker & latency ranking', () {
    test('ranks healthy fast sources first and skips tripped broken sources', () {
      final health = SourceHealthService();
      const slow = SourceDefinition(
        id: 'src_slow',
        name: 'Slow',
        protocol: SourceProtocol.hghubHpp,
        mediaModes: [MediaMode.video],
      );
      const fast = SourceDefinition(
        id: 'src_fast',
        name: 'Fast',
        protocol: SourceProtocol.hghubHpp,
        mediaModes: [MediaMode.video],
      );
      const broken = SourceDefinition(
        id: 'src_broken',
        name: 'Broken',
        protocol: SourceProtocol.hghubHpp,
        mediaModes: [MediaMode.video],
      );

      health.recordSuccess(slow.id, latencyMs: 1200, itemCount: 15);
      health.recordSuccess(fast.id, latencyMs: 180, itemCount: 30);
      health.recordFailure(broken.id, error: 'timeout');
      health.recordFailure(broken.id, error: 'timeout');

      expect(health.recordFor(broken.id).isCircuitOpen, isTrue);

      final ranked = health.rankSources([broken, slow, fast]);
      expect(ranked.map((s) => s.id).toList(), ['src_fast', 'src_slow']);
    });
  });

  group('TextProcessingService replace rules, script conversion, and TXT TOC', () {
    test('purifies ads, converts Traditional/Simplified, and preserves Wenku8 image tags', () async {
      SharedPreferences.setMockInitialValues({});
      final processor = TextProcessingService();
      await processor.initialize();
      await processor.setScriptMode(TextScriptMode.simplified);

      const raw = '''
這是一段繁體輕小說正文，記錄時間與夢想。
请记住本书首发域名：example.invalid
<!--image-->https://img.example.invalid/book/01.jpg<!--image-->
聽見風聲與龍劍傳說。
''';
      final result = processor.processChapterText(raw);
      expect(result, contains('这是一段繁体'));
      expect(result, contains('时间'));
      expect(result, isNot(contains('请记住本书首发域名')));
      expect(
        result,
        contains('<!--image-->https://img.example.invalid/book/01.jpg<!--image-->'),
      );
    });

    test('splits local TXT novels across CN/EN/Prologue heading presets', () {
      const txt = '''
序章 雾港的晨钟
雾港的清晨总是来得很慢。

第1章 档案室的灯光
暖白灯光落在旧书脊上。

Chapter 2 The Glass Shelf
A faint hum echoed through the aisle.
''';
      final chapters = LocalLibraryService.parsePlainTextChapters(txt);
      expect(chapters, hasLength(3));
      expect(chapters[0].title, contains('序章'));
      expect(chapters[1].title, contains('第1章'));
      expect(chapters[2].title, contains('Chapter 2'));
    });
  });

  group('DanmakuParser Bilibili XML parsing', () {
    test('parses time, mode, RGB color, and sanitized text accurately', () {
      const xml = '''
<i>
  <d p="12.5,1,25,16777215,1700000000,0,abc,1">前方高能  来了</d>
  <d p="3.2,5,25,16711680,1700000001,0,def,2">顶部红字弹幕</d>
  <d p="8.0,4,25,65280,1700000002,0,ghi,3">底部绿字</d>
</i>
''';
      final comments = DanmakuParser.parseBilibiliXml(xml);
      expect(comments, hasLength(3));
      // Sorted by timeSec ascending
      expect(comments[0].timeSec, closeTo(3.2, 0.01));
      expect(comments[0].mode, DanmakuMotionMode.top);
      expect(comments[0].color, const Color(0xFFFF0000));

      expect(comments[1].timeSec, closeTo(8.0, 0.01));
      expect(comments[1].mode, DanmakuMotionMode.bottom);
      expect(comments[1].color, const Color(0xFF00FF00));

      expect(comments[2].timeSec, closeTo(12.5, 0.01));
      expect(comments[2].mode, DanmakuMotionMode.scroll);
      expect(comments[2].text, '前方高能 来了');
    });
  });

  group('RemoteImageHeaders & Venera image pipeline', () {
    test('merges custom headers, strips AVIF, resolves mirrors, and decodes data URIs', () {
      const url = 'https://as.baozimh.com/w640/scomic/test/0/1.jpg';
      RemoteImageHeaders.register(url, {
        'Referer': 'https://cn.webmota.com/',
        'Accept': 'image/avif,image/webp,image/*,*/*;q=0.8',
      });
      final hdrs = RemoteImageHeaders.headersFor(url);
      expect(hdrs, isNotNull);
      expect(hdrs!['Referer'], 'https://cn.webmota.com/');
      expect(hdrs['Accept-Language'], isNotEmpty);
      expect(hdrs['Accept']!.toLowerCase(), isNot(contains('image/avif')));

      final candidates = RemoteImageHeaders.candidateUrlsFor(url);
      expect(candidates, hasLength(3));
      expect(candidates[1], contains('as-rsa1-usla.baozicdn.com'));
      expect(candidates[2], contains('s1.bzcdn.net'));

      const tinyPng =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      final bytes = RemoteImageHeaders.decodeDataImageUri(tinyPng);
      expect(bytes, isNotNull);
      expect(bytes!.length, greaterThan(16));
    });
  });

  group('Search ranking & Simplified/Traditional normalization', () {
    test('generates Traditional alternate query and merges Simp/Trad titles', () {
      expect(TextProcessingService.alternateScriptQuery('海贼王'), '海賊王');
      expect(TextProcessingService.alternateScriptQuery('鬼灭之刃'), '鬼滅之刃');
      expect(TextProcessingService.alternateScriptQuery('进击的巨人'), '進擊的巨人');
      expect(TextProcessingService.alternateScriptQuery('海賊王'), '海贼王');

      const simpItem = MediaArchiveItem(
        id: 'baozi_1',
        numericCode: 1001,
        mode: MediaMode.manga,
        title: '海贼王',
        creator: '尾田荣一郎',
        sourceId: 'baozi',
        sourceLabel: '包子漫画',
        statusLabel: '连载中',
        badge: 'VN',
        description: '航海冒险',
        accentColor: Color(0xFF1F242B),
        secondaryColor: Color(0xFF566375),
        remoteId: 'op_baozi',
      );
      const tradItem = MediaArchiveItem(
        id: 'bili_1',
        numericCode: 1002,
        mode: MediaMode.manga,
        title: '海賊王',
        creator: '尾田榮一郎',
        sourceId: 'bilimanga',
        sourceLabel: '嗶哩漫畫',
        statusLabel: '連載中',
        badge: 'VN',
        description: '航海冒險',
        accentColor: Color(0xFF1F242B),
        secondaryColor: Color(0xFF566375),
        remoteId: 'op_bili',
      );
      const spinOff = MediaArchiveItem(
        id: 'baozi_2',
        numericCode: 1003,
        mode: MediaMode.manga,
        title: '海贼王同人外传番外合集篇',
        creator: '同人',
        sourceId: 'baozi',
        sourceLabel: '包子漫画',
        statusLabel: '连载中',
        badge: 'VN',
        description: '外传',
        accentColor: Color(0xFF1F242B),
        secondaryColor: Color(0xFF566375),
        remoteId: 'op_spin',
      );
      const unrelated = MediaArchiveItem(
        id: 'ccc_1',
        numericCode: 1004,
        mode: MediaMode.manga,
        title: '完全不相关的推荐漫画',
        creator: '作者',
        sourceId: 'ccc',
        sourceLabel: 'CCC追漫台',
        statusLabel: '连载中',
        badge: 'VN',
        description: '无',
        accentColor: Color(0xFF1F242B),
        secondaryColor: Color(0xFF566375),
        remoteId: 'other',
      );

      final merged = MediaRuntimeClient.deduplicateAndMergeItems([
        [unrelated, spinOff, simpItem],
        [tradItem],
      ]);
      expect(merged, hasLength(3));
      final ranked = MediaRuntimeClient.rankSearchResults(merged, '海贼王');
      expect(MediaRuntimeClient.normalizeMediaTitle(ranked.first.title), '海贼王');
      expect(ranked.first.alternateSources, hasLength(2));
      expect(ranked[1].title, contains('海贼王'));
      expect(ranked.last.title, '完全不相关的推荐漫画');
    });
  });

  group('NativeDirectRuntime Legado chain & JSONPath engine', () {
    test('evaluates indexed HTML chains, self-match a@href, JSONPath templates, and empty-exploreUrl fallback', () async {
      final mockClient = MockClient((req) async {
        final u = req.url.toString();
        if (u.contains('/search_html')) {
          const html = '''
<html><body>
  <div class="list_article">
    <ul>
      <li>
        <a href="/cat/1">玄幻</a>
        <a href="/book/101.html">雪中悍刀行</a>
        <span>标签：武侠</span>
        <span>作者：烽火戏诸侯</span>
      </li>
    </ul>
  </div>
</body></html>''';
          return http.Response.bytes(
            utf8.encode(html),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }
        if (u.contains('/search_self')) {
          const html = '''
<html><body>
  <div class="list-4">
    <a href="/novel/88"><h4>凡人修仙传</h4></a>
  </div>
</body></html>''';
          return http.Response.bytes(
            utf8.encode(html),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }
        if (u.contains('/search_json')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'wrapper': {
                  'items': [
                    {'novelid': 555, 'novelname': '诡秘之主', 'author': '爱潜水的乌贼'},
                  ],
                },
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('not found', 404);
      });

      final runtime = NativeDirectRuntime(client: mockClient);

      // 1. Indexed HTML chain (`a.1@text`, `span.-1@text##.*：`) + empty exploreUrl fallback
      final htmlRes = await runtime.runLegado(
        config: {
          'bookSourceName': 'HTML测试源',
          'bookSourceUrl': 'https://example.test',
          'exploreUrl': '',
          'searchUrl': '/search_html?q={{key}}',
          'ruleSearch': {
            'checkKeyWord': '雪中',
            'bookList': '.list_article li',
            'name': 'a.1@text',
            'bookUrl': 'a.1@href',
            'author': 'span.-1@text##.*：',
          },
        },
        action: 'explore',
      );
      final htmlItems = htmlRes['items'] as List;
      expect(htmlItems, hasLength(1));
      expect((htmlItems.first as Map)['title'], '雪中悍刀行');
      expect((htmlItems.first as Map)['author'], '烽火戏诸侯');
      expect((htmlItems.first as Map)['id'], 'https://example.test/book/101.html');

      // 2. Self-matching `a@href` when `bookList` already targets `<a>`
      final selfRes = await runtime.runLegado(
        config: {
          'bookSourceName': 'SelfMatch源',
          'bookSourceUrl': 'https://example.test',
          'searchUrl': '/search_self?q={{key}}',
          'ruleSearch': {
            'bookList': '.list-4 a',
            'name': 'h4@text',
            'bookUrl': 'a@href',
          },
        },
        action: 'search',
        params: {'query': '凡人'},
      );
      final selfItems = selfRes['items'] as List;
      expect(selfItems, hasLength(1));
      expect((selfItems.first as Map)['title'], '凡人修仙传');
      expect((selfItems.first as Map)['id'], 'https://example.test/novel/88');

      // 3. Recursive JSONPath `$..items.*` + `{{$.novelid}}` URL template
      final jsonRes = await runtime.runLegado(
        config: {
          'bookSourceName': 'JSON测试源',
          'bookSourceUrl': 'https://example.test',
          'searchUrl': '/search_json?q={{key}}',
          'ruleSearch': {
            'bookList': r'$..items.*',
            'name': r'@JSon:$.novelname||$.novelName',
            'bookUrl': r'https://example.test/info?id={{$.novelid}}',
            'author': 'author',
          },
        },
        action: 'search',
        params: {'query': '诡秘'},
      );
      final jsonItems = jsonRes['items'] as List;
      expect(jsonItems, hasLength(1));
      expect((jsonItems.first as Map)['title'], '诡秘之主');
      expect((jsonItems.first as Map)['id'], 'https://example.test/info?id=555');
    });

    test('supports XPath rules, multi-page nextTocUrl & nextContentUrl stitching', () async {
      final mockClient = MockClient((req) async {
        final u = req.url.toString();
        if (u == 'https://novel.test/book/1') {
          return http.Response.bytes(
            utf8.encode('''
<html><body>
  <h1 class="book-title">剑来</h1>
  <div id="toc">
    <a href="/ch/101.html">第一章 惊蛰</a>
    <a href="/ch/102.html">第二章 开门</a>
  </div>
  <a class="next-toc" href="/book/1?page=2">下一页目录</a>
</body></html>'''),
            200,
          );
        }
        if (u == 'https://novel.test/book/1?page=2') {
          return http.Response.bytes(
            utf8.encode('''
<html><body>
  <div id="toc">
    <a href="/ch/103.html">第三章 远游</a>
  </div>
</body></html>'''),
            200,
          );
        }
        if (u == 'https://novel.test/ch/101.html') {
          return http.Response.bytes(
            utf8.encode('''
<html><body>
  <div id="content"><p>二月二，龙抬头。</p></div>
  <a class="next-page" href="/ch/101_2.html">下一页</a>
</body></html>'''),
            200,
          );
        }
        if (u == 'https://novel.test/ch/101_2.html') {
          return http.Response.bytes(
            utf8.encode('''
<html><body>
  <div id="content"><p>小镇少年陈平安走出泥瓶巷。</p></div>
  <a class="next-page" href="/ch/102.html">下一章</a>
</body></html>'''),
            200,
          );
        }
        return http.Response('404', 404);
      });

      final runtime = NativeDirectRuntime(client: mockClient);
      final cfg = {
        'bookSourceName': 'XPath分页源',
        'bookSourceUrl': 'https://novel.test',
        'ruleBookInfo': {'name': "//h1[@class='book-title']/text()"},
        'ruleToc': {
          'chapterList': "//div[@id='toc']/a",
          'chapterName': '@XPath:./text()',
          'chapterUrl': '@XPath:./@href',
          'nextTocUrl': "//a[contains(@class,'next-toc')]/@href",
        },
        'ruleContent': {
          'content': "//div[@id='content']",
          'nextContentUrl': "//a[@class='next-page']/@href",
        },
      };

      final detail = await runtime.runLegado(
        config: cfg,
        action: 'detail',
        params: {'id': 'https://novel.test/book/1'},
      );
      expect(detail['title'], '剑来');
      final chapters = detail['chapters'] as List;
      expect(chapters, hasLength(3));
      expect((chapters.last as Map)['title'], '第三章 远游');

      final content = await runtime.runLegado(
        config: cfg,
        action: 'content',
        params: {'chapterUrl': 'https://novel.test/ch/101.html'},
      );
      final text = content['content'] as String;
      expect(text, contains('二月二，龙抬头。'));
      expect(text, contains('小镇少年陈平安走出泥瓶巷。'));
    });
  });

  group('TVBox unpacking, XBPQ, Kazumi XPath, MacCMS m3u8 filter & Public Catalogs', () {
    test('unpacks TVBox ** image-stego and Base64 configs and parses csp_XBPQ sites', () {
      const innerJson = '''
{
  "sites": [
    {
      "key": "xbpq_demo",
      "name": "测试XBPQ影视",
      "type": 3,
      "api": "csp_XBPQ",
      "ext": {"主页url": "https://xbpq.test", "数组": "<li&&</li>"}
    }
  ]
}''';
      final b64 = base64Encode(utf8.encode(innerJson));
      final stego = 'PNG_FAKE_BINARY_HEADER**$b64';
      expect(ExtendedSourceAdapters.unpackTvBoxPayload(stego), contains('xbpq_demo'));
      expect(ExtendedSourceAdapters.unpackTvBoxPayload(b64), contains('xbpq_demo'));

      final parsed = ExtendedSourceAdapters.fromTvBoxConfig(
        jsonDecode(innerJson) as Map<String, dynamic>,
      );
      expect(parsed.sources, hasLength(1));
      expect(parsed.sources.first.config['driver'], 'xbpq');
      expect(parsed.sources.first.mediaModes, [MediaMode.video, MediaMode.anime]);
    });

    test('filters non-playable HTML lines when MacCMS exposes pure m3u8 lines', () async {
      final mockClient = MockClient((req) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'code': 1,
              'class': [
                {'type_id': 1, 'type_name': '电影'},
                {'type_id': 99, 'type_name': '伦理片'},
              ],
              'list': [
                {
                  'vod_id': 10,
                  'vod_name': '流浪地球',
                  'type_name': '电影',
                  'vod_play_from': r'qq$$$bfm3u8',
                  'vod_play_url':
                      r'正片$https://v.qq.com/x/cover/demo.html$$$正片$https://cdn.test/hls/index.m3u8',
                },
              ],
            }),
          ),
          200,
        );
      });
      final runtime = NativeDirectRuntime(client: mockClient);
      final home = await runtime.runMacCms(
        apiUrl: 'https://cms.test/api.php/provide/vod',
        action: 'home',
      );
      final tabs = home['tabs'] as List;
      expect(tabs, hasLength(1)); // 伦理片 filtered out!
      final items = home['items'] as List;
      final playlists = (items.first as Map)['playlists'] as List;
      expect(playlists, hasLength(1)); // unplayable `qq` HTML line stripped!
      expect((playlists.first as Map)['label'], 'bfm3u8');
    });

    test('runs Kazumi XPath anime search & detail and parses Bangumi/Douban public catalogs', () async {
      final mockClient = MockClient((req) async {
        final u = req.url.toString();
        if (u.contains('kazumi.test/search')) {
          return http.Response.bytes(
            utf8.encode('''
<html><body>
  <ul class="res">
    <li><a href="/anime/42"><h3>葬送的芙莉莲</h3><img src="/cover/42.jpg"/></a></li>
  </ul>
</body></html>'''),
            200,
          );
        }
        if (u.contains('kazumi.test/anime/42')) {
          return http.Response.bytes(
            utf8.encode('''
<html><body>
  <div class="play-road">
    <a href="/play/42-1.html">第01集</a>
    <a href="/play/42-2.html">第02集</a>
  </div>
</body></html>'''),
            200,
          );
        }
        if (u.contains('api.bgm.tv/calendar')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode([
                {
                  'weekday': {'id': 5, 'cn': '星期五'},
                  'items': [
                    {
                      'id': 400602,
                      'name': 'Sousou no Frieren',
                      'name_cn': '葬送的芙莉莲',
                      'air_date': '2026-10-02',
                      'rating': {'score': 8.9},
                      'images': {'large': 'https://lain.bgm.tv/frieren.jpg'},
                    },
                  ],
                },
              ]),
            ),
            200,
          );
        }
        if (u.contains('movie.douban.com')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'subjects': [
                  {
                    'id': '35235320',
                    'title': '两京十五日',
                    'rate': '7.9',
                    'cover': 'https://img2.doubanio.com/test.jpg',
                    'episodes_info': '26集全',
                  },
                ],
              }),
            ),
            200,
          );
        }
        return http.Response('404', 404);
      });

      final runtime = NativeDirectRuntime(client: mockClient);
      final kazumiCfg = {
        'name': '测试番剧站',
        'baseURL': 'https://kazumi.test',
        'searchURL': 'https://kazumi.test/search?wd=@keyword',
        'searchList': "//ul[@class='res']/li",
        'searchName': './/h3/text()',
        'searchResult': './a/@href',
        'chapterRoads': "//div[contains(@class,'play-road')]",
        'chapterResult': './a',
      };
      final kSearch = await runtime.runKazumi(
        config: kazumiCfg,
        action: 'search',
        params: {'query': '芙莉莲'},
      );
      expect((kSearch['items'] as List), hasLength(1));
      expect(((kSearch['items'] as List).first as Map)['title'], '葬送的芙莉莲');

      final kDetail = await runtime.runKazumi(
        config: kazumiCfg,
        action: 'detail',
        params: {'id': 'https://kazumi.test/anime/42'},
      );
      final kLines = kDetail['playlists'] as List;
      expect(kLines, hasLength(1));
      expect(((kLines.first as Map)['episodes'] as List), hasLength(2));

      final pub = PublicCatalogService(client: mockClient);
      final bgm = await pub.fetchBangumiCalendar();
      expect(bgm, hasLength(1));
      expect(bgm.first.title, '葬送的芙莉莲');
      expect(bgm.first.sourceId, 'public_bangumi');

      final db = await pub.fetchDoubanHot();
      expect(db, isNotEmpty);
      expect(db.first.title, '两京十五日');
      expect(db.first.sourceId, 'public_douban');

      expect(HtmlXPath.looksLikeXPath('//div[@id="a"]'), isTrue);
    });

    test('PublicCatalogService parses Qidian, Douban & Bangumi novel rankings', () async {
      final mockClient = MockClient((req) async {
        final u = req.url.toString();
        if (u.contains('m.qidian.com/rank/yuepiao')) {
          return http.Response.bytes(
            utf8.encode('''
<html><body><script>
window.__DATA__ = {"records": [
  {"bid": 1038469285, "bName": "宿命之环", "bAuth": "爱潜水的乌贼", "rankNum": 1, "rankCnt": "42510月票", "cat": "玄幻", "subCat": "奇幻", "cnt": "320万字", "desc": "诡秘之主第二部"}
]};
</script></body></html>'''),
            200,
          );
        }
        if (u.contains('m.douban.com/rexxar/api/v2/subject_collection/book_fiction')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'subject_collection_items': [
                  {
                    'id': '36599999',
                    'title': '长安的荔枝',
                    'info': '马伯庸 / 湖南文艺出版社 / 2022',
                    'rating': {'value': 8.5},
                    'cover': {'url': 'https://img9.doubanio.com/litchi.jpg'},
                    'card_subtitle': '大唐打工人千里送荔枝',
                  },
                ],
              }),
            ),
            200,
          );
        }
        if (u.contains('api.bgm.tv/v0/subjects')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'data': [
                  {
                    'id': 12345,
                    'name': 'Mushoku Tensei',
                    'name_cn': '无职转生',
                    'rating': {'score': 8.4},
                    'images': {'large': 'https://lain.bgm.tv/mushoku.jpg'},
                    'summary': '异世界转生轻小说代表作',
                  },
                ],
              }),
            ),
            200,
          );
        }
        return http.Response('404', 404);
      });

      final pub = PublicCatalogService(client: mockClient);
      final qd = await pub.fetchQidianNovelRank(rankType: 'yuepiao');
      expect(qd, hasLength(1));
      expect(qd.first.title, '宿命之环');
      expect(qd.first.creator, '爱潜水的乌贼');
      expect(qd.first.badge, 'TOP 01');
      expect(qd.first.coverUrl, contains('bookcover.yuewen.com/qdbimg/349573/1038469285/180'));

      final db = await pub.fetchDoubanNovelRank();
      expect(db, hasLength(1));
      expect(db.first.title, '长安的荔枝');
      expect(db.first.badge, 'TOP 01');
      expect(db.first.rating, '8.5');

      final bgm = await pub.fetchBangumiNovelRank();
      expect(bgm, hasLength(1));
      expect(bgm.first.title, '无职转生');
      expect(bgm.first.badge, 'TOP 01');
    });

    test('FeedCacheService persists discovery feeds & selected category across cold restart', () async {
      SharedPreferences.setMockInitialValues({});
      final cache1 = FeedCacheService();
      await cache1.initialize();
      await cache1.setSelectedCategory(MediaMode.novel, 'public_novel_hotsales');
      await cache1.put(
        'novel::public_novel_hotsales::public',
        const AggregatedFeedResult(
          items: [
            MediaArchiveItem(
              id: 'public_qd_hotsales_101',
              numericCode: 10101,
              mode: MediaMode.novel,
              title: '大奉打更人',
              creator: '卖报小郎君',
              sourceId: 'public_qidian_hotsales',
              sourceLabel: '起点畅销榜',
              statusLabel: '完本 · 仙侠',
              badge: 'TOP 01',
              description: '儒道佛妖术',
              tags: ['TOP 01', '仙侠'],
              coverUrl: 'https://bookcover.yuewen.com/qdbimg/349573/101/180',
              accentColor: Color(0xFF2C3531),
              secondaryColor: Color(0xFF6B7D75),
              remoteId: '101',
              alternateSources: [
                PlaybackSourceCandidate(
                  sourceId: 'legado_69',
                  sourceLabel: '69书吧',
                  remoteId: 'https://69.test/101',
                  title: '大奉打更人',
                ),
              ],
            ),
          ],
          respondedSourceCount: 1,
          queriedSourceCount: 1,
        ),
      );

      // Simulate cold app restart with a fresh FeedCacheService instance
      final cache2 = FeedCacheService();
      await cache2.initialize();
      expect(
        cache2.selectedCategoryFor(MediaMode.novel),
        'public_novel_hotsales',
      );
      final restored = cache2.get('novel::public_novel_hotsales::public');
      expect(restored, isNotNull);
      expect(restored!.items, hasLength(1));
      expect(restored.items.first.title, '大奉打更人');
      expect(restored.items.first.badge, 'TOP 01');
      expect(restored.items.first.alternateSources, hasLength(1));
      expect(restored.items.first.alternateSources.first.sourceLabel, '69书吧');
      expect(cache2.cacheAgeLabel('novel::public_novel_hotsales::public'), isNotNull);
    });

    test('Legado runtime parses single-quoted POST searchUrl and persists per-host cookies', () async {
      String? capturedMethod;
      String? capturedBody;
      String? capturedDetailCookie;

      final mockClient = MockClient((req) async {
        final u = req.url.toString();
        if (u.contains('69shuba.test/modules/article/search.php')) {
          capturedMethod = req.method;
          capturedBody = utf8.decode(req.bodyBytes);
          return http.Response.bytes(
            utf8.encode('''
<html><body>
  <ul class="search-list">
    <li><a href="/book/888.htm">道诡异仙</a><span class="auth">狐尾的笔</span></li>
  </ul>
</body></html>'''),
            200,
            headers: {
              'set-cookie': 'PHPSESSID=abc987; Path=/; HttpOnly, cf_clearance=xyz123; Expires=Thu, 01 Jan 2099 00:00:00 GMT; Path=/',
            },
          );
        }
        if (u.contains('69shuba.test/book/888.htm')) {
          capturedDetailCookie = req.headers['Cookie'];
          return http.Response.bytes(
            utf8.encode('''
<html><body>
  <h1>道诡异仙</h1>
  <div class="chapters"><a href="/txt/888/1.htm">第一章 病房</a></div>
</body></html>'''),
            200,
          );
        }
        return http.Response('404', 404);
      });

      // Unit check relaxed option parser directly
      final parsedOpts = NativeDirectRuntime.parseLegadoRequestOptions(
        "{'charset':'gbk','body':'searchkey=test&searchtype=all','method':'POST', headers: {'X-Test': '1'}}",
      );
      expect(parsedOpts, isNotNull);
      expect(parsedOpts!['method'], 'POST');
      expect(parsedOpts['charset'], 'gbk');
      expect((parsedOpts['headers'] as Map)['X-Test'], '1');

      final runtime = NativeDirectRuntime(client: mockClient);
      final cfg = {
        'bookSourceName': '69测试书源',
        'bookSourceUrl': 'https://69shuba.test',
        'searchUrl':
            "/modules/article/search.php,{'charset':'gbk','body':'searchkey={{key}}&searchtype=all','method':'POST'}",
        'ruleSearch': {
          'bookList': '.search-list li',
          'name': 'a@text',
          'bookUrl': 'a@href',
          'author': '.auth@text',
        },
        'ruleBookInfo': {'name': 'h1@text'},
        'ruleToc': {
          'chapterList': '.chapters a',
          'chapterName': 'text',
          'chapterUrl': 'href',
        },
      };

      final searchRes = await runtime.runLegado(
        config: cfg,
        action: 'search',
        params: {'query': '道诡'},
      );
      expect(capturedMethod, 'POST');
      expect(capturedBody, contains('searchtype=all'));
      final items = searchRes['items'] as List;
      expect(items, hasLength(1));
      expect((items.first as Map)['title'], '道诡异仙');

      // Detail request to same host must automatically carry cookies set during search
      final detailRes = await runtime.runLegado(
        config: cfg,
        action: 'detail',
        params: {'id': 'https://69shuba.test/book/888.htm'},
      );
      expect(capturedDetailCookie, contains('PHPSESSID=abc987'));
      expect(capturedDetailCookie, contains('cf_clearance=xyz123'));
      expect((detailRes['chapters'] as List), hasLength(1));
    });

    test('SourceHealthService persists latency rankings across restart & findAlternateSourcesForTitle streams early', () async {
      SharedPreferences.setMockInitialValues({});
      final health1 = SourceHealthService();
      await health1.initialize();
      health1.recordSuccess('fast_s', latencyMs: 180, itemCount: 15);
      health1.recordSuccess('slow_s', latencyMs: 4200, itemCount: 15);
      health1.recordFailure('dead_s', error: 'timeout', latencyMs: 6000);
      health1.recordFailure('dead_s', error: 'timeout', latencyMs: 6000);
      // Allow async SharedPreferences write to flush
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final health2 = SourceHealthService();
      await health2.initialize();
      expect(health2.recordFor('fast_s').latencyMs, 180);
      expect(health2.recordFor('dead_s').isCircuitOpen, isTrue);

      const sSlow = SourceDefinition(
        id: 'slow_s',
        name: '慢源',
        protocol: SourceProtocol.legado,
        mediaModes: [MediaMode.novel],
        config: {
          'bookSourceUrl': 'https://slow.test',
          'searchUrl': '/s?q={{key}}',
          'ruleSearch': {'bookList': 'li', 'name': 'a@text', 'bookUrl': 'a@href'},
        },
      );
      const sFast = SourceDefinition(
        id: 'fast_s',
        name: '快源',
        protocol: SourceProtocol.legado,
        mediaModes: [MediaMode.novel],
        config: {
          'bookSourceUrl': 'https://fast.test',
          'searchUrl': '/s?q={{key}}',
          'ruleSearch': {'bookList': 'li', 'name': 'a@text', 'bookUrl': 'a@href'},
        },
      );
      const sDead = SourceDefinition(
        id: 'dead_s',
        name: '熔断源',
        protocol: SourceProtocol.legado,
        mediaModes: [MediaMode.novel],
        config: {
          'bookSourceUrl': 'https://dead.test',
          'searchUrl': '/s?q={{key}}',
          'ruleSearch': {'bookList': 'li', 'name': 'a@text', 'bookUrl': 'a@href'},
        },
      );

      final ranked = health2.rankSources([sDead, sSlow, sFast]);
      expect(ranked.first.id, 'fast_s');
      expect(ranked.any((s) => s.id == 'dead_s'), isFalse);

      // Verify early-return streaming: fast source responds immediately while slow stalls
      final mockClient = MockClient((req) async {
        if (req.url.host == 'fast.test') {
          return http.Response.bytes(
            utf8.encode('<ul><li><a href="/b/1">诡秘之主</a></li></ul>'),
            200,
          );
        }
        await Future<void>.delayed(const Duration(seconds: 3));
        return http.Response.bytes(
          utf8.encode('<ul><li><a href="/b/2">诡秘之主</a></li></ul>'),
          200,
        );
      });
      final rt = MediaRuntimeClient(client: mockClient, health: health2);
      var firstHitMs = -1;
      final sw = Stopwatch()..start();
      final matches = await rt.findAlternateSourcesForTitle(
        [sSlow, sFast],
        title: '诡秘之主',
        mode: MediaMode.novel,
        stopAfterMatches: 1,
        onMatch: (_) {
          if (firstHitMs < 0) firstHitMs = sw.elapsedMilliseconds;
        },
      );
      sw.stop();
      expect(matches, hasLength(1));
      expect(matches.first.sourceId, 'fast_s');
      expect(firstHitMs, lessThan(800));
      expect(sw.elapsedMilliseconds, lessThan(800));
    });
  });

  group('NovelTtsService queue, paragraph advancement & sleep timer', () {
    test('segments chapters skipping illustrations, advances paragraphs, and fires chapter finish', () async {
      final driver = _FakeTtsDriver();
      final tts = NovelTtsService(driver: driver);
      var chapterEnded = false;
      tts.onChapterFinished = () => chapterEnded = true;

      await tts.startChapter(
        chapterTitle: '第一章 开始',
        paragraphs: const [
          '第一段正文。',
          '<!--image-->https://example.test/cover.jpg<!--image-->',
          '第二段正文。',
        ],
      );

      expect(tts.isPlaying, isTrue);
      expect(tts.totalSegments, 3);
      expect(driver.spokenTexts, ['第一章 开始']);

      driver.completeCurrent();
      await Future<void>.delayed(Duration.zero);
      expect(driver.spokenTexts, ['第一章 开始', '第一段正文。']);
      expect(tts.currentParagraphIndex, 0);

      await tts.setSpeed(1.5);
      expect(driver.lastRate, 1.5);

      driver.completeCurrent();
      await Future<void>.delayed(Duration.zero);
      expect(driver.spokenTexts.last, '第二段正文。');
      expect(tts.currentParagraphIndex, 2);

      driver.completeCurrent();
      await Future<void>.delayed(Duration.zero);
      expect(chapterEnded, isTrue);
      expect(tts.isPlaying, isFalse);

      tts.dispose();
    });
  });

  group('Dedicated Light Novel catalog & Wenku8 adapter', () {
    test('identifies dedicated light-novel sources, parses Wenku8 intro/covers, and loads Bangumi light novels', () async {
      const wenkuSrc = SourceDefinition(
        id: 'w1',
        name: '轻小说文库',
        protocol: SourceProtocol.wenku8,
        mediaModes: [MediaMode.novel],
      );
      const lnLegado = SourceDefinition(
        id: 'ln1',
        name: '哔哩轻小说',
        protocol: SourceProtocol.legado,
        mediaModes: [MediaMode.novel],
        config: {'bookSourceUrl': 'https://www.linovelib.com'},
      );
      const webNovel = SourceDefinition(
        id: 'wn1',
        name: '笔趣阁',
        protocol: SourceProtocol.legado,
        mediaModes: [MediaMode.novel],
        config: {'bookSourceUrl': 'https://www.biquge.test'},
      );
      expect(Wenku8SourceAdapter.isDedicatedLightNovelSource(wenkuSrc), isTrue);
      expect(Wenku8SourceAdapter.isDedicatedLightNovelSource(lnLegado), isTrue);
      expect(Wenku8SourceAdapter.isDedicatedLightNovelSource(webNovel), isFalse);

      const xml = '''
<result>
  <item aid="2731">
    <data name="Title" value="孤单一人异世界攻略"/>
    <data name="Author" value="五示正司"/>
    <data name="BookStatus" value="连载中"/>
    <data name="Tags" value="穿越 奇幻 冒险"/>
  </item>
</result>''';
      final parsed = Wenku8SourceAdapter.parseSearchXml(xml, source: wenkuSrc);
      expect(parsed, hasLength(1));
      expect(parsed.first.coverUrl, 'https://img.wenku8.com/image/2/2731/2731s.jpg');
      expect(parsed.first.remoteId, '2731');
      expect(parsed.first.detailLoaded, isFalse);
      expect(Wenku8SourceAdapter.parseIntroXml('<intro>  高中生遥的异世界物语  </intro>'), '高中生遥的异世界物语');

      final mockClient = MockClient((req) async {
        expect(req.method, 'POST');
        expect(req.url.path, '/v0/search/subjects');
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'total': 15804,
              'data': [
                {
                  'id': 101114,
                  'name': '無職転生',
                  'name_cn': '无职转生',
                  'summary': '转生到剑与魔法的世界。',
                  'date': '2014-01-23',
                  'rating': {'score': 8.2},
                  'meta_tags': ['日本', '小说', '奇幻', '已完结'],
                  'images': {'large': 'https://lain.bgm.tv/pic/cover/l/test.jpg'},
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final catalog = PublicCatalogService(client: mockClient);
      final lightNovels = await catalog.fetchBangumiLightNovels(sort: 'heat');
      expect(lightNovels, hasLength(1));
      expect(lightNovels.first.title, '无职转生');
      expect(lightNovels.first.sourceId, 'public_light_novel');
      expect(lightNovels.first.isComplete, isTrue);
    });
  });
}

class _FakeTtsDriver implements TtsPlatformDriver {
  void Function(String utteranceId)? _onStart;
  void Function(String utteranceId)? _onDone;
  final List<String> spokenTexts = [];
  String? _lastId;
  double lastRate = 1.0;

  @override
  void setCallbacks({
    void Function(String utteranceId)? onStart,
    void Function(String utteranceId)? onDone,
    void Function(String utteranceId, String message)? onError,
  }) {
    _onStart = onStart;
    _onDone = onDone;
  }

  void completeCurrent() {
    final id = _lastId;
    if (id != null) _onDone?.call(id);
  }

  @override
  Future<List<TtsEngineInfo>> listEngines() async => const [];

  @override
  Future<List<TtsVoiceInfo>> listVoices({String? engineId}) async => const [];

  @override
  Future<String?> setEngine(String engineId) async => engineId;

  @override
  Future<void> setVoice(String voiceId) async {}

  @override
  Future<bool> speak({
    required String text,
    required String utteranceId,
    required double rate,
    String? engineId,
    String? voiceId,
  }) async {
    spokenTexts.add(text);
    _lastId = utteranceId;
    lastRate = rate;
    _onStart?.call(utteranceId);
    return true;
  }

  @override
  Future<void> stop() async {
    _lastId = null;
  }

  @override
  Future<bool> openSystemSettings() async => true;

  @override
  void dispose() {}
}
