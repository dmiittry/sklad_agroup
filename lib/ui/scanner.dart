import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'theme.dart';

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  final input = TextEditingController();
  StreamSubscription<dynamic>? subscription;
  bool camera = false;
  bool finished = false;
  @override
  void initState() {
    super.initState();
    subscription = const EventChannel('agroup_storekeeper/barcodes')
        .receiveBroadcastStream()
        .listen((event) => accept('$event'), onError: (_) {});
  }

  void accept(String raw) {
    final value = raw.trim();
    if (finished || value.isEmpty || value.length > 150 || !mounted) return;
    finished = true;
    HapticFeedback.lightImpact();
    Navigator.pop(context, value);
  }

  @override
  void dispose() {
    subscription?.cancel();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Сканирование')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          height: 290,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: ink,
            borderRadius: BorderRadius.circular(26),
          ),
          child: camera
              ? MobileScanner(
                  onDetect: (capture) {
                    for (final barcode in capture.barcodes) {
                      if (barcode.rawValue != null) {
                        accept(barcode.rawValue!);
                        break;
                      }
                    }
                  },
                  errorBuilder: (context, error) => const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Не удалось открыть камеру. Проверьте разрешение в настройках Android или введите код вручную.',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                )
              : const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.qr_code_scanner_rounded,
                      size: 100,
                      color: Colors.white,
                    ),
                    SizedBox(height: 20),
                    Text(
                      'Нажмите кнопку сканера CT48',
                      style: TextStyle(color: Colors.white, fontSize: 19),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'или используйте камеру телефона',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: () => setState(() => camera = !camera),
          icon: Icon(
            camera ? Icons.scanner_outlined : Icons.camera_alt_outlined,
          ),
          label: Text(camera ? 'Аппаратный сканер' : 'Сканировать камерой'),
        ),
        const SizedBox(height: 22),
        TextField(
          controller: input,
          autofocus: !camera,
          decoration: const InputDecoration(
            labelText: 'Штрихкод вручную',
            prefixIcon: Icon(Icons.keyboard),
          ),
          onSubmitted: accept,
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: () => accept(input.text),
          child: const Text('Найти по коду'),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 20),
          child: Text(
            'Сканирование работает без интернета. Фотография товара делается отдельно.',
            style: TextStyle(color: Colors.black54),
          ),
        ),
      ],
    ),
  );
}

Future<String?> scan(BuildContext context) => Navigator.push<String>(
  context,
  MaterialPageRoute(builder: (_) => const ScanPage()),
);
