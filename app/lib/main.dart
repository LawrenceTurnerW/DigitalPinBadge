import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

// --- BLE UUID 定義 (firmware 側と一致させること) ---
const String _serviceUuid     = '19b10000-e8f2-537e-4f6c-d104768a1214';
const String _controlCharUuid = '19b10001-e8f2-537e-4f6c-d104768a1214';
const String _dataCharUuid    = '19b10002-e8f2-537e-4f6c-d104768a1214';
const String _testImageAsset  = 'assets/test_image.rgb565';

void main() {
  FlutterBluePlus.setLogLevel(LogLevel.warning);
  runApp(const PinBadgeApp());
}

class PinBadgeApp extends StatelessWidget {
  const PinBadgeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DigitalPinBadge',
      theme: ThemeData(colorSchemeSeed: Colors.blue, useMaterial3: true),
      home: const ScanScreen(),
    );
  }
}

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  static const String targetName = 'DigitalPinBadge';

  final List<ScanResult> _results = [];
  bool _isScanning = false;
  BluetoothDevice? _connectedDevice;
  List<BluetoothService> _services = [];

  // 送信中の状態
  bool _isSending = false;
  int _sentBytes = 0;
  int _totalBytes = 0;
  String? _sendStatus;

  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<bool>? _scanStateSub;

  @override
  void initState() {
    super.initState();
    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      setState(() {
        _results
          ..clear()
          ..addAll(results);
      });
    });
    _scanStateSub = FlutterBluePlus.isScanning.listen((scanning) {
      setState(() => _isScanning = scanning);
    });
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _scanStateSub?.cancel();
    super.dispose();
  }

  Future<void> _startScan() async {
    setState(() => _results.clear());
    try {
      await FlutterBluePlus.startScan(
        withNames: const [targetName],
        timeout: const Duration(seconds: 10),
      );
    } catch (e) {
      _showSnack('Scan error: $e');
    }
  }

  Future<void> _stopScan() async {
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
  }

  Future<void> _connect(BluetoothDevice device) async {
    await _stopScan();
    try {
      await device.connect(
        timeout: const Duration(seconds: 10),
        license: License.free,
      );
      final services = await device.discoverServices();
      if (!mounted) return;
      setState(() {
        _connectedDevice = device;
        _services = services;
      });
    } catch (e) {
      _showSnack('Connect error: $e');
    }
  }

  Future<void> _disconnect() async {
    try {
      await _connectedDevice?.disconnect();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _connectedDevice = null;
      _services = [];
      _isSending = false;
      _sentBytes = 0;
      _totalBytes = 0;
      _sendStatus = null;
    });
  }

  /// 制御 0x01 → データチャンク → 制御 0x02 のシーケンスでテスト画像を送信する。
  Future<void> _sendTestImage() async {
    if (_connectedDevice == null || _isSending) return;

    // サービスから2つのキャラクタリスティックを引く
    BluetoothCharacteristic? controlChar;
    BluetoothCharacteristic? dataChar;
    for (final service in _services) {
      if (service.uuid.toString().toLowerCase() != _serviceUuid) continue;
      for (final c in service.characteristics) {
        final uuid = c.uuid.toString().toLowerCase();
        if (uuid == _controlCharUuid) controlChar = c;
        if (uuid == _dataCharUuid) dataChar = c;
      }
    }
    if (controlChar == null || dataChar == null) {
      _showSnack('Service / characteristic not found');
      return;
    }

    // アセットからテスト画像をロード
    final bytes = await rootBundle.load(_testImageAsset);
    final data = bytes.buffer.asUint8List();
    final size = data.length;

    setState(() {
      _isSending = true;
      _sentBytes = 0;
      _totalBytes = size;
      _sendStatus = 'Negotiating MTU...';
    });

    try {
      // 接続優先度を HIGH に: Android の BLE 接続インターバルを ~7.5ms に短くし、
      // 単位時間あたりの送受信機会を増やす (取りこぼし低減 + 高速化)
      try {
        await _connectedDevice!.requestConnectionPriority(
          connectionPriorityRequest: ConnectionPriority.high,
        );
      } catch (_) {}

      // MTU を大きくして転送を高速化 (Android のみ; iOS は自動)
      int mtu = 23;
      try {
        mtu = await _connectedDevice!.requestMtu(247);
      } catch (_) {
        // requestMtu 非対応なら既定のまま
      }
      final chunkSize = (mtu - 3).clamp(20, 512);

      setState(() {
        _sendStatus = 'MTU=$mtu chunk=$chunkSize → sending START';
      });

      // START_TRANSFER (0x01 + 4-byte LE size)
      final startCmd = Uint8List.fromList([
        0x01,
        size & 0xFF,
        (size >> 8) & 0xFF,
        (size >> 16) & 0xFF,
        (size >> 24) & 0xFF,
      ]);
      await controlChar.write(startCmd);

      // データチャンクを順次送信。
      // 信頼性のため Write with Response を使う (各チャンクごとに ACK 待ち)。
      // WRITE_NR より遅いが、BLE LL 層で取りこぼしが起きないので確実。
      for (int offset = 0; offset < size; offset += chunkSize) {
        final end = (offset + chunkSize > size) ? size : offset + chunkSize;
        await dataChar.write(data.sublist(offset, end), withoutResponse: false);

        if (mounted && (offset % (chunkSize * 16) == 0 || end == size)) {
          setState(() {
            _sentBytes = end;
            _sendStatus = 'Sending: $end / $size bytes';
          });
        }
      }

      // END_TRANSFER (0x02)
      await controlChar.write(Uint8List.fromList([0x02]));

      if (mounted) {
        setState(() {
          _sendStatus = 'Done. Sent $size bytes';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _sendStatus = 'Error: $e';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final connected = _connectedDevice != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('DigitalPinBadge'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: connected ? _buildConnectedView() : _buildScanView(),
      floatingActionButton: connected
          ? FloatingActionButton.extended(
              onPressed: _isSending ? null : _disconnect,
              icon: const Icon(Icons.bluetooth_disabled),
              label: const Text('Disconnect'),
            )
          : FloatingActionButton.extended(
              onPressed: _isScanning ? _stopScan : _startScan,
              icon: Icon(_isScanning ? Icons.stop : Icons.bluetooth_searching),
              label: Text(_isScanning ? 'Stop' : 'Scan'),
            ),
    );
  }

  Widget _buildScanView() {
    if (_results.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(_isScanning ? Icons.bluetooth_searching : Icons.bluetooth, size: 64),
            const SizedBox(height: 16),
            Text(_isScanning
                ? 'Scanning for $targetName...'
                : 'Tap "Scan" to find $targetName'),
          ],
        ),
      );
    }
    return ListView.separated(
      itemCount: _results.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final r = _results[i];
        final name = r.device.platformName.isEmpty ? '(unnamed)' : r.device.platformName;
        return ListTile(
          leading: const Icon(Icons.bluetooth),
          title: Text(name),
          subtitle: Text('${r.device.remoteId} · RSSI ${r.rssi} dBm'),
          trailing: ElevatedButton(
            onPressed: () => _connect(r.device),
            child: const Text('Connect'),
          ),
        );
      },
    );
  }

  Widget _buildConnectedView() {
    final device = _connectedDevice!;
    final progress = _totalBytes > 0 ? (_sentBytes / _totalBytes).clamp(0.0, 1.0) : 0.0;

    return ListView(
      children: [
        Card(
          margin: const EdgeInsets.all(16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Connected', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(device.platformName, style: const TextStyle(fontSize: 18)),
                Text(
                  device.remoteId.toString(),
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ],
            ),
          ),
        ),

        // テスト画像送信
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Test Image (assets/test_image.rgb565)',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: _isSending ? null : _sendTestImage,
                  icon: const Icon(Icons.send),
                  label: Text(_isSending ? 'Sending...' : 'Send Test Image'),
                ),
                if (_isSending || _sendStatus != null) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(value: _isSending ? progress : null),
                  const SizedBox(height: 6),
                  Text(_sendStatus ?? '', style: const TextStyle(fontSize: 12)),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 16),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text('Services', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
        for (final service in _services)
          ExpansionTile(
            initiallyExpanded: false,
            title: Text(
              service.uuid.toString().toUpperCase(),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
            subtitle: Text('${service.characteristics.length} characteristic(s)'),
            children: [
              for (final c in service.characteristics)
                ListTile(
                  dense: true,
                  title: Text(
                    c.uuid.toString().toUpperCase(),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                  ),
                  subtitle: Text(_describeProperties(c.properties)),
                ),
            ],
          ),
        const SizedBox(height: 80),
      ],
    );
  }

  String _describeProperties(CharacteristicProperties p) {
    final list = <String>[];
    if (p.read) list.add('READ');
    if (p.write) list.add('WRITE');
    if (p.writeWithoutResponse) list.add('WRITE_NR');
    if (p.notify) list.add('NOTIFY');
    if (p.indicate) list.add('INDICATE');
    return list.isEmpty ? '(none)' : list.join(', ');
  }
}
