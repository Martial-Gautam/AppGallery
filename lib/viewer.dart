import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'gallery.dart';
import 'style.dart';

/// Every screen in one look, like a contact sheet.
class GalleryPage extends StatefulWidget {
  const GalleryPage(this.gallery, {super.key});
  final Gallery gallery;

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  late Look _look = widget.gallery.firstLook;
  String _find = '';

  @override
  Widget build(BuildContext context) {
    final g = widget.gallery;
    final text = Theme.of(context).textTheme;
    final find = _find.toLowerCase();
    final found = [
      for (final s in g.screens)
        if ('${s.title} ${s.route}'.toLowerCase().contains(find)) s,
    ];
    final shown = [
      for (final s in found)
        if (s.shot(_look) != null) s,
    ];
    final groups = {for (final s in shown) s.group};
    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              sliver: SliverList.list(
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const BackButton(),
                          Flexible(
                            child: Text(
                              '${g.name} ${g.version}',
                              style: text.titleLarge,
                            ),
                          ),
                        ],
                      ),
                      SizedBox(
                        width: 260,
                        child: TextField(
                          onChanged: (v) => setState(() => _find = v.trim()),
                          decoration: const InputDecoration(
                            isDense: true,
                            filled: true,
                            fillColor: Tones.paper,
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Search screens',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Filters(
                    looks: g.looks,
                    look: _look,
                    onChanged: (l) => setState(() => _look = l),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    shown.isEmpty
                        ? 'Nothing matches. Try another name or state.'
                        : '${shown.length} of ${found.length} screens have this look',
                    style: text.bodyMedium,
                  ),
                ],
              ),
            ),
            for (final group in groups) ...[
              if (groups.length > 1) _heading(group),
              _grid([
                for (final s in shown)
                  if (s.group == group) s,
              ], shown),
            ],
            if (g.needsHelp.isNotEmpty && find.isEmpty) ...[
              _heading('Needs a hand'),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                sliver: SliverList.list(
                  children: [
                    for (final n in g.needsHelp)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(n.screen, style: text.titleMedium),
                            Text(n.reason, style: text.bodyMedium),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _heading(String label) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
    sliver: SliverToBoxAdapter(
      child: Semantics(
        header: true,
        child: Text(label, style: Theme.of(context).textTheme.titleLarge),
      ),
    ),
  );

  Widget _grid(List<Screen> screens, List<Screen> all) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    sliver: SliverLayoutBuilder(
      builder: (context, box) {
        // Wide pictures get wide tiles; two phones still fit on a phone.
        final ideal = _look.width > _look.height ? 360.0 : 180.0;
        final columns = (box.crossAxisExtent / ideal).ceil();
        final width = (box.crossAxisExtent - 16 * (columns - 1)) / columns;
        final label = MediaQuery.textScalerOf(context).scale(44);
        return SliverGrid.builder(
          itemCount: screens.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 16,
            mainAxisSpacing: 16,
            mainAxisExtent: width * _look.height / _look.width + label,
          ),
          itemBuilder: (context, i) => _Tile(
            key: ValueKey(
              screens[i],
            ), // a search must not leave another screen's picture here
            gallery: widget.gallery,
            screen: screens[i],
            look: _look,
            onTap: () async {
              final left = await Navigator.of(context).push<Look>(
                MaterialPageRoute(
                  builder: (_) => ScreenPage(
                    widget.gallery,
                    all,
                    all.indexOf(screens[i]),
                    _look,
                  ),
                ),
              );
              // Come back to the look you were on.
              if (left != null && mounted) setState(() => _look = left);
            },
          ),
        );
      },
    ),
  );
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.gallery,
    required this.screen,
    required this.look,
    required this.onTap,
    super.key,
  });
  final Gallery gallery;
  final Screen screen;
  final Look look;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '${screen.title}, ${screen.route}',
    excludeSemantics: true,
    onTap: onTap,
    child: Pressable(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Picture(gallery, screen.shot(look)!, cacheWidth: 480),
          ),
          const SizedBox(height: 6),
          Text(
            screen.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            switch (gallery.opensFrom(screen).length) {
              0 => screen.route,
              final n => '${screen.route} · opens $n',
            },
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: condensed,
          ),
        ],
      ),
    ),
  );
}

// A MemoryImage key retains its bytes, often a view into the entire ZIP.
// Shot instances are unique to one import and have no link to its archive.
class _ShotImage extends ImageProvider<Shot> {
  const _ShotImage(this.gallery, this.shot);
  final Gallery gallery;
  final Shot shot;

  @override
  Future<Shot> obtainKey(ImageConfiguration configuration) => SynchronousFuture(shot);

  @override
  ImageStreamCompleter loadImage(Shot key, ImageDecoderCallback decode) {
    final image = MemoryImage(gallery.picture(key));
    return image.loadImage(image, decode);
  }
}

class Picture extends StatelessWidget {
  const Picture(this.gallery, this.shot, {this.cacheWidth, super.key});
  final Gallery gallery;
  final Shot shot;
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: shot.look.width / shot.look.height,
    child: Image(
      image: ResizeImage.resizeIfNeeded(cacheWidth, null, _ShotImage(gallery, shot)),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => const ColoredBox(
        color: Tones.sheet,
        child: Center(child: Icon(Icons.broken_image_outlined, semanticLabel: 'This picture is damaged')),
      ),
    ),
  );
}

/// Something to press, with a solid outline while the keyboard is on it.
class Pressable extends StatefulWidget {
  const Pressable({required this.onTap, required this.child, super.key});
  final VoidCallback onTap;
  final Widget child;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: widget.onTap,
    focusColor: Colors.transparent,
    onFocusChange: (v) => setState(
      () => _focused =
          v &&
          FocusManager.instance.highlightMode == FocusHighlightMode.traditional,
    ),
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: _focused ? Border.all(color: Tones.marker, width: 3) : null,
      ),
      child: widget.child,
    ),
  );
}

/// One row of choices per part that has more than one value.
class Filters extends StatelessWidget {
  const Filters({
    required this.looks,
    required this.look,
    required this.onChanged,
    super.key,
  });
  final Iterable<Look> looks;
  final Look look;
  final ValueChanged<Look> onChanged;

  @override
  Widget build(BuildContext context) {
    final parts = [
      for (final part in Part.values)
        if ({for (final l in looks) part.of(l)} case final values
            when values.length > 1)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Text(part.label, style: condensed),
              ),
              for (final v in values)
                _Choice(
                  part: part.label,
                  label: v,
                  chosen: v == part.of(look),
                  onTap: () => onChanged(change(looks, look, part, v)),
                ),
            ],
          ),
    ];
    // On a phone the pictures need the height, so the filters share one line.
    return MediaQuery.sizeOf(context).width < 640
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(spacing: 16, children: parts),
          )
        : Wrap(spacing: 24, runSpacing: 4, children: parts);
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.part,
    required this.label,
    required this.chosen,
    required this.onTap,
  });
  final String part, label;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: chosen,
    label: '$part, $label',
    excludeSemantics: true,
    onTap: onTap,
    child: Pressable(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40, minWidth: 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Center(
          widthFactor: 1,
          // Underlined, as a marker would, so colour is not the only sign.
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 3),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 3,
                  color: chosen ? Tones.marker : Colors.transparent,
                ),
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15,
                color: chosen ? Tones.marker : Tones.ink,
                fontWeight: chosen ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// One screen, large. Swipe or use the arrow keys for its other pictures; up
/// and down go to the screen before and after. What the screen opens is listed
/// below it, and the way taken is kept as a trail to walk back along.
class ScreenPage extends StatefulWidget {
  const ScreenPage(
    this.gallery,
    this.screens,
    this.start,
    this.look, {
    super.key,
  });
  final Gallery gallery;
  final List<Screen> screens;
  final int start;
  final Look look;

  @override
  State<ScreenPage> createState() => _ScreenPageState();
}

class _ScreenPageState extends State<ScreenPage> {
  late Screen _screen = widget.screens[widget.start];
  late int _shot = _screen.shots.indexOf(_screen.shot(widget.look)!);
  late PageController _pages = PageController(initialPage: _shot);
  final _strip = ScrollController();
  final _trail = <Screen>[];

  /// Where this screen is in the list; -1 for one reached through the flow.
  int get _at => widget.screens.indexOf(_screen);
  Look get _look => _screen.shots[_shot].look;

  static const _thumb = 64.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _followStrip());
  }

  @override
  void dispose() {
    _pages.dispose();
    _strip.dispose();
    super.dispose();
  }

  void _show(int shot) {
    if (shot < 0 || shot >= _screen.shots.length || !_pages.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context) || (shot - _shot).abs() > 1) {
      _pages.jumpToPage(shot);
    } else {
      _pages.animateToPage(
        shot,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _followStrip() {
    if (!_strip.hasClients) return;
    final p = _strip.position;
    _strip.jumpTo(
      ((_shot + .5) * _thumb - p.viewportDimension / 2).clamp(
        0,
        p.maxScrollExtent,
      ),
    );
  }

  void _go(int by) {
    final next = _at + by;
    if (_at < 0 || next < 0 || next >= widget.screens.length) return;
    _trail.clear();
    _jump(widget.screens[next]);
  }

  /// Into what this screen opens, or back to where it was opened from.
  void _follow(Screen to) {
    if (_trail.lastOrNull == to) {
      _trail.removeLast();
    } else {
      _trail.add(_screen);
    }
    _jump(to);
  }

  void _back([int? to]) {
    if (_trail.isEmpty) return;
    final at = to ?? _trail.length - 1;
    final screen = _trail[at];
    _trail.removeRange(at, _trail.length);
    _jump(screen);
  }

  void _jump(Screen to) {
    final look = _look;
    final old = _pages;
    setState(() {
      _screen = to;
      // Stay on the same look when the next screen has it.
      final same = _screen.shots.indexWhere((s) => s.look == look);
      _shot = same < 0 ? 0 : same;
      _pages = PageController(initialPage: _shot);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      old.dispose();
      _followStrip();
    });
  }

  void _close() => Navigator.of(context).pop(_look);

  @override
  Widget build(BuildContext context) {
    final shots = _screen.shots;
    final opens = widget.gallery.opensFrom(_screen);
    final from = widget.gallery.openedFrom(_screen);
    // A wide window shows what the screen opens beside it, so the flow reads
    // left to right.
    final wide = MediaQuery.sizeOf(context).width >= 960;
    final pictures = PageView.builder(
      key: ValueKey(_screen),
      controller: _pages,
      itemCount: shots.length,
      onPageChanged: (i) {
        setState(() => _shot = i);
        _followStrip();
      },
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.all(12),
        child: Center(
          child: Semantics(
            image: true,
            label:
                '${_screen.title}, ${Part.values.map((p) => p.of(shots[i].look)).join(', ')}',
            child: Picture(widget.gallery, shots[i]),
          ),
        ),
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _show(_shot - 1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _show(_shot + 1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _go(1),
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        const SingleActivator(LogicalKeyboardKey.backspace): _back,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Row(
                    children: [
                      BackButton(onPressed: _close),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _screen.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            Text(
                              _screen.route,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: condensed,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Previous screen',
                        onPressed: _at <= 0 ? null : () => _go(-1),
                        icon: const Icon(Icons.keyboard_arrow_up),
                      ),
                      IconButton(
                        tooltip: 'Next screen',
                        onPressed: _at < 0 || _at == widget.screens.length - 1
                            ? null
                            : () => _go(1),
                        icon: const Icon(Icons.keyboard_arrow_down),
                      ),
                    ],
                  ),
                ),
                if (_trail.isNotEmpty || from != null)
                  _Trail(
                    trail: _trail,
                    from: _trail.isEmpty ? from : null,
                    onBack: _back,
                    onFrom: () => _follow(from!),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Filters(
                      looks: [for (final s in shots) s.look],
                      look: _look,
                      onChanged: (l) =>
                          _show(shots.indexWhere((s) => s.look == l)),
                    ),
                  ),
                ),
                Expanded(
                  child: wide && opens.isNotEmpty
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: pictures),
                            _Opens(
                              gallery: widget.gallery,
                              opens: opens,
                              look: _look,
                              onOpen: _follow,
                              side: true,
                            ),
                          ],
                        )
                      : pictures,
                ),
                if (opens.isNotEmpty && !wide)
                  _Opens(
                    gallery: widget.gallery,
                    opens: opens,
                    look: _look,
                    onOpen: _follow,
                  ),
                SizedBox(
                  height: 104,
                  child: ListView.builder(
                    controller: _strip,
                    scrollDirection: Axis.horizontal,
                    itemExtent: _thumb,
                    itemCount: shots.length,
                    itemBuilder: (_, i) => Semantics(
                      button: true,
                      selected: i == _shot,
                      label: Part.values
                          .map((p) => p.of(shots[i].look))
                          .join(', '),
                      excludeSemantics: true,
                      onTap: () => _show(i),
                      child: Pressable(
                        onTap: () => _show(i),
                        child: Container(
                          margin: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            border: Border.all(
                              width: 3,
                              color: i == _shot
                                  ? Tones.marker
                                  : Colors.transparent,
                            ),
                          ),
                          child: Center(
                            child: Picture(
                              widget.gallery,
                              shots[i],
                              cacheWidth: 120,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The screens walked through to get here, each a step back.
class _Trail extends StatelessWidget {
  const _Trail({
    required this.trail,
    required this.from,
    required this.onBack,
    required this.onFrom,
  });
  final List<Screen> trail;
  final Screen? from;
  final void Function([int?]) onBack;
  final VoidCallback onFrom;

  @override
  Widget build(BuildContext context) => Align(
    // Under the title, where a path reads from.
    alignment: Alignment.centerLeft,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.only(left: 44, right: 16),
      child: Row(
        children: [
          if (from case final f?)
            TextButton.icon(
              onPressed: onFrom,
              icon: const Icon(Icons.subdirectory_arrow_left),
              label: Text('Opened from ${f.title}'),
            )
          else ...[
            for (final (i, s) in trail.indexed) ...[
              TextButton(onPressed: () => onBack(i), child: Text(s.title)),
              const Icon(Icons.chevron_right, size: 18, color: Tones.soft),
            ],
          ],
        ],
      ),
    ),
  );
}

/// What the screen opens: tap one to step into it. Beside the picture when
/// [side], else in a row under it.
class _Opens extends StatelessWidget {
  const _Opens({
    required this.gallery,
    required this.opens,
    required this.look,
    required this.onOpen,
    this.side = false,
  });
  final Gallery gallery;
  final List<Screen> opens;
  final Look look;
  final ValueChanged<Screen> onOpen;
  final bool side;

  Widget _tile(Screen o, Widget child) => Semantics(
    button: true,
    label: 'Open ${o.title}',
    excludeSemantics: true,
    onTap: () => onOpen(o),
    child: Pressable(onTap: () => onOpen(o), child: child),
  );

  Widget _picture(Screen o) =>
      Picture(gallery, o.shot(look) ?? o.shots.first, cacheWidth: 160);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final heading = Semantics(
      header: true,
      child: Row(
        children: [
          const Icon(
            Icons.subdirectory_arrow_right,
            size: 18,
            color: Tones.marker,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Opens from here (${opens.length})',
              style: text.titleMedium,
            ),
          ),
        ],
      ),
    );
    if (side) {
      return Container(
        width: 300,
        margin: const EdgeInsets.fromLTRB(0, 12, 16, 12),
        decoration: const BoxDecoration(
          color: Tones.sheet,
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: heading,
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.all(8),
                itemCount: opens.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (_, i) => _tile(
                  opens[i],
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 64,
                          height: 120,
                          child: _picture(opens[i]),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                opens[i].title,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(opens[i].group, style: condensed),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final label = MediaQuery.textScalerOf(context).scale(36);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: heading,
        ),
        SizedBox(
          height: 92 + label,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: opens.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, i) => _tile(
              opens[i],
              SizedBox(
                width: 96,
                child: Column(
                  children: [
                    SizedBox(height: 88, child: _picture(opens[i])),
                    const SizedBox(height: 4),
                    Text(
                      opens[i].title,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.25,
                        color: Tones.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
