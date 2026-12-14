import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'core.dart';
import 'widgets.dart';

/// Ranges (x.y.z.0/24) heard by Passive discovery; LAN Scanner can add them with one tap.
final Set<String> heardSubnets = {};

class Seen {
  final String ip;
  int count = 0;
  DateTime last = DateTime.now();
  final Set<String> via = {};
  Seen(this.ip);
}

/// Listens to broadcast / multicast traffic (NetBIOS, SSDP, mDNS, LLMNR, DHCP).
/// Devices on the same switch show up here even when their IP range differs from yours.
class PassivePage extends StatefulWidget {
  const PassivePage({super.key});
  @override
  State<PassivePage> createState() => _PassivePageState();
}

class _PassivePageState extends State<PassivePage> {
  final seen = <String, Seen>{};
  final socks = <RawDatagramSocket>[];
  final failed = <int>[];
  String? mine;
  bool running = false;
  Timer? ui;

  static const names = {137: 'NetBIOS', 138: 'NetBIOS', 1900: 'SSDP', 5353: 'mDNS', 5355: 'LLMNR', 67: 'DHCP', 68: 'DHCP'};
  static const groups = {1900: '239.255.255.250', 5353: '224.0.0.251', 5355: '224.0.0.252'};

  String net(String ip) => ip.split('.').take(3).join('.');

  Future<void> start() async {
    mine = await localIp();
    failed.clear();
    for (final e in names.entries) {
      try {
        final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, e.key, reuseAddress: true);
        s.broadcastEnabled = true;
        final g = groups[e.key];
        if (g != null) {
          try {
            s.joinMulticast(InternetAddress(g));
          } catch (_) {}
        }
        s.listen((ev) {
          if (ev != RawSocketEvent.read) return;
          final d = s.receive();
          if (d == null) return;
          final ip = d.address.address;
          if (ip == mine) return;
          heardSubnets.add('${ip.split('.').take(3).join('.')}.0/24');
          final x = seen.putIfAbsent(ip, () => Seen(ip));
          x.count++;
          x.last = DateTime.now();
          x.via.add(e.value);
        });
        socks.add(s);
      } catch (_) {
        failed.add(e.key);
      }
    }
    ui = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    if (mounted) setState(() => running = true);
  }

  void stop() {
    ui?.cancel();
    for (final s in socks) {
      s.close();
    }
    socks.clear();
    if (mounted) setState(() => running = false);
  }

  @override
  void dispose() {
    ui?.cancel();
    for (final s in socks) {
      s.close();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = seen.values.toList()..sort((a, b) => (ipToInt(a.ip) ?? 0).compareTo(ipToInt(b.ip) ?? 0));
    return pad([
      Row(children: [
        FilledButton(onPressed: running ? stop : start, child: Text(running ? 'Stop listening' : 'Start listening')),
        const SizedBox(width: 12),
        Expanded(child: Text(running ? '${list.length} devices heard • your IP ${mine ?? '?'}' : 'Not listening')),
      ]),
      const SizedBox(height: 6),
      const Text(
          'Finds devices on the same switch even if they use a different IP range (e.g. 192.168.1.x and 10.0.0.x). '
          'Leave it running for 1-2 minutes: devices announce themselves via broadcast/multicast. '
          'Silent devices will not appear - use the LAN Scanner with an alias IP for those.',
          style: TextStyle(fontSize: 12, color: Colors.grey)),
      if (failed.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Could not open ports ${failed.join(', ')} (needs Administrator on Windows / root on Android).',
                style: const TextStyle(fontSize: 12, color: Colors.orangeAccent))),
      const SizedBox(height: 8),
      Expanded(
          child: ListView(children: [
        for (final x in list)
          ListTile(
            dense: true,
            leading: Icon(mine != null && net(x.ip) != net(mine!) ? Icons.call_split : Icons.devices),
            title: Row(children: [
              Text(x.ip),
              if (mine != null && net(x.ip) != net(mine!)) ...[
                const SizedBox(width: 8),
                const Chip(label: Text('OTHER SUBNET'), visualDensity: VisualDensity.compact),
              ],
            ]),
            subtitle: Text('${x.via.join(', ')} • ${x.count} packets • ${DateTime.now().difference(x.last).inSeconds}s ago'),
            trailing: IconButton(
                tooltip: 'Copy as scan target',
                icon: const Icon(Icons.copy, size: 18),
                onPressed: () => copy(context, '${net(x.ip)}.0/24', 'Copied ${net(x.ip)}.0/24 - paste it in LAN Scanner')),
          ),
      ])),
    ]);
  }
}
