import 'package:flutter/material.dart';
import 'dart:async';
import 'package:card_flex/services/ble_service.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:card_flex/services/firestore_service.dart';

class DeviceScannerScreen extends StatefulWidget {
  const DeviceScannerScreen({Key? key}) : super(key: key);

  @override
  State<DeviceScannerScreen> createState() => _DeviceScannerScreenState();
}

class _DeviceScannerScreenState extends State<DeviceScannerScreen> {
  final BleService _bleService = BleService();
  final FirestoreService _firestore = FirestoreService();
  List<DiscoveredDevice> _bleDevices = [];
  final Set<String> _pairedDeviceIds = {};
  bool _loading = false;
  String? _lastMessage;

  Future<void> _scan() async {
    setState(() {
      _loading = true;
      _lastMessage = null;
    });
    try {
      final ready = await _bleService.ensureBleReady();
      if (!ready) {
        setState(() {
          _lastMessage = 'Bluetooth is not ready. Please enable Bluetooth.';
          _loading = false;
        });
        return;
      }

      _bleDevices.clear();
      final sub = _bleService.scanForCardFlexDevices(useServiceFilter: false).listen((d) {
        setState(() {
          final exists = _bleDevices.any((e) => e.id == d.id);
          if (!exists) _bleDevices.add(d);
        });
      });
      await Future.delayed(const Duration(seconds: 3));
      await sub.cancel();
    } catch (e) {
      setState(() => _lastMessage = 'Discovery failed: $e');
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _connectToDevice(DiscoveredDevice d) async {
    setState(() {
      _lastMessage = 'Connecting to ${d.name}...';
    });

    try {
      final ready = await _bleService.ensureBleReady();
      if (!ready) {
        setState(() {
          _lastMessage = 'Bluetooth is not ready. Please enable Bluetooth.';
        });
        return;
      }

      // Register the device name so other UI can show a friendly label
      _bleService.registerDeviceName(d.id, d.name);

      // Use the BleService connect method; the DevicesScreen will reflect connected state via the service
      _bleService.connect(d.id).listen((state) async {
        setState(() => _lastMessage = 'Connection(${d.name}): ${state.connectionState}');
        if (state.connectionState == DeviceConnectionState.connected) {
          setState(() {
            _lastMessage = 'Connected to ${d.name}';
            _pairedDeviceIds.add(d.id);
          });
          try {
            await _firestore.savePairedDevice(d.id, d.name);
          } catch (e) {
            // ignore firestore failures for unauthenticated users
          }
        }
        if (state.connectionState == DeviceConnectionState.disconnected) {
          setState(() => _lastMessage = 'Disconnected from ${d.name}');
        }
      });
    } catch (e) {
      setState(() => _lastMessage = 'BLE connect failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add Devices')),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_lastMessage != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8.0),
                child: Text(
                  _lastMessage!,
                  style: TextStyle(
                    color: _lastMessage!.contains('failed') || _lastMessage!.contains('Failed') || _lastMessage!.contains('not ready')
                        ? Colors.red
                        : Colors.green,
                    fontSize: 12,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            Expanded(
              child: _bleDevices.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            _loading ? Icons.bluetooth_searching : Icons.bluetooth_disabled,
                            size: 64,
                            color: Colors.grey,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _loading ? 'Scanning...' : 'No devices found',
                            style: const TextStyle(fontSize: 18, color: Colors.grey),
                          ),
                          const SizedBox(height: 8),
                          if (!_loading)
                            const Text(
                              'Tap the search button to scan',
                              style: TextStyle(fontSize: 14, color: Colors.grey),
                            ),
                          if (_loading) const SizedBox(height: 16),
                          if (_loading) const CircularProgressIndicator(),
                        ],
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.only(bottom: 80),
                      children: [
                        Row(
                          children: [
                            const Text('Nearby Devices', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                            const SizedBox(width: 8),
                            if (_loading) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ..._bleDevices.map((d) {
                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: Icon(
                                _pairedDeviceIds.contains(d.id) ? Icons.bluetooth_connected : Icons.bluetooth,
                                color: _pairedDeviceIds.contains(d.id) ? Colors.green : Colors.grey,
                              ),
                              title: Text(d.name.isEmpty ? 'Unknown device' : d.name),
                              subtitle: Text(d.id, style: const TextStyle(fontSize: 11)),
                              trailing: _pairedDeviceIds.contains(d.id)
                                  ? const Icon(Icons.check_circle, color: Colors.green)
                                  : ElevatedButton(
                                      onPressed: () => _connectToDevice(d),
                                      child: const Text('Add'),
                                    ),
                            ),
                          );
                        }).toList(),
                      ],
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _loading ? null : _scan,
        tooltip: 'Scan for devices',
        child: _loading ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2)) : const Icon(Icons.search),
      ),
    );
  }
}
