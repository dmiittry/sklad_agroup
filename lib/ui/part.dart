import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/controller.dart';
import 'scanner.dart';
import 'theme.dart';

class PartPage extends StatefulWidget {
  const PartPage(
    this.controller, {
    super.key,
    this.part,
    this.barcode,
    this.stockEntry = false,
  });
  final WarehouseController controller;
  final Map<String, dynamic>? part;
  final String? barcode;
  final bool stockEntry;
  @override
  State<PartPage> createState() => _PartPageState();
}

class _PartPageState extends State<PartPage> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController();
  final article = TextEditingController();
  final code = TextEditingController();
  final maker = TextEditingController();
  final comment = TextEditingController();
  final count = TextEditingController();
  final container = TextEditingController();
  final location = TextEditingController();
  int? warehouse;
  String quality = 'new';
  Object? entryPartId;
  Map<String, dynamic>? baseline;
  bool get entry => widget.stockEntry;
  bool get bound => entry && entryPartId != null;
  String get draftKey => entry ? 'entry' : 'part';
  int? unit;
  int? bindId;
  String? version;
  String? photo;
  bool saving = false;
  bool loading = true;
  bool touchedPhoto = false;
  bool ownsDraft = false;
  Future<void> draftWrites = Future.value();
  WarehouseController get c => widget.controller;
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    var row = widget.part;
    if (row == null && widget.barcode == null) {
      row = await c.store.row(c.scope, 'drafts', draftKey);
      ownsDraft = row != null;
    }
    if (!mounted) return;
    if (row != null) {
      name.text = '${row['name'] ?? ''}';
      article.text = '${row['article'] ?? ''}';
      maker.text = '${row['manufacturer'] ?? ''}';
      comment.text = '${row['comment'] ?? ''}';
      code.text =
          '${row['barcode'] ?? (row['barcodes'] as List?)?.firstOrNull ?? ''}';
      unit = row['unit_id'] as int?;
      bindId = row['id'] is int ? row['id'] as int : null;
      if (entry) {
        entryPartId =
            row['entry_part_id'] ?? (widget.part != null ? row['id'] : null);
        warehouse = row['warehouse_id'] as int?;
        container.text = '${row['container'] ?? ''}';
        location.text = '${row['storage_location'] ?? ''}';
        quality = '${row['quality'] ?? 'new'}';
        count.text = '${row['quantity'] ?? ''}';
        if (row['baseline'] is Map) {
          baseline = Map<String, dynamic>.from(row['baseline'] as Map);
        }
      }
      version = row['version'] as String?;
      photo =
          row['_photo'] as String? ??
          (row['photoPath'] as String?) ??
          (widget.part == null ? null : c.photoPath(row));
      touchedPhoto = row['photoPath'] != null;
    }
    if (widget.barcode != null) code.text = widget.barcode!;
    warehouse ??= c.defaultWarehouseId;
    if (bound && !touchedPhoto) {
      final linked = c.catalog
          .where((row) => row['id'] == entryPartId)
          .firstOrNull;
      if (linked != null) photo = c.photoPath(linked);
    }
    if (entry && baseline == null) selectBaseline();
    try {
      final recovered = await ImagePicker().retrieveLostData();
      if (recovered.files?.isNotEmpty ?? false) {
        photo = await c.keepPhoto(recovered.files!.first.path);
        touchedPhoto = true;
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() => loading = false);
  }

  Map<String, dynamic> values() => {
    'name': name.text.trim(),
    'article': article.text.trim(),
    'barcode': code.text.trim(),
    'manufacturer': maker.text.trim(),
    'comment': comment.text,
    'unit_id': unit,
    if (bindId != null) 'id': bindId,
    if (version != null) 'version': version,
  };
  Map<String, dynamic> draftValues() => {
    ...values(),
    if (entry) ...{
      'entry_part_id': entryPartId,
      'warehouse_id': warehouse,
      'container': container.text.trim(),
      'storage_location': location.text.trim(),
      'quality': quality,
      'quantity': count.text,
      'baseline': baseline,
    },
  };
  void draft() {
    if (!loading && !saving && (entry || widget.part == null)) {
      ownsDraft = true;
      final data = {...draftValues(), if (touchedPhoto) 'photoPath': photo};
      draftWrites = draftWrites.then(
        (_) => c.store.put(c.scope, 'drafts', draftKey, data),
      );
      // Ошибка показывается сразу и повторно проверяется перед сохранением/выходом.
      unawaited(
        draftWrites.catchError((Object error) {
          if (mounted) showMessage(context, error);
        }),
      );
    }
  }

  Future<void> discard() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выйти без сохранения?'),
        content: const Text(
          'Текущий ввод будет отменён. Ранее сохранённые записи и очередь отправки останутся.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Остаться'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Выйти без сохранения'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => saving = true);
    try {
      await draftWrites;
      if (ownsDraft) await c.store.remove(c.scope, 'drafts', draftKey);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        showMessage(context, e);
      }
    }
  }

  @override
  void dispose() {
    for (final controller in [
      name,
      article,
      code,
      maker,
      comment,
      count,
      container,
      location,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> takePhoto(ImageSource source) async {
    try {
      // Черновик записан до запуска отдельной Activity камеры.
      await draftWrites;
      ownsDraft = true;
      await c.store.put(c.scope, 'drafts', draftKey, {
        ...draftValues(),
        if (touchedPhoto) 'photoPath': photo,
      });
      final image = await ImagePicker().pickImage(
        source: source,
        maxWidth: 2000,
        maxHeight: 2000,
        imageQuality: 85,
      );
      if (image == null) return;
      final kept = await c.keepPhoto(image.path);
      if (!mounted) return;
      setState(() {
        photo = kept;
        touchedPhoto = true;
      });
      draft();
    } catch (e) {
      if (mounted) showMessage(context, e);
    }
  }

  Future<void> save({bool next = false}) async {
    if (!form.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      await draftWrites;
      final amend =
          widget.part?['_status'] != 'done' &&
              widget.part?['_queue'] != null &&
              widget.part?['id'] is! int
          ? widget.part!['_queue'] as int
          : null;
      if (entry) {
        await c.saveEntry(
          values(),
          {
            'warehouse_id': warehouse,
            'container': container.text.trim(),
            'storage_location': location.text.trim(),
            'quality': quality,
            'quantity': count.text.trim().replaceAll(',', '.'),
            'expected_quantity': baseline?['physical'] ?? '0',
            'stock_fingerprint': baseline?['stock_fingerprint'] ?? '',
          },
          boundPartId: entryPartId,
          photo: touchedPhoto ? photo : null,
        );
      } else {
        await c.savePart(
          values(),
          photo: touchedPhoto ? photo : null,
          amendSequence: amend,
        );
      }
      await c.store.remove(c.scope, 'drafts', draftKey);
      if (mounted && next) {
        final barcode = await scan(context);
        if (!mounted) return;
        if (barcode != null) {
          final found = c.findBarcode(barcode);
          unawaited(
            Navigator.pushReplacement<void, void>(
              context,
              MaterialPageRoute<void>(
                builder: (_) => PartPage(
                  c,
                  stockEntry: entry,
                  barcode: found == null ? barcode : null,
                  part: found,
                ),
              ),
            ),
          );
          return;
        }
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showMessage(context, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void selectBaseline() {
    baseline = c
        .rows('stock')
        .where(
          (row) =>
              row['part_id'] == entryPartId &&
              row['warehouse_id'] == warehouse &&
              row['container'] == container.text.trim() &&
              row['storage_location'] == location.text.trim() &&
              row['quality'] == quality,
        )
        .firstOrNull;
    baseline = baseline == null ? null : Map<String, dynamic>.from(baseline!);
  }

  void scanValue(String value) {
    final found = c.findBarcode(value.trim());
    entryPartId = found?['id'] as Object?;
    bindId = found?['id'] is int ? found!['id'] as int : null;
    version = found?['version'] as String?;
    name.text = '${found?['name'] ?? ''}';
    article.text = '${found?['article'] ?? ''}';
    maker.text = '${found?['manufacturer'] ?? ''}';
    comment.text = '${found?['comment'] ?? ''}';
    unit = found?['unit_id'] as int?;
    photo = found == null ? null : c.photoPath(found);
    touchedPhoto = false;
    selectBaseline();
  }

  List<Widget> entryFields() {
    final positions = c
        .rows('stock')
        .where(
          (row) =>
              row['part_id'] == entryPartId && row['warehouse_id'] == warehouse,
        )
        .toList();
    final places = c.locations
        .where((row) => row['warehouse_id'] == warehouse)
        .toList();
    return [
      const SizedBox(height: 20),
      Text(
        bound
            ? 'Товар связан с каталогом'
            : 'Новая карточка и итоговый остаток',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<int>(
        key: ValueKey('entry-warehouse:$warehouse'),
        initialValue: warehouse,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Склад *'),
        items: c
            .rows('warehouses')
            .map(
              (row) => DropdownMenuItem(
                value: row['id'] as int,
                child: Text('${row['name']}'),
              ),
            )
            .toList(),
        validator: (v) => v == null ? 'Выберите склад' : null,
        onChanged: (value) {
          setState(() {
            warehouse = value;
            container.clear();
            location.clear();
            selectBaseline();
          });
          draft();
        },
      ),
      if (positions.isNotEmpty) ...[
        const SizedBox(height: 12),
        DropdownButtonFormField<int>(
          key: ValueKey(
            'entry-position:$entryPartId:$warehouse:${container.text}:${location.text}',
          ),
          decoration: const InputDecoration(
            labelText: 'Выбрать имеющееся место',
          ),
          isExpanded: true,
          items: positions
              .map(
                (row) => DropdownMenuItem(
                  value: row['id'] as int,
                  child: Text(
                    '${row['container']} / ${row['storage_location']} · ${row['physical']}',
                  ),
                ),
              )
              .toList(),
          onChanged: (id) {
            final row = positions.firstWhere((row) => row['id'] == id);
            setState(() {
              container.text = '${row['container']}';
              location.text = '${row['storage_location']}';
              quality = '${row['quality']}';
              selectBaseline();
            });
            draft();
          },
        ),
      ],
      if (places.isNotEmpty) ...[
        const SizedBox(height: 12),
        DropdownButtonFormField<Object>(
          key: ValueKey('entry-place:$warehouse:${location.text}'),
          decoration: const InputDecoration(labelText: 'Место из справочника'),
          isExpanded: true,
          items: places
              .map(
                (row) => DropdownMenuItem<Object>(
                  value: row['id'] as Object,
                  child: Text('${row['container']} / ${row['name']}'),
                ),
              )
              .toList(),
          onChanged: (id) {
            final row = places.firstWhere((row) => row['id'] == id);
            setState(() {
              container.text = '${row['container']}';
              location.text = '${row['name']}';
              selectBaseline();
            });
            draft();
          },
        ),
      ],
      const SizedBox(height: 12),
      TextFormField(
        controller: container,
        maxLength: 100,
        decoration: const InputDecoration(labelText: 'Контейнер'),
        onChanged: (_) {
          setState(selectBaseline);
          draft();
        },
      ),
      TextFormField(
        controller: location,
        maxLength: 150,
        decoration: const InputDecoration(
          labelText: 'Место хранения',
          hintText: 'Можно указать новое место',
        ),
        onChanged: (_) {
          setState(selectBaseline);
          draft();
        },
      ),
      DropdownButtonFormField<String>(
        key: ValueKey('entry-quality:$quality'),
        initialValue: quality,
        decoration: const InputDecoration(labelText: 'Качество'),
        items: const [
          DropdownMenuItem(value: 'new', child: Text('Новая')),
          DropdownMenuItem(value: 'restored', child: Text('Восстановленная')),
        ],
        onChanged: (value) {
          setState(() {
            quality = value!;
            selectBaseline();
          });
          draft();
        },
      ),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'В наличии по базе: ${baseline?['physical'] ?? '0'} ${c.rows('units').where((row) => row['id'] == unit).firstOrNull?['unit'] ?? ''}\nКоличество для выбранного склада, места и качества.',
          ),
        ),
      ),
      const SizedBox(height: 12),
      TextFormField(
        controller: count,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(
          labelText: 'Итоговое количество *',
          helperText: 'Заменяет остаток; не прибавляется к нему',
        ),
        onChanged: (_) => draft(),
        validator: (value) {
          final text = value?.trim().replaceAll(',', '.') ?? '';
          final qty = double.tryParse(text);
          if (!RegExp(r'^\d+(\.\d{1,3})?$').hasMatch(text) ||
              qty == null ||
              qty >= 100000000000) {
            return 'Укажите количество от 0, до 3 знаков после запятой';
          }
          final label =
              '${c.rows('units').where((row) => row['id'] == unit).firstOrNull?['unit'] ?? ''}'
                  .trim()
                  .toLowerCase();
          if (['шт', 'шт.', 'pcs'].contains(label) &&
              qty != qty.truncateToDouble()) {
            return 'В штуках укажите целое число';
          }
          return null;
        },
      ),
      const SizedBox(height: 12),
      const Text(
        'Остаток изменится после подтверждения механиком. Если после загрузки были движения, сайт попросит обновить базу и проверить количество.',
        style: TextStyle(color: Colors.black54),
      ),
    ];
  }

  List<Widget> productFields() => [
    Container(
      height: 190,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
      ),
      child: photo != null && photo!.isNotEmpty
          ? Image.file(
              File(photo!),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const EmptyState(
                'Фото пока не загружено',
                icon: Icons.photo_outlined,
              ),
            )
          : const EmptyState(
              'Добавьте фотографию товара',
              icon: Icons.add_a_photo_outlined,
            ),
    ),
    const SizedBox(height: 12),
    Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: bound ? null : () => takePhoto(ImageSource.camera),
            icon: const Icon(Icons.camera_alt_outlined),
            label: const Text('Сфотографировать'),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          onPressed: bound ? null : () => takePhoto(ImageSource.gallery),
          icon: const Icon(Icons.photo_library_outlined),
        ),
      ],
    ),
    const SizedBox(height: 20),
    const SizedBox(height: 14),
    TextFormField(
      controller: name,
      readOnly: bound,
      maxLength: 255,
      onChanged: (_) => draft(),
      decoration: const InputDecoration(
        labelText: 'Наименование',
        hintText: 'Можно заполнить позже на сайте',
      ),
    ),
    const SizedBox(height: 10),
    TextFormField(
      controller: maker,
      readOnly: bound,
      maxLength: 150,
      onChanged: (_) => draft(),
      decoration: const InputDecoration(labelText: 'Производитель'),
    ),
    const SizedBox(height: 10),
    DropdownButtonFormField<int>(
      key: ValueKey('unit:$bindId:$unit'),
      initialValue: unit,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Единица измерения'),
      items: c
          .rows('units')
          .where((u) => u['is_active'] == true || u['id'] == unit)
          .map(
            (u) => DropdownMenuItem(
              value: u['id'] as int,
              child: Text('${u['name']} (${u['unit']})'),
            ),
          )
          .toList(),
      onChanged: bound
          ? null
          : (v) {
              setState(() => unit = v);
              draft();
            },
    ),
    const SizedBox(height: 14),
    TextFormField(
      controller: comment,
      readOnly: bound,
      minLines: 3,
      maxLines: 8,
      onChanged: (_) => draft(),
      decoration: const InputDecoration(
        labelText: 'Комментарий и характеристики',
        hintText: 'Размеры, габариты и другие параметры',
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        entry
            ? 'Ввод и корректировка'
            : (bindId == null ? 'Карточка товара' : 'Редактировать товар'),
      ),
      actions: entry
          ? [
              IconButton(
                tooltip: 'Обновить данные склада',
                icon: const Icon(Icons.refresh),
                onPressed: () async {
                  if (warehouse == null) return;
                  final updated = await c.refreshOperation(
                    'balance',
                    warehouse!,
                  );
                  if (!mounted || !context.mounted) return;
                  if (updated) setState(selectBaseline);
                  draft();
                  showMessage(context, c.notice);
                },
              ),
            ]
          : null,
    ),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : Form(
            key: form,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (entry) ...[
                  FilledButton.icon(
                    onPressed: saving
                        ? null
                        : () async {
                            final value = await scan(context);
                            if (!mounted || value == null) return;
                            setState(() {
                              code.text = value;
                              scanValue(value);
                            });
                            draft();
                          },
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Сканировать товар'),
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  controller: code,
                  onChanged: (value) {
                    if (entry && value.trim().isNotEmpty) {
                      setState(() => scanValue(value));
                    }
                    draft();
                  },
                  validator: (v) => (v?.trim().length ?? 0) > 150
                      ? 'Штрихкод до 150 символов'
                      : null,
                  decoration: InputDecoration(
                    labelText: 'Штрихкод (необязательно)',
                    helperText: 'Если кода нет, сохраните товар с фотографией.',
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.qr_code_scanner),
                      onPressed: () async {
                        final value = await scan(context);
                        if (value != null && mounted) {
                          setState(() {
                            code.text = value;
                            if (entry) scanValue(value);
                          });
                          draft();
                        }
                      },
                    ),
                  ),
                ),
                if ((entry && entryPartId == null) ||
                    (widget.barcode != null && widget.part == null)) ...[
                  const SizedBox(height: 18),
                  const Text(
                    'Товар уже есть в каталоге? Выберите его для привязки, даже если штрихкода нет.',
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final selected =
                          await showModalBottomSheet<Map<String, dynamic>>(
                            context: context,
                            isScrollControlled: true,
                            builder: (_) =>
                                PartPicker(c, barcode: code.text.trim()),
                          );
                      if (selected == null || !mounted) return;
                      setState(() {
                        bindId = selected['id'] as int;
                        version = selected['version'] as String;
                        name.text = selected['name'] as String;
                        article.text = '${selected['article'] ?? ''}';
                        maker.text = selected['manufacturer'] as String? ?? '';
                        comment.text = selected['comment'] as String? ?? '';
                        unit = selected['unit_id'] as int?;
                        if (entry) {
                          entryPartId = selected['id'] as Object;
                          photo = c.photoPath(selected);
                          touchedPhoto = false;
                          selectBaseline();
                        }
                      });
                      draft();
                    },
                    icon: const Icon(Icons.link),
                    label: const Text('Привязать к запчасти каталога'),
                  ),
                ],
                if (bound)
                  ExpansionTile(
                    title: Text(
                      name.text,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${maker.text} · ${c.rows('units').where((row) => row['id'] == unit).firstOrNull?['unit'] ?? ''}',
                    ),
                    leading: const Icon(Icons.link, color: teal),
                    children: productFields(),
                  )
                else
                  ...productFields(),
                const SizedBox(height: 10),
                TextFormField(
                  controller: article,
                  maxLength: 100,
                  onChanged: (_) => draft(),
                  decoration: const InputDecoration(labelText: 'Артикул'),
                ),
                if (entry) ...entryFields(),
                const SizedBox(height: 24),
                if (entry || widget.part == null) ...[
                  FilledButton.icon(
                    onPressed: saving ? null : () => save(next: true),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: Text(
                      saving
                          ? 'Сохранение…'
                          : 'Сохранить и сканировать следующий',
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (entry || widget.part == null)
                  OutlinedButton.icon(
                    onPressed: saving ? null : save,
                    icon: const Icon(Icons.check),
                    label: Text(saving ? 'Сохранение…' : 'Сохранить и выйти'),
                  )
                else
                  FilledButton.icon(
                    onPressed: saving ? null : save,
                    icon: const Icon(Icons.check),
                    label: Text(saving ? 'Сохранение…' : 'Сохранить и выйти'),
                  ),
                const SizedBox(height: 12),
                const Text(
                  'Отправка на сайт выполняется автоматически при доступной связи.',
                  style: TextStyle(color: Colors.black54),
                ),
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: saving ? null : discard,
                  icon: const Icon(Icons.close),
                  label: const Text('Выйти без сохранения'),
                ),
              ],
            ),
          ),
  );
}

class PartPicker extends StatefulWidget {
  const PartPicker(this.controller, {super.key, this.barcode});
  final WarehouseController controller;
  final String? barcode;
  @override
  State<PartPicker> createState() => _PartPickerState();
}

class _PartPickerState extends State<PartPicker> {
  String query = '';
  String filter = 'all';
  static const barcodeGreen = Color(0xFF237A3B);

  List<String> barcodes(Map<String, dynamic> part) =>
      (part['barcodes'] as List? ?? [])
          .whereType<String>()
          .map((code) => code.trim())
          .where((code) => code.isNotEmpty)
          .toSet()
          .toList();

  Future<void> select(Map<String, dynamic> part) async {
    final codes = barcodes(part);
    final scanned = widget.barcode?.trim() ?? '';
    if (codes.isNotEmpty && scanned.isNotEmpty && !codes.contains(scanned)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('У запчасти уже есть штрихкод'),
          content: SingleChildScrollView(
            child: Text(
              '${part['name']}\n\nТекущие коды: ${codes.join(', ')}\n\n'
              'Добавить код $scanned? Существующие штрихкоды сохранятся.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Добавить код'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    if (mounted) Navigator.pop(context, part);
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.controller.catalog
        .where(
          (p) =>
              p['id'] is int &&
              (filter == 'all' ||
                  (filter == 'with') == barcodes(p).isNotEmpty) &&
              '${p['name'] ?? ''} ${p['article'] ?? ''} ${barcodes(p).join(' ')}'
                  .toLowerCase()
                  .contains(query.trim().toLowerCase()),
        )
        .toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Найти в каталоге',
                ),
                onChanged: (v) => setState(() => query = v),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final option in const {
                    'all': 'Все',
                    'without': 'Без штрихкода',
                    'with': 'Со штрихкодом',
                  }.entries)
                    ChoiceChip(
                      label: Text(option.value),
                      selected: filter == option.key,
                      onSelected: (_) => setState(() => filter = option.key),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: rows.isEmpty
                    ? const Center(child: Text('Запчасти не найдены'))
                    : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, i) {
                          final part = rows[i];
                          final codes = barcodes(part);
                          final hasBarcode = codes.isNotEmpty;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Material(
                              color: hasBarcode
                                  ? const Color(0xFFE8F5E9)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              child: ListTile(
                                key: ValueKey('barcode-binding:${part['id']}'),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                leading: Icon(
                                  hasBarcode
                                      ? Icons.check_circle_outline
                                      : Icons.qr_code_2,
                                  color: hasBarcode ? barcodeGreen : ink,
                                ),
                                title: Text(
                                  '${part['name']}',
                                  style: TextStyle(
                                    color: hasBarcode ? barcodeGreen : ink,
                                  ),
                                ),
                                subtitle: Text(
                                  [
                                    if ('${part['article'] ?? ''}'.isNotEmpty)
                                      '${part['article']}',
                                    hasBarcode
                                        ? 'Есть штрихкод: ${codes.join(', ')}'
                                        : 'Без штрихкода',
                                  ].join('\n'),
                                ),
                                onTap: () => select(part),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
