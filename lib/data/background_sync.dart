import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'controller.dart';
import 'store.dart';
import 'notifications.dart';

const backgroundSyncName = 'agroup-storekeeper-auto-sync';

@pragma('vm:entry-point')
void warehouseBackgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    if (task != backgroundSyncName) return true;
    WidgetsFlutterBinding.ensureInitialized();
    final store = Store();
    final controller = WarehouseController(store);
    controller.notificationSink = WarehouseNotifications().show;
    try {
      // Токен читается из secure storage, не передаётся планировщику или в логи.
      await controller.initialize(background: true);
      if (!controller.signedIn ||
          !controller.autoRefresh ||
          controller.scope != input?['scope']) {
        return true;
      }
      await controller.sync(full: true, conditional: true);
      await store.put(controller.scope, 'settings', 'background_sync', {
        'at': DateTime.now().toUtc().toIso8601String(),
        'ok': controller.online,
        'auth_required': controller.authRequired,
        'message': controller.notice,
      });
      return controller.online || controller.authRequired;
    } catch (_) {
      return false; // WorkManager повторит при восстановлении условий.
    } finally {
      controller.dispose();
      await store.close();
    }
  });
}

class BackgroundSync {
  static bool _initialized = false;
  static Future<void> initialize() async {
    if (Platform.isAndroid && !_initialized) {
      await Workmanager().initialize(warehouseBackgroundDispatcher);
      _initialized = true;
    }
  }

  static Future<void> configure(bool enabled, int minutes, String scope) async {
    if (!Platform.isAndroid) return;
    if (!enabled || scope.isEmpty) {
      await Workmanager().cancelByUniqueName(backgroundSyncName);
      return;
    }
    await initialize();
    await Workmanager().registerPeriodicTask(
      backgroundSyncName,
      backgroundSyncName,
      frequency: Duration(minutes: minutes.clamp(15, 60)),
      initialDelay: Duration(minutes: minutes.clamp(15, 60)),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      constraints: Constraints(networkType: NetworkType.connected),
      inputData: {'scope': scope},
    );
  }
}
