import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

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
    });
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
              onPressed: _disconnect,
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
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text('Services', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
        for (final service in _services)
          ExpansionTile(
            initiallyExpanded: true,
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
