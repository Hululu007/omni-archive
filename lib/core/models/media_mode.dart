import 'package:flutter/cupertino.dart';

/// Top-left switchable media modes for OmniArchive.
/// Novel & Manga render with the 3D oblique archival bookshelf;
/// Video & Anime transform the shelf into a 3D optical disc rack.
enum MediaMode {
  novel,
  manga,
  video,
  anime;

  String get label => switch (this) {
    MediaMode.novel => '小说',
    MediaMode.manga => '漫画',
    MediaMode.video => '影视',
    MediaMode.anime => '动漫',
  };

  String get mastheadTitle => switch (this) {
    MediaMode.novel => '轻读文库',
    MediaMode.manga => '漫画绘卷',
    MediaMode.video => '影像碟库',
    MediaMode.anime => '番剧映室',
  };

  String get badgeCode => switch (this) {
    MediaMode.novel => 'NV',
    MediaMode.manga => 'MG',
    MediaMode.video => 'VD',
    MediaMode.anime => 'AN',
  };

  String get archiveSubtitle => switch (this) {
    MediaMode.novel => 'NOVEL / READING ARCHIVE',
    MediaMode.manga => 'MANGA / VISUAL ARCHIVE',
    MediaMode.video => 'CINEMA / DISC ARCHIVE',
    MediaMode.anime => 'ANIME / BLU-RAY ARCHIVE',
  };

  String get shelfTitle => switch (this) {
    MediaMode.novel => '个人书架',
    MediaMode.manga => '漫画书架',
    MediaMode.video => '收藏碟架',
    MediaMode.anime => '追番碟匣',
  };

  String get shelfCode => switch (this) {
    MediaMode.novel => '02 / BOOKSHELF',
    MediaMode.manga => '02 / MANGA RACK',
    MediaMode.video => '02 / DISC RACK',
    MediaMode.anime => '02 / BD-BOX RACK',
  };

  String get discoveryTitle => switch (this) {
    MediaMode.novel => '最近更新',
    MediaMode.manga => '热门连载',
    MediaMode.video => '精选片单',
    MediaMode.anime => '当季新番',
  };

  String get discoveryCode => switch (this) {
    MediaMode.novel => '01 / CATALOG',
    MediaMode.manga => '01 / ISSUES',
    MediaMode.video => '01 / RELEASES',
    MediaMode.anime => '01 / ON-AIR',
  };

  String get filePrefix => switch (this) {
    MediaMode.novel => 'NV',
    MediaMode.manga => 'MG',
    MediaMode.video => 'VD',
    MediaMode.anime => 'AN',
  };

  String get shortEcosystemHint => switch (this) {
    MediaMode.novel => '轻小说文库 · Legado 书源 · 本地 TXT/EPUB',
    MediaMode.manga => 'Venera JS 漫画源 · 本地 CBZ/ZIP/PDF',
    MediaMode.video => 'HGhub HPP 1.0 影视插件 · HLS/MP4 直链',
    MediaMode.anime => 'HGhub HPP 1.0 动漫源 · 蓝光番剧碟库',
  };

  IconData get icon => switch (this) {
    MediaMode.novel => CupertinoIcons.book,
    MediaMode.manga => CupertinoIcons.square_grid_2x2,
    MediaMode.video => CupertinoIcons.film,
    MediaMode.anime => CupertinoIcons.play_circle,
  };

  /// Video & Anime use the optical disc slipcase animation;
  /// Novel & Manga use the archival book volume animation.
  bool get usesOpticalDisc =>
      this == MediaMode.video || this == MediaMode.anime;

  String get indexCode =>
      (MediaMode.values.indexOf(this) + 1).toString().padLeft(2, '0');

  MediaMode get next =>
      MediaMode.values[(MediaMode.values.indexOf(this) + 1) %
          MediaMode.values.length];

  MediaMode get previous =>
      MediaMode.values[(MediaMode.values.indexOf(this) -
              1 +
              MediaMode.values.length) %
          MediaMode.values.length];

  static MediaMode fromKey(String raw) => MediaMode.values.firstWhere(
    (m) => m.name == raw.trim().toLowerCase(),
    orElse: () => MediaMode.novel,
  );
}
