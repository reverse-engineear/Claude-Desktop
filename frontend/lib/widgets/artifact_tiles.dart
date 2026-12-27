import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

class ArtifactKind {
  final String id;
  final String label;
  final Color bg;
  final Color fg;
  final IconData icon;

  const ArtifactKind(this.id, this.label, this.bg, this.fg, this.icon);
}

const List<ArtifactKind> kArtifactKinds = [
  ArtifactKind('docs', 'Docs', Color(0xFFDCE8FA), Color(0xFF2F5FA7), Icons.description_outlined),
  ArtifactKind('slides', 'Slides', Color(0xFFF7DCCB), Color(0xFF9B4F2B), Icons.slideshow_outlined),
  ArtifactKind('sheets', 'Sheets', Color(0xFFCFEBD6), Color(0xFF2E7D43), Icons.grid_on_rounded),
  ArtifactKind('design', 'Design', Color(0xFFE6DFF7), Color(0xFF5B4B8A), Icons.palette_outlined),
  ArtifactKind('whiteboard', 'Whiteboard', Color(0xFFF7D6E0), Color(0xFF9C3C5A), Icons.join_inner_rounded),
];

const List<String> kPanelKindOrder = ['docs', 'sheets', 'slides', 'whiteboard', 'design'];

ArtifactKind artifactKindById(String id) => kArtifactKinds.firstWhere((k) => k.id == id, orElse: () => kArtifactKinds.first);

/// Large colored tile used by "Your library → Make something new".
class MakeSomethingTile extends StatelessWidget {
  final ArtifactKind kind;
  final VoidCallback onTap;
  final double width;
  final double height;

  const MakeSomethingTile({super.key, required this.kind, required this.onTap, this.width = 108, this.height = 80});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _TileHover(
            onTap: onTap,
            builder: (hovering) => AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              height: height,
              width: width,
              decoration: BoxDecoration(
                color: kind.bg,
                borderRadius: BorderRadius.circular(12),
                boxShadow: hovering
                    ? [BoxShadow(color: kind.fg.withValues(alpha: 0.18), blurRadius: 14, offset: const Offset(0, 4))]
                    : null,
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(painter: _TilePatternPainter(color: kind.fg)),
                  ),
                  Positioned(
                    left: 12,
                    bottom: 12,
                    child: Icon(kind.icon, size: 24, color: kind.fg),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 7),
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: Text(kind.label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.text)),
          ),
        ],
      ),
    );
  }
}

/// Compact tile used by the right-hand "Make something new" panel.
class MakeSomethingCompact extends StatelessWidget {
  final ArtifactKind kind;
  final VoidCallback onTap;
  final bool loading;

  const MakeSomethingCompact({super.key, required this.kind, required this.onTap, this.loading = false});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return _TileHover(
      onTap: onTap,
      borderRadius: 10,
      builder: (hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: hovering ? c.cardHover : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(color: kind.bg, borderRadius: BorderRadius.circular(7)),
              alignment: Alignment.center,
              child: loading
                  ? SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: kind.fg))
                  : Icon(kind.icon, size: 15, color: kind.fg),
            ),
            const SizedBox(width: 8),
            Text(kind.label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: c.text)),
          ],
        ),
      ),
    );
  }
}

class _TileHover extends StatefulWidget {
  final VoidCallback onTap;
  final Widget Function(bool hovering) builder;
  final double borderRadius;

  const _TileHover({required this.onTap, required this.builder, this.borderRadius = 12});

  @override
  State<_TileHover> createState() => _TileHoverState();
}

class _TileHoverState extends State<_TileHover> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: widget.builder(_hovering),
      ),
    );
  }
}

class _TilePatternPainter extends CustomPainter {
  final Color color;

  const _TilePatternPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.13)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    // Soft diagonal pattern of duplicated rounded sheets, like the official tiles.
    for (var i = 0; i < 3; i++) {
      final dx = size.width * (0.52 + i * 0.17);
      final dy = size.height * (0.08 + (i.isEven ? 0.0 : 0.28));
      canvas.save();
      canvas.translate(dx, dy);
      canvas.rotate(-0.35 + i * 0.12);
      final r = RRect.fromRectAndRadius(const Rect.fromLTWH(-12, -15, 34, 42), const Radius.circular(5));
      canvas.drawRRect(r, paint);
      canvas.restore();
    }
    // Faint dotted texture.
    final dot = Paint()..color = color.withValues(alpha: 0.10);
    for (var x = 0.0; x < size.width; x += 11) {
      for (var y = 0.0; y < size.height; y += 11) {
        final d = math.sin((x + y) * 0.14);
        if (d > 0.45) canvas.drawCircle(Offset(x, y), 0.8, dot);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TilePatternPainter oldDelegate) => oldDelegate.color != color;
}
