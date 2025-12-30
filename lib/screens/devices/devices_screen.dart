import 'package:flutter/material.dart';
import 'dart:async';
import 'package:card_flex/services/ble_service.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'dart:convert';

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({Key? key}) : super(key: key);

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  final BleService _bleService = BleService();
  List<DiscoveredDevice> _bleDevices = [];
  DiscoveredDevice? _connectedDevice;
  List<DiscoveredService> _services = [];
  StreamSubscription<ConnectionStateUpdate>? _connectionSub;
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
      _connectedDevice = null;
      _services = [];
    });

    try {
      // Ensure BLE adapter is ready before connecting
      final ready = await _bleService.ensureBleReady();
      if (!ready) {
        setState(() {
          _lastMessage = 'Bluetooth is not ready. Please enable Bluetooth.';
        });
        return;
      }

      // subscribe to connection updates
      _connectionSub = _bleService.connect(d.id).listen((state) async {
        setState(() => _lastMessage = 'Connection(${d.name}): ${state.connectionState}');
        if (state.connectionState == DeviceConnectionState.connected) {
          // mark connected device
          setState(() => _connectedDevice = d);
          // discover services
          try {
            final services = await _bleService.discoverServices(d.id);
            setState(() => _services = services);
          } catch (e) {
            setState(() => _lastMessage = 'Service discovery failed: $e');
          }
        }
        if (state.connectionState == DeviceConnectionState.disconnected) {
          // clear connected state
          setState(() {
            _connectedDevice = null;
            _services = [];
          });
        }
      });
    } catch (e) {
      setState(() => _lastMessage = 'BLE connect failed: $e');
    }
  }

  Future<void> _disconnect() async {
    await _connectionSub?.cancel();
    setState(() {
      _connectedDevice = null;
      _services = [];
      _lastMessage = 'Disconnected';
    });
  }

  @override
  void initState() {
    super.initState();
    _scan();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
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
              const SizedBox(width: 12),
            ],
          ),
          const SizedBox(height: 12),
          if (_lastMessage != null) Text(_lastMessage!),
          const SizedBox(height: 12),
          Expanded(
              child: _bleDevices.isEmpty
                  ? const Center(child: Text('No BLE devices found'))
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
    );
  }
}
