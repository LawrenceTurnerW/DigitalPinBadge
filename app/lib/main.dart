import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

// --- BLE UUID 定義 (firmware 側と一致させること) ---
const String _serviceUuid     = '19b10000-e8f2-537e-4f6c-d104768a1214';
const String _controlCharUuid = '19b10001-e8f2-537e-4f6c-d104768a1214';
const String _dataCharUuid    = '19b10002-e8f2-537e-4f6c-d104768a1214';
const String _testImageAsset  = 'assets/test_image.rgb565';

const int _imageWidth  = 160;
const int _imageHeight = 160;
const int _imageBytes  = _imageWidth * _imageHeight * 2; // RGB565 = 2 byte/px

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

  // ピックした画像 (160x160 RGB565 LE バイト列とプレビュー)
  Uint8List? _pickedRgb565;
  Uint8List? _pickedPreviewPng;
  String? _pickedFileName;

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

  /// ギャラリーから画像を選んで 160x160 RGB565 に変換、状態に保存する。
  Future<void> _pickImage() async {
    if (_isSending) return;

    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    setState(() => _sendStatus = 'Decoding & converting...');

    try {
      final bytes = await picked.readAsBytes();
      // 重い変換は isolate で
      final result = await Future(() => _convertToRgb565(bytes));

      if (!mounted) return;
      setState(() {
        _pickedRgb565 = result.rgb565;
        _pickedPreviewPng = result.previewPng;
        _pickedFileName = picked.name;
        _sendStatus = 'Picked: ${picked.name}';
      });
    } catch (e) {
      if (mounted) {
        setState(() => _sendStatus = 'Decode error: $e');
      }
    }
  }

  static _ConvertResult _convertToRgb565(Uint8List sourceBytes) {
    final decoded = img.decodeImage(sourceBytes);
    if (decoded == null) {
      throw const FormatException('Could not decode image');
    }
    final resized = img.copyResize(
      decoded,
      width: _imageWidth,
      height: _imageHeight,
      interpolation: img.Interpolation.linear,
    );

    final rgb565 = Uint8List(_imageBytes);
    int idx = 0;
    for (int y = 0; y < _imageHeight; y++) {
      for (int x = 0; x < _imageWidth; x++) {
        final px = resized.getPixel(x, y);
        final r = px.r.toInt();
        final g = px.g.toInt();
        final b = px.b.toInt();
        // RGB888 → RGB565
        final v = ((r & 0xF8) << 8) | ((g & 0xFC) << 3) | (b >> 3);
        // リトルエンディアンで格納 (firmware と一致)
        rgb565[idx]     = v & 0xFF;
        rgb565[idx + 1] = (v >> 8) & 0xFF;
        idx += 2;
      }
    }

    final previewPng = Uint8List.fromList(img.encodePng(resized));
    return _ConvertResult(rgb565: rgb565, previewPng: previewPng);
  }

  Future<void> _sendTestImage() async {
    final asset = await rootBundle.load(_testImageAsset);
    await _sendBytes(asset.buffer.asUint8List(), label: 'test image');
  }

  Future<void> _sendPickedImage() async {
    final bytes = _pickedRgb565;
    if (bytes == null) return;
    await _sendBytes(bytes, label: _pickedFileName ?? 'picked image');
  }

  /// 制御 0x01 → データチャンク → 制御 0x02 のシーケンスで画像を送信する。
  Future<void> _sendBytes(Uint8List data, {required String label}) async {
    if (_connectedDevice == null || _isSending) return;
    if (data.length != _imageBytes) {
      _showSnack('Invalid image size: ${data.length} (expected $_imageBytes)');
      return;
    }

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

    final size = data.length;
    setState(() {
      _isSending = true;
      _sentBytes = 0;
      _totalBytes = size;
      _sendStatus = 'Preparing ($label)';
    });

    try {
      try {
        await _connectedDevice!.requestConnectionPriority(
          connectionPriorityRequest: ConnectionPriority.high,
        );
      } catch (_) {}

      int mtu = 23;
      try {
        mtu = await _connectedDevice!.requestMtu(247);
      } catch (_) {}
      final chunkSize = (mtu - 3).clamp(20, 512);

      setState(() {
        _sendStatus = 'MTU=$mtu chunk=$chunkSize → sending START';
      });

      final startCmd = Uint8List.fromList([
        0x01,
        size & 0xFF,
        (size >> 8) & 0xFF,
        (size >> 16) & 0xFF,
        (size >> 24) & 0xFF,
      ]);
      await controlChar.write(startCmd);

      // 信頼性のため Write with Response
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

      await controlChar.write(Uint8List.fromList([0x02]));
      if (mounted) {
        setState(() => _sendStatus = 'Done. Sent $size bytes ($label)');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _sendStatus = 'Error: $e');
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

        // 画像を選んで送信
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Pick & Send', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (_pickedPreviewPng != null) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(80),
                        child: Image.memory(
                          _pickedPreviewPng!,
                          width: 80,
                          height: 80,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _pickedFileName ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '160x160 RGB565 (${_pickedRgb565!.length} bytes)',
                              style: const TextStyle(fontSize: 11, color: Colors.black54),
                            ),
                          ],
                        ),
                      ),
                    ] else
                      const Expanded(
                        child: Text(
                          'No image selected',
                          style: TextStyle(color: Colors.black54),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isSending ? null : _pickImage,
                        icon: const Icon(Icons.photo_library),
                        label: const Text('Pick'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: (_isSending || _pickedRgb565 == null) ? null : _sendPickedImage,
                        icon: const Icon(Icons.send),
                        label: const Text('Send'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 8),

        // テスト画像送信 (デバッグ用)
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Bundled Test Image',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _isSending ? null : _sendTestImage,
                  icon: const Icon(Icons.science),
                  label: const Text('Send Test Image'),
                ),
              ],
            ),
          ),
        ),

        // 進捗表示
        if (_isSending || _sendStatus != null) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(value: _isSending ? progress : null),
                const SizedBox(height: 6),
                Text(_sendStatus ?? '', style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ],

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

class _ConvertResult {
  final Uint8List rgb565;
  final Uint8List previewPng;
  _ConvertResult({required this.rgb565, required this.previewPng});
}
