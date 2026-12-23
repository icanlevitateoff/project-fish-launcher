import 'package:material_ui/material_ui.dart';

import 'theme.dart';

const double kCardWidth = 220;

/// The grid all version cards are in
class CardGrid extends StatelessWidget {
  final double extent;
  final int count;
  final NullableIndexedWidgetBuilder builder;

  const CardGrid({super.key, required this.extent, required this.count, required this.builder});

  @override
  Widget build(BuildContext context) => GridView.builder(
      padding: const EdgeInsets.only(bottom: 28, top: 4, left: 4, right: 4),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: kCardWidth, mainAxisExtent: extent, crossAxisSpacing: 16, mainAxisSpacing: 16),
      itemCount: count,
      itemBuilder: builder);
}

/// The outline of a card. With [onTap] all of it is one button.
class CardShell extends StatefulWidget {
  final bool selected;
  final String? label;
  final VoidCallback? onTap;
  final Widget child;

  const CardShell({super.key, this.selected = false, this.label, this.onTap, required this.child});

  @override
  State<CardShell> createState() => _CardShellState();
}

class _CardShellState extends State<CardShell> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = widget.selected ? p.mark : _focused ? p.text : p.line;
    final width = widget.selected || _focused ? (p.highContrast ? 5.0 : 3.0) : p.stroke;
    return Semantics(
        button: widget.onTap != null,
        selected: widget.onTap == null ? null : widget.selected,
        label: widget.label,
        child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(10)),
            foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10), border: Border.all(color: color, width: width)),
            child: widget.onTap == null
                ? widget.child
                : Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                        onTap: widget.onTap,
                        onFocusChange: (value) => setState(() => _focused = value),
                        child: widget.child))));
  }
}
