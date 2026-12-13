import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/controller.dart';
import '../data/store.dart';
import 'queue_info.dart';
import 'theme.dart';

/// Правки являются предложением: учтённые строки меняет только сервер после проверки.
class ReviewEditor extends StatefulWidget {
  const ReviewEditor(this.c, this.operation, {super.key, this.queue});
  final WarehouseController c;
  final Map<String, dynamic> operation;
  final OutboxData? queue;
  @override
  State<ReviewEditor> createState() => _ReviewEditorState();
}

class _ReviewEditorState extends State<ReviewEditor> {
  final form = GlobalKey<FormState>();
  final comment = TextEditingController();
  List<Map<String, dynamic>> lines = [];
  bool ready = false, saving = false, exiting = false;
  late final scope = widget.c.scope;
  late final draftKey =
      '${widget.operation['id']}:${widget.operation['version']}';
  WarehouseController get c => widget.c;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final saved = await c.store.row(scope, 'review_drafts', draftKey);
    final draft =
        saved ??
        (widget.queue == null
            ? null
            : Map<String, dynamic>.from(
                jsonDecode(widget.queue!.payload) as Map,
              ));
    if (!mounted) return;
    comment.text = '${draft?['comment'] ?? widget.operation['comment'] ?? ''}';
    lines = (draft?['lines'] as List? ?? widget.operation['lines'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    if (draft == null) {
      for (final line in lines) {
        stamp(line);
      }
    }
    setState(() => ready = true);
  }

  void stamp(Map<String, dynamic> line) {
    line['stock_fingerprint'] =
        QueueInfo(c).stock(widget.operation, line)?['stock_fingerprint'] ?? '';
  }

  Map<String, dynamic> payload() => {
    'operation_id': widget.operation['id'],
    'version': widget.operation['version'],
    'warehouse_id': widget.operation['warehouse_id'],
    'kind': 'balance',
    'comment': comment.text.trim(),
    'lines': lines,
  };

  Future<void> save({required bool send}) async {
    if (send && !form.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      if (c.scope != scope) {
        throw StateError(
          'Учётная запись изменилась. Откройте документ заново.',
        );
      }
      if (send) {
        await c.saveReview(payload(), amend: widget.queue);
      } else {
        await c.store.put(scope, 'review_drafts', draftKey, payload());
      }
      if (!mounted) return;
      showMessage(
        context,
        send
            ? 'Исправления сохранены в очереди отправки'
            : 'Черновик сохранён на устройстве',
      );
      setState(() => exiting = true);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        showMessage(context, e);
      }
    } finally {
      if (mounted) {
        setState(() => saving = false);
      }
    }
  }

  Future<void> choosePart(int index) async {
    final selected = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ReviewPartPicker(c),
    );
    if (selected == null || !mounted) return;
    setState(() {
      lines[index]['part_id'] = selected['id'];
      stamp(lines[index]);
    });
  }

  @override
  void dispose() {
    comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !ready || exiting,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop && !saving && !exiting) {
        save(send: false);
      }
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text('Корректировка №${widget.operation['id']}'),
        actions: [
          IconButton(
            tooltip: 'Обновить базу, сохранив поля',
            icon: const Icon(Icons.sync),
            onPressed: saving || c.syncing
                ? null
                : () async {
                    await c.sync(full: true, conditional: true);
                    if (mounted) {
                      setState(() {});
                    }
                  },
          ),
        ],
      ),
      body: !ready
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: form,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    'Склад: ${QueueInfo(c).warehouse(widget.operation['warehouse_id'])}',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Причина: ${(widget.operation['review'] as Map?)?['reason'] ?? ''}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const Text(
                    'До подтверждения механиком учитываются прежние данные. Исправление не списывает и не добавляет остатки повторно.',
                  ),
                  if (widget.queue?.error != null)
                    Text(
                      widget.queue!.error!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  for (var i = 0; i < lines.length; i++) row(i),
                  TextFormField(
                    controller: comment,
                    maxLength: 20000,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Комментарий документа',
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: saving || c.syncing
                        ? null
                        : () => save(send: true),
                    child: const Text('Отправить на подтверждение'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: saving ? null : () => save(send: false),
                    child: const Text('Сохранить черновик и выйти'),
                  ),
                ],
              ),
            ),
    ),
  );

  Widget row(int index) {
    final line = lines[index], info = QueueInfo(c);
    final stock = info.stock(widget.operation, line);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Строка ${index + 1}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            QueueProductInfo(info, info.part(line['part_id'])),
            TextButton.icon(
              onPressed: saving ? null : () => choosePart(index),
              icon: const Icon(Icons.search),
              label: const Text('Выбрать другую запчасть'),
            ),
            Text(
              'По последней базе: ${stock?['physical'] ?? '0'} ${info.unit(info.part(line['part_id']))}',
            ),
            if (widget.queue?.error != null)
              TextButton.icon(
                onPressed: saving || c.syncing
                    ? null
                    : () => setState(() => stamp(line)),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Проверил количество по обновлённой базе'),
              ),
            const SizedBox(height: 8),
            for (final field in {
              'container': 'Контейнер',
              'storage_location': 'Место хранения',
              'quantity': 'Итоговое количество',
              'comment': 'Комментарий строки',
            }.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextFormField(
                  key: ValueKey('${line['id']}-${field.key}'),
                  initialValue: '${line[field.key] ?? ''}',
                  enabled: !saving,
                  maxLength: field.key == 'container'
                      ? 100
                      : field.key == 'storage_location'
                      ? 150
                      : field.key == 'comment'
                      ? 2000
                      : null,
                  keyboardType: field.key == 'quantity'
                      ? const TextInputType.numberWithOptions(decimal: true)
                      : TextInputType.text,
                  decoration: InputDecoration(labelText: field.value),
                  validator: field.key == 'quantity'
                      ? (text) =>
                            RegExp(
                              r'^\d{1,11}(\.\d{1,3})?$',
                            ).hasMatch((text ?? '').trim().replaceAll(',', '.'))
                            ? null
                            : 'Укажите количество, не более 3 знаков после запятой'
                      : null,
                  onChanged: (text) {
                    line[field.key] = field.key == 'quantity'
                        ? text.trim().replaceAll(',', '.')
                        : text.trim();
                    if (['container', 'storage_location'].contains(field.key)) {
                      setState(() => stamp(line));
                    }
                  },
                ),
              ),
            DropdownButtonFormField<String>(
              key: ValueKey('${line['id']}-quality'),
              initialValue: '${line['quality'] ?? 'new'}',
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Качество'),
              items: ['new', 'restored']
                  .map(
                    (v) => DropdownMenuItem(
                      value: v,
                      child: Text(qualityLabel(v)),
                    ),
                  )
                  .toList(),
              onChanged: saving
                  ? null
                  : (value) => setState(() {
                      line['quality'] = value;
                      stamp(line);
                    }),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReviewPartPicker extends StatefulWidget {
  const _ReviewPartPicker(this.c);
  final WarehouseController c;
  @override
  State<_ReviewPartPicker> createState() => _ReviewPartPickerState();
}

class _ReviewPartPickerState extends State<_ReviewPartPicker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final terms = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((v) => v.isNotEmpty);
    final parts = widget.c.catalog
        .where(
          (p) =>
              p['id'] is int &&
              terms.every(
                '${p['name']} ${p['article']} ${p['barcode']} ${p['barcodes']}'
                    .toLowerCase()
                    .contains,
              ),
        )
        .take(100)
        .toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Название, артикул или штрихкод',
                ),
                onChanged: (v) => setState(() => query = v),
              ),
            ),
            const Text(
              'До 100 совпадений. Уточните поиск, чтобы найти нужную карточку.',
            ),
            Expanded(
              child: ListView.builder(
                itemCount: parts.length,
                itemBuilder: (_, i) => ListTile(
                  title: Text('${parts[i]['name']}'),
                  subtitle: Text('${parts[i]['article'] ?? ''}'),
                  onTap: () => Navigator.pop(context, parts[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
