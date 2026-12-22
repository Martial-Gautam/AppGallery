import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// How a picture was taken. Every field is something the viewer can filter by.
typedef Look = ({String state, int width, int height, String theme, double text});

/// The parts of a [Look] that have a filter.
enum Part {
  state('State'),
  size('Size'),
  theme('Theme'),
  text('Text size');

  const Part(this.label);
  final String label;

  String of(Look l) => switch (this) {
    state => l.state,
    size => '${l.width} × ${l.height}',
    theme => l.theme,
    text => '${l.text == l.text.roundToDouble() ? l.text.toInt() : l.text}×',
  };
}

/// The look closest to [from] that has [value] for [part]. Not every mix has
/// pictures (large text may exist in Full only), so the other parts may move.
Look change(Iterable<Look> looks, Look from, Part part, String value) {
  int same(Look l) => Part.values.where((p) => p.of(l) == p.of(from)).length;
  return looks
      .where((l) => part.of(l) == value)
      .reduce((a, b) => same(b) > same(a) ? b : a);
}

class Shot {
  const Shot(this.look, this.file);
  final Look look;
  final String file;
}

class Screen {
  const Screen(this.title, this.route, this.group, this.shots);
  final String title, route, group;
  final List<Shot> shots;

  Shot? shot(Look look) => shots.where((s) => s.look == look).firstOrNull;
}

/// Why a file could not be opened, in words for the person who chose it.
class GalleryError implements Exception {
  const GalleryError(this.message);
  final String message;
}

/// A `gallery.zip`: `gallery.json` plus the pictures it names.
class Gallery {
  Gallery._(this.name, this.version, this.screens, this.needsHelp, this._files);

  final String name, version;
  final List<Screen> screens;
  final List<({String screen, String reason})> needsHelp;
  final Map<String, ArchiveFile> _files;
  // Stored PNGs already share the ZIP buffer. Only compressed entries need
  // extra space, and their backing buffers can be larger than the PNGs.
  static const _pictureBudget = 8 * 1024 * 1024;
  final _pictures = <String, Uint8List>{};
  int _cachedBytes = 0;

  /// Every look at least one screen has. The screen with the most pictures goes
  /// first, so the filters keep its order.
  late final looks = {
    for (final s in [...screens]..sort((a, b) => b.shots.length - a.shots.length))
      ...s.shots.map((s) => s.look),
  };

  /// What [s] opens: popups, notifications and pages without a route record the
  /// page they came from as their route.
  List<Screen> opensFrom(Screen s) =>
      s.group != 'Screens' ? const [] : [for (final o in screens) if (o.group != 'Screens' && o.route == s.route) o];

  /// The page [s] was opened from, when it is a popup.
  Screen? openedFrom(Screen s) =>
      s.group == 'Screens' ? null : screens.where((o) => o.group == 'Screens' && o.route == s.route).firstOrNull;

  /// Full is the state that shows a screen best, so it opens first.
  Look get firstLook =>
      looks.where((l) => l.state == 'Full').firstOrNull ?? looks.first;

  /// Unpacked when first shown, so a large file opens quickly. Empty when the
  /// picture is damaged or far too large, which shows as a damaged picture.
  Uint8List picture(Shot shot) {
    final file = _files[shot.file]!;
    if (file.size > _largest) return Uint8List(0);
    final recent = _pictures.remove(shot.file);
    if (recent != null) {
      _pictures[shot.file] = recent;
      return recent;
    }
    try {
      // ArchiveFile.readBytes also caches the result inside the archive,
      // which would keep evicted pictures alive until the gallery closes.
      final source = file.rawContent;
      if (source == null) return Uint8List(0);
      final bytes = source.readBytes();
      final cost = bytes.buffer.lengthInBytes;
      if (!source.isCompressed || cost > _pictureBudget) return bytes;
      while (_cachedBytes + cost > _pictureBudget) {
        _cachedBytes -= _pictures.remove(_pictures.keys.first)!.buffer.lengthInBytes;
      }
      _pictures[shot.file] = bytes;
      _cachedBytes += cost;
      return bytes;
    } catch (_) {
      return Uint8List(0);
    }
  }

  static const _largest = 20 * 1024 * 1024;

  // Older Flutter archives use 412.0 where Android writes 412.
  static int _dimension(num value) {
    final whole = value.toInt();
    if (whole != value || whole <= 0) throw const FormatException();
    return whole;
  }

  factory Gallery.open(Uint8List bytes) {
    final Map<String, ArchiveFile> files;
    try {
      files = {for (final f in ZipDecoder().decodeBytes(bytes)) f.name: f};
    } catch (_) {
      throw const GalleryError('This file is not a zip. Choose the gallery.zip Screenwalk made.');
    }
    final index = files['gallery.json'];
    if (index == null || index.size > _largest) {
      throw const GalleryError('This zip has no gallery.json inside. Choose the gallery.zip Screenwalk made.');
    }
    try {
      final json = jsonDecode(utf8.decode(index.readBytes()!)) as Map;
      final app = json['app'] as Map;
      final screens = [
        for (final s in json['screens'] as List)
          Screen(s['title'] as String, s['route'] as String, s['group'] as String? ?? 'Screens', [
            for (final p in s['shots'] as List)
              if (files.containsKey(p['file']))
                Shot((
                  state: p['state'] as String,
                  width: _dimension(p['width'] as num),
                  height: _dimension(p['height'] as num),
                  theme: p['theme'] as String,
                  text: (p['textScale'] as num).toDouble(),
                ), p['file'] as String),
          ]),
      ].where((s) => s.shots.isNotEmpty).toList();
      for (final l in screens.expand((s) => s.shots).map((s) => s.look)) {
        if (!l.text.isFinite) throw const FormatException();
      }
      if (screens.isEmpty) throw const GalleryError('This gallery has no pictures in it.');
      return Gallery._(app['name'] as String, app['version'] as String? ?? '', screens, [
        for (final n in (json['coverage'] as Map?)?['needsHelp'] as List? ?? const [])
          (screen: n['screen'] as String, reason: n['reason'] as String),
      ], files);
    } on GalleryError {
      rethrow;
    } catch (_) {
      throw const GalleryError('The gallery.json in this zip is damaged. Make the gallery again.');
    }
  }
}
