import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../models/archive_item.dart';
import '../models/media_mode.dart';
import 'hpp_runtime_client.dart';
import 'remote_image_headers.dart';

/// Public, copyright-safe metadata catalogs that decouple "clean, fast, HD
/// discovery walls" from volatile third-party playback sources:
/// - **Anime**: Bangumi (`api.bgm.tv/calendar`) daily airing schedule
/// - **Video**: Douban (`movie.douban.com/j/search_subjects`) hot films & TV
///
/// Clicking any entry opens [MediaPlayerPage] and concurrently resolves
/// matching streams across all user-imported Video/Anime sources.
class PublicCatalogService {
  PublicCatalogService({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  static const _cacheTtl = Duration(minutes: 15);
  static const _mobileUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  static const _palettes = [
    (Color(0xFF1F242B), Color(0xFF566375)),
    (Color(0xFF283A3E), Color(0xFF6B8A91)),
    (Color(0xFF3E2D28), Color(0xFF8C695B)),
    (Color(0xFF2B3A2E), Color(0xFF6B856E)),
    (Color(0xFF1F2735), Color(0xFF5D769C)),
    (Color(0xFF3A2838), Color(0xFF9C7097)),
  ];

  final Map<String, ({DateTime at, List<MediaArchiveItem> items})> _cache = {};

  Uri _fetchUri(String rawUrl) {
    if (kIsWeb) {
      final base = HppRuntimeClient.configuredRuntimeBase.isNotEmpty
          ? Uri.parse(HppRuntimeClient.configuredRuntimeBase)
          : Uri.base;
      return base.resolve(
        '/api/proxy/fetch?url=${Uri.encodeQueryComponent(rawUrl)}',
      );
    }
    return Uri.parse(rawUrl);
  }

  String _coverUri(String rawUrl, {Map<String, String> headers = const {}}) {
    final clean = rawUrl.trim();
    if (clean.isEmpty) return '';
    if (kIsWeb) {
      final base = HppRuntimeClient.configuredRuntimeBase.isNotEmpty
          ? Uri.parse(HppRuntimeClient.configuredRuntimeBase)
          : Uri.base;
      final q = StringBuffer(
        '/api/proxy/image?url=${Uri.encodeQueryComponent(clean)}',
      );
      if (headers.isNotEmpty) {
        q.write('&headers=${Uri.encodeQueryComponent(jsonEncode(headers))}');
      }
      return base.resolve(q.toString()).toString();
    }
    if (headers.isNotEmpty) {
      RemoteImageHeaders.register(clean, headers);
    }
    return clean;
  }

  /// Fetch Bangumi's public daily anime broadcast calendar (`api.bgm.tv/calendar`).
  /// Orders today's weekday shows first so active seasonal anime lead the rack.
  Future<List<MediaArchiveItem>> fetchBangumiCalendar({
    bool forceRefresh = false,
  }) async {
    const cacheKey = 'bangumi_calendar';
    final cached = _cache[cacheKey];
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.items;
    }

    const url = 'https://api.bgm.tv/calendar';
    final res = await _client
        .get(
          _fetchUri(url),
          headers: const {'User-Agent': 'OmniArchive/1.0 (https://bgm.tv)'},
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw FormatException('Bangumi 放送表请求失败 (HTTP ${res.statusCode})');
    }

    final decoded = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
    if (decoded is! List) {
      throw const FormatException('Bangumi 放送表格式异常');
    }

    final todayWeekday = DateTime.now().weekday; // 1=Mon..7=Sun
    final days = [
      for (final d in decoded)
        if (d is Map) Map<String, dynamic>.from(d),
    ];
    // Rotate list so today's airing shows come first
    days.sort((a, b) {
      final aId = ((a['weekday'] as Map?)?['id'] as num?)?.toInt() ?? 1;
      final bId = ((b['weekday'] as Map?)?['id'] as num?)?.toInt() ?? 1;
      final aDist = (aId - todayWeekday + 7) % 7;
      final bDist = (bId - todayWeekday + 7) % 7;
      return aDist.compareTo(bDist);
    });

    final items = <MediaArchiveItem>[];
    final seen = <String>{};
    for (final day in days) {
      final weekdayLabel =
          (day['weekday'] as Map?)?['cn']?.toString().trim() ?? '新番';
      final rawItems = day['items'] as List? ?? const [];
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final idStr = raw['id']?.toString() ?? '';
        if (idStr.isEmpty || !seen.add(idStr)) continue;
        final nameCn = raw['name_cn']?.toString().trim() ?? '';
        final nameJp = raw['name']?.toString().trim() ?? '';
        final title = nameCn.isNotEmpty ? nameCn : nameJp;
        if (title.isEmpty) continue;
        final images = raw['images'] as Map?;
        final rawCover =
            images?['large']?.toString() ??
            images?['common']?.toString() ??
            images?['medium']?.toString() ??
            '';
        final score = ((raw['rating'] as Map?)?['score'] as num?)?.toDouble();
        final airDate = raw['air_date']?.toString().trim() ?? '';
        final summary = raw['summary']?.toString().trim() ?? '';
        final palette = _palettes[title.hashCode.abs() % _palettes.length];

        items.add(
          MediaArchiveItem(
            id: 'public_bgm_$idStr',
            numericCode: 80000 + (idStr.hashCode.abs() % 19000),
            mode: MediaMode.anime,
            title: title,
            creator: nameJp.isNotEmpty && nameJp != title ? nameJp : 'Bangumi 新番',
            sourceId: 'public_bangumi',
            sourceLabel: 'Bangumi 新番表',
            statusLabel: weekdayLabel,
            badge: score != null && score > 0
                ? '★ ${score.toStringAsFixed(1)}'
                : weekdayLabel,
            description: summary.isNotEmpty
                ? summary
                : 'Bangumi 每日放送表（$weekdayLabel${airDate.isNotEmpty ? ' · 首播 $airDate' : ''}），点击自动全网检索已导入动漫源播放。',
            tags: [
              weekdayLabel,
              if (airDate.length >= 4) '${airDate.substring(0, 4)}新番',
              'Bangumi',
            ],
            coverUrl: rawCover.isNotEmpty
                ? _coverUri(rawCover, headers: const {'Referer': 'https://bgm.tv/'})
                : null,
            accentColor: palette.$1,
            secondaryColor: palette.$2,
            year: airDate.length >= 4 ? airDate.substring(0, 4) : '',
            rating: score != null && score > 0 ? score.toStringAsFixed(1) : '',
            remoteId: idStr,
            detailLoaded: false,
          ),
        );
      }
    }

    _cache[cacheKey] = (at: DateTime.now(), items: items);
    return items;
  }

  /// Fetch Douban's public hot movies & TV series (`movie.douban.com/j/search_subjects`).
  Future<List<MediaArchiveItem>> fetchDoubanHot({
    bool forceRefresh = false,
  }) async {
    const cacheKey = 'douban_hot';
    final cached = _cache[cacheKey];
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.items;
    }

    const headers = {
      'User-Agent': _mobileUa,
      'Referer': 'https://movie.douban.com/',
    };
    const movieUrl =
        'https://movie.douban.com/j/search_subjects?type=movie&tag=%E7%83%AD%E9%97%A8&page_limit=20&page_start=0';
    const tvUrl =
        'https://movie.douban.com/j/search_subjects?type=tv&tag=%E7%83%AD%E9%97%A8&page_limit=20&page_start=0';

    final responses = await Future.wait([
      _client
          .get(_fetchUri(movieUrl), headers: headers)
          .timeout(const Duration(seconds: 12))
          .catchError((_) => http.Response('', 500)),
      _client
          .get(_fetchUri(tvUrl), headers: headers)
          .timeout(const Duration(seconds: 12))
          .catchError((_) => http.Response('', 500)),
    ]);

    List<MediaArchiveItem> parseSubjects(http.Response res, String kindLabel) {
      if (res.statusCode < 200 || res.statusCode >= 300 || res.bodyBytes.isEmpty) {
        return const [];
      }
      try {
        final decoded = jsonDecode(
          utf8.decode(res.bodyBytes, allowMalformed: true),
        );
        final list = (decoded is Map ? decoded['subjects'] : null) as List?;
        if (list == null) return const [];
        final out = <MediaArchiveItem>[];
        for (final raw in list) {
          if (raw is! Map) continue;
          final idStr = raw['id']?.toString() ?? '';
          final title = raw['title']?.toString().trim() ?? '';
          if (idStr.isEmpty || title.isEmpty) continue;
          final rate = raw['rate']?.toString().trim() ?? '';
          final epInfo = raw['episodes_info']?.toString().trim() ?? '';
          final rawCover = raw['cover']?.toString().trim() ?? '';
          final palette = _palettes[title.hashCode.abs() % _palettes.length];
          out.add(
            MediaArchiveItem(
              id: 'public_db_$idStr',
              numericCode: 70000 + (idStr.hashCode.abs() % 19000),
              mode: MediaMode.video,
              title: title,
              creator: '豆瓣热门 · $kindLabel',
              sourceId: 'public_douban',
              sourceLabel: '豆瓣热榜',
              statusLabel: epInfo.isNotEmpty ? epInfo : kindLabel,
              badge: rate.isNotEmpty ? '★ $rate' : kindLabel,
              description:
                  '豆瓣热门$kindLabel${rate.isNotEmpty ? '（豆瓣 $rate 分）' : ''}${epInfo.isNotEmpty ? ' · $epInfo' : ''}，点击自动并发匹配已导入影视源的纯净播放线路。',
              tags: [kindLabel, if (epInfo.isNotEmpty) epInfo, '豆瓣热榜'],
              coverUrl: rawCover.isNotEmpty
                  ? _coverUri(
                      rawCover,
                      headers: const {'Referer': 'https://movie.douban.com/'},
                    )
                  : null,
              accentColor: palette.$1,
              secondaryColor: palette.$2,
              rating: rate,
              remoteId: idStr,
              detailLoaded: false,
            ),
          );
        }
        return out;
      } catch (_) {
        return const [];
      }
    }

    final movies = parseSubjects(responses[0], '电影');
    final tvs = parseSubjects(responses[1], '剧集');
    final interleaved = <MediaArchiveItem>[];
    final maxLen = movies.length > tvs.length ? movies.length : tvs.length;
    for (var i = 0; i < maxLen; i++) {
      if (i < tvs.length) interleaved.add(tvs[i]);
      if (i < movies.length) interleaved.add(movies[i]);
    }
    if (interleaved.isEmpty) {
      throw const FormatException('豆瓣热榜暂时无响应');
    }
    _cache[cacheKey] = (at: DateTime.now(), items: interleaved);
    return interleaved;
  }

  /// Fetch Qidian Mobile public novel rankings (`yuepiao` 月票榜 / `hotsales` 畅销榜 /
  /// `readindex` 阅读指数榜) with crisp covers, authors, rank badges & word counts.
  Future<List<MediaArchiveItem>> fetchQidianNovelRank({
    String rankType = 'yuepiao',
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'qidian_rank_$rankType';
    final cached = _cache[cacheKey];
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.items;
    }

    final rankLabel = switch (rankType) {
      'hotsales' => '起点畅销榜',
      'readindex' => '起点热读榜',
      _ => '起点月票榜',
    };
    final url = 'https://m.qidian.com/rank/$rankType';
    final res = await _client
        .get(
          _fetchUri(url),
          headers: const {
            'User-Agent': _mobileUa,
            'Referer': 'https://m.qidian.com/',
          },
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw FormatException('$rankLabel 请求失败 (HTTP ${res.statusCode})');
    }

    final html = utf8.decode(res.bodyBytes, allowMalformed: true);
    final records = _extractQidianRecords(html);
    if (records.isEmpty) {
      throw FormatException('$rankLabel 暂未解析到榜单数据');
    }

    final items = <MediaArchiveItem>[];
    for (var i = 0; i < records.length; i++) {
      final r = records[i];
      final bid = r['bid']?.toString().trim() ?? '';
      final title = r['bName']?.toString().trim() ?? '';
      if (bid.isEmpty || title.isEmpty) continue;
      final author = r['bAuth']?.toString().trim() ?? '未知作者';
      final rankNum = (r['rankNum'] as num?)?.toInt() ?? (i + 1);
      final rankCnt = r['rankCnt']?.toString().trim() ?? '';
      final cat = r['cat']?.toString().trim() ?? '';
      final subCat = r['subCat']?.toString().trim() ?? '';
      final cnt = r['cnt']?.toString().trim() ?? '';
      final desc = r['desc']?.toString().trim() ?? '';
      final coverRaw = 'https://bookcover.yuewen.com/qdbimg/349573/$bid/180';
      final palette = _palettes[title.hashCode.abs() % _palettes.length];
      final rankTag = 'TOP ${rankNum.toString().padLeft(2, '0')}';

      items.add(
        MediaArchiveItem(
          id: 'public_qd_${rankType}_$bid',
          numericCode: 10000 + (bid.hashCode.abs() % 19000),
          mode: MediaMode.novel,
          title: title,
          creator: author,
          sourceId: 'public_qidian_$rankType',
          sourceLabel: rankLabel,
          statusLabel: [
            if (rankCnt.isNotEmpty) rankCnt,
            if (cat.isNotEmpty) cat,
            if (cnt.isNotEmpty) cnt,
          ].join(' · '),
          badge: rankTag,
          description: desc.isNotEmpty
              ? desc
              : '$rankLabel 第 $rankNum 名（$author），点击自动匹配已导入小说源目录与正文。',
          tags: [
            rankTag,
            if (cat.isNotEmpty) cat,
            if (subCat.isNotEmpty && subCat != cat) subCat,
            if (cnt.isNotEmpty) cnt,
          ],
          coverUrl: coverRaw,
          accentColor: palette.$1,
          secondaryColor: palette.$2,
          rating: rankCnt,
          remoteId: bid,
          detailLoaded: false,
        ),
      );
    }

    _cache[cacheKey] = (at: DateTime.now(), items: items);
    return items;
  }

  static List<Map<String, dynamic>> _extractQidianRecords(String html) {
    final anchor = RegExp(r'"records"\s*:\s*\[').firstMatch(html);
    if (anchor == null) return const [];
    final start = html.indexOf('[', anchor.start);
    if (start < 0) return const [];
    var depth = 0;
    var inStr = false;
    var escaped = false;
    var end = -1;
    for (var i = start; i < html.length; i++) {
      final ch = html[i];
      if (inStr) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inStr = false;
        }
        continue;
      }
      if (ch == '"') {
        inStr = true;
      } else if (ch == '[') {
        depth++;
      } else if (ch == ']') {
        depth--;
        if (depth == 0) {
          end = i + 1;
          break;
        }
      }
    }
    if (end <= start) return const [];
    try {
      final decoded = jsonDecode(html.substring(start, end));
      if (decoded is List) {
        return [
          for (final e in decoded)
            if (e is Map) Map<String, dynamic>.from(e),
        ];
      }
    } catch (_) {}
    return const [];
  }

  /// Fetch Douban public Hot Fiction ranking (`book_fiction` / `book_top250`).
  Future<List<MediaArchiveItem>> fetchDoubanNovelRank({
    String collection = 'book_fiction',
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'douban_novel_$collection';
    final cached = _cache[cacheKey];
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.items;
    }

    final url =
        'https://m.douban.com/rexxar/api/v2/subject_collection/$collection/items?start=0&count=24';
    final res = await _client
        .get(
          _fetchUri(url),
          headers: const {
            'User-Agent': _mobileUa,
            'Referer': 'https://m.douban.com/book/',
          },
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw FormatException('豆瓣小说榜请求失败 (HTTP ${res.statusCode})');
    }

    final decoded = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
    final list = (decoded is Map ? decoded['subject_collection_items'] : null)
        as List?;
    if (list == null || list.isEmpty) {
      throw const FormatException('豆瓣小说榜暂未返回条目');
    }

    final items = <MediaArchiveItem>[];
    for (var i = 0; i < list.length; i++) {
      final raw = list[i];
      if (raw is! Map) continue;
      final idStr = raw['id']?.toString().trim() ?? '${i + 1}';
      final title = raw['title']?.toString().trim() ?? '';
      if (title.isEmpty) continue;
      final info = raw['info']?.toString().trim() ?? '';
      final author = info.contains('/') ? info.split('/').first.trim() : info;
      final ratingVal = ((raw['rating'] as Map?)?['value'] as num?)?.toDouble();
      final rawCover = (raw['cover'] as Map?)?['url']?.toString().trim() ?? '';
      final desc = raw['card_subtitle']?.toString().trim() ??
          raw['description']?.toString().trim() ??
          '';
      final palette = _palettes[title.hashCode.abs() % _palettes.length];
      final rankTag = 'TOP ${(i + 1).toString().padLeft(2, '0')}';

      items.add(
        MediaArchiveItem(
          id: 'public_dbbook_${collection}_$idStr',
          numericCode: 15000 + (idStr.hashCode.abs() % 14000),
          mode: MediaMode.novel,
          title: title,
          creator: author.isNotEmpty ? author : '豆瓣读书',
          sourceId: 'public_douban_book',
          sourceLabel: '豆瓣热门小说',
          statusLabel: ratingVal != null && ratingVal > 0
              ? '豆瓣 ★ ${ratingVal.toStringAsFixed(1)}'
              : '豆瓣小说榜',
          badge: rankTag,
          description: desc.isNotEmpty
              ? desc
              : '豆瓣热门虚构小说榜第 ${i + 1} 名（$info），点击自动匹配已导入小说源阅读。',
          tags: [
            rankTag,
            if (ratingVal != null && ratingVal > 0)
              '★ ${ratingVal.toStringAsFixed(1)}',
            '豆瓣小说',
          ],
          coverUrl: rawCover.isNotEmpty
              ? _coverUri(
                  rawCover,
                  headers: const {'Referer': 'https://m.douban.com/'},
                )
              : null,
          accentColor: palette.$1,
          secondaryColor: palette.$2,
          rating: ratingVal != null && ratingVal > 0
              ? ratingVal.toStringAsFixed(1)
              : '',
          remoteId: idStr,
          detailLoaded: false,
        ),
      );
    }

    _cache[cacheKey] = (at: DateTime.now(), items: items);
    return items;
  }

  /// Fetch dedicated Japanese Light Novel catalog from Bangumi's official
  /// Search API (`type=1` Books, `tag=["轻小说"]`) supporting sub-sorts:
  /// - `heat`: 热门轻小说
  /// - `rank`: 轻小说评分榜
  /// - `date`: 最新连载
  /// - `anime`: 动画化原作 (`tag=["轻小说", "动画化"]`)
  Future<List<MediaArchiveItem>> fetchBangumiLightNovels({
    String sort = 'heat',
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'bangumi_light_novel_$sort';
    final cached = _cache[cacheKey];
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.items;
    }

    final isAnimeAdapt = sort == 'anime';
    final apiSort = switch (sort) {
      'rank' => 'rank',
      'date' => 'match',
      _ => 'heat',
    };
    final tags = isAnimeAdapt ? const ['轻小说', '动画化'] : const ['轻小说'];
    final sortLabel = switch (sort) {
      'rank' => '轻小说评分榜',
      'date' => '轻小说新作',
      'anime' => '动画化轻小说',
      _ => '热门轻小说',
    };

    List<dynamic>? list;
    try {
      const searchUrl = 'https://api.bgm.tv/v0/search/subjects?limit=25&offset=0';
      final body = jsonEncode({
        'sort': apiSort,
        'filter': {
          'type': [1],
          'tag': tags,
        },
      });
      final res = await _client
          .post(
            _fetchUri(searchUrl),
            headers: const {
              'Content-Type': 'application/json',
              'User-Agent': 'KuraArchive/1.0 (https://bgm.tv)',
            },
            body: body,
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(
          utf8.decode(res.bodyBytes, allowMalformed: true),
        );
        if (decoded is Map && decoded['data'] is List) {
          list = decoded['data'] as List;
        }
      }
    } catch (_) {
      // Fall through to GET subject catalog fallback below.
    }

    // Fallback to public GET subjects catalog if POST search fails (e.g. proxy restriction).
    if (list == null || list.isEmpty) {
      final fallback = await fetchBangumiNovelRank(forceRefresh: forceRefresh);
      final relabeled = [
        for (final it in fallback)
          it.copyWith(
            sourceId: 'public_light_novel',
            sourceLabel: sortLabel,
          ),
      ];
      _cache[cacheKey] = (at: DateTime.now(), items: relabeled);
      return relabeled;
    }

    final items = <MediaArchiveItem>[];
    for (var i = 0; i < list.length; i++) {
      final raw = list[i];
      if (raw is! Map) continue;
      final idStr = raw['id']?.toString() ?? '';
      final nameCn = raw['name_cn']?.toString().trim() ?? '';
      final nameOrig = raw['name']?.toString().trim() ?? '';
      final title = nameCn.isNotEmpty ? nameCn : nameOrig;
      if (idStr.isEmpty || title.isEmpty) continue;
      final images = raw['images'] as Map?;
      final rawCover =
          images?['large']?.toString() ??
          images?['common']?.toString() ??
          images?['medium']?.toString() ??
          '';
      final rating = raw['rating'] as Map?;
      final score = (rating?['score'] as num?)?.toDouble();
      final summary = raw['summary']?.toString().trim() ?? '';
      final metaTags = raw['meta_tags'] is List
          ? [for (final t in raw['meta_tags'] as List) t.toString().trim()]
          : const <String>[];
      final dateStr = raw['date']?.toString().trim() ?? '';
      final isComplete = metaTags.any((t) => t.contains('完结'));
      final palette = _palettes[title.hashCode.abs() % _palettes.length];
      final rankTag = 'LN ${(i + 1).toString().padLeft(2, '0')}';

      items.add(
        MediaArchiveItem(
          id: 'public_ln_${sort}_$idStr',
          numericCode: 20000 + (idStr.hashCode.abs() % 19000),
          mode: MediaMode.novel,
          title: title,
          creator: nameOrig.isNotEmpty && nameOrig != title
              ? nameOrig
              : '日本轻小说',
          sourceId: 'public_light_novel',
          sourceLabel: sortLabel,
          statusLabel: [
            if (isComplete) '已完结' else '轻小说',
            if (score != null && score > 0) '★ ${score.toStringAsFixed(1)}',
          ].join(' · '),
          isComplete: isComplete,
          year: dateStr.length >= 4 ? dateStr.substring(0, 4) : '',
          rating: score != null && score > 0 ? score.toStringAsFixed(1) : '',
          badge: rankTag,
          description: summary.isNotEmpty
              ? summary
              : '$sortLabel 第 ${i + 1} 位，点击优先匹配已导入的轻小说文库 / 轻小说书源阅读。',
          tags: [
            '轻小说',
            for (final t in metaTags.where((x) => x.isNotEmpty && x != '小说').take(4))
              t,
          ],
          coverUrl: rawCover.isNotEmpty
              ? _coverUri(rawCover, headers: const {'Referer': 'https://bgm.tv/'})
              : null,
          accentColor: palette.$1,
          secondaryColor: palette.$2,
          remoteId: idStr,
          detailLoaded: false,
        ),
      );
    }

    _cache[cacheKey] = (at: DateTime.now(), items: items);
    return items;
  }

  /// Fetch Bangumi's public high-rated Light Novel / Novel ranking (`type=1&cat=1002&sort=rank`).
  Future<List<MediaArchiveItem>> fetchBangumiNovelRank({
    bool forceRefresh = false,
  }) async {
    const cacheKey = 'bangumi_novel_rank';
    final cached = _cache[cacheKey];
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.items;
    }

    const url =
        'https://api.bgm.tv/v0/subjects?type=1&cat=1002&sort=rank&limit=25&offset=0';
    final res = await _client
        .get(
          _fetchUri(url),
          headers: const {'User-Agent': 'OmniArchive/1.0 (https://bgm.tv)'},
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw FormatException('Bangumi 轻小说榜请求失败 (HTTP ${res.statusCode})');
    }

    final decoded = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
    final list = (decoded is Map ? decoded['data'] : null) as List?;
    if (list == null || list.isEmpty) {
      throw const FormatException('Bangumi 轻小说榜为空');
    }

    final items = <MediaArchiveItem>[];
    for (var i = 0; i < list.length; i++) {
      final raw = list[i];
      if (raw is! Map) continue;
      final idStr = raw['id']?.toString() ?? '';
      final nameCn = raw['name_cn']?.toString().trim() ?? '';
      final nameOrig = raw['name']?.toString().trim() ?? '';
      final title = nameCn.isNotEmpty ? nameCn : nameOrig;
      if (idStr.isEmpty || title.isEmpty) continue;
      final images = raw['images'] as Map?;
      final rawCover =
          images?['large']?.toString() ??
          images?['common']?.toString() ??
          images?['medium']?.toString() ??
          '';
      final rating = raw['rating'] as Map?;
      final score = (rating?['score'] as num?)?.toDouble();
      final summary = raw['summary']?.toString().trim() ?? '';
      final palette = _palettes[title.hashCode.abs() % _palettes.length];
      final rankTag = 'TOP ${(i + 1).toString().padLeft(2, '0')}';

      items.add(
        MediaArchiveItem(
          id: 'public_bgmn_$idStr',
          numericCode: 18000 + (idStr.hashCode.abs() % 11000),
          mode: MediaMode.novel,
          title: title,
          creator: nameOrig.isNotEmpty && nameOrig != title
              ? nameOrig
              : 'Bangumi 高分小说',
          sourceId: 'public_bangumi_novel',
          sourceLabel: '高分小说榜',
          statusLabel: score != null && score > 0
              ? 'BGM ★ ${score.toStringAsFixed(1)}'
              : 'Bangumi 小说榜',
          badge: rankTag,
          description: summary.isNotEmpty
              ? summary
              : 'Bangumi 高分小说榜第 ${i + 1} 名，点击自动检索已导入轻小说/网文书源阅读。',
          tags: [
            rankTag,
            if (score != null && score > 0) '★ ${score.toStringAsFixed(1)}',
            '轻小说 / 文学',
          ],
          coverUrl: rawCover.isNotEmpty
              ? _coverUri(rawCover, headers: const {'Referer': 'https://bgm.tv/'})
              : null,
          accentColor: palette.$1,
          secondaryColor: palette.$2,
          rating: score != null && score > 0 ? score.toStringAsFixed(1) : '',
          remoteId: idStr,
          detailLoaded: false,
        ),
      );
    }

    _cache[cacheKey] = (at: DateTime.now(), items: items);
    return items;
  }
}
