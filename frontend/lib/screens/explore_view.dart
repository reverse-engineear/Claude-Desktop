import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class ExploreView extends StatefulWidget {
  const ExploreView({super.key});

  @override
  State<ExploreView> createState() => _ExploreViewState();
}

class _ExploreViewState extends State<ExploreView> {
  final PageController _pages = PageController(viewportFraction: 0.88);
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);

    return ListView(
      padding: const EdgeInsets.fromLTRB(30, 24, 0, 36),
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 30),
          child: Row(
            children: [
              Text('Explore', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w500, color: c.text, letterSpacing: -0.4, fontFamily: 'Georgia')),
              const Spacer(),
              HoverBuilder(
                onTap: () => _createProfile(context, state, c),
                builder: (context, hovering) => Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: (c.isDark ? c.accent : const Color(0xFF141413)).withValues(alpha: hovering ? 0.86 : 1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: const Text('Create profile', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          height: 300,
          child: PageView(
            controller: _pages,
            padEnds: false,
            onPageChanged: (i) => setState(() => _page = i),
            children: const [
              _ExploreHero(
                title: 'Little Wins',
                description: 'An old manager told me to keep a folder of screenshots called Little Wins. So I turned it into a little desktop journal to drag them into and flip through!',
                author: 'pete',
                variant: 0,
              ),
              _ExploreHero(
                title: 'Meeting Prep',
                description: 'Turn scattered notes and calendar invites into a crisp brief with the decisions, questions, and next steps you actually need.',
                author: 'claude',
                variant: 1,
              ),
              _ExploreHero(
                title: 'Weekend Planner',
                description: 'A calm board for planning the weekend: ideas, errands, and a loose schedule that leaves room for nothing at all.',
                author: 'mira',
                variant: 2,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            for (var i = 0; i < 3; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                margin: const EdgeInsets.only(right: 6),
                width: _page == i ? 18 : 6,
                height: 6,
                decoration: BoxDecoration(color: _page == i ? c.muted : c.border, borderRadius: BorderRadius.circular(3)),
              ),
          ],
        ),
        const SizedBox(height: 28),
        Padding(
          padding: const EdgeInsets.only(right: 30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Meet the models', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w500, color: c.text, letterSpacing: -0.2)),
              const SizedBox(height: 4),
              Text('See what the newest Claude models can do.', style: TextStyle(fontSize: 13, color: c.muted)),
            ],
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 236,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(right: 30),
            children: [
              _ModelShowcaseCard(
                name: 'Fable 5.2',
                tagline: 'For your toughest challenges',
                colors: const [Color(0xFFE8DCC8), Color(0xFFF5EFE3)],
                accent: const Color(0xFF9B4F2B),
                picture: 0,
                onTap: () => _startWithModel(state, 'claude-fable-5-2', 'Fable 5.2'),
              ),
              const SizedBox(width: 12),
              _ModelShowcaseCard(
                name: 'Opus 5.6',
                tagline: 'For complex work and everyday tasks',
                colors: const [Color(0xFFC9DDE6), Color(0xFFE9F1F4)],
                accent: const Color(0xFF2E5E73),
                picture: 1,
                onTap: () => _startWithModel(state, 'claude-opus-5-6', 'Opus 5.6'),
              ),
              const SizedBox(width: 12),
              _ModelShowcaseCard(
                name: 'Sonnet 5.6',
                tagline: 'Most efficient for simpler tasks',
                colors: const [Color(0xFFF2D7C8), Color(0xFFFAEDE5)],
                accent: const Color(0xFFB35A34),
                picture: 2,
                onTap: () => _startWithModel(state, 'claude-sonnet-5-6', 'Sonnet 5.6'),
              ),
              const SizedBox(width: 12),
              _ModelShowcaseCard(
                name: 'Haiku 5.5',
                tagline: 'Fastest for quick answers',
                colors: const [Color(0xFFD6E9D8), Color(0xFFEFF7F0)],
                accent: const Color(0xFF2E7D43),
                picture: 3,
                onTap: () => _startWithModel(state, 'claude-haiku-5-5', 'Haiku 5.5'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 30),
        Padding(
          padding: const EdgeInsets.only(right: 30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Start something', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w500, color: c.text, letterSpacing: -0.2)),
              const SizedBox(height: 4),
              Text('Pick an idea and Claude will take it from there.', style: TextStyle(fontSize: 13, color: c.muted)),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 780 ? 3 : (constraints.maxWidth >= 520 ? 2 : 1);
                  const spacing = 12.0;
                  final w = (constraints.maxWidth - spacing * (cols - 1)) / cols;
                  final ideas = <(String, String, IconData, String)>[
                    ('Write', 'Draft a clear, well-structured piece of writing', Icons.edit_outlined, 'Help me draft a clear, well-structured piece of writing.'),
                    ('Learn', 'Explain a topic step by step with examples', Icons.school_outlined, 'Explain a concept step by step, with examples.'),
                    ('Analyze data', 'Break down data or a document and pull out insights', Icons.bar_chart_rounded, 'Break down the data I share and pull out the key insights.'),
                    ('Plan a project', 'Turn rough notes into a clear project plan', Icons.checklist_rounded, 'Help me turn rough notes into a clear project plan.'),
                    ('Make a prototype', 'Build a working prototype in a folder', Icons.web_asset_outlined, 'Build a small working prototype webpage in my folder.'),
                    ('Organize files', 'Tidy a folder into a clean, predictable structure', Icons.folder_open_rounded, 'Organize the files in my folder into a clean structure.'),
                  ];
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (final it in ideas)
                        SizedBox(
                          width: w,
                          child: HoverBuilder(
                            onTap: () => _startIdea(state, it.$4),
                            builder: (context, hovering) => AnimatedContainer(
                              duration: const Duration(milliseconds: 130),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: hovering ? c.card : c.surface,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: hovering ? c.accent.withValues(alpha: 0.4) : c.border.withValues(alpha: 0.85)),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9)),
                                    alignment: Alignment.center,
                                    child: Icon(it.$3, size: 17, color: c.text),
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(it.$1, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.text)),
                                        const SizedBox(height: 2),
                                        Text(it.$2, style: TextStyle(fontSize: 12.3, color: c.muted, height: 1.4)),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _startIdea(AppState state, String prompt) {
    state.startNewChat(mode: 'chat');
    state.sendMessage(prompt);
  }

  void _startWithModel(AppState state, String modelId, String label) {
    final match = state.models.where((m) => m.id == modelId).firstOrNull;
    if (match != null) {
      state.selectModel(match);
      state.startNewChat(mode: 'chat');
    } else {
      state.startNewChat(mode: 'chat');
      showToast(context, '$label is available from the model picker.');
    }
  }

  Future<void> _createProfile(BuildContext context, AppState state, AppColors c) async {
    final nameCtl = TextEditingController(text: (state.account['name'] ?? state.settings.displayName).toString());
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create profile'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtl, autofocus: true, decoration: const InputDecoration(labelText: 'Display name')),
              const SizedBox(height: 10),
              Text('Profiles let you share artifacts and ideas with the Explore community. Your local clone keeps everything on this computer.', style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save profile')),
        ],
      ),
    );
    if (saved == true && context.mounted) {
      try {
        await state.updateSettings({'display_name': nameCtl.text.trim().isEmpty ? 'there' : nameCtl.text.trim()});
        if (context.mounted) showToast(context, 'Profile saved');
      } catch (e) {
        if (context.mounted) showToast(context, '$e', error: true);
      }
    }
  }
}

class _ExploreHero extends StatelessWidget {
  final String title;
  final String description;
  final String author;
  final int variant;

  const _ExploreHero({required this.title, required this.description, required this.author, required this.variant});

  @override
  Widget build(BuildContext context) {
    final bg = switch (variant) {
      1 => const Color(0xFF3E5C63),
      2 => const Color(0xFF6B4A63),
      _ => const Color(0xFF8E1F1A),
    };
    final right = switch (variant) {
      1 => const Color(0xFF2E4A52),
      2 => const Color(0xFF45364C),
      _ => const Color(0xFF4E6A72),
    };
    return Padding(
      padding: const EdgeInsets.only(right: 14),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 262,
              color: bg,
              padding: const EdgeInsets.fromLTRB(20, 20, 18, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700, color: Colors.white, fontFamily: 'Georgia', letterSpacing: -0.3)),
                  const SizedBox(height: 10),
                  Expanded(
                    child: Text(description, maxLines: 5, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.9), height: 1.45)),
                  ),
                  Row(
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.24), shape: BoxShape.circle),
                        alignment: Alignment.center,
                        child: Icon(Icons.person_outline_rounded, size: 13, color: Colors.white.withValues(alpha: 0.92)),
                      ),
                      const SizedBox(width: 7),
                      Text(author, style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.88))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Container(
                        height: 30,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                        alignment: Alignment.center,
                        child: const Text('Open', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF1F1E1D))),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        height: 30,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(8)),
                        alignment: Alignment.center,
                        child: const Text('Make your own', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: Container(
                color: right,
                child: SizedBox.expand(child: CustomPaint(painter: _HeroArtPainter(variant: variant))),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroArtPainter extends CustomPainter {
  final int variant;

  const _HeroArtPainter({required this.variant});

  @override
  void paint(Canvas canvas, Size size) {
    // Soft gradient backdrop
    final bg = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: variant == 0
            ? const [Color(0xFF54717A), Color(0xFF3E565D)]
            : variant == 1
                ? const [Color(0xFF3D616A), Color(0xFF29444B)]
                : const [Color(0xFF5A4560), Color(0xFF392E40)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bg);

    final cx = size.width * 0.5;
    if (variant == 0) {
      // Notebook spread, propped up like a desktop journal.
      final notebook = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx, size.height * 0.62), width: size.width * 0.74, height: size.height * 0.88), const Radius.circular(10));
      canvas.save();
      canvas.translate(cx, size.height * 0.62);
      canvas.rotate(-0.04);
      canvas.translate(-cx, -size.height * 0.62);
      canvas.drawRRect(notebook.shift(const Offset(0, 6)), Paint()..color = Colors.black.withValues(alpha: 0.25));
      canvas.drawRRect(notebook, Paint()..color = const Color(0xFFE9E0CC));
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx, size.height * 0.62), width: size.width * 0.05, height: size.height * 0.88), const Radius.circular(4)), Paint()..color = const Color(0xFFC9A6A0).withValues(alpha: 0.55));
      // Spiral binding marks
      final bind = Paint()..color = const Color(0xFF8B6F5E).withValues(alpha: 0.5);
      for (var y = size.height * 0.21; y < size.height * 0.98; y += 12) {
        canvas.drawCircle(Offset(cx, y), 1.7, bind);
      }
      // Dotted page grid
      final dot = Paint()..color = const Color(0xFF8C7B62).withValues(alpha: 0.28);
      for (var x = size.width * 0.22; x < size.width * 0.92; x += 11) {
        for (var y = size.height * 0.22; y < size.height * 0.95; y += 11) {
          canvas.drawCircle(Offset(x, y), 0.8, dot);
        }
      }
      // Two little note cards taped onto the spread
      void note(Rect r, Color accent, int seed) {
        canvas.save();
        canvas.translate(r.center.dx, r.center.dy);
        canvas.rotate(seed.isEven ? -0.035 : 0.03);
        canvas.translate(-r.center.dx, -r.center.dy);
        canvas.drawRRect(RRect.fromRectAndRadius(r.shift(const Offset(0, 3)), const Radius.circular(5)), Paint()..color = Colors.black.withValues(alpha: 0.12));
        canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(5)), Paint()..color = Colors.white.withValues(alpha: 0.93));
        final line = Paint()..color = const Color(0xFF9A948A).withValues(alpha: 0.6)..strokeWidth = 2.4..strokeCap = StrokeCap.round;
        for (var i = 0; i < 4; i++) {
          final y = r.top + 20 + i * 7.0;
          canvas.drawLine(Offset(r.left + 8, y), Offset(r.left + r.width * (i == 0 ? 0.8 : 0.62 + i * 0.06), y), line);
        }
        canvas.drawCircle(Offset(r.left + 13, r.top + 11), 4, Paint()..color = accent);
        // masking tape
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(r.left + r.width * 0.45, r.top - 2), width: 30, height: 9), const Radius.circular(2)), Paint()..color = const Color(0xFFD8BE85).withValues(alpha: 0.9));
        canvas.restore();
      }
      note(Rect.fromLTWH(size.width * 0.2, size.height * 0.32, size.width * 0.34, size.height * 0.26), const Color(0xFF6FA2B8), 0);
      note(Rect.fromLTWH(size.width * 0.6, size.height * 0.28, size.width * 0.32, size.height * 0.27), const Color(0xFFD97757), 1);
      note(Rect.fromLTWH(size.width * 0.48, size.height * 0.66, size.width * 0.34, size.height * 0.24), const Color(0xFF7C9F78), 2);
      canvas.restore();
      // Script-ish headline overlay top-right
      final tp = TextPainter(
        text: const TextSpan(
          text: 'LITTLE WINS',
          style: TextStyle(fontSize: 27, fontWeight: FontWeight.w800, fontFamily: 'Georgia', fontStyle: FontStyle.italic, color: Colors.white, letterSpacing: 0.5),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width * 0.62);
      tp.paint(canvas, Offset(size.width * 0.30, size.height * 0.08));
      final tp2 = TextPainter(
        text: TextSpan(
          text: 'A DESKTOP DIARY FOR THE GOOD MOMENTS',
          style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.8), letterSpacing: 1.4),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width * 0.6);
      tp2.paint(canvas, Offset(size.width * 0.35, size.height * 0.25));
    } else {
      // Abstract card art for the other slides.
      final accent = variant == 1 ? const Color(0xFFE9C9A8) : const Color(0xFFF0C7D4);
      for (var i = 0; i < 5; i++) {
        final r = Rect.fromCenter(
          center: Offset(size.width * (0.2 + i * 0.16), size.height * (0.28 + math.sin(i * 1.4) * 0.12)),
          width: size.width * 0.3,
          height: size.height * 0.55,
        );
        canvas.save();
        canvas.translate(r.center.dx, r.center.dy);
        canvas.rotate(-0.16 + i * 0.08);
        canvas.drawRRect(RRect.fromRectAndRadius(r.translate(-r.center.dx, -r.center.dy), const Radius.circular(14)), Paint()..color = Color.lerp(accent, Colors.white, i * 0.13)!.withValues(alpha: 0.86));
        canvas.restore();
      }
      // A glassy sphere
      final sphere = Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.35, -0.35),
          colors: [Colors.white, Color(0xFFD7A38C), Color(0xFF6F4C5E)],
        ).createShader(Rect.fromCircle(center: Offset(size.width * 0.52, size.height * 0.58), radius: 46));
      canvas.drawCircle(Offset(size.width * 0.52, size.height * 0.58), 46, sphere);
    }
  }

  @override
  bool shouldRepaint(covariant _HeroArtPainter oldDelegate) => oldDelegate.variant != variant;
}

class _ModelShowcaseCard extends StatelessWidget {
  final String name;
  final String tagline;
  final List<Color> colors;
  final Color accent;
  final int picture;
  final VoidCallback onTap;

  const _ModelShowcaseCard({
    required this.name,
    required this.tagline,
    required this.colors,
    required this.accent,
    required this.picture,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return HoverBuilder(
      onTap: onTap,
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: 220,
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: hovering ? c.border : c.border.withValues(alpha: 0.6)),
          boxShadow: hovering
              ? [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.3 : 0.07), blurRadius: 16, offset: const Offset(0, 5))]
              : null,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 150,
              width: double.infinity,
              child: CustomPaint(painter: _ModelArtPainter(colors: colors, accent: accent, seed: picture)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.text)),
                  const SizedBox(height: 3),
                  Text(tagline, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.muted, height: 1.35)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModelArtPainter extends CustomPainter {
  final List<Color> colors;
  final Color accent;
  final int seed;

  const _ModelArtPainter({required this.colors, required this.accent, required this.seed});

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()
      ..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bg);
    final rnd = math.Random(seed * 977 + 13);
    for (var i = 0; i < 7; i++) {
      final center = Offset(size.width * (0.1 + rnd.nextDouble() * 0.8), size.height * (0.1 + rnd.nextDouble() * 0.8));
      final radius = 12.0 + rnd.nextDouble() * 34;
      final col = i.isEven ? accent : Colors.white;
      canvas.drawCircle(center, radius, Paint()..color = col.withValues(alpha: 0.14 + rnd.nextDouble() * 0.22));
    }
    // Central emblem
    final p = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    final center = Offset(size.width * 0.5, size.height * 0.5);
    if (seed == 0) {
      // Layered petals
      for (var i = 0; i < 6; i++) {
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.rotate(i * math.pi / 3);
        canvas.drawOval(Rect.fromCenter(center: const Offset(0, -25), width: 18, height: 44), p..color = accent.withValues(alpha: 0.72));
        canvas.restore();
      }
      canvas.drawCircle(center, 7, Paint()..color = const Color(0xFFF7F0E3));
    } else if (seed == 1) {
      // Woven grid tiles
      for (var r = 0; r < 3; r++) {
        for (var c0 = 0; c0 < 4; c0++) {
          final rect = RRect.fromRectAndRadius(Rect.fromLTWH(size.width * 0.2 + c0 * 24, size.height * 0.3 + r * 22, 20, 18), const Radius.circular(4));
          final pal = [accent, const Color(0xFFE9A36B), const Color(0xFF8FB7C4), const Color(0xFFF1D6A0)][(r + c0) % 4];
          canvas.drawRRect(rect, Paint()..color = pal.withValues(alpha: 0.82));
        }
      }
    } else if (seed == 2) {
      // Ceramic vases on a shelf
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, size.height * 0.72, size.width, 6), const Radius.circular(2)), Paint()..color = accent.withValues(alpha: 0.45));
      for (var i = 0; i < 3; i++) {
        final cx = size.width * (0.28 + i * 0.22);
        final h = 52.0 - i * 7;
        final path = Path()
          ..moveTo(cx - 12, size.height * 0.72)
          ..quadraticBezierTo(cx - 24, size.height * 0.72 - h * 0.5, cx - 8, size.height * 0.72 - h)
          ..lineTo(cx + 8, size.height * 0.72 - h)
          ..quadraticBezierTo(cx + 24, size.height * 0.72 - h * 0.5, cx + 12, size.height * 0.72)
          ..close();
        canvas.drawPath(path, Paint()..color = Color.lerp(accent, Colors.white, 0.42 + i * 0.15)!.withValues(alpha: 0.86));
      }
    } else {
      // Color wheel
      final center2 = Offset(size.width * 0.5, size.height * 0.5);
      for (var i = 0; i < 12; i++) {
        final paint = Paint()
          ..color = HSVColor.fromAHSV(0.9, i * 30.0, 0.55, 0.85).toColor()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 12;
        canvas.drawArc(Rect.fromCircle(center: center2, radius: 38), i * math.pi / 6, math.pi / 6 - 0.08, false, paint);
      }
      canvas.drawCircle(center2, 20, Paint()..color = colors[1]);
    }
  }

  @override
  bool shouldRepaint(covariant _ModelArtPainter oldDelegate) => oldDelegate.seed != seed;
}
