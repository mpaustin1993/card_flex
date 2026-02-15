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
  Timer? _messageTimer;
  bool _hasAttemptedAutoReconnect = false;

  void _setMessage(String message) {
    setState(() => _lastMessage = message);
    _messageTimer?.cancel();
    _messageTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _lastMessage = null);
      }
    });
  }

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

        // Attempt auto-reconnect once after initial load
        if (!_hasAttemptedAutoReconnect) {
          _hasAttemptedAutoReconnect = true;
          _autoReconnectToSavedDevices();
        }
      }, onError: (e) {
        _setMessage('Could not load saved devices: ${e.toString()}');
      });
    }
  }

  /// Automatically connect to saved devices
  Future<void> _autoReconnectToSavedDevices() async {
    // Ensure BLE is ready
    final bleReady = await _bleService.ensureBleReady();
    if (!bleReady) {
      _setMessage('Auto-reconnect: Bluetooth not ready');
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
            _setMessage('Auto-connected to $name');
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

  Future<void> _connectDevice(String id, String name) async {
    try {
      _bleService.registerDeviceName(id, name);
      final sub = _bleService.connect(id).listen((state) {
        if (!mounted) return;
        if (state.connectionState == DeviceConnectionState.connected) {
          _setMessage('Connected to $name');
        } else if (state.connectionState == DeviceConnectionState.disconnected) {
          _setMessage('Disconnected from $name');
        }
      });
      _connectionSubs.add(sub);
    } catch (e) {
      if (mounted) _setMessage('Connect failed: $e');
    }
  }

  Future<void> _disconnectDevice(String id, String name) async {
    try {
      await _bleService.disconnect(id);
      _setMessage('Disconnected $name');
    } catch (e) {
      _setMessage('Disconnect failed: $e');
    }
  }

  Future<void> _removeSavedDevice(String id, String name) async {
    try {
      await _bleService.disconnect(id);
      await _firestore.removePairedDevice(id);
      _setMessage('Removed device $name');
    } catch (e) {
      _setMessage('Failed to remove device: $e');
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
          if (mounted) _setMessage('Cleared connected card');
        } catch (e) {
          if (mounted) _setMessage('Failed to clear connected card: $e');
        }
        return;
      }

      try {
        // Verify the card exists in the user's collection before accepting it.
        final doc = await _firestore.getCard(cardId);
        if (!doc.exists) {
          if (mounted) _setMessage('Card not found in your collection');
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
          if (mounted) _setMessage('Card updated and sent to device');
        } catch (e) {
          if (mounted) _setMessage('Card updated locally, send failed');
        }
      } catch (e) {
        if (mounted) _setMessage('Failed to update card: $e');
      }
    }
  }

  

  @override
  void dispose() {
    _messageTimer?.cancel();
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
            child: _pairedDevices.isEmpty
                ? const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.bluetooth_searching, size: 64, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'No devices paired',
                          style: TextStyle(fontSize: 18, color: Colors.grey),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Tap the + button to add devices',
                          style: TextStyle(fontSize: 14, color: Colors.grey),
                        ),
                      ],
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 80), // Bottom padding for FAB
                    children: [
                      const Text('Connected devices', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      const SizedBox(height: 8),
                      ..._pairedDevices.map((doc) {
                        final id = (doc['deviceId'] ?? '') as String;
                        final name = (doc['name'] ?? '') as String;
                        final connected = _connectedDeviceIds.contains(id);
                        final persistedCard = (doc['connectedCardId'] as String?);
                        final card = persistedCard ?? _bleService.getConnectedCard(id);
                        return Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: Icon(
                              connected ? Icons.bluetooth_connected : Icons.bluetooth,
                              color: connected ? Colors.green : Colors.grey,
                            ),
                            title: Text(name.isEmpty ? 'Unknown device' : name),
                            subtitle: _buildCardSubtitle(card),
                            onTap: connected ? () => _showDeviceModal(id, name) : null,
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _removeSavedDevice(id, name),
                              tooltip: 'Remove device',
                            ),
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
