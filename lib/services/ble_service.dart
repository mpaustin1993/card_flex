import 'dart:async';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';

class BleService {
  BleService._internal();

  static final BleService _instance = BleService._internal();

  factory BleService() => _instance;

  final FlutterReactiveBle _ble = FlutterReactiveBle();

  // Shared service UUID for CardFlex devices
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

  // Name prefix used by Card Flex firmware advertisements
  static const String _cardFlexNamePrefix = 'CARD FLEX';

  /// Scan only for Card Flex devices. This filters discovered devices by:
  /// - device name starting with the `CARD FLEX` prefix (case-insensitive), OR
  /// - advertising the shared service UUID used by Card Flex devices.
  ///
  /// The scan itself may be service-filtered for efficiency; by default it
  /// scans all devices then filters by name or advertised services.
  Stream<DiscoveredDevice> scanForCardFlexDevices({bool useServiceFilter = false}) {
    final base = useServiceFilter ? scanForServiceDevices() : scanForAllDevices();
    return base.where((d) {
      final name = (d.name ?? '').toUpperCase();
      final bool nameMatch = name.contains(_cardFlexNamePrefix);
      // `serviceUuids` may be a list of strings; compare against the UUID string.
      final advertised = (d.serviceUuids ?? []).map((e) => e.toString()).toList();
      final bool serviceMatch = advertised.contains(_serviceUuid.toString());
      return nameMatch || serviceMatch;
    });
  }

  Stream<ConnectionStateUpdate> connect(String deviceId) {
    return _ble.connectToDevice(id: deviceId, connectionTimeout: const Duration(seconds: 10));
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

  void dispose() {
    // Nothing to dispose on the FlutterReactiveBle instance itself here
  }
}
