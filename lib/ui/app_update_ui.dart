import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../data/app_update.dart';
import 'theme.dart';

/// Окно «Доступно обновление» и скачивание (APK с сайта), как в кассе столовой.
class AppUpdateUi {
  AppUpdateUi._();

  static AppUpdater updater = AppUpdater();
  static final navigatorKey = GlobalKey<NavigatorState>();
  static DateTime? _checkedAt;
  static bool _open = false;
  static int? _postponedBuild;

  /// Идёт синхронизация — окно не показываем, предложим при следующей проверке.
  static bool Function() busy = () => false;

  /// Тихая проверка при запуске и при возвращении в приложение: не чаще раза в 6 часов,
  /// ошибки связи не показываем, во время синхронизации не мешаем.
  /// «Позже» откладывает эту версию до следующего запуска.
  static Future<void> autoCheck() async {
    final now = DateTime.now();
    if (_open ||
        (_checkedAt != null &&
            now.difference(_checkedAt!) < const Duration(hours: 6)))
      return;
    final app = await AppUpdater.installed();
    if (app == null || !app.selfUpdate) return;
    _checkedAt = now;
    try {
      final offer = await updater.check(app);
      if (offer == null) return;
      if (!offer.required && _postponedBuild == offer.release.build) return;
      final context = navigatorKey.currentState?.overlay?.context;
      if (context == null || !context.mounted) return;
      if (!offer.required && busy()) {
        _checkedAt = null; // идёт синхронизация — предложим позже
        return;
      }
      await _show(context, offer);
    } on UpdateException {
      _checkedAt = null; // нет связи — попробуем при следующем открытии
    }
  }

  /// Кнопка «Проверить обновления» в настройках.
  static Future<void> manualCheck(BuildContext context) async {
    final app = await AppUpdater.installed();
    if (!context.mounted) return;
    if (app == null || !app.selfUpdate) {
      showMessage(
        context,
        'Проверка обновлений работает только в приложении на Android.',
      );
      return;
    }
    try {
      final offer = await updater.check(app);
      _checkedAt = DateTime.now();
      if (!context.mounted) return;
      if (offer == null) {
        showMessage(context, 'У вас последняя версия (${app.version}).');
      } else {
        await _show(context, offer);
      }
    } on UpdateException catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }

  static Future<void> _show(BuildContext context, UpdateOffer offer) async {
    if (_open) return;
    _open = true;
    try {
      final go = await showDialog<bool>(
        context: context,
        barrierDismissible: !offer.required,
        builder: (_) => UpdateOfferDialog(offer: offer),
      );
      if (go != true) {
        _postponedBuild = offer.release.build;
        return;
      }
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => UpdateDownloadDialog(offer: offer, updater: updater),
      );
    } finally {
      _open = false;
    }
  }
}

String _mb(int bytes) =>
    '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} МБ';

class UpdateOfferDialog extends StatelessWidget {
  const UpdateOfferDialog({super.key, required this.offer});
  final UpdateOffer offer;

  @override
  Widget build(BuildContext context) {
    final r = offer.release;
    return PopScope(
      canPop: !offer.required,
      child: AlertDialog(
        icon: const Icon(Icons.system_update_outlined),
        title: Text('Доступна версия ${r.version}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Сейчас у вас ${offer.installed.version}. Размер обновления — ${_mb(r.size)}.',
              ),
              if (offer.required) ...[
                const SizedBox(height: 8),
                const Text(
                  'Это обновление обязательно: без него приложение не будет правильно работать с сервером.',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
              if (r.notes.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  'Что нового:',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(r.notes),
              ],
            ],
          ),
        ),
        actions: [
          if (!offer.required)
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Позже'),
            ),
          FilledButton(
            key: const ValueKey('update-now'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Обновить'),
          ),
        ],
      ),
    );
  }
}

class UpdateDownloadDialog extends StatefulWidget {
  const UpdateDownloadDialog({
    super.key,
    required this.offer,
    required this.updater,
  });
  final UpdateOffer offer;
  final AppUpdater updater;

  @override
  State<UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

enum _Stage { downloading, failed, installing }

class _UpdateDownloadDialogState extends State<UpdateDownloadDialog> {
  _Stage _stage = _Stage.downloading;
  int _got = 0;
  String _error = '';
  File? _file;

  @override
  void initState() {
    super.initState();
    unawaited(_download());
  }

  Future<void> _download() async {
    setState(() {
      _stage = _Stage.downloading;
      _got = 0;
    });
    try {
      _file = await widget.updater.download(
        widget.offer.release,
        onProgress: (got, _) {
          if (mounted) setState(() => _got = got);
        },
      );
      await _install();
    } on UpdateException catch (e) {
      if (mounted) {
        setState(() {
          _stage = _Stage.failed;
          _error = e.message;
        });
      }
    }
  }

  Future<void> _install() async {
    if (!mounted || _file == null) return;
    setState(() => _stage = _Stage.installing);
    final error = await AppUpdater.install(_file!);
    if (error != null && mounted) {
      setState(() {
        _stage = _Stage.failed;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.offer.release.size;
    final canClose = !widget.offer.required || _stage == _Stage.failed;
    final Widget body = switch (_stage) {
      _Stage.downloading => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(
            value: total > 0 ? (_got / total).clamp(0.0, 1.0) : null,
          ),
          const SizedBox(height: 12),
          Text('Скачано ${_mb(_got)} из ${_mb(total)}'),
        ],
      ),
      _Stage.failed => Text(_error),
      _Stage.installing => Text(
        widget.offer.installed.canInstall
            ? 'Подтвердите установку в окне Android: нажмите «Обновить» или «Установить».'
            : 'Android спросит разрешение. Нажмите «Настройки», включите «Разрешить установку '
                  'из этого источника», вернитесь назад и нажмите «Установить». Это нужно один раз.',
      ),
    };
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(switch (_stage) {
          _Stage.downloading => 'Скачивание обновления',
          _Stage.failed => 'Обновление не удалось',
          _Stage.installing => 'Установка',
        }),
        content: body,
        actions: [
          if (_stage != _Stage.downloading && canClose)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Закрыть'),
            ),
          if (_stage == _Stage.failed)
            FilledButton(
              onPressed: _file == null ? _download : _install,
              child: const Text('Повторить'),
            ),
          if (_stage == _Stage.installing)
            FilledButton(
              onPressed: _install,
              child: const Text('Установить ещё раз'),
            ),
        ],
      ),
    );
  }
}
