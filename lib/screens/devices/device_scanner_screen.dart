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
          setState(() => _lastMessage = 'Connected to ${d.name}');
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
            Row(
              children: [
                ElevatedButton.icon(
                  onPressed: _loading ? null : _scan,
                  icon: const Icon(Icons.search),
                  label: const Text('Scan Devices'),
                ),
                const SizedBox(width: 12),
                if (_loading) const CircularProgressIndicator(),
              ],
            ),
            const SizedBox(height: 12),
            if (_lastMessage != null) Text(_lastMessage!),
            const SizedBox(height: 12),
            Expanded(
              child: _bleDevices.isEmpty
                  ? const Center(child: Text('No Card Flex devices found'))
                  : ListView.separated(
                      itemCount: _bleDevices.length,
                      separatorBuilder: (_, __) => const Divider(),
                      itemBuilder: (context, index) {
                        final d = _bleDevices[index];
                        return ListTile(
                          title: Text(d.name.isEmpty ? d.id : d.name),
                          subtitle: Text(d.id),
                          trailing: ElevatedButton(
                            onPressed: () => _connectToDevice(d),
                            child: const Text('Connect'),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
