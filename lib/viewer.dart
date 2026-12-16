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
    final shown = [for (final s in found) if (s.shot(_look) != null) s];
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
                          Flexible(child: Text('${g.name} ${g.version}', style: text.titleLarge)),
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
                  Filters(looks: g.looks, look: _look, onChanged: (l) => setState(() => _look = l)),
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
              _grid([for (final s in shown) if (s.group == group) s], shown),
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
      child: Semantics(header: true, child: Text(label, style: Theme.of(context).textTheme.titleLarge)),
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
            key: ValueKey(screens[i]), // a search must not leave another screen's picture here
            gallery: widget.gallery,
            screen: screens[i],
            look: _look,
            onTap: () async {
              final left = await Navigator.of(context).push<Look>(
                MaterialPageRoute(
                  builder: (_) => ScreenPage(widget.gallery, all, all.indexOf(screens[i]), _look),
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
  const _Tile({required this.gallery, required this.screen, required this.look, required this.onTap, super.key});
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
          Expanded(child: Picture(gallery, screen.shot(look)!, cacheWidth: 480)),
          const SizedBox(height: 6),
          Text(screen.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
          Text(screen.route, maxLines: 1, overflow: TextOverflow.ellipsis, style: condensed),
        ],
      ),
    ),
  );
}

class Picture extends StatelessWidget {
  const Picture(this.gallery, this.shot, {this.cacheWidth, super.key});
  final Gallery gallery;
  final Shot shot;
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: shot.look.width / shot.look.height,
    child: Image.memory(
      gallery.picture(shot),
      cacheWidth: cacheWidth,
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
      () => _focused = v && FocusManager.instance.highlightMode == FocusHighlightMode.traditional,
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
  const Filters({required this.looks, required this.look, required this.onChanged, super.key});
  final Iterable<Look> looks;
  final Look look;
  final ValueChanged<Look> onChanged;

  @override
  Widget build(BuildContext context) {
    final parts = [
      for (final part in Part.values)
        if ({for (final l in looks) part.of(l)} case final values when values.length > 1)
          Row(
            mainAxisSize: MainAxisSize.min,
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
  const _Choice({required this.part, required this.label, required this.chosen, required this.onTap});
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
              border: Border(bottom: BorderSide(width: 3, color: chosen ? Tones.marker : Colors.transparent)),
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
/// and down go to the screen before and after.
class ScreenPage extends StatefulWidget {
  const ScreenPage(this.gallery, this.screens, this.start, this.look, {super.key});
  final Gallery gallery;
  final List<Screen> screens;
  final int start;
  final Look look;

  @override
  State<ScreenPage> createState() => _ScreenPageState();
}

class _ScreenPageState extends State<ScreenPage> {
  late int _at = widget.start;
  late int _shot = _screen.shots.indexOf(_screen.shot(widget.look)!);
  late PageController _pages = PageController(initialPage: _shot);
  final _strip = ScrollController();

  Screen get _screen => widget.screens[_at];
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
      _pages.animateToPage(shot, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
    }
  }

  void _followStrip() {
    if (!_strip.hasClients) return;
    final p = _strip.position;
    _strip.jumpTo(((_shot + .5) * _thumb - p.viewportDimension / 2).clamp(0, p.maxScrollExtent));
  }

  void _go(int by) {
    final next = _at + by;
    if (next < 0 || next >= widget.screens.length) return;
    final look = _look;
    final old = _pages;
    setState(() {
      _at = next;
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
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _show(_shot - 1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _show(_shot + 1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _go(1),
        const SingleActivator(LogicalKeyboardKey.escape): _close,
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
                            Text(_screen.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge),
                            Text(_screen.route, maxLines: 1, overflow: TextOverflow.ellipsis, style: condensed),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Previous screen',
                        onPressed: _at == 0 ? null : () => _go(-1),
                        icon: const Icon(Icons.keyboard_arrow_up),
                      ),
                      IconButton(
                        tooltip: 'Next screen',
                        onPressed: _at == widget.screens.length - 1 ? null : () => _go(1),
                        icon: const Icon(Icons.keyboard_arrow_down),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Filters(
                      looks: [for (final s in shots) s.look],
                      look: _look,
                      onChanged: (l) => _show(shots.indexWhere((s) => s.look == l)),
                    ),
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    key: ValueKey(_at),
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
                          label: '${_screen.title}, ${Part.values.map((p) => p.of(shots[i].look)).join(', ')}',
                          child: Picture(widget.gallery, shots[i]),
                        ),
                      ),
                    ),
                  ),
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
                      label: Part.values.map((p) => p.of(shots[i].look)).join(', '),
                      excludeSemantics: true,
                      onTap: () => _show(i),
                      child: Pressable(
                        onTap: () => _show(i),
                        child: Container(
                          margin: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            border: Border.all(width: 3, color: i == _shot ? Tones.marker : Colors.transparent),
                          ),
                          child: Center(child: Picture(widget.gallery, shots[i], cacheWidth: 120)),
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
