import 'dart:async';

import 'package:flutter/material.dart';

/// Обновление после свайпа вверх за нижний край списка; обычная прокрутка
/// и программное перемещение списка не запускают запросы.
class SwipeRefresh extends StatefulWidget {
  const SwipeRefresh({
    super.key,
    required this.child,
    required this.onRefresh,
    this.enabled = true,
    this.hint = 'Свайп вверх в конце списка — обновить базу',
  });
  final Widget child;
  final Future<void> Function() onRefresh;
  final bool enabled;
  final String hint;
  @override
  State<SwipeRefresh> createState() => _SwipeRefreshState();
}

class _SwipeRefreshState extends State<SwipeRefresh> {
  double overscroll = 0;
  bool armed = false;
  bool busy = false;

  Future<void> refresh() async {
    if (!widget.enabled || busy) return;
    setState(() {
      busy = true;
      armed = false;
    });
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool onScroll(ScrollNotification event) {
    if (event.depth != 0 || event.metrics.axis != Axis.vertical) return false;
    if (event is ScrollStartNotification) {
      overscroll = 0;
      if (armed) setState(() => armed = false);
    } else if (event is OverscrollNotification &&
        event.dragDetails != null &&
        widget.enabled &&
        !busy) {
      overscroll = (overscroll + event.overscroll).clamp(0, double.infinity);
      final ready = overscroll >= 72;
      if (ready != armed) setState(() => armed = ready);
    } else if (event is ScrollUpdateNotification &&
        event.dragDetails != null &&
        event.metrics.pixels < event.metrics.maxScrollExtent) {
      overscroll = 0;
      if (armed) setState(() => armed = false);
    } else if (event is ScrollEndNotification) {
      overscroll = 0;
      if (armed) {
        setState(() => armed = false);
        unawaited(refresh());
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => Semantics(
    hint: widget.hint,
    child: Column(
      children: [
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: onScroll,
            // Поддерживаем и привычное обновление потягиванием вниз в начале списка.
            child: RefreshIndicator(onRefresh: refresh, child: widget.child),
          ),
        ),
        if (busy || armed)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(
              busy ? 'Обновление…' : 'Отпустите, чтобы обновить',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    ),
  );
}
