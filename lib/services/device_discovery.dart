import 'dart:async';
import 'package:multicast_dns/multicast_dns.dart';

class DeviceInfo {
  final String name;
  final String host; // IP address or hostname
  final int port;
  final Map<String, String> txt;

  DeviceInfo({required this.name, required this.host, required this.port, required this.txt});
}

class DeviceDiscovery {
  final String serviceType;

  DeviceDiscovery({this.serviceType = '_cardflex._tcp'});

  /// Discover devices advertising the service for [timeout] duration.
  Future<List<DeviceInfo>> discover({Duration timeout = const Duration(seconds: 3)}) async {
    final MDnsClient client = MDnsClient();
    final List<DeviceInfo> results = [];
    try {
      await client.start();

      // Browse for PTR records
      await for (final PtrResourceRecord ptr in client.lookup<PtrResourceRecord>(ResourceRecordQuery.serverPointer('$serviceType.local'))) {
        final String name = ptr.domainName;

        // Resolve SRV
        await for (final SrvResourceRecord srv in client.lookup<SrvResourceRecord>(ResourceRecordQuery.service(ptr.domainName))) {
          final String target = srv.target;
          final int port = srv.port;

          // Resolve A/AAAA
          String? host;
          await for (final IPAddressResourceRecord ip in client.lookup<IPAddressResourceRecord>(ResourceRecordQuery.addressIPv4(target))) {
            host = ip.address.address;
            break;
          }
          if (host == null) {
            await for (final IPAddressResourceRecord ip in client.lookup<IPAddressResourceRecord>(ResourceRecordQuery.addressIPv6(target))) {
              host = ip.address.address;
              break;
            }
          }

          // TXT
          final Map<String, String> txt = {};
          await for (final TxtResourceRecord txtRec in client.lookup<TxtResourceRecord>(ResourceRecordQuery.text(ptr.domainName))) {
            for (final chunk in txtRec.text) {
              final split = chunk.split('=');
              if (split.length == 2) txt[split[0]] = split[1];
            }
          }

          if (host != null) {
            results.add(DeviceInfo(name: name, host: host, port: port, txt: txt));
          }
        }
      }

      // Wait briefly to accumulate (the lookups above are streaming, but give a small delay)
      await Future.delayed(timeout);
    } finally {
      client.stop();
    }

    return results;
  }
}
