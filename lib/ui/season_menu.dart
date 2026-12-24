import 'package:material_ui/material_ui.dart';

import '../core/seasons.dart';

/// Picks a chapter or season. It only offers the ones that [versions] are from.
class SeasonMenu extends StatefulWidget {
  final Iterable<String> versions;
  final SeasonFilter? value;
  final ValueChanged<SeasonFilter?> onChanged;

  const SeasonMenu({super.key, required this.versions, required this.value, required this.onChanged});

  @override
  State<SeasonMenu> createState() => _SeasonMenuState();
}

class _SeasonMenuState extends State<SeasonMenu> {
  /// The chapter whose seasons are listed
  int? _unfolded;

  Widget _option(String label, SeasonFilter? option, {bool indented = false}) => Padding(
      padding: EdgeInsets.only(left: indented ? 24 : 0),
      child: RadioMenuButton<SeasonFilter?>(
          value: option, groupValue: widget.value, onChanged: (_) => widget.onChanged(option), child: Text(label)));

  // Not a submenu: hovering opens those, and the click that follows closes them again
  Widget _chapter(int chapter) => Semantics(
      expanded: chapter == _unfolded,
      child: MenuItemButton(
          closeOnActivate: false,
          onPressed: () => setState(() => _unfolded = chapter == _unfolded ? null : chapter),
          leadingIcon: Icon(chapter == _unfolded ? Icons.expand_less : Icons.expand_more),
          child: Text("Chapter $chapter")));

  @override
  Widget build(BuildContext context) {
    final label = widget.value?.label ?? "All seasons";
    return MenuAnchor(
        onOpen: () => setState(() => _unfolded = widget.value?.chapter),
        menuChildren: [
          _option("All seasons", null),
          for (final MapEntry(key: chapter, value: seasons) in chaptersOf(widget.versions).entries)
            if (chapter == null)
              _option("Other versions", const SeasonFilter(null))
            else ...[
              _chapter(chapter),
              if (chapter == _unfolded) ...[
                _option("All of Chapter $chapter", SeasonFilter(chapter), indented: true),
                for (final season in seasons) _option(season, SeasonFilter(chapter, season), indented: true)
              ]
            ]
        ],
        builder: (context, menu, _) => OutlinedButton.icon(
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            icon: const Icon(Icons.filter_list, size: 20),
            label: Text(label, semanticsLabel: "Show: $label")));
  }
}
