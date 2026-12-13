import 'dart:async';

import 'package:flutter/material.dart';

import '../data/controller.dart';
import 'part.dart';
import 'scanner.dart';
import 'swipe_refresh.dart';
import 'theme.dart';

const kindNames = {
  'receipt': 'Приёмка',
  'issue': 'Выдача',
  'inventory': 'Инвентаризация',
  'balance': 'Ввод и корректировка',
};

class OperationPage extends StatefulWidget {
  const OperationPage(this.controller, this.kind, {super.key});
  final WarehouseController controller;
  final String kind;
  @override
  State<OperationPage> createState() => _OperationPageState();
}

class _OperationPageState extends State<OperationPage> {
  WarehouseController get c => widget.controller;
  String get kind => widget.kind;
  int? warehouse;
  int? repair;
  List<Map<String, dynamic>> lines = [];
  final comment = TextEditingController();
  final positionSearch = TextEditingController();
  String occurredAt = DateTime.now().toUtc().toIso8601String();
  bool loading = true;
  bool saving = false;
  bool resetting = false;
  bool get busy => saving || resetting;
  bool repairAvailable(Map<String, dynamic> row) =>
      row['work_id'] != null &&
      (row['work_status'] ?? 'in_progress') == 'in_progress';
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    final draft = await c.store.row(c.scope, 'drafts', kind);
    if (draft != null) {
      warehouse = draft['warehouse_id'] as int?;
      repair = draft['repair_request_id'] as int?;
      comment.text = '${draft['comment'] ?? ''}';
      occurredAt = draft['occurred_at'] as String;
      lines = (draft['lines'] as List)
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();
    }
    warehouse ??= c.defaultWarehouseId;
    if (mounted) setState(() => loading = false);
  }

  Map<String, dynamic> payload() => {
    'kind': kind,
    'warehouse_id': warehouse,
    'repair_request_id': repair,
    'comment': comment.text,
    'occurred_at': occurredAt,
    'lines': lines,
  };
  Future<void> draft() => c.store.put(c.scope, 'drafts', kind, payload());

  List<Map<String, dynamic>> candidates() =>
      (kind == 'receipt' ? c.rows('purchases') : c.rows('stock'))
          .where(
            (r) =>
                r['warehouse_id'] == warehouse &&
                !c
                    .rows('parts')
                    .any(
                      (p) =>
                          p['id'] == r['part_id'] && p['deletion_mark'] == true,
                    ) &&
                (kind == 'inventory' ||
                    c.localRemaining(r, kind, warehouse!) > 0),
          )
          .toList();
  Map<String, dynamic> partFor(Map<String, dynamic> row) =>
      c.historyCatalog.firstWhere(
        (p) => p['id'] == row['part_id'],
        orElse: () => {'name': 'Запчасть №${row['part_id']}'},
      );

  Future<void> scanItem() async {
    final value = await scan(context);
    if (value == null || !mounted) return;
    final part = c.findBarcode(value);
    if (part == null) {
      final add = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Штрихкод не найден локально'),
          content: Text(
            '$value\n\nМожно привязать его к запчасти каталога. Если база давно не обновлялась, товар мог быть добавлен на сайте.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Назад'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Привязать / добавить'),
            ),
          ],
        ),
      );
      if (add == true && mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => PartPage(c, barcode: value)),
        );
      }
      if (mounted) setState(() {});
      return;
    }
    final found = candidates()
        .where((r) => r['part_id'] == part['id'])
        .toList();
    if (found.isEmpty) {
      if (mounted) {
        showMessage(
          context,
          kind == 'receipt'
              ? 'Нет ожидающей приёмки этой запчасти на выбранный склад.'
              : 'Нет подходящей позиции на выбранном складе. Обновите базу или выберите другой склад.',
        );
      }
      return;
    }
    if (found.length == 1) {
      await addLine(found.single);
      return;
    }
    if (!mounted) return;
    final selected = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: found
              .map(
                (r) => ListTile(
                  title: Text('${part['name']}'),
                  subtitle: Text(
                    kind == 'receipt'
                        ? '${r['request']} · ожидается ${r['remaining']}'
                        : '${r['container']} / ${r['storage_location']} · ${qualityLabel(r['quality'])}',
                  ),
                  onTap: () => Navigator.pop(context, r),
                ),
              )
              .toList(),
        ),
      ),
    );
    if (selected != null) await addLine(selected);
  }

  Future<void> addLine(Map<String, dynamic> row, {int? editIndex}) async {
    final part = partFor(row);
    final existingIndex = lines.indexWhere(
      (l) => kind == 'receipt'
          ? l['purchase_line_id'] == row['id'] &&
                l['container'] == row['container'] &&
                l['storage_location'] == row['storage_location']
          : l['part_id'] == row['part_id'] &&
                l['container'] == row['container'] &&
                l['storage_location'] == row['storage_location'] &&
                l['quality'] == row['quality'],
    );
    final target = editIndex ?? (existingIndex >= 0 ? existingIndex : null);
    final line = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => QuantitySheet(
        c,
        kind,
        warehouse!,
        row,
        part,
        initial: target == null ? null : lines[target],
      ),
    );
    if (line == null || !mounted) return;
    setState(() {
      if (target == null) {
        lines.add(line);
      } else {
        lines[target] = line;
      }
    });
    await draft();
  }

  Future<void> save() async {
    if (warehouse == null || lines.isEmpty) return;
    if (kind == 'issue' && repair == null && comment.text.trim().isEmpty) {
      showMessage(
        context,
        'Выберите заявку на ремонт или укажите получателя и основание выдачи.',
      );
      return;
    }
    setState(() => saving = true);
    try {
      await c.saveOperation(payload(), draftKey: kind);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showMessage(context, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> refresh() async {
    if (warehouse == null) return;
    await c.refreshOperation(kind, warehouse!);
    if (mounted) showMessage(context, c.notice);
  }

  Future<void> resetIssue() async {
    if (busy || kind != 'issue') return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Сбросить выдачу?'),
        content: const Text(
          'Позиции, ремонтная работа, комментарий и поиск в текущем черновике будут очищены. Склад вернётся к основному. Сохранённые документы и очередь отправки останутся.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Сбросить'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => resetting = true);
    final next = {
      'kind': kind,
      'warehouse_id': c.defaultWarehouseId,
      'repair_request_id': null,
      'comment': '',
      'occurred_at': DateTime.now().toUtc().toIso8601String(),
      'lines': <Map<String, dynamic>>[],
    };
    try {
      await c.store.put(c.scope, 'drafts', kind, next);
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      setState(() {
        warehouse = next['warehouse_id'] as int?;
        repair = null;
        lines = [];
        comment.clear();
        positionSearch.clear();
        occurredAt = next['occurred_at'] as String;
      });
    } catch (e) {
      if (mounted) showMessage(context, e);
    } finally {
      if (mounted) setState(() => resetting = false);
    }
  }

  @override
  void dispose() {
    comment.dispose();
    positionSearch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      if (loading) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      final names = {
        for (final part in c.catalog) part['id']: '${part['name']}',
      };
      String normalize(String value) =>
          value.trim().toLowerCase().replaceAll('ё', 'е');
      final query = normalize(positionSearch.text);
      String nameFor(Map<String, dynamic> row) =>
          names[row['part_id']] ?? 'Запчасть №${row['part_id']}';
      bool matches(Map<String, dynamic> row) =>
          normalize(nameFor(row)).contains(query);
      final available = warehouse == null
          ? <Map<String, dynamic>>[]
          : candidates().where(matches).toList();
      final documentLines = lines.asMap().entries.where(
        (entry) => matches(entry.value),
      );
      return Scaffold(
        appBar: AppBar(
          title: Text(kindNames[kind]!),
          actions: [
            TextButton.icon(
              onPressed: warehouse == null || c.syncing || busy
                  ? null
                  : refresh,
              icon: const Icon(Icons.refresh),
              label: const Text('Обновить'),
            ),
          ],
          bottom: c.syncing
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(4),
                  child: LinearProgressIndicator(),
                )
              : null,
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (kind == 'issue')
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      key: const ValueKey('issue-reset'),
                      onPressed: busy ? null : resetIssue,
                      icon: const Icon(Icons.restart_alt),
                      label: Text(resetting ? 'Сброс…' : 'Сбросить'),
                    ),
                  ),
                FilledButton.icon(
                  onPressed: busy || lines.isEmpty || warehouse == null
                      ? null
                      : save,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(
                    saving
                        ? 'Сохранение…'
                        : 'Сохранить документ · ${lines.length} поз.',
                  ),
                ),
              ],
            ),
          ),
        ),
        body: SwipeRefresh(
          enabled: warehouse != null && !c.syncing && !busy,
          onRefresh: refresh,
          hint: 'Свайп вверх в конце списка — обновить позиции',
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: ClampingScrollPhysics(),
            ),
            padding: const EdgeInsets.all(20),
            children: [
              DropdownButtonFormField<int>(
                key: ValueKey('operation-warehouse-$warehouse'),
                initialValue: warehouse,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Склад'),
                items: [
                  ...c
                      .rows('warehouses')
                      .map(
                        (w) => DropdownMenuItem(
                          value: w['id'] as int,
                          child: Text('${w['name']}'),
                        ),
                      ),
                  if (warehouse != null &&
                      !c.rows('warehouses').any((w) => w['id'] == warehouse))
                    DropdownMenuItem(
                      value: warehouse,
                      child: Text('Склад №$warehouse (недоступен)'),
                    ),
                ],
                // Обновление справочника не сбрасывает выбор в черновике.
                onChanged: lines.isNotEmpty || c.syncing || busy
                    ? null
                    : (v) {
                        setState(() => warehouse = v);
                        unawaited(draft());
                      },
              ),
              const SizedBox(height: 14),
              if (warehouse == null && c.primaryWarehouseId != null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 14),
                  child: Text(
                    'Основной склад недоступен. Выберите другой склад или обновите базу.',
                    style: TextStyle(color: Color(0xFF9E6818)),
                  ),
                ),
              if (kind == 'issue') ...[
                DropdownButtonFormField<int>(
                  key: ValueKey('operation-repair-$repair'),
                  initialValue: repair,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Ремонтная работа (если есть)',
                    suffixIcon: repair == null
                        ? null
                        : IconButton(
                            tooltip: 'Убрать ремонтную работу',
                            onPressed: busy
                                ? null
                                : () {
                                    setState(() => repair = null);
                                    unawaited(draft());
                                  },
                            icon: const Icon(Icons.clear),
                          ),
                  ),
                  items: [
                    ...c
                        .rows('repairs')
                        .where(repairAvailable)
                        .map(
                          (r) => DropdownMenuItem(
                            value: r['id'] as int,
                            child: Text(
                              '${r['work_name']}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                    if (repair != null &&
                        !c
                            .rows('repairs')
                            .any(
                              (r) => r['id'] == repair && repairAvailable(r),
                            ))
                      DropdownMenuItem(
                        value: repair,
                        enabled: false,
                        child: Text(
                          'Работа по заявке №$repair (недоступна)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (v) {
                          setState(() => repair = v);
                          unawaited(draft());
                        },
                ),
                const SizedBox(height: 14),
                if (repair != null) ...[
                  if (!c
                      .rows('repairs')
                      .any((r) => r['id'] == repair && repairAvailable(r)))
                    const Padding(
                      padding: EdgeInsets.only(bottom: 14),
                      child: Text(
                        'Работа завершена или недоступна для нового выбора. Связь начатой выдачи сохранена; можно выбрать другую работу или убрать связь.',
                        style: TextStyle(color: Color(0xFF9E6818)),
                      ),
                    ),
                  if (c
                      .rows('repairs')
                      .any((r) => r['id'] == repair && r['work_id'] == null))
                    const Padding(
                      padding: EdgeInsets.only(bottom: 14),
                      child: Text(
                        'Обновите базу, чтобы загрузить ремонтную работу. Начатый документ сохранён.',
                        style: TextStyle(color: Color(0xFF9E6818)),
                      ),
                    ),
                  RepairRequestSummary(
                    c
                        .rows('repairs')
                        .where((r) => r['id'] == repair)
                        .firstOrNull,
                  ),
                  const SizedBox(height: 14),
                ],
              ],
              TextField(
                controller: comment,
                enabled: !busy,
                onChanged: (_) => unawaited(draft()),
                decoration: InputDecoration(
                  labelText: kind == 'issue'
                      ? 'Получатель / основание / комментарий'
                      : 'Комментарий',
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: warehouse == null || busy ? null : scanItem,
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Сканировать товар'),
              ),
              const SizedBox(height: 12),
              Text(
                kind == 'inventory'
                    ? 'Укажите фактически пересчитанное количество. Ноль — только если отсутствие проверено. Движения после снимка требуют повторного пересчёта.'
                    : kind == 'receipt'
                    ? 'Принятый товар пополнит остатки после подтверждения механика.'
                    : 'Переданные товары сразу исключаются из доступного количества на этом устройстве. Механик подтверждает списание.',
                style: const TextStyle(color: Colors.black54, height: 1.4),
              ),
              if (!c.online)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    'Офлайн: остатки других устройств могут измениться. Сервер проверит документ при отправке.',
                    style: TextStyle(color: Color(0xFF9E6818)),
                  ),
                ),
              const SizedBox(height: 22),
              TextField(
                key: const ValueKey('operation-position-search'),
                controller: positionSearch,
                enabled: !busy,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Поиск по наименованию',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: positionSearch.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить поиск',
                          icon: const Icon(Icons.clear),
                          onPressed: () =>
                              setState(() => positionSearch.clear()),
                        ),
                ),
              ),
              if (c.syncing && c.progress.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(c.progress),
                ),
              const SizedBox(height: 18),
              if (lines.isNotEmpty) ...[
                Text(
                  'В документе',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (documentLines.isEmpty)
                  const Text('В документе нет позиций с таким наименованием.'),
                ...documentLines.map(
                  (e) => Card(
                    child: ListTile(
                      title: Text(nameFor(e.value)),
                      subtitle: Text(
                        '${e.value['container']} / ${e.value['storage_location']}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${e.value['quantity']}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          IconButton(
                            onPressed: busy
                                ? null
                                : () async {
                                    setState(() => lines.removeAt(e.key));
                                    await draft();
                                  },
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 22),
              Text(
                kind == 'receipt' ? 'Ожидают приёмки' : 'Позиции склада',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (available.isEmpty)
                EmptyState(
                  query.isEmpty
                      ? 'Подходящих позиций нет. Нажмите «Обновить» или выберите другой склад.'
                      : 'Позиций с таким наименованием не найдено.',
                ),
              ...available.map(
                (row) => Card(
                  child: ListTile(
                    onTap: busy ? null : () => addLine(row),
                    leading: const Icon(
                      Icons.inventory_2_outlined,
                      color: teal,
                    ),
                    title: Text(nameFor(row)),
                    subtitle: Text(
                      kind == 'receipt'
                          ? '${row['request']}\nКуплено: ${row['purchased'] ?? '—'} · принято: ${row['received'] ?? '—'}\nНа подтверждении: ${row['pending'] ?? '0'} · осталось принять: ${c.localRemaining(row, kind, warehouse!)}${row['receipt_status_label'] == null ? '' : '\n${row['receipt_status_label']}'}'
                          : '${row['container']} / ${row['storage_location']} · ${qualityLabel(row['quality'])}\nПо учёту: ${row['quantity']} · доступно: ${c.localRemaining(row, 'issue', warehouse!)}',
                    ),
                    trailing: const Icon(Icons.add_circle_outline),
                  ),
                ),
              ),
              const SizedBox(height: 30),
            ],
          ),
        ),
      );
    },
  );
}

class RepairRequestSummary extends StatelessWidget {
  const RepairRequestSummary(this.request, {super.key});
  final Map<String, dynamic>? request;

  @override
  Widget build(BuildContext context) {
    final loaded = request?['lines'] is List;
    final rows = loaded ? request!['lines'] as List : const [];
    final comment = '${request?['comment'] ?? ''}'.trim();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.assignment_outlined, color: teal),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Запчасти для ремонта',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            if (request != null) ...[
              const SizedBox(height: 10),
              SelectableText(
                '${request!['work_name'] ?? request!['name']}',
                style: const TextStyle(height: 1.5),
              ),
            ],
            if (request?['work_name'] != null) ...[
              const SizedBox(height: 6),
              SelectableText(
                'Заявка: ${request!['name']}',
                style: const TextStyle(height: 1.5),
              ),
            ],
            if ('${request?['work_comment'] ?? ''}'.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              SelectableText(
                '${request!['work_comment']}',
                style: const TextStyle(height: 1.5),
              ),
            ],
            if (comment.isNotEmpty) ...[
              const SizedBox(height: 10),
              SelectableText(comment, style: const TextStyle(height: 1.5)),
            ],
            const SizedBox(height: 12),
            if (!loaded)
              const Text(
                'Состав заявки ещё не загружен. Нажмите «Обновить» при наличии связи. Можно продолжить выдачу по локальным позициям.',
              ),
            if (loaded && rows.isEmpty)
              const Text('В заявке пока не указаны запчасти.'),
            for (final entry in rows.asMap().entries) ...[
              if (entry.key > 0) const Divider(height: 24),
              SelectableText(
                '${entry.key + 1}. ${entry.value['name']}',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 4),
              SelectableText(
                '${entry.value['quantity'] ?? ''}'.trim().isEmpty
                    ? 'Количество не указано'
                    : 'Количество: ${entry.value['quantity']} ${entry.value['unit'] ?? ''}'
                          .trim(),
                style: const TextStyle(height: 1.5),
              ),
              if ('${entry.value['comment'] ?? ''}'.trim().isNotEmpty)
                SelectableText(
                  '${entry.value['comment']}',
                  style: const TextStyle(height: 1.5),
                ),
              if (entry.value['source'] == 'requested')
                const Text(
                  'Название из заявки; позиция каталога не указана.',
                  style: TextStyle(color: Colors.black54, height: 1.5),
                ),
            ],
            if (rows.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                'Список для справки. Товары и фактическое количество добавьте в документ выдачи.',
                style: TextStyle(color: Colors.black54, height: 1.5),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class QuantitySheet extends StatefulWidget {
  const QuantitySheet(
    this.c,
    this.kind,
    this.warehouse,
    this.row,
    this.part, {
    super.key,
    this.initial,
  });
  final WarehouseController c;
  final String kind;
  final int warehouse;
  final Map<String, dynamic> row;
  final Map<String, dynamic> part;
  final Map<String, dynamic>? initial;
  @override
  State<QuantitySheet> createState() => _QuantitySheetState();
}

class _QuantitySheetState extends State<QuantitySheet> {
  final form = GlobalKey<FormState>();
  final qty = TextEditingController();
  final container = TextEditingController();
  final place = TextEditingController();
  @override
  void initState() {
    super.initState();
    qty.text =
        widget.initial?['quantity'] as String? ??
        (widget.kind == 'inventory' ? '' : '1');
    container.text =
        '${widget.initial?['container'] ?? widget.row['container'] ?? ''}';
    place.text =
        '${widget.initial?['storage_location'] ?? widget.row['storage_location'] ?? ''}';
  }

  Future<void> newLocation() async {
    final name = TextEditingController();
    final box = TextEditingController(text: container.text);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Новое место хранения'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: box,
              maxLength: 100,
              decoration: const InputDecoration(labelText: 'Контейнер'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              maxLength: 150,
              decoration: const InputDecoration(labelText: 'Место хранения'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              if (name.text.trim().isNotEmpty) Navigator.pop(context, true);
            },
            child: const Text('Создать'),
          ),
        ],
      ),
    );
    if (yes == true) {
      await widget.c.saveLocation(
        widget.warehouse,
        box.text.trim(),
        name.text.trim(),
      );
      if (mounted) {
        setState(() {
          container.text = box.text.trim();
          place.text = name.text.trim();
        });
      }
    }
    name.dispose();
    box.dispose();
  }

  void save() {
    if (!form.currentState!.validate()) return;
    Navigator.pop(context, {
      'part_id': widget.row['part_id'],
      'quantity': qty.text.trim().replaceAll(',', '.'),
      'container': container.text.trim(),
      'storage_location': place.text.trim(),
      'quality': widget.row['quality'] ?? 'new',
      if (widget.kind == 'receipt') 'purchase_line_id': widget.row['id'],
      if (widget.kind == 'inventory')
        'stock_fingerprint': widget.row['stock_fingerprint'],
    });
  }

  @override
  void dispose() {
    qty.dispose();
    container.dispose();
    place.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        22,
        24,
        22,
        MediaQuery.viewInsetsOf(context).bottom + 22,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${widget.part['name']}',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              if (widget.kind == 'inventory')
                Text(
                  'Ожидаемый физический остаток на момент синхронизации: ${widget.row['physical']}',
                ),
              const SizedBox(height: 18),
              TextFormField(
                controller: qty,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: widget.kind == 'inventory'
                      ? 'Фактически пересчитано *'
                      : 'Количество *',
                ),
                validator: (value) {
                  final v = (value ?? '').trim().replaceAll(',', '.');
                  if (!RegExp(r'^\d+(\.\d{1,3})?$').hasMatch(v)) {
                    return 'Укажите число, до трёх знаков после запятой';
                  }
                  final parsed = double.tryParse(v);
                  if (parsed == null ||
                      !parsed.isFinite ||
                      parsed >= 100000000000 ||
                      parsed < 0 ||
                      (parsed == 0 && widget.kind != 'inventory')) {
                    return 'Недопустимое количество';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 14),
              if (widget.kind == 'receipt') ...[
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Выбрать место хранения',
                  ),
                  items: widget.c.locations
                      .where((l) => l['warehouse_id'] == widget.warehouse)
                      .map(
                        (l) => DropdownMenuItem(
                          value: '${l['id']}',
                          child: Text('${l['container']} / ${l['name']}'),
                        ),
                      )
                      .toList(),
                  onChanged: (id) {
                    final selected = widget.c.locations.firstWhere(
                      (l) => '${l['id']}' == id,
                    );
                    setState(() {
                      container.text = '${selected['container']}';
                      place.text = '${selected['name']}';
                    });
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: container,
                        maxLength: 100,
                        decoration: const InputDecoration(
                          labelText: 'Контейнер',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        controller: place,
                        maxLength: 150,
                        decoration: const InputDecoration(
                          labelText: 'Место хранения',
                        ),
                      ),
                    ),
                  ],
                ),
                TextButton.icon(
                  onPressed: newLocation,
                  icon: const Icon(Icons.add_location_alt_outlined),
                  label: const Text('Создать место хранения'),
                ),
              ] else
                Text(
                  '${container.text} / ${place.text} · ${qualityLabel(widget.row['quality'])}',
                ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: save,
                  child: const Text('Добавить в документ'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
