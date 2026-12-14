import 'package:aangan_app/family_world/domain/family_edge.dart';
import 'package:aangan_app/family_world/domain/family_graph.dart';
import 'package:aangan_app/family_world/domain/family_node.dart';
import 'package:aangan_app/family_world/map/map_view.dart';
import 'package:aangan_app/models/relationship.dart';
import 'package:aangan_app/theme/app_theme.dart';
import 'package:aangan_app/widgets/bottom_nav.dart';
import 'package:flutter/material.dart';
import 'package:widgetbook/widgetbook.dart';

// Every screen here is fed made-up data; nothing talks to Supabase.
void main() => runApp(const ScreenBook());

class ScreenBook extends StatelessWidget {
  const ScreenBook({super.key});

  @override
  Widget build(BuildContext context) {
    return Widgetbook.material(
      directories: [
        WidgetbookFolder(
          name: 'Nest',
          children: [
            WidgetbookComponent(
              name: 'Family map',
              useCases: [
                WidgetbookUseCase(
                  name: 'Four generations',
                  builder: (_) => FamilyMapView(graph: _family(), maxDegree: 4),
                ),
                WidgetbookUseCase(
                  name: 'Just you',
                  builder: (_) =>
                      FamilyMapView(graph: _justYou(), maxDegree: 4),
                ),
              ],
            ),
          ],
        ),
        WidgetbookFolder(
          name: 'Shared',
          children: [
            WidgetbookComponent(
              name: 'Bottom nav',
              useCases: [
                for (final (i, tab) in [
                  'Buzz',
                  'Feed',
                  'Nest',
                  'Trunk',
                  'Events',
                ].indexed)
                  WidgetbookUseCase(
                    name: '$tab tab',
                    builder: (_) => Scaffold(
                      backgroundColor: AppPalette.background,
                      bottomNavigationBar: BottomNavBar(
                        currentIndex: i,
                        onTap: (_) {},
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ],
      addons: [
        // Painters read the static palette, so the scheme is set before the
        // screen builds, as the golden tests do.
        ThemeAddon<AppScheme>(
          themes: const [
            WidgetbookTheme(name: 'Daylight', data: AppScheme.daylight),
            WidgetbookTheme(name: 'Midnight', data: AppScheme.midnight),
            WidgetbookTheme(name: 'Dusk', data: AppScheme.dusk),
          ],
          themeBuilder: (context, scheme, child) {
            AppPalette.active = scheme;
            return Theme(
              data: AppTheme.forScheme(scheme),
              child: Material(color: scheme.ground, child: child),
            );
          },
        ),
        ViewportAddon(AndroidViewports.phones),
        TextScaleAddon(min: 1, max: 2, divisions: 4),
      ],
    );
  }
}

FamilyNode _n(String id, String name, {String? gender, bool self = false}) =>
    FamilyNode(id: id, fullName: name, gender: gender, isSelf: self);

FamilyGraph _justYou() => FamilyGraph(
  nodes: [_n('you', 'Aarav', gender: 'male', self: true)],
  edges: const [],
  centerId: 'you',
);

FamilyGraph _family() => FamilyGraph(
  nodes: [
    _n('you', 'Aarav', gender: 'male', self: true),
    _n('father', 'Papa', gender: 'male'),
    _n('mother', 'Mummy', gender: 'female'),
    _n('dada', 'Dada', gender: 'male'),
    _n('dadi', 'Dadi', gender: 'female'),
    _n('nana', 'Nana', gender: 'male'),
    _n('nani', 'Nani', gender: 'female'),
    _n('sister', 'Priya', gender: 'female'),
    _n('son', 'Kabir', gender: 'male'),
  ],
  edges: [
    FamilyEdge(fromId: 'you', toId: 'father', type: RelationshipType.father),
    FamilyEdge(fromId: 'you', toId: 'mother', type: RelationshipType.mother),
    FamilyEdge(fromId: 'you', toId: 'sister', type: RelationshipType.sibling),
    FamilyEdge(fromId: 'you', toId: 'son', type: RelationshipType.child),
    FamilyEdge(fromId: 'father', toId: 'dada', type: RelationshipType.father),
    FamilyEdge(fromId: 'father', toId: 'dadi', type: RelationshipType.mother),
    FamilyEdge(fromId: 'mother', toId: 'nana', type: RelationshipType.father),
    FamilyEdge(fromId: 'mother', toId: 'nani', type: RelationshipType.mother),
  ],
  centerId: 'you',
);
