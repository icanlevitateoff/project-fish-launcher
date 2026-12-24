import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/builds.dart';
import '../core/season_art.dart';
import 'theme.dart';

/// The picture on a version's card: the player's own, else the loading picture that comes with that game or another
/// one of its season, else Epic's lobby picture, else a map drawn from the version number.
class Cover extends StatelessWidget {
  final String version;
  final Build? build_;

  const Cover({super.key, required this.version, Build? build}) : build_ = build;

  @override
  Widget build(BuildContext context) {
    final drawn = CustomPaint(painter: _MapPainter(version), size: Size.infinite);
    Widget picture(File file) => Image.file(file,
        fit: BoxFit.cover, cacheWidth: 900, gaplessPlayback: true, width: double.infinity, height: double.infinity,
        errorBuilder: (_, _, _) => drawn);

    for (final path in [build_?.picture, build_?.splash.path]) {
      if (path != null && File(path).existsSync()) return picture(File(path));
    }
    final installed = installedArt(version, Library.instance.builds);
    if (installed != null) return picture(installed);
    return FutureBuilder(
        future: seasonArt(version),
        builder: (_, snapshot) => snapshot.data == null ? drawn : picture(snapshot.data!));
  }
}

/// The bottom of a cover with the version number on it, dark in every theme because it lies on a picture
class CoverLabel extends StatelessWidget {
  final String version;
  final double size, inset;

  /// A small line under the version
  final String? note;

  const CoverLabel(this.version, {super.key, this.note, this.size = 40, this.inset = 14});

  @override
  Widget build(BuildContext context) {
    final title = Text(version,
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.headlineLarge!.copyWith(fontSize: size, color: Colors.white));
    return Container(
      alignment: Alignment.bottomLeft,
      padding: EdgeInsets.fromLTRB(inset, 0, inset, 10),
      decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              stops: const [0.35, 1],
              colors: [const Color(0x00000000), context.palette.highContrast ? const Color(0xFF000000) : const Color(0xD9000000)])),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        // A number gets smaller on a narrow card, since "10...." says nothing. Only longer names are cut off.
        if (version.length <= 6) FittedBox(fit: BoxFit.scaleDown, child: title) else title,
        if (note != null)
          Text(note!, style: Theme.of(context).textTheme.bodySmall!.copyWith(color: Colors.white))
      ]));
  }
}

/// An island with height lines and the storm closing in. The season picks the colours, the update the shape.
class _MapPainter extends CustomPainter {
  final String version;

  _MapPainter(this.version);

  static const _seas = [
    (Color(0xFF123B52), Color(0xFF4E8F5B), Color(0xFF8C5BE8)),
    (Color(0xFF0F2F4F), Color(0xFFB98B4B), Color(0xFFE0589C)),
    (Color(0xFF17324A), Color(0xFFBFD5DC), Color(0xFF5B8DEF)),
    (Color(0xFF2B1F47), Color(0xFFC45F3C), Color(0xFFF0B13A)),
    (Color(0xFF0C3F45), Color(0xFF7FA63E), Color(0xFFB25CE0)),
    (Color(0xFF1C2350), Color(0xFF6C6FC9), Color(0xFF4FD0D6)),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final season = int.tryParse(version.split(".").first) ?? version.hashCode.abs();
    final random = Random(version.codeUnits.fold<int>(7, (sum, unit) => (sum * 31 + unit) & 0x3FFFFFFF));
    final (sea, land, storm) = _seas[season % _seas.length];
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = sea);

    final center = Offset(size.width * (0.42 + random.nextDouble() * 0.16), size.height * (0.4 + random.nextDouble() * 0.1));
    final radius = size.shortestSide * 0.48;
    final waves = [for (var i = 2; i < 7; i++) (i, random.nextDouble() * pi * 2, 0.16 / i * (0.5 + random.nextDouble()))];
    Path ring(double scale) {
      final path = Path();
      for (var step = 0; step <= 120; step++) {
        final angle = step / 120 * pi * 2;
        final wobble = waves.fold<double>(1, (sum, wave) => sum + sin(angle * wave.$1 + wave.$2) * wave.$3);
        final point = center + Offset(cos(angle) * 1.25, sin(angle)) * radius * scale * wobble;
        step == 0 ? path.moveTo(point.dx, point.dy) : path.lineTo(point.dx, point.dy);
      }
      return path..close();
    }

    canvas.drawPath(ring(1.1), Paint()..color = Color.lerp(sea, land, 0.25)!);
    for (var level = 0; level < 5; level++) {
      canvas.drawPath(ring(1 - level * 0.19), Paint()..color = Color.lerp(land, level.isEven ? Colors.white : sea, 0.05 * level)!);
    }

    final eye = center + Offset(random.nextDouble() - 0.5, random.nextDouble() - 0.5) * radius * 0.8;
    final safe = Rect.fromCircle(center: eye, radius: radius * (0.42 + random.nextDouble() * 0.2));
    canvas.drawPath(
        Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addOval(safe)),
        Paint()..color = storm.withValues(alpha: 0.42));
    canvas.drawOval(safe, Paint()..style = PaintingStyle.stroke..strokeWidth = 3..color = Colors.white);
  }

  @override
  bool shouldRepaint(_MapPainter old) => old.version != version;
}
