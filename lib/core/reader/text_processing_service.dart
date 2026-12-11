import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum TextScriptMode {
  original('原版'),
  simplified('简体'),
  traditional('繁体');

  const TextScriptMode(this.label);
  final String label;
}

/// Content purification / replacement rule inspired by 笔书阁 (`ReplaceRuleActivity`)
/// and Legado replace rules.
@immutable
class TextReplaceRule {
  const TextReplaceRule({
    required this.id,
    required this.name,
    required this.pattern,
    this.replacement = '',
    this.isRegex = true,
    this.enabled = true,
  });

  final String id;
  final String name;
  final String pattern;
  final String replacement;
  final bool isRegex;
  final bool enabled;

  TextReplaceRule copyWith({
    String? name,
    String? pattern,
    String? replacement,
    bool? isRegex,
    bool? enabled,
  }) => TextReplaceRule(
    id: id,
    name: name ?? this.name,
    pattern: pattern ?? this.pattern,
    replacement: replacement ?? this.replacement,
    isRegex: isRegex ?? this.isRegex,
    enabled: enabled ?? this.enabled,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'pattern': pattern,
    'replacement': replacement,
    'isRegex': isRegex,
    'enabled': enabled,
  };

  factory TextReplaceRule.fromJson(Map<String, dynamic> json) =>
      TextReplaceRule(
        id: json['id']?.toString() ?? 'rule_${DateTime.now().microsecondsSinceEpoch}',
        name: json['name']?.toString() ?? '自定义净化规则',
        pattern: json['pattern']?.toString() ?? '',
        replacement: json['replacement']?.toString() ?? '',
        isRegex: json['isRegex'] as bool? ?? true,
        enabled: json['enabled'] as bool? ?? true,
      );
}

/// Local TXT TOC chapter-splitting rule preset inspired by 笔书阁 `txtTocRule.json`.
@immutable
class TxtTocRule {
  const TxtTocRule({
    required this.id,
    required this.name,
    required this.pattern,
  });

  final String id;
  final String name;
  final String pattern;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'pattern': pattern,
  };

  factory TxtTocRule.fromJson(Map<String, dynamic> json) => TxtTocRule(
    id: json['id']?.toString() ?? 'toc_${DateTime.now().microsecondsSinceEpoch}',
    name: json['name']?.toString() ?? 'TXT 分章规则',
    pattern: (json['pattern'] ?? json['rule'] ?? '').toString(),
  );

  static const List<TxtTocRule> builtInRules = [
    TxtTocRule(
      id: 'cn_standard',
      name: '中文标准章节（第X章/回/节/卷/话）',
      pattern:
          r'^[ \t\u3000]*(第[零一二三四五六七八九十百千万两0-9]+[章节回卷集幕话部][^\n]{0,40})$',
    ),
    TxtTocRule(
      id: 'cn_special',
      name: '序章 / 楔子 / 番外 / 后记',
      pattern:
          r'^[ \t\u3000]*((?:序章|序言|楔子|引子|尾声|终章|后记|番外|外传|间章|幕间)[^\n]{0,36})$',
    ),
    TxtTocRule(
      id: 'en_chapter',
      name: '英文 Chapter / Volume / Episode',
      pattern:
          r'^[ \t]*((?:Chapter|Ch\.|Volume|Vol\.|Part|Episode|Ep\.)\s*[0-9IVXivx]+[^\n]{0,40})$',
    ),
    TxtTocRule(
      id: 'numeric_heading',
      name: '数字序号标题（001. / 1、）',
      pattern: r'^[ \t\u3000]*([0-9]{1,4}[\.、\s]+[^\n]{1,32})$',
    ),
  ];

  static RegExp buildCombinedMatcher({
    List<TxtTocRule> extraRules = const [],
  }) {
    final valid = <String>[
      for (final r in [...builtInRules, ...extraRules])
        if (r.pattern.trim().isNotEmpty)
          '(?:${r.pattern.trim()})',
    ];
    return RegExp(valid.join('|'), multiLine: true, caseSensitive: false);
  }
}

/// Custom HTTP TTS voice source (compatible with 笔书阁 / Legado `httpTTS.json`).
@immutable
class HttpTtsConfig {
  const HttpTtsConfig({
    required this.id,
    required this.name,
    required this.url,
    this.contentType = 'audio/mpeg',
    this.header = '',
  });

  final String id;
  final String name;
  final String url;
  final String contentType;
  final String header;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'contentType': contentType,
    if (header.isNotEmpty) 'header': header,
  };

  factory HttpTtsConfig.fromJson(Map<String, dynamic> json) => HttpTtsConfig(
    id: json['id']?.toString() ?? 'tts_${json['name'].hashCode.abs()}',
    name: json['name']?.toString() ?? 'HTTP TTS 朗读源',
    url: json['url']?.toString() ?? '',
    contentType: json['contentType']?.toString() ?? 'audio/mpeg',
    header: json['header']?.toString() ?? '',
  );
}

/// Coordinates novel text purification rules & Simplified/Traditional conversion
/// (preserving Wenku8 `<!--image-->...<!--image-->` illustration markers intact).
class TextProcessingService extends ChangeNotifier {
  static const _prefsRulesKey = 'omni_archive_replace_rules_v1';
  static const _prefsScriptKey = 'omni_archive_script_mode_v1';
  static const _prefsTocRulesKey = 'omni_archive_txt_toc_rules_v1';
  static const _prefsHttpTtsKey = 'omni_archive_http_tts_v1';

  static const List<TextReplaceRule> defaultRules = [
    TextReplaceRule(
      id: 'builtin_ads',
      name: '清理常见网文广告水印行',
      pattern:
          r'^.*(?:请记住本书首发域名|天才一秒记住|最新章节请访问|手机版阅读网址|笔趣阁.*?无弹窗|章节错误.*?举报).*$',
      replacement: '',
      isRegex: true,
      enabled: true,
    ),
    TextReplaceRule(
      id: 'builtin_html_entities',
      name: '修复残留 HTML 实体空格',
      pattern: r'&nbsp;|&#160;',
      replacement: ' ',
      isRegex: true,
      enabled: true,
    ),
    TextReplaceRule(
      id: 'builtin_blank_lines',
      name: '压缩多余空行与行首缩进乱码',
      pattern: r'\n{3,}',
      replacement: '\n\n',
      isRegex: true,
      enabled: true,
    ),
  ];

  // High-frequency Traditional -> Simplified CJK dictionary for offline light-novel conversion
  // (inspired by 轻小说文库 OpenCC, zero external native dependency).
  static const String _tradChars =
      '書說學體國時間這個們來對為點裡後發經過動機氣現實開關門問題頭臉聲聽見覺愛夢劍龍戰場圖畫紙頁話語詞詩記譯讀識讓許論設試請謝誰調談講證變買賣貴費資賞賽贏車轉輕載較輪輸軟輝輩辭農邊達違遠適選遺還邁鄰醫釋鐘鋼錢錯錄銀鎖鏡鐵長閃閉閒閣閱隊陽陰陣階際陸險隨隱雙雜離難雲電霧響順須預領頗風飛飯飲飽飾養餘館馬駐駕駛驗驚驟魚鮮鳥鳴鳳鶴麥黃黨齊齒龜'
      '萬與專東絲兩嚴喪個豐臨麗舉義烏樂喬習鄉買亂乾爭事二於虧雲亞產畝親億僅從侖倉儀價眾優會傘偉傳傷倫偽佇佈佔體何餘佛作傭佩佳併來例供依俠侶偵側僑儂侮侯侵便係促俄俊俏俐俗俘保信修俯俱倉倍們倒候倚借倡倦倫值假偉偏做停健側偵偶偷償儲優兒允元充兆先光克免兌黨蘭關興茲養兼獸內岡冊再冒寫軍農冠冬冰沖決況冷准凍凈淒涼凌減湊凜凝幾凡鳳憑凱擊函鑿刀分切刊刑劃列劉則剛創刪別判利刮到制刷券刺刻劑剝劇剩剪副割創劃劇劈劍劑力功加劣助努劫勵勁勞勢勳勻包匆匯區醫十千升午半華協卑卒卓單賣南博卜占卡盧衛卻卷廠廳歷厲壓厭廁廂廈廚廄去縣參又及友雙反發叔取受變敘疊口古句另只叫召叮可台史右葉號司嘆叼吁吃各合吉吊同名後吐向嚇呂嗎君吝吞吟否吧含聽啟吳吵吸吹吻吼呀呆呈告員嗚呢周味呵呼命咀咂咆和詠咒咕咖咱哀品哄哆哇哈哉響啞嘩喲員哥哦哨哩哪哭哮哲哺哼唁唆唇唉唐喚唧唬售唯唱唳唾啃商問啟啞啤啥啦啪喀喂善喇喉喊喋喏喑喔喘喜喝喧喪喬單喲喳喵噴喻嗎嗓嗚嗜嗟嗡嗣嗤嗷嘆嘉嘗嘛嘩嘟嘜嘮嘯嘰嘲嘴嘶撫嘩噓嘿噁器噪噫噬噴噸噹嚇嚎嚏嚐嚕嚮嚴嚶嚷嚼囀囂囊'
      '賊滅進擊靈師異無職業獵殺術戀諜間鋸聖鬥羅蒼終紀約櫻園總寵藥將網遊戲寶貝數碼煉鍊騎藍監獄蓮獨級視詭慶災毀絕歲紅綠貓豬獅藝線結緣續編繪統維罰聯聰腦脫艦節蟲補裝襲覽觀計討訊評該詳誤誘認誕誠課諸諾謀謎護譽';
  static const String _simpChars =
      '书说学体国时间这个们来对为点里后发经过动机气现实开关门问题头脸声听见觉爱梦剑龙战场图画纸页话语词诗记译读识让许论设试请谢谁调谈讲证变买卖贵费资赏赛赢车转轻载较轮输软辉辈辞农边达违远适选遗还迈邻医释钟钢钱错录银锁镜铁长闪闭闲阁阅队阳阴阵阶际陆险随隐双杂离难云电雾响顺须预领颇风飞饭饮饱饰养余馆马驻驾驶验惊骤鱼鲜鸟鸣凤鹤麦黄党齐齿龟'
      '万与专东丝两严丧个丰临丽举义乌乐乔习乡买乱干争事二于亏云亚产亩亲亿仅从仑仓仪价众优会伞伟传伤伦伪伫布占体何余佛作佣佩佳并来例供依侠侣侦侧侨侬侮侯侵便系促俄俊俏俐俗俘保信修俯俱仓倍们倒候倚借倡倦伦值假伟偏做停健侧侦偶偷偿储优儿允元充兆先光克免兑党兰关兴兹养兼兽内冈册再冒写军农冠冬冰冲决况冷准冻净凄凉凌减凑凛凝几凡凤凭凯击函凿刀分切刊刑划列刘则刚创删别判利刮到制刷券刺刻剂剥剧剩剪副割创划剧劈剑剂力功加劣助努劫励劲劳势勋匀包匆汇区医十千升午半华协卑卒卓单卖南博卜占卡卢卫却卷厂厅历厉压厌厕厢厦厨厩去县参又及友双反发叔取受变叙叠口古句另只叫召叮可台史右叶号司叹叼吁吃各合吉吊同名后吐向吓吕吗君吝吞吟否吧含听启吴吵吸吹吻吼呀呆呈告员呜呢周味呵呼命咀咂咆和咏咒咕咖咱哀品哄哆哇哈哉响哑哗哟员哥哦哨哩哪哭哮哲哺哼唁唆唇唉唐唤唧唬售唯唱唳唾啃商问启哑啤啥啦啪喀喂善喇喉喊喋喏喑喔喘喜喝喧丧乔单哟喳喵喷喻吗嗓呜嗜嗟嗡嗣嗤嗷叹嘉尝嘛哗嘟唛唠啸叽嘲嘴嘶抚哗嘘嘿恶器噪噫噬喷吨当吓嚎嚏尝噜向严嘤嚷嚼啭嚣囊'
      '贼灭进击灵师异无职业猎杀术恋谍间锯圣斗罗苍终纪约樱园总宠药将网游戏宝贝数码炼链骑蓝监狱莲独级视诡庆灾毁绝岁红绿猫猪狮艺线结缘续编绘统维罚联聪脑脱舰节虫补装袭览观计讨讯评该详误诱认诞诚课诸诺谋谜护誉';

  static final Map<int, int> _t2sMap = _buildCharMap(_tradChars, _simpChars);
  static final Map<int, int> _s2tMap = _buildCharMap(_simpChars, _tradChars);

  static Map<int, int> _buildCharMap(String from, String to) {
    final fRunes = from.runes.toList();
    final tRunes = to.runes.toList();
    final len = fRunes.length < tRunes.length ? fRunes.length : tRunes.length;
    final map = <int, int>{};
    for (var i = 0; i < len; i++) {
      if (fRunes[i] != tRunes[i]) {
        map.putIfAbsent(fRunes[i], () => tRunes[i]);
      }
    }
    return map;
  }

  final List<TextReplaceRule> _rules = [...defaultRules];
  final List<TxtTocRule> _customTocRules = [];
  final List<HttpTtsConfig> _httpTtsConfigs = [];
  TextScriptMode _scriptMode = TextScriptMode.original;

  List<TextReplaceRule> get rules => List.unmodifiable(_rules);
  List<TxtTocRule> get customTocRules => List.unmodifiable(_customTocRules);
  List<HttpTtsConfig> get httpTtsConfigs => List.unmodifiable(_httpTtsConfigs);
  TextScriptMode get scriptMode => _scriptMode;

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    final savedScript = prefs.getString(_prefsScriptKey);
    if (savedScript != null) {
      _scriptMode = TextScriptMode.values.firstWhere(
        (m) => m.name == savedScript,
        orElse: () => TextScriptMode.original,
      );
    }
    final savedRules = prefs.getString(_prefsRulesKey);
    if (savedRules != null && savedRules.isNotEmpty) {
      try {
        final decoded = jsonDecode(savedRules) as List;
        final parsed = decoded
            .whereType<Map>()
            .map((m) => TextReplaceRule.fromJson(Map<String, dynamic>.from(m)))
            .toList();
        if (parsed.isNotEmpty) {
          _rules
            ..clear()
            ..addAll(parsed);
        }
      } catch (_) {
        // Keep built-in defaults.
      }
    }
    final savedToc = prefs.getString(_prefsTocRulesKey);
    if (savedToc != null && savedToc.isNotEmpty) {
      try {
        final decoded = jsonDecode(savedToc) as List;
        _customTocRules
          ..clear()
          ..addAll(
            decoded.whereType<Map>().map(
              (m) => TxtTocRule.fromJson(Map<String, dynamic>.from(m)),
            ),
          );
      } catch (_) {}
    }
    final savedTts = prefs.getString(_prefsHttpTtsKey);
    if (savedTts != null && savedTts.isNotEmpty) {
      try {
        final decoded = jsonDecode(savedTts) as List;
        _httpTtsConfigs
          ..clear()
          ..addAll(
            decoded.whereType<Map>().map(
              (m) => HttpTtsConfig.fromJson(Map<String, dynamic>.from(m)),
            ),
          );
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> setScriptMode(TextScriptMode next) async {
    if (_scriptMode == next) return;
    _scriptMode = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsScriptKey, next.name);
  }

  Future<void> toggleRule(String id, bool enabled) async {
    final idx = _rules.indexWhere((r) => r.id == id);
    if (idx < 0) return;
    _rules[idx] = _rules[idx].copyWith(enabled: enabled);
    notifyListeners();
    await _persistRules();
  }

  Future<void> addRule(TextReplaceRule rule) async {
    _rules.insert(0, rule);
    notifyListeners();
    await _persistRules();
  }

  Future<void> removeRule(String id) async {
    _rules.removeWhere((r) => r.id == id);
    notifyListeners();
    await _persistRules();
  }

  Future<int> importReplaceRules(List<TextReplaceRule> incoming) async {
    var added = 0;
    for (final r in incoming) {
      if (r.pattern.trim().isEmpty) continue;
      if (_rules.any((e) => e.pattern == r.pattern)) continue;
      _rules.insert(0, r);
      added++;
    }
    if (added > 0) {
      notifyListeners();
      await _persistRules();
    }
    return added;
  }

  Future<int> importTxtTocRules(List<TxtTocRule> incoming) async {
    var added = 0;
    for (final r in incoming) {
      if (r.pattern.trim().isEmpty) continue;
      if (_customTocRules.any((e) => e.pattern == r.pattern)) continue;
      _customTocRules.add(r);
      added++;
    }
    if (added > 0) {
      notifyListeners();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsTocRulesKey,
        jsonEncode([for (final r in _customTocRules) r.toJson()]),
      );
    }
    return added;
  }

  Future<int> importHttpTtsConfigs(List<HttpTtsConfig> incoming) async {
    var added = 0;
    for (final t in incoming) {
      if (t.url.trim().isEmpty) continue;
      final idx = _httpTtsConfigs.indexWhere((e) => e.id == t.id);
      if (idx >= 0) {
        _httpTtsConfigs[idx] = t;
      } else {
        _httpTtsConfigs.add(t);
      }
      added++;
    }
    if (added > 0) {
      notifyListeners();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsHttpTtsKey,
        jsonEncode([for (final t in _httpTtsConfigs) t.toJson()]),
      );
    }
    return added;
  }

  Future<void> _persistRules() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsRulesKey,
      jsonEncode([for (final r in _rules) r.toJson()]),
    );
  }

  /// Apply all enabled replace rules + Simplified/Traditional conversion while
  /// keeping `<!--image-->...<!--image-->` markers untouched.
  String processChapterText(String rawText) {
    if (rawText.isEmpty) return rawText;
    // Split out Wenku8 image markers so rules/conversion never corrupt image URLs.
    final imgPattern = RegExp(r'<!--image-->[\s\S]*?<!--image-->');
    final buf = StringBuffer();
    var cursor = 0;
    for (final m in imgPattern.allMatches(rawText)) {
      if (m.start > cursor) {
        buf.write(_transformPlainSegment(rawText.substring(cursor, m.start)));
      }
      buf.write(m.group(0));
      cursor = m.end;
    }
    if (cursor < rawText.length) {
      buf.write(_transformPlainSegment(rawText.substring(cursor)));
    }
    return buf.toString();
  }

  String _transformPlainSegment(String segment) {
    var out = segment;
    for (final rule in _rules) {
      if (!rule.enabled || rule.pattern.isEmpty) continue;
      if (rule.isRegex) {
        try {
          out = out.replaceAll(
            RegExp(rule.pattern, multiLine: true),
            rule.replacement,
          );
        } catch (_) {
          // Ignore invalid user regex safely.
        }
      } else {
        out = out.replaceAll(rule.pattern, rule.replacement);
      }
    }
    return convertScript(out, _scriptMode);
  }

  static String convertScript(String input, TextScriptMode mode) {
    if (mode == TextScriptMode.original || input.isEmpty) return input;
    final table = mode == TextScriptMode.simplified ? _t2sMap : _s2tMap;
    final codes = <int>[];
    for (final rune in input.runes) {
      codes.add(table[rune] ?? rune);
    }
    return String.fromCharCodes(codes);
  }

  static String toSimplified(String input) =>
      convertScript(input, TextScriptMode.simplified);

  static String toTraditional(String input) =>
      convertScript(input, TextScriptMode.traditional);

  /// Returns an alternate Traditional/Simplified query variant when different
  /// from [query], so Simplified searches can hit Traditional-only Taiwanese/HK
  /// sites (e.g. `海贼王` → `海賊王`, `间谍过家家` → `間諜過家家`) and vice versa.
  static String alternateScriptQuery(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return '';
    final trad = toTraditional(trimmed);
    if (trad != trimmed) return trad;
    final simp = toSimplified(trimmed);
    if (simp != trimmed) return simp;
    return '';
  }
}
