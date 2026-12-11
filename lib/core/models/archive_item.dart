import 'package:flutter/material.dart';

import 'media_mode.dart';

/// A single chapter (novel/manga) or episode (video/anime).
@immutable
class MediaEntry {
  const MediaEntry({
    required this.id,
    required this.index,
    required this.title,
    this.volumeTitle = '',
    this.contentText,
    this.imageUrls = const [],
    this.streamUrl,
    this.streamHeaders = const {},
    this.durationLabel = '',
    this.lineName = '默认线路',
  });

  final String id;
  final int index;
  final String title;
  final String volumeTitle;
  final String? contentText;
  final List<String> imageUrls;
  final String? streamUrl;
  final Map<String, String> streamHeaders;
  final String durationLabel;
  final String lineName;

  Map<String, dynamic> toJson({bool includeBody = false}) => {
    'id': id,
    'index': index,
    'title': title,
    if (volumeTitle.isNotEmpty) 'volumeTitle': volumeTitle,
    if (includeBody && contentText != null) 'contentText': contentText,
    if (streamUrl != null) 'streamUrl': streamUrl,
    if (streamHeaders.isNotEmpty) 'streamHeaders': streamHeaders,
    if (durationLabel.isNotEmpty) 'durationLabel': durationLabel,
    if (lineName != '默认线路') 'lineName': lineName,
  };

  factory MediaEntry.fromJson(Map<String, dynamic> json) => MediaEntry(
    id: json['id']?.toString() ?? '',
    index: (json['index'] as num?)?.toInt() ?? 0,
    title: json['title']?.toString() ?? '',
    volumeTitle: json['volumeTitle']?.toString() ?? '',
    contentText: json['contentText']?.toString(),
    streamUrl: json['streamUrl']?.toString(),
    streamHeaders: json['streamHeaders'] is Map
        ? Map<String, String>.from(
            (json['streamHeaders'] as Map).map(
              (k, v) => MapEntry(k.toString(), v.toString()),
            ),
          )
        : const {},
    durationLabel: json['durationLabel']?.toString() ?? '',
    lineName: json['lineName']?.toString() ?? '默认线路',
  );
}

/// A playback line / playlist (e.g. HGhub multi-line routes or manga scanlation groups).
@immutable
class MediaTrackLine {
  const MediaTrackLine({
    required this.id,
    required this.label,
    required this.entries,
  });

  final String id;
  final String label;
  final List<MediaEntry> entries;

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'entries': [for (final e in entries.take(600)) e.toJson()],
  };

  factory MediaTrackLine.fromJson(Map<String, dynamic> json) => MediaTrackLine(
    id: json['id']?.toString() ?? 'main',
    label: json['label']?.toString() ?? '默认线路',
    entries: json['entries'] is List
        ? [
            for (final raw in json['entries'] as List)
              if (raw is Map)
                MediaEntry.fromJson(Map<String, dynamic>.from(raw)),
          ]
        : const [],
  );
}

/// Bookmark or highlighted excerpt (inspired by AzukiReader / Wenku8).
@immutable
class ArchiveBookmark {
  const ArchiveBookmark({
    required this.id,
    required this.itemId,
    required this.itemTitle,
    required this.mode,
    required this.entryTitle,
    required this.excerpt,
    required this.createdAt,
  });

  final String id;
  final String itemId;
  final String itemTitle;
  final MediaMode mode;
  final String entryTitle;
  final String excerpt;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'itemId': itemId,
    'itemTitle': itemTitle,
    'mode': mode.name,
    'entryTitle': entryTitle,
    'excerpt': excerpt,
    'createdAt': createdAt.toIso8601String(),
  };

  factory ArchiveBookmark.fromJson(Map<String, dynamic> json) =>
      ArchiveBookmark(
        id: json['id'] as String? ?? '',
        itemId: json['itemId'] as String? ?? '',
        itemTitle: json['itemTitle'] as String? ?? '',
        mode: MediaMode.fromKey(json['mode'] as String? ?? 'novel'),
        entryTitle: json['entryTitle'] as String? ?? '',
        excerpt: json['excerpt'] as String? ?? '',
        createdAt:
            DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

/// Timestamped reading / watching history entry across all 4 modes
/// (inspired by 轻小说文库 `reading_history.dart` & 笔书阁 `HistoryActivity`).
@immutable
class ArchiveHistoryRecord {
  const ArchiveHistoryRecord({
    required this.itemId,
    required this.title,
    required this.mode,
    required this.sourceLabel,
    required this.entryIndex,
    required this.entryTitle,
    required this.updatedAt,
  });

  final String itemId;
  final String title;
  final MediaMode mode;
  final String sourceLabel;
  final int entryIndex;
  final String entryTitle;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'itemId': itemId,
    'title': title,
    'mode': mode.name,
    'sourceLabel': sourceLabel,
    'entryIndex': entryIndex,
    'entryTitle': entryTitle,
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory ArchiveHistoryRecord.fromJson(Map<String, dynamic> json) =>
      ArchiveHistoryRecord(
        itemId: json['itemId']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        mode: MediaMode.fromKey(json['mode']?.toString() ?? 'novel'),
        sourceLabel: json['sourceLabel']?.toString() ?? '',
        entryIndex: json['entryIndex'] as int? ?? 0,
        entryTitle: json['entryTitle']?.toString() ?? '',
        updatedAt:
            DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
            DateTime.now(),
      );
}

/// A candidate playback source discovered for the same title (enables in-player source switching).
@immutable
class PlaybackSourceCandidate {
  const PlaybackSourceCandidate({
    required this.sourceId,
    required this.sourceLabel,
    required this.remoteId,
    this.title = '',
    this.badge = '',
  });

  final String sourceId;
  final String sourceLabel;
  final String remoteId;
  final String title;
  final String badge;

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'sourceLabel': sourceLabel,
    'remoteId': remoteId,
    if (title.isNotEmpty) 'title': title,
    if (badge.isNotEmpty) 'badge': badge,
  };

  factory PlaybackSourceCandidate.fromJson(Map<String, dynamic> json) =>
      PlaybackSourceCandidate(
        sourceId: json['sourceId']?.toString() ?? '',
        sourceLabel: json['sourceLabel']?.toString() ?? '',
        remoteId: json['remoteId']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        badge: json['badge']?.toString() ?? '',
      );
}

/// Unified archival item spanning Novel, Manga, Video, and Anime.
@immutable
class MediaArchiveItem {
  const MediaArchiveItem({
    required this.id,
    required this.numericCode,
    required this.mode,
    required this.title,
    required this.creator,
    required this.sourceId,
    required this.sourceLabel,
    this.statusLabel = '连载中',
    this.isComplete = false,
    this.year = '',
    this.rating = '',
    this.badge = '',
    this.description = '',
    this.tags = const [],
    this.coverUrl,
    this.localPath,
    this.accentColor = const Color(0xFF2B2A27),
    this.secondaryColor = const Color(0xFF5A564D),
    this.lines = const [],
    this.lastEntryIndex = 0,
    this.progress = 0.0,
    this.inShelf = false,
    this.category = '默认',
    this.isSample = false,
    this.remoteId,
    this.detailLoaded = true,
    this.alternateSources = const [],
  });

  final String id;
  final int numericCode;
  final MediaMode mode;
  final String title;
  final String creator;
  final String sourceId;
  final String sourceLabel;
  final String statusLabel;
  final bool isComplete;
  final String year;
  final String rating;
  final String badge;
  final String description;
  final List<String> tags;
  final String? coverUrl;
  final String? localPath;
  final Color accentColor;
  final Color secondaryColor;
  final List<MediaTrackLine> lines;
  final int lastEntryIndex;
  final double progress;
  final bool inShelf;
  final String category;
  final bool isSample;
  final String? remoteId;
  final bool detailLoaded;
  final List<PlaybackSourceCandidate> alternateSources;

  String get archiveCode =>
      '${mode.filePrefix}-${numericCode.toString().padLeft(5, '0')}';

  List<MediaEntry> get primaryEntries =>
      lines.isEmpty ? const [] : lines.first.entries;

  String get subtitleLine {
    final parts = <String>[
      if (creator.isNotEmpty) creator,
      if (statusLabel.isNotEmpty) statusLabel,
      if (year.isNotEmpty) year,
    ];
    return parts.join(' · ');
  }

  MediaArchiveItem copyWith({
    String? title,
    String? creator,
    String? sourceId,
    String? sourceLabel,
    String? statusLabel,
    bool? isComplete,
    String? rating,
    String? badge,
    String? description,
    List<String>? tags,
    String? coverUrl,
    List<MediaTrackLine>? lines,
    int? lastEntryIndex,
    double? progress,
    bool? inShelf,
    String? category,
    String? remoteId,
    bool? detailLoaded,
    List<PlaybackSourceCandidate>? alternateSources,
  }) => MediaArchiveItem(
    id: id,
    numericCode: numericCode,
    mode: mode,
    title: title ?? this.title,
    creator: creator ?? this.creator,
    sourceId: sourceId ?? this.sourceId,
    sourceLabel: sourceLabel ?? this.sourceLabel,
    statusLabel: statusLabel ?? this.statusLabel,
    isComplete: isComplete ?? this.isComplete,
    year: year,
    rating: rating ?? this.rating,
    badge: badge ?? this.badge,
    description: description ?? this.description,
    tags: tags ?? this.tags,
    coverUrl: coverUrl ?? this.coverUrl,
    localPath: localPath,
    accentColor: accentColor,
    secondaryColor: secondaryColor,
    lines: lines ?? this.lines,
    lastEntryIndex: lastEntryIndex ?? this.lastEntryIndex,
    progress: progress ?? this.progress,
    inShelf: inShelf ?? this.inShelf,
    category: category ?? this.category,
    isSample: isSample,
    remoteId: remoteId ?? this.remoteId,
    detailLoaded: detailLoaded ?? this.detailLoaded,
    alternateSources: alternateSources ?? this.alternateSources,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'numericCode': numericCode,
    'mode': mode.name,
    'title': title,
    'creator': creator,
    'sourceId': sourceId,
    'sourceLabel': sourceLabel,
    'statusLabel': statusLabel,
    'isComplete': isComplete,
    'year': year,
    'rating': rating,
    'badge': badge,
    'description': description,
    'tags': tags,
    if (coverUrl != null) 'coverUrl': coverUrl,
    if (localPath != null) 'localPath': localPath,
    'accentColor': accentColor.toARGB32(),
    'secondaryColor': secondaryColor.toARGB32(),
    'lines': [for (final l in lines.take(8)) l.toJson()],
    'lastEntryIndex': lastEntryIndex,
    'progress': progress,
    'inShelf': inShelf,
    'category': category,
    'isSample': isSample,
    if (remoteId != null) 'remoteId': remoteId,
    'detailLoaded': detailLoaded,
    'alternateSources': [for (final c in alternateSources) c.toJson()],
  };

  factory MediaArchiveItem.fromJson(Map<String, dynamic> json) =>
      MediaArchiveItem(
        id: json['id']?.toString() ?? '',
        numericCode: (json['numericCode'] as num?)?.toInt() ?? 1,
        mode: MediaMode.fromKey(json['mode']?.toString() ?? 'novel'),
        title: json['title']?.toString() ?? '',
        creator: json['creator']?.toString() ?? '',
        sourceId: json['sourceId']?.toString() ?? '',
        sourceLabel: json['sourceLabel']?.toString() ?? '',
        statusLabel: json['statusLabel']?.toString() ?? '连载中',
        isComplete: json['isComplete'] == true,
        year: json['year']?.toString() ?? '',
        rating: json['rating']?.toString() ?? '',
        badge: json['badge']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        tags: json['tags'] is List
            ? [for (final t in json['tags'] as List) t.toString()]
            : const [],
        coverUrl: json['coverUrl']?.toString(),
        localPath: json['localPath']?.toString(),
        accentColor: Color(
          (json['accentColor'] as num?)?.toInt() ?? 0xFF2B2A27,
        ),
        secondaryColor: Color(
          (json['secondaryColor'] as num?)?.toInt() ?? 0xFF5A564D,
        ),
        lines: json['lines'] is List
            ? [
                for (final raw in json['lines'] as List)
                  if (raw is Map)
                    MediaTrackLine.fromJson(Map<String, dynamic>.from(raw)),
              ]
            : const [],
        lastEntryIndex: (json['lastEntryIndex'] as num?)?.toInt() ?? 0,
        progress: (json['progress'] as num?)?.toDouble() ?? 0.0,
        inShelf: json['inShelf'] == true,
        category: json['category']?.toString() ?? '默认',
        isSample: json['isSample'] == true,
        remoteId: json['remoteId']?.toString(),
        detailLoaded: json['detailLoaded'] != false,
        alternateSources: json['alternateSources'] is List
            ? [
                for (final raw in json['alternateSources'] as List)
                  if (raw is Map)
                    PlaybackSourceCandidate.fromJson(
                      Map<String, dynamic>.from(raw),
                    ),
              ]
            : const [],
      );
}
