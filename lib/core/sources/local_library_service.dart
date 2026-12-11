import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../models/archive_item.dart';
import '../models/media_mode.dart';
import '../reader/text_processing_service.dart';

/// Cross-platform local file importer for all 4 media modes:
/// - Novel: `.txt`, `.md`, `.epub`
/// - Manga: `.cbz`, `.zip`
/// - Video / Anime: `.mp4`, `.mkv`, `.mov`, `.webm`, `.m3u8`
class LocalLibraryService {
  static Future<MediaArchiveItem?> pickAndImportForMode(MediaMode mode) async {
    final extensions = switch (mode) {
      MediaMode.novel => const ['txt', 'md', 'epub'],
      MediaMode.manga => const ['cbz', 'zip'],
      MediaMode.video || MediaMode.anime => const [
        'mp4',
        'mkv',
        'mov',
        'webm',
        'm3u8',
      ],
    };

    final typeGroup = XTypeGroup(
      label: '${mode.label}本地文件',
      extensions: extensions,
    );
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null) return null;

    final ext = p.extension(file.name).toLowerCase();
    final title = p.basenameWithoutExtension(file.name);
    final code = 90000 + (file.name.hashCode.abs() % 9000);

    if (mode == MediaMode.novel) {
      final bytes = await file.readAsBytes();
      final entries = ext == '.epub'
          ? _parseEpubEntries(bytes)
          : parsePlainTextChapters(utf8.decode(bytes, allowMalformed: true));

      return MediaArchiveItem(
        id: 'local_novel_${file.name.hashCode.abs()}',
        numericCode: code,
        mode: MediaMode.novel,
        title: title,
        creator: '本地导入 · ${ext.replaceFirst('.', '').toUpperCase()}',
        sourceId: 'local_library',
        sourceLabel: '本地书库',
        statusLabel: '共 ${entries.length} 章',
        isComplete: true,
        description: '从本地文件 ${file.name} 导入的电子书归档。',
        tags: ['本地', ext.replaceFirst('.', '').toUpperCase()],
        localPath: file.path,
        accentColor: const Color(0xFF2F353B),
        secondaryColor: const Color(0xFF6B7278),
        lines: [MediaTrackLine(id: 'local', label: '本地正文', entries: entries)],
        inShelf: true,
        category: '本地导入',
      );
    }

    if (mode == MediaMode.manga) {
      final bytes = await file.readAsBytes();
      final pageNames = _inspectComicArchivePages(bytes);
      return MediaArchiveItem(
        id: 'local_manga_${file.name.hashCode.abs()}',
        numericCode: code,
        mode: MediaMode.manga,
        title: title,
        creator: '本地漫库 · ${pageNames.length} 页',
        sourceId: 'local_library',
        sourceLabel: '本地漫库',
        statusLabel: '${pageNames.length} P',
        isComplete: true,
        description: '从本地归档 ${file.name} 导入的漫画卷册（共解析 ${pageNames.length} 张图页）。',
        tags: ['本地', ext.replaceFirst('.', '').toUpperCase()],
        localPath: file.path,
        accentColor: const Color(0xFF3E352F),
        secondaryColor: const Color(0xFF7B6B60),
        lines: [
          MediaTrackLine(
            id: 'local_vol',
            label: '本地单行本',
            entries: [
              MediaEntry(
                id: 'vol_1',
                index: 0,
                title: title,
                imageUrls: pageNames,
                lineName: '本地漫库',
              ),
            ],
          ),
        ],
        inShelf: true,
        category: '本地导入',
      );
    }

    // Video or Anime
    return MediaArchiveItem(
      id: 'local_${mode.name}_${file.name.hashCode.abs()}',
      numericCode: code,
      mode: mode,
      title: title,
      creator: '本地影音 · ${ext.replaceFirst('.', '').toUpperCase()}',
      sourceId: 'local_library',
      sourceLabel: '本地媒体',
      statusLabel: '本地文件',
      isComplete: true,
      badge: ext.replaceFirst('.', '').toUpperCase(),
      description: '从本地路径导入的媒体档案：${file.name}',
      tags: ['本地', mode.label],
      localPath: file.path,
      accentColor: mode == MediaMode.anime
          ? const Color(0xFF2A3B4C)
          : const Color(0xFF252422),
      secondaryColor: const Color(0xFF607080),
      lines: [
        MediaTrackLine(
          id: 'local_file',
          label: '本地文件',
          entries: [
            MediaEntry(
              id: 'ep_local_1',
              index: 0,
              title: title,
              streamUrl: file.path,
              durationLabel: '本地直播',
              lineName: '本地文件',
            ),
          ],
        ),
      ],
      inShelf: true,
      category: '本地导入',
    );
  }

  static List<MediaEntry> parsePlainTextChapters(String text) {
    final normalized = text.replaceAll(RegExp(r'\r\n?'), '\n').trim();
    if (normalized.isEmpty) {
      return const [
        MediaEntry(id: 'ch_1', index: 0, title: '正文', contentText: '（空文本文件）'),
      ];
    }

    final headingPattern = TxtTocRule.buildCombinedMatcher();
    final matches = headingPattern.allMatches(normalized).toList();
    if (matches.isEmpty) {
      return [
        MediaEntry(
          id: 'ch_1',
          index: 0,
          title: '全文',
          contentText: normalized,
        ),
      ];
    }

    final entries = <MediaEntry>[];
    // Preserve optional prologue before first matched heading
    if (matches.first.start > 0) {
      final preface = normalized.substring(0, matches.first.start).trim();
      if (preface.length > 20) {
        entries.add(
          MediaEntry(
            id: 'ch_0',
            index: 0,
            title: '前言 / 楔子',
            contentText: preface,
          ),
        );
      }
    }
    for (var i = 0; i < matches.length; i++) {
      final start = matches[i].start;
      final end = i + 1 < matches.length
          ? matches[i + 1].start
          : normalized.length;
      final heading = matches[i].group(0)?.trim() ?? '第 ${i + 1} 章';
      final body = normalized.substring(matches[i].end, end).trim();
      entries.add(
        MediaEntry(
          id: 'ch_${entries.length + 1}',
          index: entries.length,
          title: heading,
          contentText: body.isEmpty ? normalized.substring(start, end) : body,
        ),
      );
    }
    return entries;
  }

  static List<MediaEntry> _parseEpubEntries(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final xhtmlFiles = archive
        .where(
          (f) =>
              f.isFile &&
              (f.name.toLowerCase().endsWith('.xhtml') ||
                  f.name.toLowerCase().endsWith('.html') ||
                  f.name.toLowerCase().endsWith('.htm')),
        )
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    if (xhtmlFiles.isEmpty) {
      return const [
        MediaEntry(
          id: 'epub_empty',
          index: 0,
          title: '正文',
          contentText: '未在 EPUB 归档中检测到可读 XHTML 章节。',
        ),
      ];
    }

    final entries = <MediaEntry>[];
    for (var i = 0; i < xhtmlFiles.length; i++) {
      final file = xhtmlFiles[i];
      final htmlText = utf8.decode(
        file.content as List<int>,
        allowMalformed: true,
      );
      final doc = html_parser.parse(htmlText);
      final title =
          doc.querySelector('h1, h2, title')?.text.trim() ??
          '第 ${i + 1} 章';
      final bodyText =
          doc.body?.text
              .split('\n')
              .map((l) => l.trim())
              .where((l) => l.isNotEmpty)
              .join('\n\n') ??
          '';
      if (bodyText.isEmpty) continue;
      entries.add(
        MediaEntry(
          id: 'epub_${entries.length + 1}',
          index: entries.length,
          title: title.isEmpty ? '第 ${entries.length + 1} 章' : title,
          contentText: bodyText,
        ),
      );
    }
    return entries;
  }

  static List<String> _inspectComicArchivePages(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final imageNames = archive
        .where((f) {
          if (!f.isFile) return false;
          final lower = f.name.toLowerCase();
          return lower.endsWith('.jpg') ||
              lower.endsWith('.jpeg') ||
              lower.endsWith('.png') ||
              lower.endsWith('.webp');
        })
        .map((f) => f.name)
        .toList()
      ..sort();
    return imageNames;
  }
}
