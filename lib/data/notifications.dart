import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Вызывается и основным движком, и WorkManager; расписание остаётся прежним.
class WarehouseNotifications {
  final plugin = FlutterLocalNotificationsPlugin();
  bool initialized = false;

  Future<void> initialize() async {
    if (initialized || !Platform.isAndroid) return;
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_status'),
      ),
    );
    initialized = true;
  }

  Future<bool> requestPermission() async {
    if (!Platform.isAndroid) return false;
    await initialize();
    final android = plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return await android?.requestNotificationsPermission() ?? false;
  }

  Future<bool> show(Map<String, dynamic> event) async {
    if (!Platform.isAndroid) return false;
    await initialize();
    final android = plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (await android?.areNotificationsEnabled() != true) return false;
    await plugin.show(
      id: event['operation_id'] as int,
      title: '${event['title']}',
      body: '${event['message']}',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'warehouse_document_status',
          'Статусы складских документов',
          channelDescription: 'Изменения документов после синхронизации',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      payload: '${event['operation_id']}',
    );
    return true;
  }
}
