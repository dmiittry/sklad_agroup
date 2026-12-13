import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

/// Обновление «Кладовщика» с сайта (решение владельца 13.12.2026), как у «Портала» и кассы столовой:
/// приложение читает описание последней версии, предлагает «Обновить», качает APK,
/// проверяет его контрольную сумму и открывает системное окно установки Android.
/// Описание пишет `tool/update_feed.py` при выкладке (см. README, «Выкладка на сайт»).
const updateFeedUrl = String.fromEnvironment(
  'STOREKEEPER_UPDATE_FEED',
  defaultValue: 'https://agroup14.ru/downloads/android/agroup-kladovshik.json',
);

/// Последняя версия на сервере.
class AppRelease {
  const AppRelease({
    required this.version,
    required this.build,
    required this.url,
    required this.sha256,
    required this.size,
    this.notes = '',
    this.minBuild = 0,
  });

  final String version;
  final int build;
  final Uri url;
  final String sha256;
  final int size;
  final String notes;

  /// Сборки ниже этой обязаны обновиться (кнопки «Позже» нет).
  final int minBuild;

  bool isNewerThan(int installedBuild) => build > installedBuild;
  bool isRequiredFor(int installedBuild) => installedBuild < minBuild;

  /// Разбор описания версии. Файл принимаем только по https и с того же сервера,
  /// что и описание, — подменить ссылку на чужой файл нельзя.
  static AppRelease parse(Object? data, Uri feed) {
    if (data is! Map) throw const FormatException('описание версии не объект');
    final build = data['build'];
    final version = data['version'];
    final sha = data['sha256'];
    final size = data['size'];
    final rawUrl = data['url'];
    if (build is! int || build <= 0)
      throw const FormatException('нет номера сборки');
    if (version is! String || version.isEmpty)
      throw const FormatException('нет версии');
    if (sha is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
      throw const FormatException('нет контрольной суммы');
    }
    if (size is! int || size <= 0)
      throw const FormatException('нет размера файла');
    if (rawUrl is! String) throw const FormatException('нет ссылки на файл');
    final url = feed.resolve(rawUrl);
    if (url.scheme != 'https' || url.host != feed.host) {
      throw const FormatException('файл не с нашего сервера');
    }
    final minBuild = data['min_build'];
    final notes = data['notes'];
    return AppRelease(
      version: version,
      build: build,
      url: url,
      sha256: sha,
      size: size,
      notes: notes is String ? notes.trim() : '',
      minBuild: minBuild is int ? minBuild : 0,
    );
  }
}

/// Что известно об установленном приложении (от Android).
class InstalledApp {
  const InstalledApp({
    required this.build,
    required this.version,
    required this.selfUpdate,
    required this.canInstall,
  });

  final int build;
  final String version;

  /// В APK есть разрешение ставить обновление.
  final bool selfUpdate;

  /// Пользователь уже разрешил «Кладовщику» устанавливать приложения.
  final bool canInstall;
}

/// Найденное обновление.
class UpdateOffer {
  const UpdateOffer(this.installed, this.release);
  final InstalledApp installed;
  final AppRelease release;
  bool get required => release.isRequiredFor(installed.build);
}

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

class AppUpdater {
  AppUpdater({
    http.Client? client,
    String feedUrl = updateFeedUrl,
    Future<Directory> Function()? workDir,
  }) : _client = client ?? http.Client(),
       feed = Uri.parse(feedUrl),
       _workDir = workDir ?? getTemporaryDirectory;

  static const _channel = MethodChannel('agroup_storekeeper/app_update');
  static const apkMime = 'application/vnd.android.package-archive';

  final http.Client _client;
  final Uri feed;
  final Future<Directory> Function() _workDir;

  /// Сведения от Android; в тестах — null.
  static Future<InstalledApp?> installed() async {
    if (!Platform.isAndroid) return null;
    try {
      final info = await _channel.invokeMapMethod<String, Object?>('info');
      if (info == null) return null;
      return InstalledApp(
        build: (info['versionCode'] as num?)?.toInt() ?? 0,
        version: info['versionName']?.toString() ?? '',
        selfUpdate: info['selfUpdate'] == true,
        canInstall: info['canInstall'] == true,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<AppRelease> latest() async {
    final http.Response response;
    try {
      response = await _client
          .get(feed, headers: const {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw const UpdateException('Сервер не ответил. Проверьте интернет.');
    } on Exception {
      throw const UpdateException('Нет связи с сервером.');
    }
    if (response.statusCode != 200) {
      throw UpdateException(
        'Сервер не отдал сведения о версии (${response.statusCode}).',
      );
    }
    try {
      return AppRelease.parse(
        jsonDecode(utf8.decode(response.bodyBytes)),
        feed,
      );
    } on FormatException catch (e) {
      throw UpdateException('Сведения о версии повреждены: ${e.message}.');
    }
  }

  /// Есть ли обновление для установленного APK.
  Future<UpdateOffer?> check(InstalledApp app) async {
    if (!app.selfUpdate) return null;
    final release = await latest();
    return release.isNewerThan(app.build) ? UpdateOffer(app, release) : null;
  }

  /// Скачивает APK, проверяет размер и контрольную сумму. Испорченный файл не остаётся.
  Future<File> download(
    AppRelease release, {
    void Function(int got, int total)? onProgress,
  }) async {
    final dir = Directory('${(await _workDir()).path}/app_update');
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    final part = File('${dir.path}/kladovshik.part');
    final apk = File('${dir.path}/agroup-kladovshik-${release.build}.apk');
    try {
      final response = await _client
          .send(http.Request('GET', release.url))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw UpdateException(
          'Файл обновления не найден на сервере (${response.statusCode}).',
        );
      }
      final sink = part.openWrite();
      var got = 0;
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 60),
        )) {
          sink.add(chunk);
          got += chunk.length;
          onProgress?.call(got, release.size);
        }
      } finally {
        await sink.close();
      }
      if (got != release.size) {
        throw const UpdateException(
          'Файл скачался не полностью. Попробуйте ещё раз.',
        );
      }
      final digest = await sha256.bind(part.openRead()).first;
      if (digest.toString() != release.sha256) {
        throw const UpdateException(
          'Файл повреждён при скачивании. Попробуйте ещё раз.',
        );
      }
      return await part.rename(apk.path);
    } on UpdateException {
      await _drop(part);
      rethrow;
    } on TimeoutException {
      await _drop(part);
      throw const UpdateException('Связь прервалась. Попробуйте ещё раз.');
    } on Exception {
      await _drop(part);
      throw const UpdateException(
        'Не удалось скачать обновление. Проверьте интернет.',
      );
    }
  }

  static Future<void> _drop(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      // не мешаем показать понятную ошибку
    }
  }

  /// Открывает системное окно установки. Возвращает текст ошибки или null.
  static Future<String?> install(File apk) async {
    final result = await OpenFilex.open(apk.path, type: apkMime);
    return result.type == ResultType.done
        ? null
        : 'Не удалось открыть установку: ${result.message}';
  }
}
