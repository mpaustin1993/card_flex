import 'package:flutter/material.dart';
import 'dart:async';
import 'package:card_flex/services/ble_service.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:card_flex/services/firestore_service.dart';
import 'package:card_flex/services/cardmarket_client.dart';
import 'package:card_flex/services/cardmarket_price_extractor.dart';
import 'package:card_flex/services/price_cache.dart';
import 'package:card_flex/services/logger.dart' as app_logger;

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({Key? key, this.cardmarketClient}) : super(key: key);

  final CardmarketClient? cardmarketClient;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  final BleService _bleService = BleService();
  final FirestoreService _firestore = FirestoreService();
  CardmarketClient? get _cardmarketClient => widget.cardmarketClient;

  List<String> _connectedDeviceIds = [];
  List<Map<String, dynamic>> _pairedDevices = [];
  StreamSubscription<List<String>>? _connectedIdsSub;
  StreamSubscription<QuerySnapshot>? _pairedDevicesSub;
  final List<StreamSubscription> _connectionSubs = [];

  String? _lastMessage;
  Timer? _messageTimer;
  bool _hasAttemptedAutoReconnect = false;
  final Set<String> _promptedDevices = {}; // Track devices we've already prompted for card assignment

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
      // Capture the persisted card assignment from Firestore data as the source of truth.
      // Using the in-memory BleService cache alone can race: the async BLE callback may
      // fire before setConnectedCard has been called for this session.
      final persistedCard = (device['connectedCardId'] as String?) ?? '';
      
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
            // Prefer the Firestore-backed card; fall back to BleService memory.
            final card = persistedCard.isNotEmpty ? persistedCard : (_bleService.getConnectedCard(id) ?? '');
            if (!_promptedDevices.contains(id) && card.isEmpty) {
              _promptedDevices.add(id);
              Future.delayed(const Duration(milliseconds: 500), () {
                if (mounted) _promptToAssignCard(id, name);
              });
            }
          }
        });
        _connectionSubs.add(sub);
      } catch (e) {
        // Silently fail for auto-reconnect - device may not be in range
      }
    }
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
        final company = data?['gradingCompany'] as String?;
        final grade = data?['grade'] as String?;
        final gradingLabel = (company != null && grade != null) ? '${company.toUpperCase()} $grade' : 'Raw';
        return Text(setName.isNotEmpty ? '$title · $setName · $gradingLabel' : '$title · $gradingLabel');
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

  Future<void> _resendCardToDevice(String deviceId, String cardDocId) async {
    try {
      final doc = await _firestore.getCard(cardDocId);
      if (!doc.exists) {
        _setMessage('Card not found in your collection');
        return;
      }
      final data = doc.data() as Map<String, dynamic>;
      final baseCardId = (data['cardId'] as String?) ?? cardDocId;
      final company = (data['gradingCompany'] as String?) ?? 'raw';
      final grade = (data['grade'] as String?) ?? '';
      await _bleService.sendCardId(deviceId, baseCardId, company, grade);
      _setMessage('Card info sent to device');
    } catch (e) {
      _setMessage('Failed to send card info: $e');
    }
  }

  Future<void> _removeSavedDevice(String id, String name) async {
    try {
      await _bleService.disconnect(id);
      await _firestore.removePairedDevice(id);
      _promptedDevices.remove(id);
      _setMessage('Removed device $name');
    } catch (e) {
      _setMessage('Failed to remove device: $e');
    }
  }

  /// Prompt user to assign a card to a newly connected device
  Future<void> _promptToAssignCard(String id, String name) async {
    final shouldAssign = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Assign a Card?'),
        content: Text('Would you like to assign a card to "$name"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Later'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Assign Card'),
          ),
        ],
      ),
    );

    if (shouldAssign == true && mounted) {
      _showDeviceModal(id, name);
    }
  }

  Future<void> _showDeviceModal(String id, String name) async {
    final current = _bleService.getConnectedCard(id);
    
    // Show card picker directly
    final result = await _showCardPicker(id, name, current);
    
    // Handle the result
    if (result != null && result.isNotEmpty) {
      final cardId = result;
      try {
        // Verify the card exists
        final doc = await _firestore.getCard(cardId);
        if (!doc.exists) {
          if (mounted) _setMessage('Card not found in your collection');
          return;
        }

        // Save and send to device
        _bleService.setConnectedCard(id, cardId);
        try {
          await _firestore.saveConnectedCardForDevice(id, cardId);
        } catch (_) {}
        try {
          final docData = doc.data() as Map<String, dynamic>;
          final baseCardId = (docData['cardId'] as String?) ?? cardId;
          final company = (docData['gradingCompany'] as String?) ?? 'raw';
          final grade = (docData['grade'] as String?) ?? '';
          await _bleService.sendCardId(id, baseCardId, company, grade);
        } catch (e) {
          if (mounted) _setMessage('Card updated locally, send failed');
        }
      } catch (e) {
        if (mounted) _setMessage('Failed to update card: $e');
      }
    }
  }

  Future<String?> _showCardPicker(String deviceId, String deviceName, String? currentCardId) async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        String? selected = currentCardId;
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            return StreamBuilder<QuerySnapshot>(
              stream: _firestore.getUserCards(),
              builder: (c, snap) {
                if (snap.hasError) return Center(child: Text('Failed to load cards: ${snap.error}'));
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                
                final docs = snap.data!.docs;
                // Sort by most recently added (lastAdded or addedAt)
                final sortedDocs = docs.toList()..sort((a, b) {
                  final aData = a.data() as Map<String, dynamic>;
                  final bData = b.data() as Map<String, dynamic>;
                  final aTime = (aData['lastAdded'] ?? aData['addedAt']) as Timestamp?;
                  final bTime = (bData['lastAdded'] ?? bData['addedAt']) as Timestamp?;
                  if (aTime == null && bTime == null) return 0;
                  if (aTime == null) return 1;
                  if (bTime == null) return -1;
                  return bTime.compareTo(aTime);
                });

                return Column(
                  mainAxisSize: MainAxisSize.max,
                  children: [
                    // Drag handle
                    Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.grey[400],
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    // Header row
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                      child: Row(
                        children: [
                          const Text(
                            'Select a Card',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          const Spacer(),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: sortedDocs.isEmpty
                      ? const Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.style_outlined, size: 64, color: Colors.grey),
                              SizedBox(height: 16),
                              Text(
                                'No cards in collection',
                                style: TextStyle(fontSize: 18, color: Colors.grey),
                              ),
                              SizedBox(height: 8),
                              Text(
                                'Scan some cards first',
                                style: TextStyle(fontSize: 14, color: Colors.grey),
                              ),
                            ],
                          ),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.all(16),
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            childAspectRatio: 0.60,
                            crossAxisSpacing: 16,
                            mainAxisSpacing: 16,
                          ),
                          itemCount: sortedDocs.length,
                          itemBuilder: (context, index) {
                            final d = sortedDocs[index];
                            final data = d.data() as Map<String, dynamic>;
                            final cardId = d.id;
                            final baseCardId = (data['cardId'] as String?) ?? cardId;
                            final gradingCompany = data['gradingCompany'] as String?;
                            final grade = data['grade'] as String?;
                            final isGraded = gradingCompany != null && grade != null;
                            final isSelected = selected == cardId;

                            return GestureDetector(
                              onTap: () {
                                setModalState(() => selected = cardId);
                                Navigator.of(ctx).pop(cardId);
                              },
                              child: Card(
                                elevation: isSelected ? 8 : 4,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: isSelected
                                      ? BorderSide(color: Theme.of(context).colorScheme.primary, width: 3)
                                      : BorderSide.none,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: Stack(
                                        children: [
                                          ClipRRect(
                                            borderRadius: const BorderRadius.vertical(
                                              top: Radius.circular(12),
                                            ),
                                            child: data['imageUrl'] != null
                                                ? Image.network(
                                                    data['imageUrl'],
                                                    fit: BoxFit.cover,
                                                    width: double.infinity,
                                                    loadingBuilder: (context, child, loadingProgress) {
                                                      if (loadingProgress == null) return child;
                                                      return const Center(
                                                        child: CircularProgressIndicator(),
                                                      );
                                                    },
                                                    errorBuilder: (context, error, stackTrace) {
                                                      return Container(
                                                        color: Colors.grey[300],
                                                        child: const Icon(Icons.error),
                                                      );
                                                    },
                                                  )
                                                : Container(
                                                    color: Colors.grey[300],
                                                    child: const Icon(Icons.image_not_supported),
                                                  ),
                                          ),
                                          if (isSelected)
                                            Positioned(
                                              top: 8,
                                              left: 8,
                                              child: Container(
                                                padding: const EdgeInsets.all(4),
                                                decoration: BoxDecoration(
                                                  color: Theme.of(context).colorScheme.primary,
                                                  shape: BoxShape.circle,
                                                ),
                                                child: const Icon(
                                                  Icons.check,
                                                  color: Colors.white,
                                                  size: 20,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(8.0, 0.0, 8.0, 6.0),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            data['name'] ?? 'Unknown',
                                            textHeightBehavior: const TextHeightBehavior(
                                              applyHeightToFirstAscent: false,
                                            ),
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          Text(
                                            _getSetName(data['set']),
                                            style: TextStyle(
                                              fontWeight: FontWeight.normal,
                                              fontSize: 10,
                                              color: Colors.grey[600],
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          FutureBuilder<String>(
                                            future: PriceCache.instance.getPrice(baseCardId, _cardmarketClient),
                                            builder: (context, snapshot) {
                                              final gradeLabel = _getGradeLabel(gradingCompany, grade);
                                              String priceStr = '';
                                              if (snapshot.connectionState == ConnectionState.done &&
                                                  snapshot.hasData) {
                                                final rawPrice = snapshot.data!;
                                                if (rawPrice != 'Unavailable' && rawPrice != 'N/A') {
                                                  if (isGraded) {
                                                    final gradedPrices = PriceCache.instance.getGradedPrices(baseCardId);
                                                    final gradedEntry = gradedPrices[gradingCompany]?[grade];
                                                    priceStr = gradedEntry != null
                                                        ? CardmarketPriceExtractor.formatGradePrice(gradedEntry)
                                                        : rawPrice;
                                                  } else {
                                                    priceStr = rawPrice;
                                                  }
                                                }
                                              }
                                              return Padding(
                                                padding: const EdgeInsets.only(top: 2),
                                                child: Row(
                                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                  children: [
                                                    Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                                      decoration: BoxDecoration(
                                                        color: isGraded
                                                            ? Theme.of(context).colorScheme.primaryContainer
                                                            : Colors.grey.shade200,
                                                        borderRadius: BorderRadius.circular(4),
                                                      ),
                                                      child: Text(
                                                        gradeLabel,
                                                        style: TextStyle(
                                                          fontSize: 9,
                                                          fontWeight: FontWeight.w600,
                                                          color: isGraded
                                                              ? Theme.of(context).colorScheme.onPrimaryContainer
                                                              : Colors.grey[600],
                                                        ),
                                                      ),
                                                    ),
                                                    if (priceStr.isNotEmpty)
                                                      Text(
                                                        priceStr,
                                                        style: TextStyle(
                                                          fontSize: 10,
                                                          fontWeight: FontWeight.w600,
                                                          color: Theme.of(context).colorScheme.primary,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              );
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                    ),  // Expanded
                  ],
                );  // Column
              },
            );
          },
        );
      },
    );

    return result;
  }

  String _getSetName(dynamic setField) {
    if (setField == null) return 'Unknown';
    if (setField is String) return setField;
    if (setField is Map) return setField['name']?.toString() ?? 'Unknown';
    return 'Unknown';
  }

  String _getGradeLabel(dynamic gradingCompany, dynamic grade) {
    if (gradingCompany == null || grade == null) return 'Raw';
    return '${gradingCompany.toString().toUpperCase()} $grade';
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
                      const Text('Connected Devices', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      const SizedBox(height: 8),
                      ..._pairedDevices.map((doc) {
                        final id = (doc['deviceId'] ?? '') as String;
                        final name = (doc['name'] ?? '') as String;
                        final connected = _connectedDeviceIds.contains(id);
                        final persistedCard = (doc['connectedCardId'] as String?);
                        final card = persistedCard ?? _bleService.getConnectedCard(id);
                        final hasCard = card != null && card.isNotEmpty;
                        return Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: Icon(
                              connected ? Icons.bluetooth_connected : Icons.bluetooth,
                              color: connected ? Colors.green : Colors.grey,
                            ),
                            title: Row(
                              children: [
                                Expanded(child: Text(name.isEmpty ? 'Unknown device' : name)),
                                if (connected && !hasCard)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.orange,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Text(
                                      'No Card',
                                      style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                              ],
                            ),
                            subtitle: hasCard ? _buildCardSubtitle(card) : const Text('Tap to assign a card'),
                            onTap: connected ? () => _showDeviceModal(id, name) : null,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (connected && !hasCard)
                                  ElevatedButton.icon(
                                    onPressed: () => _showDeviceModal(id, name),
                                    icon: const Icon(Icons.add, size: 16),
                                    label: const Text('Assign'),
                                    style: ElevatedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      minimumSize: const Size(0, 32),
                                    ),
                                  ),
                                if (connected && !hasCard) const SizedBox(width: 8),
                                if (connected && hasCard)
                                  IconButton(
                                    icon: const Icon(Icons.refresh),
                                    onPressed: () => _resendCardToDevice(id, card!),
                                    tooltip: 'Refresh card on device',
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () => _removeSavedDevice(id, name),
                                  tooltip: 'Remove device',
                                ),
                              ],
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
