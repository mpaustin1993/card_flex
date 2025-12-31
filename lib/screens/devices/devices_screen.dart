import 'package:flutter/material.dart';
import 'dart:async';
import 'package:card_flex/services/ble_service.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:card_flex/services/firestore_service.dart';

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({Key? key}) : super(key: key);

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  final BleService _bleService = BleService();
  final FirestoreService _firestore = FirestoreService();

  List<String> _connectedDeviceIds = [];
  List<Map<String, dynamic>> _pairedDevices = [];
  StreamSubscription<List<String>>? _connectedIdsSub;
  StreamSubscription<QuerySnapshot>? _pairedDevicesSub;
  final List<StreamSubscription> _connectionSubs = [];

  String? _lastMessage;

  @override
  void initState() {
    super.initState();

    _connectedIdsSub = _bleService.connectedDeviceIdsStream.listen((ids) {
      setState(() => _connectedDeviceIds = ids);
    });

    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser != null) {
      _pairedDevicesSub = _firestore.getPairedDevicesStream().listen((snap) {
        setState(() {
          _pairedDevices = snap.docs.map((d) => d.data() as Map<String, dynamic>).toList();
        });
      }, onError: (e) {
        setState(() => _lastMessage = 'Could not load saved devices: ${e.toString()}');
      });
    }
  }

  Future<void> _connectSavedDevice(String id, String name) async {
    try {
      _bleService.registerDeviceName(id, name);
      final sub = _bleService.connect(id).listen((state) {
        if (!mounted) return;
        setState(() => _lastMessage = 'Connection($name): ${state.connectionState}');
      });
      _connectionSubs.add(sub);
    } catch (e) {
      if (mounted) setState(() => _lastMessage = 'Connect failed: $e');
    }
  }

  Future<void> _disconnectDevice(String id, String name) async {
    try {
      await _bleService.disconnect(id);
      setState(() => _lastMessage = 'Disconnected $name');
    } catch (e) {
      setState(() => _lastMessage = 'Disconnect failed: $e');
    }
  }

  Future<void> _removeSavedDevice(String id, String name) async {
    try {
      await _firestore.removePairedDevice(id);
      setState(() => _lastMessage = 'Removed saved device $name');
    } catch (e) {
      setState(() => _lastMessage = 'Failed to remove device: $e');
    }
  }

  @override
  void dispose() {
    _connectedIdsSub?.cancel();
    _pairedDevicesSub?.cancel();
    for (final s in _connectionSubs) {
      s.cancel();
    }
    super.dispose();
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
            child: ListView(
              children: [
                const Text('Connected devices', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (_connectedDeviceIds.isEmpty)
                  const ListTile(title: Text('No connected devices'))
                else
                  ..._connectedDeviceIds.map((id) {
                    final name = _bleService.deviceName(id) ?? '';
                    return ListTile(
                      title: Text(name.isEmpty ? 'Unknown device' : name),
                      trailing: ElevatedButton(
                        onPressed: () => _disconnectDevice(id, name),
                        child: const Text('Disconnect'),
                      ),
                    );
                  }),
                const Divider(),
                const SizedBox(height: 8),
                const Text('Saved devices', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (_pairedDevices.isEmpty) const ListTile(title: Text('No saved devices')),
                ..._pairedDevices.map((doc) {
                  final id = (doc['deviceId'] ?? '') as String;
                  final name = (doc['name'] ?? '') as String;
                  final connected = _connectedDeviceIds.contains(id);
                  return ListTile(
                    title: Text(name.isEmpty ? 'Unknown device' : name),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ElevatedButton(
                          onPressed: connected ? () => _disconnectDevice(id, name) : () => _connectSavedDevice(id, name),
                          child: Text(connected ? 'Disconnect' : 'Connect'),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _removeSavedDevice(id, name),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
