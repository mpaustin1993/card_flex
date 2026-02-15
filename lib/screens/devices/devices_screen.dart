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
  StreamSubscription<bool>? _autoReconnectSub;
  final List<StreamSubscription> _connectionSubs = [];

  String? _lastMessage;
  bool _autoReconnectEnabled = true;
  bool _hasAttemptedAutoReconnect = false;

  @override
  void initState() {
    super.initState();

    _connectedIdsSub = _bleService.connectedDeviceIdsStream.listen((ids) {
      setState(() => _connectedDeviceIds = ids);
    });

    // Subscribe to auto-reconnect preference
    _autoReconnectSub = _firestore.getAutoReconnectStream().listen((enabled) {
      setState(() => _autoReconnectEnabled = enabled);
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

        // Attempt auto-reconnect once after initial load
        if (!_hasAttemptedAutoReconnect && _autoReconnectEnabled) {
          _hasAttemptedAutoReconnect = true;
          _autoReconnectToSavedDevices();
        }
      }, onError: (e) {
        setState(() => _lastMessage = 'Could not load saved devices: ${e.toString()}');
      });
    }
  }

  /// Automatically connect to saved devices
  Future<void> _autoReconnectToSavedDevices() async {
    if (!_autoReconnectEnabled) return;

    // Ensure BLE is ready
    final bleReady = await _bleService.ensureBleReady();
    if (!bleReady) {
      setState(() => _lastMessage = 'Auto-reconnect: Bluetooth not ready');
      return;
    }

    // Connect to each saved device that isn't already connected
    for (final device in _pairedDevices) {
      final id = (device['deviceId'] ?? '') as String;
      final name = (device['name'] ?? '') as String;
      
      if (id.isEmpty || _connectedDeviceIds.contains(id)) {
        continue; // Skip if already connected
      }

      // Small delay between connection attempts to avoid overwhelming BLE stack
      await Future.delayed(const Duration(milliseconds: 500));
      
      try {
        _bleService.registerDeviceName(id, name);
        final sub = _bleService.connect(id).listen((state) {
          if (!mounted) return;
          if (state.connectionState == DeviceConnectionState.connected) {
            setState(() => _lastMessage = 'Auto-connected to $name');
          }
        });
        _connectionSubs.add(sub);
      } catch (e) {
        // Silently fail for auto-reconnect - device may not be in range
      }
    }
  }

  /// Build a small widget displaying a card's name and set from its id.
  Widget _buildCardDisplay(String? cardId) {
    if (cardId == null || cardId.isEmpty) return const Text('Connected card: None');
    return FutureBuilder<DocumentSnapshot>(
      future: _firestore.getCard(cardId),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Text('Connected card: Loading...');
        if (!snap.hasData || !snap.data!.exists) return const Text('Connected card: (not found)');
        final data = snap.data!.data() as Map<String, dynamic>?;
        final title = (data?['name'] ?? cardId) as String;
        final setName = (data?['set'] ?? '') as String;
        return Text('Connected card: ${setName.isNotEmpty ? '$title — $setName' : title}');
      },
    );
  }

  /// Build a concise subtitle widget for lists showing card name and set.
  Widget _buildCardSubtitle(String? cardId) {
    if (cardId == null || cardId.isEmpty) return const Text('No connected card');
    return FutureBuilder<DocumentSnapshot>(
      future: _firestore.getCard(cardId),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Text('Loading card...');
        if (!snap.hasData || !snap.data!.exists) return const Text('Card not found');
        final data = snap.data!.data() as Map<String, dynamic>?;
        final title = (data?['name'] ?? cardId) as String;
        final setName = (data?['set'] ?? '') as String;
        return Text(setName.isNotEmpty ? '$title — $setName' : title);
      },
    );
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
                    // Show card name and set instead of raw cardId
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4.0),
                      child: _buildCardDisplay(current),
                    ),
                    const SizedBox(height: 12),
                    StreamBuilder<QuerySnapshot>(
                      stream: _firestore.getUserCards(),
                      builder: (c, snap) {
                        if (snap.hasError) return const Text('Failed to load cards');
                        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                        final docs = snap.data!.docs;
                        // Show a tappable field which opens a searchable picker modal
                        return InkWell(
                          onTap: () async {
                            final picked = await showModalBottomSheet<String>(
                              context: ctx,
                              isScrollControlled: true,
                              builder: (pickerCtx) {
                                String query = '';
                                return StatefulBuilder(builder: (pc, setPickerState) {
                                  final filtered = docs.where((d) {
                                    final data = d.data() as Map<String, dynamic>;
                                    final name = (data['name'] ?? '').toString().toLowerCase();
                                    final setName = (data['set'] ?? '').toString().toLowerCase();
                                    final cardId = (data['cardId'] ?? d.id).toString().toLowerCase();
                                    final q = query.toLowerCase();
                                    return q.isEmpty || name.contains(q) || setName.contains(q) || cardId.contains(q);
                                  }).toList();

                                  return Padding(
                                    padding: EdgeInsets.only(bottom: MediaQuery.of(pickerCtx).viewInsets.bottom),
                                    child: SizedBox(
                                      height: MediaQuery.of(pickerCtx).size.height * 0.7,
                                      child: Column(
                                        children: [
                                          Padding(
                                            padding: const EdgeInsets.all(12.0),
                                            child: TextField(
                                              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search cards or sets', border: OutlineInputBorder()),
                                              onChanged: (v) => setPickerState(() => query = v),
                                            ),
                                          ),
                                          Expanded(
                                            child: filtered.isEmpty
                                                ? const Center(child: Text('No matching cards'))
                                                : ListView.builder(
                                                    itemCount: filtered.length + 1,
                                                    itemBuilder: (c2, i2) {
                                                      if (i2 == 0) {
                                                        return ListTile(
                                                          title: const Text('None'),
                                                          onTap: () => Navigator.of(pickerCtx).pop(''),
                                                        );
                                                      }
                                                      final d = filtered[i2 - 1];
                                                      final data = d.data() as Map<String, dynamic>;
                                                      final cardId = (data['cardId'] ?? d.id) as String;
                                                      final title = (data['name'] ?? cardId) as String;
                                                      final setName = (data['set'] ?? '') as String;
                                                      return ListTile(
                                                        leading: (data['imageUrl'] as String?) != null
                                                            ? Image.network(data['imageUrl'] as String, width: 40, height: 40, fit: BoxFit.cover)
                                                            : null,
                                                        title: Text(title),
                                                        subtitle: setName.isNotEmpty ? Text(setName) : null,
                                                        onTap: () => Navigator.of(pickerCtx).pop(cardId),
                                                      );
                                                    },
                                                  ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                });
                              },
                            );
                            if (picked != null) setModalState(() => selected = (picked == '' ? null : picked));
                          },
                          child: InputDecorator(
                            decoration: const InputDecoration(labelText: 'Select card', border: OutlineInputBorder()),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Builder(builder: (ctx2) {
                                    String displayText;
                                    if (selected == null || selected == '') {
                                      displayText = 'None';
                                    } else {
                                      String? foundName;
                                      for (final d in docs) {
                                        final data = d.data() as Map<String, dynamic>;
                                        final cardId = (data['cardId'] ?? d.id) as String;
                                        if (cardId == selected) {
                                          foundName = (data['name'] ?? cardId) as String;
                                          break;
                                        }
                                      }
                                      displayText = foundName ?? selected!;
                                    }
                                    return Text(displayText, overflow: TextOverflow.ellipsis);
                                  }),
                                ),
                                const Icon(Icons.arrow_drop_down),
                              ],
                            ),
                          ),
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
    _autoReconnectSub?.cancel();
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
          // Auto-reconnect setting
          Card(
            child: SwitchListTile(
              title: const Text('Auto-reconnect to saved devices'),
              subtitle: const Text('Automatically connect to previously paired devices on startup'),
              value: _autoReconnectEnabled,
              onChanged: (value) async {
                try {
                  await _firestore.setAutoReconnectEnabled(value);
                  // State will update via stream subscription
                } catch (e) {
                  if (mounted) {
                    setState(() => _lastMessage = 'Failed to update setting: $e');
                  }
                }
              },
            ),
          ),
          const SizedBox(height: 16),
          if (_lastMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8.0),
              child: Text(
                _lastMessage!,
                style: TextStyle(
                  color: _lastMessage!.contains('failed') || _lastMessage!.contains('Failed')
                      ? Colors.red
                      : Colors.green,
                  fontSize: 12,
                ),
                textAlign: TextAlign.center,
              ),
            ),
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
                      subtitle: _buildCardSubtitle(card),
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
                    subtitle: _buildCardSubtitle(card),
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
