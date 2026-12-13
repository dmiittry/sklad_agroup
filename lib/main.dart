import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'data/controller.dart';
import 'data/app_info.dart';
import 'data/notifications.dart';
import 'data/background_sync.dart';
import 'data/store.dart';
import 'ui/operation.dart';
import 'ui/swipe_refresh.dart';
import 'ui/part.dart';
import 'ui/queue_info.dart';
import 'ui/journal_filter.dart';
import 'ui/review.dart';
import 'ui/scanner.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = WarehouseController(Store());
  final notifications = WarehouseNotifications();
  controller.notificationSink = notifications.show;
  controller.requestNotificationPermission = notifications.requestPermission;
  controller.configureBackground = (enabled, minutes) =>
      BackgroundSync.configure(enabled, minutes, controller.scope);
  await controller.initialize();
  runApp(WarehouseApp(controller));
}

class WarehouseApp extends StatefulWidget {
  const WarehouseApp(this.controller, {super.key});
  final WarehouseController controller;
  @override
  State<WarehouseApp> createState() => _WarehouseAppState();
}

class _WarehouseAppState extends State<WarehouseApp> {
  WarehouseController get controller => widget.controller;
  final navigator = GlobalKey<NavigatorState>();
  late final AppLifecycleListener lifecycle;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onStateChange: (state) =>
          controller.setForeground(state == AppLifecycleState.resumed),
    );
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => MaterialApp(
      title: 'Кладовщик · А-групп',
      debugShowCheckedModeBanner: false,
      theme: warehouseTheme(),
      navigatorKey: navigator,
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: controller.signedIn ? HomePage(controller) : LoginPage(controller),
      builder: (context, child) {
        if (!controller.signedIn) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => navigator.currentState?.popUntil((route) => route.isFirst),
          );
        }
        return controller.authRequired
            ? Column(
                children: [
                  Material(
                    color: const Color(0xFFFFE9DC),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          controller.notice,
                          style: const TextStyle(color: ink),
                        ),
                      ),
                    ),
                  ),
                  Expanded(child: child!),
                ],
              )
            : child!;
      },
    ),
  );
}

class LoginPage extends StatefulWidget {
  const LoginPage(this.c, {super.key});
  final WarehouseController c;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final server = TextEditingController(
    text: const String.fromEnvironment(
      'SERVER_URL',
      defaultValue: 'https://agroup14.ru',
    ),
  );
  final username = TextEditingController();
  final password = TextEditingController();
  String error = '';
  bool busy = false;
  bool hide = true;
  Future<void> login() async {
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await widget.c.login(server.text, username.text, password.text);
      password.clear();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    server.dispose();
    username.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(26),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: ink,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: const Icon(
                    Icons.inventory_2_outlined,
                    size: 50,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 26),
                Text(
                  'Склад под\nконтролем',
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                const SizedBox(height: 12),
                const Text(
                  'А-групп · Рабочее место кладовщика',
                  style: TextStyle(color: Colors.black54),
                ),
                const SizedBox(height: 28),
                TextField(
                  controller: username,
                  autofillHints: const [AutofillHints.username],
                  decoration: const InputDecoration(
                    labelText: 'Логин',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: password,
                  obscureText: hide,
                  onSubmitted: (_) => busy ? null : login(),
                  decoration: InputDecoration(
                    labelText: 'Пароль',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => hide = !hide),
                      icon: Icon(
                        hide
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: server,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Адрес сайта',
                    prefixIcon: Icon(Icons.language),
                  ),
                ),
                if (error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      error,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: busy ? null : login,
                    child: Text(busy ? 'Подключение…' : 'Войти'),
                  ),
                ),
                const SizedBox(height: 22),
                const Text(
                  'Первый вход и загрузка базы требуют связи. После этого каталог, фотографии и документы доступны без интернета.',
                  style: TextStyle(color: Colors.black54, height: 1.5),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class HomePage extends StatefulWidget {
  const HomePage(this.c, {super.key});
  final WarehouseController c;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;
  String query = '';
  String journalQuery = '';
  String journalStatus = 'all';
  final journalSearch = TextEditingController();
  late final Future<AppBuildInfo?> installedBuild = AppBuildInfo.load();
  WarehouseController get c => widget.c;
  @override
  void dispose() {
    journalSearch.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(c.enableDocumentNotifications());
      }
    });
  }

  Future<void> searchScan({bool add = false}) async {
    final barcode = await scan(context);
    if (barcode == null || !mounted) return;
    final found = c.findBarcode(barcode);
    if (found != null) {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => PartDetail(c, found)),
      );
    } else {
      final yes =
          add ||
          await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Нет в локальном каталоге'),
                  content: Text(
                    '$barcode\n\nОбновите базу или добавьте карточку. Код уже заполнен.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Назад'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Добавить / привязать'),
                    ),
                  ],
                ),
              ) ==
              true;
      if (yes && mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => PartPage(c, barcode: barcode),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: Text(['Рабочий день', 'Каталог', 'Журнал', 'Настройки'][tab]),
        actions: [
          IconButton(
            onPressed: c.syncing ? null : () => c.sync(full: true),
            tooltip: 'Полная синхронизация',
            icon: const Icon(Icons.sync),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (v) => setState(() => tab = v),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.space_dashboard_outlined),
            selectedIcon: Icon(Icons.space_dashboard),
            label: 'Главная',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            label: 'Каталог',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            label: 'Журнал',
          ),
          NavigationDestination(icon: Icon(Icons.tune), label: 'Настройки'),
        ],
      ),
      body: SwipeRefresh(
        enabled: !c.syncing,
        onRefresh: () => c.sync(full: true),
        child: switch (tab) {
          0 => dashboard(),
          1 => catalog(),
          2 => journal(),
          _ => settings(),
        },
      ),
    ),
  );

  Widget connectionStatus() => Container(
    key: const ValueKey('connection-status'),
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: c.online ? const Color(0xFFDEEFE8) : const Color(0xFFFFEAC9),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      children: [
        Row(
          children: [
            Icon(
              c.online ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
              size: 20,
              color: c.online ? teal : const Color(0xFF9E6818),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                c.syncing
                    ? c.progress
                    : c.online
                    ? 'Связь с сайтом есть · очередь ${c.waiting}'
                    : 'Офлайн · работа продолжается · очередь ${c.waiting}',
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
        if (c.syncing) const LinearProgressIndicator(minHeight: 2),
      ],
    ),
  );

  Widget dashboard() {
    final compact = MediaQuery.sizeOf(context).height < 760;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: ClampingScrollPhysics(),
      ),
      padding: const EdgeInsets.all(20),
      children: [
        connectionStatus(),
        Text(
          '${compact ? 'Здравствуйте, ' : 'Здравствуйте,\n'}${c.profile['name'] ?? ''}',
          style: compact
              ? Theme.of(context).textTheme.titleLarge
              : Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 20),
        Container(
          padding: EdgeInsets.all(compact ? 18 : 24),
          decoration: BoxDecoration(
            color: ink,
            borderRadius: BorderRadius.circular(25),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.qr_code_scanner, color: amber, size: 32),
                  Spacer(),
                  Text(
                    'А-ГРУПП',
                    style: TextStyle(color: Colors.white60, letterSpacing: 2),
                  ),
                ],
              ),
              SizedBox(height: compact ? 12 : 24),
              Text(
                compact
                    ? 'Быстрый поиск товара'
                    : 'Найти товар\nза одно сканирование',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 20 : 25,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: amber,
                    foregroundColor: ink,
                  ),
                  onPressed: searchScan,
                  icon: const Icon(Icons.center_focus_strong),
                  label: const Text('Сканировать'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            for (final kind in kindNames.keys)
              Expanded(
                child: Card(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(22),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => kind == 'balance'
                            ? PartPage(c, stockEntry: true)
                            : OperationPage(c, kind),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 18,
                        horizontal: 4,
                      ),
                      child: Column(
                        children: [
                          Icon(
                            {
                              'receipt': Icons.move_to_inbox_outlined,
                              'issue': Icons.outbox_outlined,
                              'inventory': Icons.fact_check_outlined,
                              'balance': Icons.edit_note_outlined,
                            }[kind],
                            color: teal,
                            size: 28,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            kind == 'inventory'
                                ? 'Пересчёт'
                                : kind == 'balance'
                                ? 'Ввод'
                                : kindNames[kind]!,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: stat(
                '${c.catalog.length}',
                'Товаров локально',
                Icons.inventory_2_outlined,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: stat(
                '${c.waiting}',
                'Ожидают отправки',
                Icons.cloud_upload_outlined,
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Text(
          'Складские операции',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        for (final entry in kindNames.entries)
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.all(17),
              leading: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: teal.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  {
                    'receipt': Icons.move_to_inbox_outlined,
                    'issue': Icons.outbox_outlined,
                    'inventory': Icons.fact_check_outlined,
                    'balance': Icons.edit_note_outlined,
                  }[entry.key],
                  color: teal,
                ),
              ),
              title: Text(
                entry.value,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                {
                  'receipt': 'Принять закупленные запчасти',
                  'issue': 'Выдать со склада по ремонту',
                  'inventory': 'Проверить фактическое наличие',
                  'balance': 'Ввести или скорректировать итоговый остаток',
                }[entry.key]!,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => entry.key == 'balance'
                      ? PartPage(c, stockEntry: true)
                      : OperationPage(c, entry.key),
                ),
              ),
            ),
          ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => searchScan(add: true),
          icon: const Icon(Icons.add_a_photo_outlined),
          label: const Text('Быстро добавить штрихкод и фото'),
        ),
        TextButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => PartPage(c)),
          ),
          child: const Text('Продолжить незавершённую карточку'),
        ),
        if (c.lastSync == null)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(18),
              child: Text(
                'База ещё не загружена. В настройках нажмите «Синхронизировать всё», чтобы подготовить устройство к работе без связи.',
              ),
            ),
          ),
      ],
    );
  }

  Widget stat(String value, String label, IconData icon) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: teal),
        const SizedBox(height: 10),
        Text(
          value,
          style: const TextStyle(
            fontSize: 27,
            fontWeight: FontWeight.w800,
            color: ink,
          ),
        ),
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: Colors.black54),
        ),
      ],
    ),
  );

  Widget catalog() {
    final found = c.catalog
        .where(
          (p) =>
              '${p['name']} ${p['article']} ${(p['barcodes'] as List? ?? []).join(' ')}'
                  .toLowerCase()
                  .contains(query.toLowerCase()),
        )
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'Название, артикул, штрихкод',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                onPressed: searchScan,
                icon: const Icon(Icons.qr_code_scanner),
              ),
            ),
            onChanged: (v) => setState(() => query = v),
          ),
        ),
        Expanded(
          child: found.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: ClampingScrollPhysics(),
                  ),
                  children: [
                    connectionStatus(),
                    const EmptyState(
                      'В локальном каталоге ничего не найдено. Загрузите базу или добавьте товар.',
                    ),
                  ],
                )
              : ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: ClampingScrollPhysics(),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: found.length + 1,
                  itemBuilder: (_, i) {
                    if (i == 0) return connectionStatus();
                    final part = found[i - 1];
                    return Card(
                      child: ListTile(
                        contentPadding: const EdgeInsets.all(12),
                        leading: partPhoto(c, part, 58),
                        title: Text(
                          '${part['name'] ?? 'Без наименования'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          (part['barcodes'] as List? ?? []).join(', '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Icon(
                          part['_synced'] == true
                              ? Icons.check_circle
                              : part['_status'] == 'error'
                              ? Icons.error_outline
                              : Icons.schedule,
                          color: part['_synced'] == true ? teal : amber,
                        ),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => PartDetail(c, part),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => searchScan(add: true),
              icon: const Icon(Icons.add),
              label: const Text('Добавить по штрихкоду'),
            ),
          ),
        ),
      ],
    );
  }

  Widget journal() {
    final info = QueueInfo(c);
    final filter = JournalFilter(info);
    final pending = c.outbox.reversed
        .where((r) => filter.queue(r, journalStatus, journalQuery))
        .toList();
    final known = c
        .rows('operations')
        .where((r) => filter.document(r, journalStatus, journalQuery))
        .toList();
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: ClampingScrollPhysics(),
      ),
      padding: const EdgeInsets.all(18),
      children: [
        connectionStatus(),
        if (c.rows('notifications').any((row) => row['read'] != true))
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.notifications_active_outlined,
                color: amber,
              ),
              title: Text(
                'Изменения документов: ${c.rows('notifications').where((row) => row['read'] != true).length}',
              ),
              subtitle: const Text('Статусы и причины корректировок'),
              onTap: showNotifications,
            ),
          ),
        TextFormField(
          key: const ValueKey('journal-search'),
          controller: journalSearch,
          decoration: const InputDecoration(
            labelText: 'Поиск в журнале',
            hintText: 'Номер, запчасть, артикул, склад, место',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (value) => setState(() => journalQuery = value),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 7,
          runSpacing: 4,
          children: journalFilters.entries
              .map(
                (entry) => ChoiceChip(
                  label: Text(entry.value),
                  selected: journalStatus == entry.key,
                  onSelected: (_) => setState(() => journalStatus = entry.key),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 8),
        Text(
          'Найдено: ${pending.length + known.length}',
          style: const TextStyle(color: Colors.black54),
        ),
        const SizedBox(height: 14),
        if (pending.isNotEmpty || known.isEmpty)
          Text(
            'Очередь устройства',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        const SizedBox(height: 10),
        if (pending.isEmpty && known.isEmpty)
          const EmptyState('По выбранным условиям записей нет.'),
        ...pending.map(
          (r) => Card(
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        r.status == 'done'
                            ? Icons.check_circle
                            : r.status == 'error'
                            ? Icons.error_outline
                            : Icons.cloud_upload_outlined,
                        color: r.status == 'done' ? teal : amber,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          r.action == 'operation'
                              ? kindNames[(jsonDecode(r.payload)
                                        as Map)['kind']] ??
                                    'Документ'
                              : r.action == 'balance_review'
                              ? 'Корректировка ввода №${(jsonDecode(r.payload) as Map)['operation_id']}'
                              : r.action == 'part'
                              ? '${(jsonDecode(r.payload) as Map)['name'] ?? 'Карточка товара'}'
                              : 'Место хранения',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  QueueRecordInfo(info, r),
                  const SizedBox(height: 8),
                  Text(
                    r.status == 'done'
                        ? '✓ Сохранено на сайте'
                        : r.status == 'error'
                        ? 'Требует внимания'
                        : r.status == 'waiting'
                        ? 'Ожидает отправки связанной карточки'
                        : r.status == 'photo'
                        ? 'Карточка сохранена; фотография ожидает отправки'
                        : 'Сохранено локально',
                  ),
                  if (r.error != null)
                    Text(
                      r.error!,
                      style: const TextStyle(color: Colors.red, fontSize: 13),
                    ),
                  for (final dependency
                      in info
                          .dependencies(r)
                          .where((d) => d.status != 'done')) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Связанный товар: ${info.name(info.part('local:${dependency.commandId}'))}',
                    ),
                    Text(
                      dependency.error ??
                          (dependency.result != null
                              ? 'Карточка на сайте; сначала нужно отправить фотографию.'
                              : 'Карточка ещё не отправлена на сайт.'),
                    ),
                    TextButton.icon(
                      onPressed: c.syncing ? null : () => editQueue(dependency),
                      icon: const Icon(Icons.inventory_2_outlined),
                      label: const Text('Открыть связанную карточку'),
                    ),
                  ],
                  TextButton(
                    onPressed: () => showQueueDetails(r),
                    child: const Text('Подробнее'),
                  ),
                  if (r.status != 'done')
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: c.syncing
                              ? null
                              : () async {
                                  try {
                                    await c.retry(r);
                                  } catch (e) {
                                    if (mounted) showMessage(context, e);
                                  }
                                },
                          icon: const Icon(Icons.refresh),
                          label: const Text('Повторить'),
                        ),
                        if (r.status == 'error' || r.status == 'waiting')
                          TextButton.icon(
                            onPressed: c.syncing ? null : () => editQueue(r),
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('Исправить'),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),
        Text('Документы сайта', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        ...known.reversed.map(
          (r) => Card(
            child: ListTile(
              title: Text('${kindNames[r['kind']]} №${r['id']}'),
              subtitle: Text(
                '${(r['lines'] as List).length} поз. · ${documentStatusLabel(r)}\n${info.warehouse(r['warehouse_id'])}',
              ),
              trailing: Icon(
                documentStatus(r) == 'posted'
                    ? Icons.verified_outlined
                    : Icons.pending_actions,
                color: documentStatus(r) == 'correction' ? amber : teal,
              ),
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text('${kindNames[r['kind']]} №${r['id']}'),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(documentStatusLabel(r)),
                        Text('${r['comment'] ?? ''}'),
                        if ((r['review'] as Map?)?['reason'] != null)
                          Text(
                            'Причина корректировки: ${(r['review'] as Map)['reason']}',
                          ),
                        if (((r['review'] as Map?)?['proposal']) != null)
                          const Text(
                            'Предложенные исправления ожидают подтверждения:',
                          ),
                        ...((((r['review'] as Map?)?['proposal']
                                        as Map?)?['lines']
                                    as List?) ??
                                r['lines'] as List)
                            .map(
                              (line) => Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: Text(
                                  '${c.historyCatalog.firstWhere((p) => p['id'] == line['part_id'], orElse: () => {'name': 'Запчасть'})['name']}: ${line['quantity']}\n${line['container']} / ${line['storage_location']}',
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                  actions: [
                    if ((r['review'] as Map?)?['status'] == 'correction' &&
                        r['created_by'] == c.profile['user_id'])
                      FilledButton(
                        onPressed: c.syncing
                            ? null
                            : () {
                                Navigator.pop(context);
                                openReview(r);
                              },
                        child: const Text('Исправить и отправить'),
                      ),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Закрыть'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void showNotifications() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: ListView(
          children: [
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Изменения документов',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
            ),
            for (final event in c.rows('notifications').reversed)
              ListTile(
                leading: Icon(
                  event['read'] == true
                      ? Icons.notifications_none
                      : Icons.notifications_active,
                  color: teal,
                ),
                title: Text('${event['title']}'),
                subtitle: Text('${event['message']}'),
                onTap: () async {
                  await c.markNotificationRead(event);
                  if (!mounted || !context.mounted) return;
                  Navigator.pop(context);
                  setState(() {
                    tab = 2;
                    journalQuery = '${event['operation_id']}';
                    journalSearch.text = journalQuery;
                    journalStatus = 'all';
                  });
                },
              ),
          ],
        ),
      ),
    ),
  );

  void showQueueDetails(OutboxData row) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Запись устройства №${row.sequence}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            QueueRecordInfo(QueueInfo(c), row),
            if (row.error != null) ...[
              const SizedBox(height: 12),
              Text(
                'Причина: ${row.error}',
                style: const TextStyle(color: Colors.red),
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'Сохранение на сайте и подтверждение механиком — разные этапы. Локальная запись сохраняется до успешной отправки.',
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Закрыть'),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> editQueue(OutboxData row) async {
    if (row.action == 'balance_review') {
      final payload = QueueInfo(c).payload(row);
      final operation = c
          .rows('operations')
          .where((r) => r['id'] == payload['operation_id'])
          .firstOrNull;
      if (operation == null ||
          (operation['review'] as Map?)?['status'] != 'correction') {
        showMessage(
          context,
          'Обновите базу. Документ должен быть возвращён на корректировку.',
        );
        return;
      }
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ReviewEditor(c, operation, queue: row),
        ),
      );
      return;
    }
    if (row.result != null && row.photoPath != null) {
      final result = Map<String, dynamic>.from(jsonDecode(row.result!) as Map);
      final fresh = c
          .rows('parts')
          .where((p) => p['id'] == result['id'])
          .firstOrNull;
      if (fresh == null) {
        showMessage(context, 'Сначала выполните полную синхронизацию.');
        return;
      }
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Заменить фотографию на сайте?'),
          content: const Text(
            'Карточку изменили после вашей загрузки. Будет отправлена сохранённая фотография с этого устройства; текстовые поля сохранятся.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Отправить моё фото'),
            ),
          ],
        ),
      );
      if (yes == true) {
        try {
          await c.retryPhoto(row, fresh['version'] as String);
        } catch (e) {
          if (mounted) showMessage(context, e);
        }
      }
      return;
    }
    if (row.action == 'part') {
      final payload = Map<String, dynamic>.from(jsonDecode(row.payload) as Map);
      final remote = c
          .rows('parts')
          .where(
            (p) =>
                p['id'] == payload['id'] ||
                (p['barcodes'] as List? ?? []).contains(payload['barcode']),
          )
          .firstOrNull;
      if (remote != null) {
        payload['id'] = remote['id'];
        payload['version'] = remote['version'];
      }
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => QueuePartEditor(c, row, payload),
        ),
      );
    } else if (row.action == 'operation') {
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => QueueOperationEditor(
            c,
            row,
            onDependency: (dependency) async {
              if (dependency.status == 'done') {
                showQueueDetails(dependency);
              } else {
                await editQueue(dependency);
              }
            },
          ),
        ),
      );
    } else {
      showMessage(
        context,
        'Проверьте название и склад места хранения. Повторите после обновления справочников.',
      );
    }
  }

  Future<void> openReview(Map<String, dynamic> operation) async {
    final pending = c.outbox
        .where(
          (r) =>
              r.action == 'balance_review' &&
              r.status != 'done' &&
              QueueInfo(c).payload(r)['operation_id'] == operation['id'],
        )
        .firstOrNull;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ReviewEditor(c, operation, queue: pending),
      ),
    );
  }

  Widget settings() => ListView(
    physics: const AlwaysScrollableScrollPhysics(
      parent: ClampingScrollPhysics(),
    ),
    padding: const EdgeInsets.all(20),
    children: [
      connectionStatus(),
      Card(
        child: ListTile(
          leading: const Icon(Icons.notifications_outlined),
          title: const Text('Уведомления о документах'),
          subtitle: const Text(
            'После синхронизации, в том числе фоновой. Все сообщения сохраняются в журнале.',
          ),
          onTap: c.syncing || c.requestNotificationPermission == null
              ? null
              : () async {
                  final allowed = await c.requestNotificationPermission!();
                  if (!mounted) return;
                  showMessage(
                    context,
                    allowed ? 'Уведомления разрешены' : 'Разрешите уведомления в настройках Android. Сообщения остаются в журнале.',
                  );
                  if (allowed) await c.sync(full: true, conditional: true);
                },
        ),
      ),
      Card(
        child: FutureBuilder<AppBuildInfo?>(
          future: installedBuild,
          builder: (context, snapshot) => ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('Версия приложения'),
            subtitle: Text(
              snapshot.data == null
                  ? (snapshot.connectionState == ConnectionState.waiting
                        ? 'Определяем…'
                        : 'Версия недоступна')
                  : '${snapshot.data!.version} (сборка ${snapshot.data!.build})',
            ),
          ),
        ),
      ),
      Card(
        child: ListTile(
          contentPadding: const EdgeInsets.all(20),
          leading: const CircleAvatar(
            backgroundColor: teal,
            child: Icon(Icons.person_outline, color: Colors.white),
          ),
          title: Text(
            '${c.profile['name']}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text('${c.profile['username']}\nГруппа: Кладовщик'),
        ),
      ),
      const SizedBox(height: 18),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Автообновление базы'),
                subtitle: const Text(
                  'В открытом приложении — каждую минуту и при возвращении.',
                ),
                value: c.autoRefresh,
                onChanged: (enabled) async {
                  try {
                    await c.setAutoRefresh(enabled, c.backgroundMinutes);
                  } catch (e) {
                    if (mounted) showMessage(context, e);
                  }
                },
              ),
              DropdownButtonFormField<int>(
                key: ValueKey(
                  'background-interval:${c.scope}:${c.backgroundMinutes}',
                ),
                initialValue: c.backgroundMinutes,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Обновление в фоне',
                ),
                items: [
                  for (final minutes in {
                    15,
                    30,
                    45,
                    60,
                    c.backgroundMinutes,
                  }.toList()..sort())
                    DropdownMenuItem(
                      value: minutes,
                      child: Text('Каждые $minutes минут'),
                    ),
                ],
                onChanged: !c.autoRefresh
                    ? null
                    : (minutes) async {
                        if (minutes == null) return;
                        try {
                          await c.setAutoRefresh(c.autoRefresh, minutes);
                        } catch (e) {
                          if (mounted) showMessage(context, e);
                        }
                      },
              ),
              const SizedBox(height: 10),
              if (c.backgroundIssue != null)
                Text(
                  c.backgroundIssue!,
                  style: const TextStyle(color: Colors.red),
                ),
              const Text(
                'При выключенном экране Android может отложить запуск ради батареи. После принудительной остановки нужно открыть приложение. Без интернета записи остаются на устройстве.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              if (c.lastCheck != null)
                Text(
                  'Последняя проверка сайта: ${DateTime.parse(c.lastCheck!).toLocal().toString().substring(0, 16)}',
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 18),
      Text(
        'Подготовка к работе без связи',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: DropdownButtonFormField<int>(
            key: ValueKey(
              'primary-warehouse-${c.scope}-${c.primaryWarehouseId}',
            ),
            initialValue: c.primaryWarehouseId ?? 0,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Основной склад',
              helperText:
                  c.primaryWarehouseId != null && c.defaultWarehouseId == null
                  ? 'Склад недоступен. Выберите другой или обновите базу.'
                  : 'Подставляется в новые приёмки, выдачи и пересчёты.',
              helperMaxLines: 3,
            ),
            items: [
              const DropdownMenuItem(
                value: 0,
                child: Text('Первый доступный склад'),
              ),
              ...c
                  .rows('warehouses')
                  .map(
                    (w) => DropdownMenuItem(
                      value: w['id'] as int,
                      child: Text(
                        '${w['name']}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
              if (c.primaryWarehouseId != null && c.defaultWarehouseId == null)
                DropdownMenuItem(
                  value: c.primaryWarehouseId,
                  child: Text('Склад №${c.primaryWarehouseId} (недоступен)'),
                ),
            ],
            onChanged: (id) async {
              if (id == null) return;
              try {
                await c.setPrimaryWarehouse(id == 0 ? null : id);
                if (mounted) showMessage(context, 'Основной склад сохранён.');
              } catch (e) {
                if (mounted) showMessage(context, e);
              }
            },
          ),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Полная синхронизация',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              ),
              const SizedBox(height: 10),
              const Text(
                'Сначала отправляет очередь, затем скачивает весь доступный каталог, единицы измерения, склады, места хранения, закупки, остатки, документы и фотографии. При обрыве сохраняется предыдущая полная база.',
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: c.syncing ? null : () => c.sync(full: true),
                  icon: const Icon(Icons.sync),
                  label: Text(
                    c.syncing ? 'Синхронизация…' : 'Синхронизировать всё',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                c.lastSync == null
                    ? 'Полная база ещё не загружена'
                    : 'Последняя загрузка: ${MaterialLocalizations.of(context).formatFullDate(DateTime.parse(c.lastSync!).toLocal())}, ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(DateTime.parse(c.lastSync!).toLocal()), alwaysUse24HourFormat: true)}',
              ),
              if (c.notice.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(c.notice),
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        onPressed: c.syncing ? null : () => c.sync(full: false),
        icon: const Icon(Icons.cloud_upload_outlined),
        label: Text('Отправить очередь (${c.waiting})'),
      ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: c.online && !c.syncing ? enrichMissing : null,
        icon: const Icon(Icons.manage_search),
        label: const Text('Проверить незаполненные через API'),
      ),
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text(
          'Открытый справочник может не содержать запчасть. Это не ошибка сохранения на сайт. Бренд из справочника записывается в комментарий; производитель заполняется вручную.',
          style: TextStyle(color: Colors.black54, fontSize: 13),
        ),
      ),
      Card(
        child: ListTile(
          title: const Text('Сервер'),
          subtitle: Text('${c.session?['server']}'),
        ),
      ),
      const SizedBox(height: 16),
      TextButton.icon(
        onPressed: c.syncing
            ? null
            : () async {
                final yes = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Выйти из приложения?'),
                    content: Text(
                      c.waiting > 0
                          ? '${c.waiting} записей остаются на устройстве. Они доступны после повторного входа в ту же учётную запись на том же сервере.'
                          : 'Локальная база сохранится для этой учётной записи.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Отмена'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Выйти'),
                      ),
                    ],
                  ),
                );
                if (yes == true) await c.logout();
              },
        icon: const Icon(Icons.logout),
        label: const Text('Выйти'),
      ),
    ],
  );
  Future<void> enrichMissing() async {
    final parts = c
        .rows('parts')
        .where(
          (p) =>
              '${p['name']}'.startsWith('Штрихкод ') ||
              '${p['comment'] ?? ''}'.isEmpty,
        )
        .toList();
    for (var i = 0; i < parts.length; i++) {
      if (!c.signedIn || !mounted) return;
      try {
        final result = await c.enrich(parts[i]['id'] as int);
        if (mounted) {
          showMessage(
            context,
            '${i + 1}/${parts.length}: ${result['message']}',
          );
        }
      } catch (e) {
        if (mounted) showMessage(context, e);
        return;
      }
      if (i + 1 < parts.length) {
        await Future<void>.delayed(const Duration(seconds: 5));
      }
    }
  }
}

Widget partPhoto(WarehouseController c, Map<String, dynamic> row, double size) {
  final path = c.photoPath(row);
  return ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: path.isNotEmpty
        ? Image.file(
            File(path),
            width: size,
            height: size,
            cacheWidth: (size * 2).round(),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Container(
              width: size,
              height: size,
              color: sand,
              child: const Icon(Icons.photo_outlined, color: teal),
            ),
          )
        : Container(
            width: size,
            height: size,
            color: sand,
            child: const Icon(Icons.inventory_2_outlined, color: teal),
          ),
  );
}

class PartDetail extends StatelessWidget {
  const PartDetail(this.c, this.initial, {super.key});
  final WarehouseController c;
  final Map<String, dynamic> initial;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final part =
          c.catalog.where((p) => p['id'] == initial['id']).firstOrNull ??
          initial;
      final stock = c
          .rows('stock')
          .where((s) => s['part_id'] == part['id'])
          .toList();
      return Scaffold(
        appBar: AppBar(
          title: const Text('Карточка товара'),
          actions: [
            IconButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => PartPage(c, part: part),
                ),
              ),
              icon: const Icon(Icons.edit_outlined),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(22),
          children: [
            Center(child: partPhoto(c, part, 210)),
            const SizedBox(height: 24),
            Text(
              '${part['name']}',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              (part['barcodes'] as List? ?? []).join(', '),
              style: const TextStyle(color: teal),
            ),
            const SizedBox(height: 12),
            Text('Производитель: ${part['manufacturer'] ?? ''}'),
            const SizedBox(height: 12),
            Text('${part['comment'] ?? ''}'),
            if (c.rows('lookup').any((r) => r['part_id'] == part['id']))
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text(
                  '${c.rows('lookup').firstWhere((r) => r['part_id'] == part['id'])['message']}',
                  style: const TextStyle(color: Colors.black54),
                ),
              ),
            const SizedBox(height: 22),
            Row(
              children: [
                Icon(
                  part['_synced'] == true ? Icons.check_circle : Icons.schedule,
                  color: teal,
                ),
                const SizedBox(width: 10),
                Text(
                  part['_synced'] == true
                      ? 'Сохранено на сайте'
                      : 'Ожидает отправки',
                ),
              ],
            ),
            if (part['_error'] != null)
              Text(
                '${part['_error']}',
                style: const TextStyle(color: Colors.red),
              ),
            const SizedBox(height: 24),
            Text(
              'Наличие на складах',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            ...stock.map(
              (s) => Card(
                child: ListTile(
                  title: Text(
                    '${c.rows('warehouses').firstWhere((w) => w['id'] == s['warehouse_id'], orElse: () => {'name': 'Склад'})['name']}',
                  ),
                  subtitle: Text(
                    '${s['container']} / ${s['storage_location']} · ${qualityLabel(s['quality'])}',
                  ),
                  trailing: Text(
                    '${c.localRemaining(s, 'issue', s['warehouse_id'] as int)}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
            if (stock.isEmpty)
              const EmptyState('Нет складских позиций в загруженной базе.'),
            if (part['id'] is int)
              OutlinedButton.icon(
                onPressed: () async {
                  try {
                    final result = await c.enrich(part['id'] as int);
                    if (context.mounted) {
                      showMessage(context, result['message']);
                    }
                  } catch (e) {
                    if (context.mounted) showMessage(context, e);
                  }
                },
                icon: const Icon(Icons.manage_search),
                label: const Text('Проверить данные через бесплатный API'),
              ),
          ],
        ),
      );
    },
  );
}

class QueuePartEditor extends StatefulWidget {
  const QueuePartEditor(this.c, this.row, this.payload, {super.key});
  final WarehouseController c;
  final OutboxData row;
  final Map<String, dynamic> payload;
  @override
  State<QueuePartEditor> createState() => _QueuePartEditorState();
}

class _QueuePartEditorState extends State<QueuePartEditor> {
  final form = GlobalKey<FormState>();
  bool saving = false;
  late final initialPart = QueueInfo(widget.c)
      .part('local:${widget.row.commandId}');
  late final code = TextEditingController(
    text: '${widget.payload['barcode'] ?? ''}',
  );
  late final initialName =
      '${widget.payload['name'] ?? initialPart?['name'] ?? ''}';
  late final initialComment =
      '${widget.payload['comment'] ?? initialPart?['comment'] ?? ''}';
  late final name = TextEditingController(text: initialName);
  late final comment = TextEditingController(text: initialComment);
  @override
  void dispose() {
    code.dispose();
    name.dispose();
    comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Исправить карточку товара')),
    body: Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(widget.row.error ?? ''),
          const SizedBox(height: 12),
          QueueRecordInfo(QueueInfo(widget.c), widget.row),
          const SizedBox(height: 20),
          TextFormField(
            controller: code,
            maxLength: 150,
            validator: (v) => (v?.trim().length ?? 0) > 150
                ? 'Штрихкод до 150 символов'
                : null,
            decoration: const InputDecoration(
              labelText: 'Штрихкод (необязательно)',
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: name,
            maxLength: 255,
            decoration: const InputDecoration(labelText: 'Наименование'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: comment,
            maxLines: 5,
            maxLength: 20000,
            decoration: const InputDecoration(labelText: 'Комментарий'),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    if (!form.currentState!.validate()) return;
                    setState(() => saving = true);
                    try {
                      await widget.c.amendQueued(widget.row, {
                        ...widget.payload,
                        'barcode': code.text.trim(),
                        if (widget.payload.containsKey('name') ||
                            name.text != initialName)
                          'name': name.text.trim(),
                        if (widget.payload.containsKey('comment') ||
                            comment.text != initialComment)
                          'comment': comment.text,
                      });
                      if (context.mounted) Navigator.pop(context);
                    } catch (e) {
                      if (context.mounted) showMessage(context, e);
                    } finally {
                      if (mounted) setState(() => saving = false);
                    }
                  },
            child: const Text('Сохранить исправление и отправить'),
          ),
        ],
      ),
    ),
  );
}

class QueueOperationEditor extends StatefulWidget {
  const QueueOperationEditor(this.c, this.row, {super.key, this.onDependency});
  final WarehouseController c;
  final OutboxData row;
  final Future<void> Function(OutboxData)? onDependency;
  @override
  State<QueueOperationEditor> createState() => _QueueOperationEditorState();
}

class _QueueOperationEditorState extends State<QueueOperationEditor> {
  late final payload = Map<String, dynamic>.from(
    jsonDecode(widget.row.payload) as Map,
  );
  late final fields = (payload['lines'] as List)
      .map((r) => TextEditingController(text: '${r['quantity']}'))
      .toList();
  bool recounted = false;
  bool saving = false;
  List<String>? checkedFingerprints;

  List<String> fingerprints() {
    final info = QueueInfo(widget.c);
    return [
      for (final line in payload['lines'] as List)
        '${info.stock(payload, line as Map)?['stock_fingerprint'] ?? 'missing'}',
    ];
  }

  Future<void> openDependency(OutboxData dependency) async {
    if (widget.onDependency != null) {
      await widget.onDependency!(dependency);
      return;
    }
    final info = QueueInfo(widget.c);
    if (dependency.status == 'done' || dependency.result != null) {
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Связанная карточка'),
          content: SingleChildScrollView(
            child: QueueRecordInfo(info, dependency),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Закрыть'),
            ),
          ],
        ),
      );
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            QueuePartEditor(widget.c, dependency, info.payload(dependency)),
      ),
    );
  }

  @override
  void dispose() {
    for (final f in fields) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Проверить документ')),
    body: AnimatedBuilder(
      animation: widget.c,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(widget.row.error ?? ''),
          const SizedBox(height: 12),
          QueueRecordInfo(QueueInfo(widget.c), widget.row, showLines: false),
          for (final dependency in QueueInfo(
            widget.c,
          ).dependencies(widget.row)) ...[
            const SizedBox(height: 12),
            Text(
              'Связанный товар: ${QueueInfo(widget.c).name(QueueInfo(widget.c).part('local:${dependency.commandId}'))}',
            ),
            Text(
              dependency.status == 'done'
                  ? 'Карточка сохранена на сайте'
                  : dependency.error ?? 'Карточка ожидает отправки',
            ),
            TextButton.icon(
              onPressed: saving || widget.c.syncing
                  ? null
                  : () => openDependency(dependency),
              icon: const Icon(Icons.inventory_2_outlined),
              label: const Text('Открыть связанную карточку'),
            ),
          ],
          const SizedBox(height: 20),
          for (var i = 0; i < fields.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  QueueLineInfo(
                    QueueInfo(widget.c),
                    payload,
                    Map<String, dynamic>.from(
                      (payload['lines'] as List)[i] as Map,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: fields[i],
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText:
                          ['inventory', 'balance'].contains(payload['kind'])
                          ? 'Проверенное итоговое количество'
                          : 'Проверенное количество',
                    ),
                  ),
                  const Divider(height: 24),
                ],
              ),
            ),
          if (['inventory', 'balance'].contains(payload['kind']))
            CheckboxListTile(
              value: recounted,
              onChanged: (v) => setState(() {
                recounted = v ?? false;
                checkedFingerprints = recounted ? fingerprints() : null;
              }),
              title: const Text(
                'Я обновил базу и повторно пересчитал эти позиции',
              ),
            ),
          FilledButton(
            onPressed: saving || widget.c.syncing
                ? null
                : () async {
                    if (QueueInfo(widget.c)
                        .dependencies(widget.row)
                        .any((d) => d.status != 'done')) {
                      showMessage(
                        context,
                        'Сначала откройте связанную карточку и устраните её ошибку. Количество сохранено в документе.',
                      );
                      return;
                    }
                    if (['inventory', 'balance'].contains(payload['kind']) &&
                        !recounted) {
                      showMessage(
                        context,
                        'Подтвердите повторный пересчёт после полной синхронизации.',
                      );
                      return;
                    }
                    if (['inventory', 'balance'].contains(payload['kind']) &&
                        checkedFingerprints?.join('|') !=
                            fingerprints().join('|')) {
                      setState(() => recounted = false);
                      showMessage(
                        context,
                        'Остатки обновились. Проверьте количество и подтвердите повторный пересчёт ещё раз.',
                      );
                      return;
                    }
                    setState(() => saving = true);
                    try {
                      final lines = (payload['lines'] as List)
                          .map((r) => Map<String, dynamic>.from(r as Map))
                          .toList();
                      for (var i = 0; i < lines.length; i++) {
                        final qty = fields[i].text.trim().replaceAll(',', '.');
                        if (!RegExp(r'^\d+(\.\d{1,3})?$').hasMatch(qty)) {
                          if (!context.mounted) return;
                          showMessage(
                            context,
                            'Укажите допустимое количество.',
                          );
                          return;
                        }
                        lines[i]['quantity'] = qty;
                        if ([
                          'inventory',
                          'balance',
                        ].contains(payload['kind'])) {
                          final line = lines[i];
                          final resolved = await widget.c.resolvePayload({
                            'part_id': line['part_id'],
                          });
                          if (!context.mounted) return;
                          final stock = widget.c
                              .rows('stock')
                              .where(
                                (s) =>
                                    s['warehouse_id'] ==
                                        payload['warehouse_id'] &&
                                    s['part_id'] == resolved['part_id'] &&
                                    s['container'] == line['container'] &&
                                    s['storage_location'] ==
                                        line['storage_location'] &&
                                    s['quality'] == line['quality'],
                              )
                              .firstOrNull;
                          if (stock == null && payload['kind'] != 'balance') {
                            if (context.mounted) {
                              showMessage(
                                context,
                                'Позиция отсутствует в обновлённой базе.',
                              );
                            }
                            return;
                          }
                          line['stock_fingerprint'] =
                              stock?['stock_fingerprint'] ?? '';
                          if (payload['kind'] == 'balance') {
                            line['expected_quantity'] =
                                stock?['physical'] ?? '0';
                          }
                        }
                      }
                      await widget.c.amendQueued(widget.row, {
                        ...payload,
                        'lines': lines,
                        'occurred_at': DateTime.now().toUtc().toIso8601String(),
                      });
                      if (context.mounted) Navigator.pop(context);
                    } catch (e) {
                      if (context.mounted) showMessage(context, e);
                    } finally {
                      if (mounted) setState(() => saving = false);
                    }
                  },
            child: const Text('Сохранить проверенный документ'),
          ),
        ],
      ),
    ),
  );
}
