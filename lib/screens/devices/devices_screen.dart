import 'package:flutter/material.dart';
import 'package:card_flex/services/device_discovery.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({Key? key}) : super(key: key);

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  final DeviceDiscovery _discovery = DeviceDiscovery();
  List<DeviceInfo> _devices = [];
  bool _loading = false;
  String? _lastMessage;

  Future<void> _scan() async {
    setState(() {
      _loading = true;
      _lastMessage = null;
    });
    try {
      final found = await _discovery.discover(timeout: const Duration(seconds: 2));
      setState(() => _devices = found);
    } catch (e) {
      setState(() => _lastMessage = 'Discovery failed: $e');
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _sendToDevice(DeviceInfo device) async {
    final uri = Uri.parse('http://${device.host}:${device.port}/api/receive');
    final payload = {'timestamp': DateTime.now().toIso8601String(), 'message': 'Hello from Card Flex'};
    try {
      final resp = await http.post(uri, body: jsonEncode(payload), headers: {'Content-Type': 'application/json'}).timeout(const Duration(seconds: 5));
      setState(() => _lastMessage = 'Sent to ${device.name}: ${resp.statusCode}');
    } catch (e) {
      setState(() => _lastMessage = 'Failed to send to ${device.name}: $e');
    }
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
            ],
          ),
          const SizedBox(height: 12),
          if (_lastMessage != null) Text(_lastMessage!),
          const SizedBox(height: 12),
          Expanded(
            child: _devices.isEmpty
                ? const Center(child: Text('No devices found'))
                : ListView.separated(
                    itemCount: _devices.length,
                    separatorBuilder: (_, __) => const Divider(),
                    itemBuilder: (context, index) {
                      final d = _devices[index];
                      return ListTile(
                        title: Text(d.name),
                        subtitle: Text('${d.host}:${d.port}'),
                        trailing: ElevatedButton(
                          onPressed: () => _sendToDevice(d),
                          child: const Text('Send'),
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
