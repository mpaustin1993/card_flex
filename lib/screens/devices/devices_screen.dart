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

        // Restore persisted connected card assignments into BleService
        for (final d in snap.docs) {
          final deviceId = d.id;
          final data = d.data() as Map<String, dynamic>;
          final connectedCard = data['connectedCardId'] as String?;
          if (connectedCard != null && connectedCard.isNotEmpty) {
            try {
              _bleService.setConnectedCard(deviceId, connectedCard);
            } catch (_) {}
          }
        }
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

  Future<void> _showDeviceModal(String id, String name) async {
    final current = _bleService.getConnectedCard(id);
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        String? selected = current;
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: StatefulBuilder(
              builder: (modalCtx, setModalState) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Text('Connected card: ${current ?? 'None'}'),
                    const SizedBox(height: 12),
                    StreamBuilder<QuerySnapshot>(
                      stream: _firestore.getUserCards(),
                      builder: (c, snap) {
                        if (snap.hasError) return const Text('Failed to load cards');
                        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                        final docs = snap.data!.docs;
                        final items = <DropdownMenuItem<String>>[
                          const DropdownMenuItem(value: '', child: Text('None')),
                        ];
                        items.addAll(docs.map((d) {
                          final data = d.data() as Map<String, dynamic>;
                          final cardId = (data['cardId'] ?? d.id) as String;
                          final title = (data['name'] ?? cardId) as String;
                          return DropdownMenuItem(value: cardId, child: Text(title));
                        }));
                        return DropdownButtonFormField<String>(
                          value: selected ?? '',
                          decoration: const InputDecoration(labelText: 'Select card', border: OutlineInputBorder()),
                          items: items,
                          onChanged: (v) => setModalState(() => selected = (v == '' ? null : v)),
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () => Navigator.of(ctx).pop(selected ?? ''),
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );

    if (result != null) {
      final cardId = result.isEmpty ? null : result;
      if (cardId == null) {
        // Clearing the connected card locally and persist
        try {
          _bleService.setConnectedCard(id, null);
          try {
            await _firestore.saveConnectedCardForDevice(id, null);
          } catch (_) {}
          if (mounted) setState(() => _lastMessage = 'Cleared connected card');
        } catch (e) {
          if (mounted) setState(() => _lastMessage = 'Failed to clear connected card: $e');
        }
        return;
      }

      try {
        // Verify the card exists in the user's collection before accepting it.
        final doc = await _firestore.getCard(cardId);
        if (!doc.exists) {
          if (mounted) setState(() => _lastMessage = 'Card not found in your collection');
          // Optionally inform the user with a dialog
          if (mounted) {
            await showDialog<void>(
              context: context,
              builder: (dctx) => AlertDialog(
                title: const Text('Card Not Found'),
                content: const Text('The specified card does not exist in your collection.'),
                actions: [
                  TextButton(onPressed: () => Navigator.of(dctx).pop(), child: const Text('OK')),
                ],
              ),
            );
          }
          return;
        }

        // Save locally, persist, and attempt to send to device
        _bleService.setConnectedCard(id, cardId);
        try {
          await _firestore.saveConnectedCardForDevice(id, cardId);
        } catch (_) {}
        try {
          await _bleService.sendCardId(id, cardId);
          if (mounted) setState(() => _lastMessage = 'Connected card updated and sent to device');
        } catch (e) {
          if (mounted) setState(() => _lastMessage = 'Card updated locally, failed to send: $e');
        }
      } catch (e) {
        if (mounted) setState(() => _lastMessage = 'Failed to verify/update card: $e');
      }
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
                    final card = _bleService.getConnectedCard(id);
                    return ListTile(
                      title: Text(name.isEmpty ? 'Unknown device' : name),
                      subtitle: Text(card == null || card.isEmpty ? 'No connected card' : 'Card: $card'),
                      onTap: () => _showDeviceModal(id, name),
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
                  final persistedCard = (doc['connectedCardId'] as String?);
                  final card = persistedCard ?? _bleService.getConnectedCard(id);
                  return ListTile(
                    title: Text(name.isEmpty ? 'Unknown device' : name),
                    subtitle: Text(card == null || card.isEmpty ? 'No connected card' : 'Card: $card'),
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
