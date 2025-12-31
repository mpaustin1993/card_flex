import 'package:flutter/material.dart';
import 'dart:async';
import 'package:card_flex/services/ble_service.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'dart:convert';
import 'package:card_flex/services/firestore_service.dart';

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({Key? key}) : super(key: key);

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  final BleService _bleService = BleService();
  List<DiscoveredDevice> _bleDevices = [];
  List<String> _connectedDeviceIds = [];
  StreamSubscription<QuerySnapshot>? _pairedDevicesSub;
  List<Map<String, dynamic>> _pairedDevices = [];
  List<DiscoveredService> _services = [];
  StreamSubscription<List<String>>? _connectedIdsSub;
  bool _loading = false;
  String? _lastMessage;

  Future<void> _scan() async {
    setState(() {
      _loading = true;
      _lastMessage = null;
    });
    try {
      // Ensure BLE adapter is ready before scanning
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

  // BLE-only: no HTTP send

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

      _bleService.registerDeviceName(d.id, d.name);
      _bleService.connect(d.id).listen((state) async {
        setState(() => _lastMessage = 'Connection(${d.name}): ${state.connectionState}');
      });
    } catch (e) {
      setState(() => _lastMessage = 'BLE connect failed: $e');
    }
  }

  Future<void> _disconnect() async {
    for (final id in _connectedDeviceIds) {
      await _bleService.disconnect(id);
    }
    setState(() {
      _connectedDeviceIds = [];
      _services = [];
      _lastMessage = 'Disconnected';
    });
  }

  @override
  void initState() {
    super.initState();
    _connectedIdsSub = _bleService.connectedDeviceIdsStream.listen((ids) {
      setState(() {
        _connectedDeviceIds = ids;
      });
    });
    // subscribe to saved devices for display (optional)
    try {
      final fs = FirestoreService();
      _pairedDevicesSub = fs.getPairedDevicesStream().listen((snap) {
        setState(() {
          _pairedDevices = snap.docs.map((d) => d.data() as Map<String, dynamic>).toList();
        });
      });
    } catch (_) {
      // user may not be authenticated; ignore
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          if (_lastMessage != null) Text(_lastMessage!),
          const SizedBox(height: 12),
          Expanded(
            child: _connectedDeviceIds.isEmpty
                ? const Center(child: Text('No connected devices'))
                : ListView.separated(
                    itemCount: _connectedDeviceIds.length,
                    separatorBuilder: (_, __) => const Divider(),
                    itemBuilder: (context, index) {
                      final id = _connectedDeviceIds[index];
                      final name = _bleService.deviceName(id) ?? id;
                      return ListTile(
                        title: Text(name.isEmpty ? id : name),
                        subtitle: Text(id),
                        trailing: ElevatedButton(
                          onPressed: () async {
                            await _bleService.disconnect(id);
                            setState(() => _lastMessage = 'Disconnected $name');
                          },
                          child: const Text('Disconnect'),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _connectedIdsSub?.cancel();
    _pairedDevicesSub?.cancel();
    super.dispose();
  }
}
