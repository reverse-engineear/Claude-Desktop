import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../theme.dart';

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context, {bool listen = true}) {
    if (!listen) {
      final widget = context.getElementForInheritedWidgetOfExactType<AppScope>()?.widget as AppScope?;
      if (widget?.notifier == null) throw FlutterError('AppScope not found in widget tree');
      return widget!.notifier!;
    }
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    if (scope?.notifier == null) throw FlutterError('AppScope not found in widget tree');
    return scope!.notifier!;
  }
}

void showToast(BuildContext context, String message, {bool error = false}) {
  final c = AppColors.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    duration: Duration(seconds: error ? 5 : 2),
    backgroundColor: error ? c.danger : null,
    content: Row(
      children: [
        Icon(error ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded, size: 17, color: Colors.white),
        const SizedBox(width: 8),
        Expanded(child: Text(message, style: const TextStyle(color: Colors.white, fontSize: 13.5))),
      ],
    ),
  ));
}

class Pill extends StatelessWidget {
  final String label;
  final Color color;
  final Color? background;
  final IconData? icon;
  final double fontSize;

  const Pill(this.label, {super.key, required this.color, this.background, this.icon, this.fontSize = 11.5});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background ?? color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: fontSize + 2, color: color), const SizedBox(width: 4)],
          Text(label, style: TextStyle(color: color, fontSize: fontSize, fontWeight: FontWeight.w600, height: 1.2)),
        ],
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  const SectionHeader({super.key, required this.title, this.subtitle, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: c.text, letterSpacing: -0.3)),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(subtitle!, style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.4)),
                ],
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(width: 16),
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
          ],
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.action});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.border)),
                child: Icon(icon, color: c.muted, size: 24),
              ),
              const SizedBox(height: 14),
              Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.text), textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(message, style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.5), textAlign: TextAlign.center),
              if (action != null) ...[const SizedBox(height: 16), action!],
            ],
          ),
        ),
      ),
    );
  }
}

class HoverBuilder extends StatefulWidget {
  final Widget Function(BuildContext context, bool hovering) builder;
  final VoidCallback? onTap;

  const HoverBuilder({super.key, required this.builder, this.onTap});

  @override
  State<HoverBuilder> createState() => _HoverBuilderState();
}

class _HoverBuilderState extends State<HoverBuilder> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final child = MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: widget.builder(context, _hovering),
    );
    if (widget.onTap == null) return child;
    return GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.onTap, child: child);
  }
}

class CardBox extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final bool selected;
  final Color? color;

  const CardBox({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.onTap, this.selected = false, this.color});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: selected ? c.accent : c.border, width: selected ? 1.5 : 1),
      ),
      child: child,
    );
    if (onTap == null) return content;
    return HoverBuilder(
      onTap: onTap,
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          boxShadow: hovering ? [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.25 : 0.06), blurRadius: 14, offset: const Offset(0, 4))] : null,
        ),
        child: content,
      ),
    );
  }
}

class RotatingChevron extends StatelessWidget {
  final bool expanded;
  final Color? color;

  const RotatingChevron({super.key, required this.expanded, this.color});

  @override
  Widget build(BuildContext context) {
    return AnimatedRotation(
      turns: expanded ? 0.25 : 0,
      duration: const Duration(milliseconds: 150),
      child: Icon(Icons.chevron_right_rounded, size: 18, color: color ?? AppColors.of(context).muted),
    );
  }
}

class LoadingDots extends StatefulWidget {
  final Color? color;
  const LoadingDots({super.key, this.color});

  @override
  State<LoadingDots> createState() => _LoadingDotsState();
}

class _LoadingDotsState extends State<LoadingDots> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? AppColors.of(context).muted;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final phase = (_controller.value - i * 0.18) % 1.0;
            final alpha = 0.25 + 0.75 * (phase < 0.5 ? phase * 2 : (1 - phase) * 2);
            return Container(
              width: 4,
              height: 4,
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              decoration: BoxDecoration(color: color.withValues(alpha: alpha.clamp(0.2, 1.0)), shape: BoxShape.circle),
            );
          }),
        );
      },
    );
  }
}

/// The terracotta Claude starburst mark used in the sidebar and home hero.
class ClaudeMark extends StatelessWidget {
  final double size;
  final Color color;

  const ClaudeMark({super.key, this.size = 24, this.color = const Color(0xFFD97757)});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _ClaudeMarkPainter(color)),
    );
  }
}

class _ClaudeMarkPainter extends CustomPainter {
  final Color color;
  _ClaudeMarkPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = size.width / 2;
    // Slightly irregular 12-ray starburst reminiscent of Claude's spark mark.
    const rays = <(double, double)>[
      (0, 1.0), (30, 0.72), (60, 0.92), (90, 0.78), (120, 0.95), (150, 0.70),
      (180, 0.94), (210, 0.74), (240, 0.90), (270, 0.76), (300, 0.96), (330, 0.70),
    ];
    for (final ray in rays) {
      final rad = ray.$1 * 3.1415926535 / 180.0;
      final inner = r * 0.16;
      final outer = r * ray.$2;
      paint.strokeWidth = size.width * 0.105;
      canvas.drawLine(
        Offset(cx + inner * _cos(rad), cy + inner * _sin(rad)),
        Offset(cx + outer * _cos(rad), cy + outer * _sin(rad)),
        paint,
      );
    }
  }

  double _cos(double x) => _sin(x + 1.5707963268);
  double _sin(double x) {
    // Taylor approximation good enough for tiny ray angles.
    var t = x % (2 * 3.1415926535);
    if (t > 3.1415926535) t -= 2 * 3.1415926535;
    final x2 = t * t;
    return t * (1 - x2 / 6 + x2 * x2 / 120 - x2 * x2 * x2 / 5040);
  }

  @override
  bool shouldRepaint(covariant _ClaudeMarkPainter oldDelegate) => oldDelegate.color != color;
}

/// Top-left main-panel switch between the Chat home and the Code landing screen.
class MainModeSwitch extends StatelessWidget {
  final String active;

  const MainModeSwitch({super.key, required this.active});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, listen: false);
    final c = AppColors.of(context);
    Widget btn(IconData icon, bool selected, VoidCallback onTap, String tip) {
      return Tooltip(
        message: tip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 32,
            height: 30,
            decoration: BoxDecoration(
              color: selected ? c.cardHover : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: selected ? c.border : Colors.transparent),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 17, color: selected ? c.text : c.muted),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        btn(Icons.chat_bubble_outline_rounded, active == 'chat', () => state.setSection('chat'), 'Chat'),
        const SizedBox(width: 2),
        btn(Icons.code_rounded, active == 'code', () => state.setSection('code'), 'Code'),
      ],
    );
  }
}
