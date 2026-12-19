import 'dart:async';
import 'dart:convert';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';

class BleService {
  BleService._internal() {
    _connectedDevicesController = StreamController<List<String>>.broadcast(onListen: () {
      // emit the current connected device ids snapshot when a new listener subscribes
      _connectedDevicesController.add(_connectedDeviceIds.toList());
    });
  }

  static final BleService _instance = BleService._internal();

  factory BleService() => _instance;

  final FlutterReactiveBle _ble = FlutterReactiveBle();
  final Set<String> _connectedDeviceIds = {};
  final Map<String, String> _deviceNames = {};
  final Map<String, String?> _connectedCardByDevice = {};
  final Map<String, StreamSubscription<ConnectionStateUpdate>> _internalSubscriptions = {};
  late final StreamController<List<String>> _connectedDevicesController;



  // Shared service UUID for Flex Box devices
  final Uuid _serviceUuid = Uuid.parse('4fafc201-1fb5-459e-8fcc-c5c9c331914b');

  Uuid get serviceUuid => _serviceUuid;

  Stream<BleStatus> get statusStream => _ble.statusStream;

  /// Wait until BLE radio is powered on. Returns true when ready.
  Future<bool> ensureBleReady({Duration timeout = const Duration(seconds: 5)}) async {
    try {
      final status = await _ble.statusStream.firstWhere((s) => s == BleStatus.ready).timeout(timeout);
      return status == BleStatus.ready;
    } catch (_) {
      return false;
    }
  }

  Stream<DiscoveredDevice> scanForDevices({List<Uuid> withServices = const []}) {
    return _ble.scanForDevices(withServices: withServices, scanMode: ScanMode.lowLatency);
  }

  /// Convenience: scan only for devices advertising the shared service
  Stream<DiscoveredDevice> scanForServiceDevices() => scanForDevices(withServices: [_serviceUuid]);

  /// Convenience: scan for all BLE devices (no service filter)
  Stream<DiscoveredDevice> scanForAllDevices() => scanForDevices(withServices: []);

  // Name prefix used by Flex Box firmware advertisements
  static const String _flexBoxNamePrefix = 'FLEX BOX';

  /// Scan only for Flex Box devices. This filters discovered devices by:
  /// - device name starting with the `FLEX BOX` prefix (case-insensitive), OR
  /// - advertising the shared service UUID used by Flex Box devices.
  ///
  /// The scan itself may be service-filtered for efficiency; by default it
  /// scans all devices then filters by name or advertised services.
  Stream<DiscoveredDevice> scanForFlexBoxDevices({bool useServiceFilter = false}) {
    final base = useServiceFilter ? scanForServiceDevices() : scanForAllDevices();
    return base.where((d) {
      final name = (d.name ?? '').toUpperCase();
      final bool nameMatch = name.contains(_flexBoxNamePrefix);
      // `serviceUuids` may be a list of strings; compare against the UUID string.
      final advertised = (d.serviceUuids ?? []).map((e) => e.toString()).toList();
      final bool serviceMatch = advertised.contains(_serviceUuid.toString());
      return nameMatch || serviceMatch;
    });
  }

  Stream<ConnectionStateUpdate> connect(String deviceId) {
    final stream = _ble.connectToDevice(id: deviceId, connectionTimeout: const Duration(seconds: 10)).asBroadcastStream();

    // keep an internal subscription to update connected device state
    _internalSubscriptions[deviceId]?.cancel();
    final sub = stream.listen((update) {
      if (update.connectionState == DeviceConnectionState.connected) {
        _connectedDeviceIds.add(deviceId);
        _connectedDevicesController.add(_connectedDeviceIds.toList());
      } else if (update.connectionState == DeviceConnectionState.disconnected) {
        _connectedDeviceIds.remove(deviceId);
        _connectedDevicesController.add(_connectedDeviceIds.toList());
      }
    });
    _internalSubscriptions[deviceId] = sub;

    return stream;
  }

  /// Register an optional human-friendly name for a device ID so UI can display it.
  void registerDeviceName(String deviceId, String name) {
    if (name.isNotEmpty) _deviceNames[deviceId] = name;
  }

  /// Get a registered device name for [deviceId].
  String? deviceName(String deviceId) => _deviceNames[deviceId];

  /// Get the currently assigned "connected card" for [deviceId], if any.
  String? getConnectedCard(String deviceId) => _connectedCardByDevice[deviceId];

  /// Set or clear the currently assigned "connected card" for [deviceId].
  void setConnectedCard(String deviceId, String? cardId) {
    if (cardId == null || cardId.isEmpty) {
      _connectedCardByDevice.remove(deviceId);
    } else {
      _connectedCardByDevice[deviceId] = cardId;
    }
  }

  /// Stream of currently connected device IDs.
  Stream<List<String>> get connectedDeviceIdsStream => _connectedDevicesController.stream;

  /// Disconnects internal subscription for [deviceId], causing the connection stream to be cancelled.
  Future<void> disconnect(String deviceId) async {
    await _internalSubscriptions[deviceId]?.cancel();
    _internalSubscriptions.remove(deviceId);
    _connectedDeviceIds.remove(deviceId);
    _connectedDevicesController.add(_connectedDeviceIds.toList());
  }

  /// Discover GATT services and characteristics on the device.
  Future<List<DiscoveredService>> discoverServices(String deviceId) async {
    return await _ble.discoverServices(deviceId);
  }

  /// Find the first writable characteristic for the given device.
  /// If [serviceUuid] is provided, limit search to that service.
  Future<QualifiedCharacteristic?> findFirstWritableCharacteristic(String deviceId, {Uuid? serviceUuid}) async {
    final services = await discoverServices(deviceId);
    for (final s in services) {
      if (serviceUuid != null && s.serviceId != serviceUuid) continue;
      for (final c in s.characteristics) {
        if (c.isWritableWithResponse || c.isWritableWithoutResponse) {
          return QualifiedCharacteristic(
            serviceId: s.serviceId,
            characteristicId: c.characteristicId,
            deviceId: deviceId,
          );
        }
      }
    }
    return null;
  }

  Future<void> writeCharacteristic({
    required String deviceId,
    required Uuid serviceUuid,
    required Uuid characteristicUuid,
    required List<int> value,
  }) async {
    final characteristic = QualifiedCharacteristic(
      serviceId: serviceUuid,
      characteristicId: characteristicUuid,
      deviceId: deviceId,
    );
    await _ble.writeCharacteristicWithResponse(characteristic, value: value);
  }

  /// Sends card data as a `|`-delimited string: `cardId|company|grade`.
  /// For ungraded cards, `company` is `"raw"` and `grade` is an empty string.
  /// Throws when no writable characteristic is found or the write fails.
  Future<void> sendCardId(String deviceId, String cardId, String company, String grade) async {
    final qc = await findFirstWritableCharacteristic(deviceId, serviceUuid: _serviceUuid);
    if (qc == null) throw Exception('No writable characteristic found for device $deviceId');
    final payload = '$cardId|$company|$grade';
    final bytes = utf8.encode(payload);
    await _ble.writeCharacteristicWithResponse(qc, value: bytes);
  }

  void dispose() {
    for (final s in _internalSubscriptions.values) {
      s.cancel();
    }
    _internalSubscriptions.clear();
    _connectedDevicesController.close();
  }
}
