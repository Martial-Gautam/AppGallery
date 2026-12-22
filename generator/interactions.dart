part of 'gallery_test.dart';

// Only move lazy lists after exhausting their mounted controls. Record the
// position before ensureVisible or a form field can move it.
class _ListVisit {
  final _initial = <ScrollPosition, double>{};
  final _advanced = <ScrollPosition, int>{};
  int moves = 0;

  void remember(Route<dynamic>? route) {
    for (final e in find.byType(Scrollable).evaluate()) {
      if (route != null && ModalRoute.of(e) != route) continue;
      final state = (e as StatefulElement).state as ScrollableState;
      final p = state.position;
      if (p.axis != Axis.vertical || !p.hasContentDimensions || !p.hasPixels)
        continue;
      if (p.maxScrollExtent > 0) _initial.putIfAbsent(p, () => p.pixels);
    }
  }

  bool advance() {
    if (moves >= 6) return false;
    for (final p in _initial.keys) {
      if (!_active(p)) continue;
      final n = _advanced[p] ?? 0;
      if (n >= 4 || p.extentAfter < 1 || p.viewportDimension <= 0) continue;
      _advanced[p] = n + 1;
      moves++;
      p.jumpTo(
        n == 3 && p.maxScrollExtent.isFinite
            ? p.maxScrollExtent
            : (p.pixels + p.viewportDimension * 0.85)
                  .clamp(p.minScrollExtent, p.maxScrollExtent)
                  .toDouble(),
      );
      return true;
    }
    return false;
  }

  bool _active(ScrollPosition p) {
    final state = p.context;
    return state is ScrollableState &&
        state.mounted &&
        identical(state.position, p) &&
        p.hasContentDimensions;
  }

  void restore() {
    for (final entry in _initial.entries) {
      final p = entry.key;
      if (!_active(p)) continue;
      final target = entry.value
          .clamp(p.minScrollExtent, p.maxScrollExtent)
          .toDouble();
      if (p.pixels != target) p.jumpTo(target);
    }
  }
}

// Try one of the visible choices before a submission dismisses the form.
bool _choice(_Spot s) {
  final w = s.element?.widget;
  return w is Checkbox ||
      w is Switch ||
      w is ChoiceChip ||
      w is FilterChip ||
      s.element?.findAncestorWidgetOfExactType<ChoiceChip>() != null ||
      s.element?.findAncestorWidgetOfExactType<FilterChip>() != null;
}
