import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../i18n.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';

/// Notifications panel shown from the sidebar bell (usually inside a dialog).
class NotificationsPanel extends StatefulWidget {
  final AppState state;
  final VoidCallback onClose;

  const NotificationsPanel({super.key, required this.state, required this.onClose});

  @override
  State<NotificationsPanel> createState() => _NotificationsPanelState();
}

class _NotificationsPanelState extends State<NotificationsPanel> {
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh(widget.state, silent: widget.state.notifications.isNotEmpty);
    });
  }

  AppState _liveState(BuildContext context) {
    try {
      return AppScope.of(context);
    } catch (_) {
      return widget.state;
    }
  }

  Future<void> _refresh(AppState state, {bool silent = false}) async {
    if (_busy) return;
    if (mounted) {
      setState(() {
        _busy = true;
        if (!silent) _error = null;
      });
    }
    try {
      await state.loadNotifications();
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (!mounted) return;
      if (silent) {
        setState(() => _busy = false);
        return;
      }
      setState(() => _error = '$e');
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  Future<void> _markRead(AppState state, AppNotification n) async {
    if (n.read || _busy) return;
    try {
      await state.api.post('/api/notifications/${n.id}/read');
      await state.loadNotifications();
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    }
  }

  Future<void> _delete(AppState state, AppNotification n) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await state.api.delete('/api/notifications/${n.id}');
      await state.loadNotifications();
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _markAllRead(AppState state) async {
    final unread = state.notifications.where((n) => !n.read).toList();
    if (unread.isEmpty || _busy) return;
    setState(() => _busy = true);
    String? failure;
    for (final n in unread) {
      try {
        await state.api.post('/api/notifications/${n.id}/read');
      } catch (e) {
        failure = '$e';
        break;
      }
    }
    try {
      await state.loadNotifications();
    } catch (e) {
      failure ??= '$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (failure != null) _error = failure;
    });
    if (failure != null) showToast(context, failure, error: true);
  }

  Future<void> _clearAll(AppState state, String lang) async {
    if (state.notifications.isEmpty || _busy) return;
    final c = AppColors.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(lang, 'clearAll')),
        content: Text(tr(lang, 'clearAllConfirm', 'Delete all notifications? This cannot be undone.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(lang, 'cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(lang, 'delete')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    String? failure;
    for (final n in List<AppNotification>.from(state.notifications)) {
      try {
        await state.api.delete('/api/notifications/${n.id}');
      } catch (e) {
        failure = '$e';
        break;
      }
    }
    try {
      await state.loadNotifications();
    } catch (e) {
      failure ??= '$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (failure != null) _error = failure;
    });
    if (failure != null) showToast(context, failure, error: true);
  }

  (IconData, Color) _kindStyle(AppColors c, String kind) {
    final k = kind.toLowerCase();
    if (k.contains('task') || k.contains('sched')) {
      return (Icons.schedule_send_rounded, c.accent);
    }
    if (k.contains('error') || k.contains('fail') || k.contains('warn')) {
      return (Icons.error_outline_rounded, c.danger);
    }
    if (k.contains('success') || k.contains('done') || k.contains('complete')) {
      return (Icons.check_circle_outline_rounded, c.success);
    }
    return (Icons.notifications_none_rounded, c.muted);
  }

  @override
  Widget build(BuildContext context) {
    final state = _liveState(context);
    final c = AppColors.of(context);
    final lang = state.settings.language;
    final items = state.notifications;
    final unread = items.where((n) => !n.read).length;

    return Container(
      width: 420,
      constraints: const BoxConstraints(maxHeight: 580),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.border),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.45 : 0.16), blurRadius: 30, offset: const Offset(0, 10))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(9)),
                  alignment: Alignment.center,
                  child: Icon(Icons.notifications_none_rounded, size: 17, color: c.accent),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              tr(lang, 'notifications'),
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.text, height: 1.2),
                            ),
                          ),
                          if (unread > 0) ...[
                            const SizedBox(width: 7),
                            Pill('$unread', color: c.accent, background: c.accentSoft, fontSize: 10.5),
                          ],
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        unread > 0 ? '$unread unread' : tr(lang, 'noNotifications'),
                        style: TextStyle(fontSize: 11.5, color: c.faint, height: 1.2),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  iconSize: 19,
                  icon: Icon(Icons.close_rounded, color: c.muted),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: c.card,
              border: Border.symmetric(horizontal: BorderSide(color: c.border)),
            ),
            child: Wrap(
              spacing: 2,
              runSpacing: 0,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  onPressed: _busy ? null : () => _refresh(state),
                  style: _toolbarButtonStyle(c),
                  icon: _busy
                      ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.refresh_rounded, size: 15),
                  label: Text(tr(lang, 'refresh')),
                ),
                TextButton.icon(
                  onPressed: (_busy || unread == 0) ? null : () => _markAllRead(state),
                  style: _toolbarButtonStyle(c),
                  icon: const Icon(Icons.done_all_rounded, size: 15),
                  label: Text(tr(lang, 'markAllRead')),
                ),
                TextButton.icon(
                  onPressed: (_busy || items.isEmpty) ? null : () => _clearAll(state, lang),
                  style: _toolbarButtonStyle(c, danger: true),
                  icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                  label: Text(tr(lang, 'clearAll')),
                ),
              ],
            ),
          ),
          Flexible(
            child: _body(context, c, lang, state, items, unread),
          ),
        ],
      ),
    );
  }

  ButtonStyle _toolbarButtonStyle(AppColors c, {bool danger = false}) {
    return TextButton.styleFrom(
      foregroundColor: danger ? c.danger : c.muted,
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
      minimumSize: const Size(0, 30),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600),
    );
  }

  Widget _body(BuildContext context, AppColors c, String lang, AppState state, List<AppNotification> items, int unread) {
    if (items.isEmpty) {
      if (_error != null) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_off_rounded, size: 26, color: c.danger),
                const SizedBox(height: 8),
                Text(_error!, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4)),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _refresh(state),
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: Text(tr(lang, 'retry')),
                ),
              ],
            ),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.border)),
              alignment: Alignment.center,
              child: Icon(Icons.notifications_off_outlined, size: 22, color: c.muted),
            ),
            const SizedBox(height: 12),
            Text(tr(lang, 'noNotifications'), style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.text)),
            const SizedBox(height: 5),
            Text(
              tr(lang, 'noNotificationsMessage'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.45),
            ),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(10, 8, 10, 0),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(8)),
            child: Text(_error!, style: TextStyle(fontSize: 11.5, color: c.danger)),
          ),
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            padding: const EdgeInsets.all(10),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 7),
            itemBuilder: (context, index) => _tile(context, c, lang, state, items[index]),
          ),
        ),
      ],
    );
  }

  Widget _tile(BuildContext context, AppColors c, String lang, AppState state, AppNotification n) {
    final (icon, color) = _kindStyle(c, n.kind);
    final unread = !n.read;
    return HoverBuilder(
      onTap: unread ? () => _markRead(state, n) : null,
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.fromLTRB(10, 9, 4, 9),
        decoration: BoxDecoration(
          color: hovering ? c.cardHover : (unread ? c.surface : c.card),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: unread ? c.accent.withValues(alpha: 0.35) : c.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(8)),
              alignment: Alignment.center,
              child: Icon(icon, size: 16, color: color),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (unread) ...[
                        Container(
                          width: 7,
                          height: 7,
                          margin: const EdgeInsets.only(top: 5),
                          decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          n.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
                            color: unread ? c.text : c.muted,
                            height: 1.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (n.body.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      n.body,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.2, color: c.muted, height: 1.4),
                    ),
                  ],
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Icon(Icons.schedule_rounded, size: 11, color: c.faint),
                      const SizedBox(width: 3),
                      Text(relativeTime(n.createdAt), style: TextStyle(fontSize: 10.8, color: c.faint)),
                      if (n.kind.trim().isNotEmpty) ...[
                        const SizedBox(width: 7),
                        Text(n.kind, style: TextStyle(fontSize: 10.8, color: c.faint)),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: tr(lang, 'delete'),
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.delete_outline_rounded, color: c.faint),
              onPressed: _busy ? null : () => _delete(state, n),
            ),
          ],
        ),
      ),
    );
  }
}
