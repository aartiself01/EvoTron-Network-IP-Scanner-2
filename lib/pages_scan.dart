import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'core.dart';
import 'pages_passive.dart';
import 'widgets.dart';

// ======================= LAN SCANNER =======================
class Host {
  final String ip;
  String name = '', mac = '', vendor = '', type = '';
  final List<int> ports = [];
  double? ms;
  bool isNew = false;
  Host(this.ip);
  int get n => ipToInt(ip) ?? 0;
}

final Set<String> knownIps = {}; // previous scan, to flag NEW devices

IconData iconFor(String t) {
  if (t.contains('iPhone') || t.contains('Android')) return Icons.smartphone;
  if (t.contains('Printer')) return Icons.print;
  if (t.contains('Camera')) return Icons.videocam;
  if (t.contains('TV')) return Icons.tv;
  if (t.contains('Windows')) return Icons.computer;
  if (t.contains('Router')) return Icons.router;
  if (t.contains('Linux')) return Icons.dns;
  if (t.contains('IoT')) return Icons.memory;
  if (t.contains('Web')) return Icons.language;
  return Icons.devices;
}

class LanScan extends StatefulWidget {
  const LanScan({super.key});
  @override
  State<LanScan> createState() => _LanScanState();
}

class _LanScanState extends State<LanScan> {
  final target = TextEditingController();
  final filter = TextEditingController();
  final hosts = <Host>[];
  bool running = false, icmp = false;
  double timeout = 400, threads = 20;
  int done = 0, total = 1;
  String status = '';

  @override
  void initState() {
    super.initState();
    autoRanges();
  }

  Future<void> autoRanges() async {
    final l = await localSubnets();
    if (mounted) setState(() => target.text = l.isEmpty ? '192.168.1.0/24' : l.join(', '));
  }

  void addHeard() {
    final cur = target.text.split(RegExp(r'[,;\s]+')).where((x) => x.isNotEmpty).toList();
    var added = 0;
    for (final s in heardSubnets) {
      if (!cur.contains(s)) {
        cur.add(s);
        added++;
      }
    }
    setState(() => target.text = cur.join(', '));
    snack(context, added == 0 ? 'No new ranges heard yet. Run Passive discovery first.' : 'Added $added range(s)');
  }

  @override
  void dispose() {
    running = false;
    super.dispose();
  }

  Future<void> scan() async {
    final ips = expandTargets(target.text);
    if (ips == null) {
      snack(context, 'Invalid target. Use CIDR (min /20), 10.0.0.5-60 or single IPs, separated by commas (max 8192 hosts)');
      return;
    }
    final hadKnown = knownIps.isNotEmpty;
    setState(() {
      hosts.clear();
      running = true;
      done = 0;
      total = ips.length;
      status = 'Scanning…';
    });
    final sw = Stopwatch()..start();
    var idx = 0;
    final tmo = timeout.toInt();
    Future<void> worker() async {
      while (running && idx < ips.length) {
        final ip = ips[idx++];
        final r = await Future.wait(lanPorts.map((p) => probe(ip, p, ms: tmo)));
        final h = Host(ip);
        var up = false;
        double? best;
        for (var i = 0; i < lanPorts.length; i++) {
          if (r[i].state >= 0) {
            up = true;
            best = best == null ? r[i].ms.toDouble() : min(best, r[i].ms.toDouble());
          }
          if (r[i].state == 1) h.ports.add(lanPorts[i]);
        }
        h.ms = best;
        if (!up && icmp) {
          final p = await pingOnce(ip, timeoutMs: 800);
          if (p != null) {
            up = true;
            h.ms = p;
          }
        }
        if (up) {
          final fd = reverseName(ip), fn = netbiosQuery(ip), fm = mdnsName(ip);
          var name = await fd;
          final nb = await fn;
          final mn = await fm;
          if (name.isEmpty && nb != null && nb.name.isNotEmpty) name = nb.name;
          if (name.isEmpty) name = mn;
          h.name = name;
          if (nb != null && nb.mac.isNotEmpty) h.mac = nb.mac;
          if (mounted) setState(() => hosts.add(h));
        }
        if (mounted) setState(() => done++);
      }
    }

    await Future.wait(List.generate(threads.toInt(), (_) => worker()));
    final completed = running;
    final arp = await readArp();
    for (final h in hosts) {
      final m = arp[h.ip];
      if (m != null) h.mac = m;
      if (h.mac.isNotEmpty) h.vendor = vendorOf(h.mac);
      h.type = guessType(h.ports, h.vendor);
      if (hadKnown && !knownIps.contains(h.ip)) h.isNew = true;
    }
    if (completed) {
      knownIps
        ..clear()
        ..addAll(hosts.map((h) => h.ip));
    }
    if (mounted) {
      setState(() {
        running = false;
        status = '${completed ? 'Done' : 'Stopped'} in ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';
        if (Platform.isAndroid && hosts.isNotEmpty && hosts.every((h) => h.mac.isEmpty)) status += ' • MAC hidden by Android OS';
      });
    }
  }

  String csv() {
    String q(String x) => '"${x.replaceAll('"', '""')}"';
    final rows = hosts.map((h) => [
          h.ip, h.name, h.mac, h.vendor, h.type, h.ports.join(' '), h.ms?.toStringAsFixed(1) ?? ''
        ].map(q).join(','));
    return 'IP,Hostname,MAC,Vendor,Type,OpenPorts,LatencyMs\n${rows.join('\n')}';
  }

  Future<void> export() async {
    final data = csv();
    var msg = 'CSV copied to clipboard';
    if (Platform.isWindows) {
      try {
        final dir = '${Platform.environment['USERPROFILE']}\\Documents';
        final f = File('$dir\\lan_scan_${DateTime.now().millisecondsSinceEpoch}.csv');
        await f.writeAsString(data);
        msg += '\nSaved: ${f.path}';
      } catch (_) {}
    }
    if (mounted) copy(context, data, msg);
  }

  @override
  Widget build(BuildContext context) {
    final q = filter.text.toLowerCase();
    final list = hosts
        .where((h) => q.isEmpty || '${h.ip} ${h.name} ${h.mac} ${h.vendor} ${h.type}'.toLowerCase().contains(q))
        .toList()
      ..sort((a, b) => a.n.compareTo(b.n));
    return pad([
      Row(children: [
        Expanded(child: TextField(controller: target, decoration: dec('Target(s) - separate multiple ranges with commas', hint: '192.168.1.0/24, 10.0.0.0/24'))),
        const SizedBox(width: 8),
        FilledButton(
            onPressed: running ? () => setState(() => running = false) : scan,
            child: Text(running ? 'Stop' : 'Scan')),
      ]),
      Wrap(spacing: 8, children: [
        TextButton.icon(onPressed: autoRanges, icon: const Icon(Icons.auto_fix_high, size: 16), label: const Text('Auto-detect my ranges')),
        TextButton.icon(onPressed: addHeard, icon: const Icon(Icons.hearing, size: 16), label: const Text('Add ranges heard (Passive)')),
      ]),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Options', style: TextStyle(fontSize: 14)),
        children: [
          Row(children: [
            const SizedBox(width: 90, child: Text('Timeout')),
            Expanded(
                child: Slider(
                    value: timeout, min: 150, max: 1500, divisions: 27,
                    label: '${timeout.toInt()} ms', onChanged: (v) => setState(() => timeout = v))),
            Text('${timeout.toInt()} ms'),
          ]),
          Row(children: [
            const SizedBox(width: 90, child: Text('Threads')),
            Expanded(
                child: Slider(
                    value: threads, min: 5, max: 40, divisions: 35,
                    label: '${threads.toInt()}', onChanged: (v) => setState(() => threads = v))),
            Text('${threads.toInt()}'),
          ]),
          SwitchListTile(
              dense: true, contentPadding: EdgeInsets.zero,
              title: const Text('Also use ICMP ping (slower, finds more devices)'),
              value: icmp, onChanged: (v) => setState(() => icmp = v)),
        ],
      ),
      LinearProgressIndicator(value: done / total),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(child: Text('${hosts.length} devices • $status')),
        IconButton(
            tooltip: 'Export CSV', icon: const Icon(Icons.download),
            onPressed: hosts.isEmpty ? null : export),
      ]),
      TextField(
          controller: filter, onChanged: (_) => setState(() {}),
          decoration: dec('Filter (ip, name, vendor, type…)').copyWith(prefixIcon: const Icon(Icons.search))),
      const SizedBox(height: 4),
      Expanded(
          child: ListView.builder(
        itemCount: list.length,
        itemBuilder: (_, i) {
          final h = list[i];
          final sub = [
            if (h.name.isNotEmpty) h.name,
            if (h.mac.isNotEmpty) '${h.mac}${h.vendor.isNotEmpty ? '  •  ${h.vendor}' : ''}',
            if (h.type.isNotEmpty) h.type,
            if (h.ports.isNotEmpty) h.ports.map((p) => '$p/${services[p] ?? '?'}').join(', '),
          ].join('\n');
          return ListTile(
            leading: Icon(iconFor(h.type)),
            title: Row(children: [
              Text(h.ip),
              if (h.isNew) ...[const SizedBox(width: 8), const Chip(label: Text('NEW'), visualDensity: VisualDensity.compact)]
            ]),
            subtitle: sub.isEmpty ? null : Text(sub),
            isThreeLine: sub.split('\n').length > 1,
            trailing: Text(h.ms == null ? '' : '${h.ms!.toStringAsFixed(0)} ms'),
            onTap: () => showModalBottomSheet(
                context: context, isScrollControlled: true, builder: (_) => HostSheet(h)),
          );
        },
      )),
    ]);
  }
}

class HostSheet extends StatefulWidget {
  final Host h;
  const HostSheet(this.h, {super.key});
  @override
  State<HostSheet> createState() => _HostSheetState();
}

class _HostSheetState extends State<HostSheet> {
  final banners = <int, String>{};
  bool busy = false;
  String vendor = '';

  Future<void> grab() async {
    setState(() => busy = true);
    for (final p in widget.h.ports) {
      banners[p] = await grabBanner(widget.h.ip, p);
      if (mounted) setState(() {});
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> vend() async {
    try {
      final v = await vendorOnline(widget.h.mac);
      if (mounted) setState(() => vendor = v);
    } catch (_) {
      if (mounted) setState(() => vendor = 'lookup failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.h;
    return SafeArea(
        child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(h.ip, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              kv('Hostname', h.name.isEmpty ? '-' : h.name),
              kv('MAC', h.mac.isEmpty ? '- (not available on this OS/version)' : h.mac),
              kv('Vendor', vendor.isNotEmpty ? vendor : (h.vendor.isEmpty ? '-' : h.vendor)),
              kv('Type', h.type.isEmpty ? '-' : h.type),
              kv('Latency', h.ms == null ? '-' : '${h.ms!.toStringAsFixed(1)} ms'),
              kv('Open ports', h.ports.isEmpty ? 'none found' : h.ports.map((p) => '$p/${services[p] ?? '?'}').join(', ')),
              for (final e in banners.entries) kv('Banner ${e.key}', e.value.isEmpty ? '(none)' : e.value),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton(onPressed: () => copy(context, h.ip), child: const Text('Copy IP')),
                if (h.mac.isNotEmpty) OutlinedButton(onPressed: () => copy(context, h.mac), child: const Text('Copy MAC')),
                if (h.mac.isNotEmpty) OutlinedButton(onPressed: vend, child: const Text('Online vendor lookup')),
                if (h.ports.isNotEmpty)
                  FilledButton.tonal(onPressed: busy ? null : grab, child: Text(busy ? 'Grabbing…' : 'Grab banners')),
              ]),
            ])));
  }
}

// ======================= PORT SCANNER =======================
class PortScan extends StatefulWidget {
  const PortScan({super.key});
  @override
  State<PortScan> createState() => _PortScanState();
}

class _PortScanState extends State<PortScan> {
  final host = TextEditingController(text: '192.168.1.1');
  final from = TextEditingController(text: '1'), to = TextEditingController(text: '1024');
  int preset = 0;
  bool banners = true;
  double timeout = 600;
  final open = <int>[];
  final info = <int, String>{};
  bool running = false;
  int done = 0, total = 1;
  String status = '';

  @override
  void dispose() {
    running = false;
    super.dispose();
  }

  List<int> ports() {
    switch (preset) {
      case 0:
        return commonPorts;
      case 1:
        return [for (var i = 1; i <= 1024; i++) i];
      case 2:
        return [for (var i = 1; i <= 10000; i++) i];
      case 3:
        return [for (var i = 1; i <= 65535; i++) i];
      default:
        final a = int.tryParse(from.text) ?? 1, b = int.tryParse(to.text) ?? 1;
        if (a < 1 || b > 65535 || a > b) return [];
        return [for (var i = a; i <= b; i++) i];
    }
  }

  Future<void> go() async {
    final h = host.text.trim();
    final pl = ports();
    if (!validHost(h) || pl.isEmpty) {
      snack(context, 'Invalid host or port range');
      return;
    }
    String ip;
    try {
      ip = (await InternetAddress.lookup(h, type: InternetAddressType.IPv4)).first.address;
    } catch (_) {
      if (mounted) snack(context, 'Cannot resolve host');
      return;
    }
    setState(() {
      open.clear();
      info.clear();
      running = true;
      done = 0;
      total = pl.length;
      status = 'Scanning $ip';
    });
    final sw = Stopwatch()..start();
    var idx = 0;
    final tmo = timeout.toInt();
    Future<void> worker() async {
      while (running && idx < pl.length) {
        final p = pl[idx++];
        final r = await probe(ip, p, ms: tmo);
        if (r.state == 1) open.add(p);
        done++;
        if (mounted && (done % 25 == 0 || r.state == 1)) setState(() {});
      }
    }

    await Future.wait(List.generate(Platform.isAndroid ? 120 : 300, (_) => worker()));
    open.sort();
    if (banners) {
      for (final p in open) {
        if (!running) break;
        if (mounted) setState(() => status = 'Banner on $p');
        info[p] = await grabBanner(ip, p);
      }
    }
    if (mounted) {
      setState(() {
        running = false;
        status = '$ip • ${open.length} open • ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final sorted = [...open]..sort();
    return pad([
      Row(children: [
        Expanded(child: TextField(controller: host, decoration: dec('Host / IP'))),
        const SizedBox(width: 8),
        FilledButton(
            onPressed: running ? () => setState(() => running = false) : go,
            child: Text(running ? 'Stop' : 'Scan')),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
            child: DropdownButtonFormField<int>(
          value: preset,
          decoration: dec('Ports'),
          items: const [
            DropdownMenuItem(value: 0, child: Text('Common (50 ports)')),
            DropdownMenuItem(value: 1, child: Text('1 - 1024')),
            DropdownMenuItem(value: 2, child: Text('1 - 10000')),
            DropdownMenuItem(value: 3, child: Text('All (1 - 65535)')),
            DropdownMenuItem(value: 4, child: Text('Custom range')),
          ],
          onChanged: (v) => setState(() => preset = v ?? 0),
        )),
        if (preset == 4) ...[
          const SizedBox(width: 8),
          SizedBox(width: 80, child: TextField(controller: from, keyboardType: TextInputType.number, decoration: dec('From'))),
          const SizedBox(width: 8),
          SizedBox(width: 80, child: TextField(controller: to, keyboardType: TextInputType.number, decoration: dec('To'))),
        ],
      ]),
      Row(children: [
        Expanded(
            child: SwitchListTile(
                dense: true, contentPadding: EdgeInsets.zero, title: const Text('Grab banners'),
                value: banners, onChanged: (v) => setState(() => banners = v))),
        SizedBox(
            width: 170,
            child: Slider(
                value: timeout, min: 200, max: 2000, label: '${timeout.toInt()} ms',
                onChanged: (v) => setState(() => timeout = v))),
        Text('${timeout.toInt()}ms'),
      ]),
      LinearProgressIndicator(value: done / total),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(child: Text(status)),
        IconButton(
            tooltip: 'Copy results', icon: const Icon(Icons.copy),
            onPressed: sorted.isEmpty
                ? null
                : () => copy(context, sorted.map((p) => '$p ${services[p] ?? ''} ${info[p] ?? ''}'.trim()).join('\n'))),
      ]),
      Expanded(
          child: ListView(children: [
        for (final p in sorted)
          ListTile(
              dense: true,
              leading: const Icon(Icons.lock_open, color: Colors.greenAccent),
              title: Text('$p   ${services[p] ?? ''}'),
              subtitle: (info[p] ?? '').isEmpty ? null : Text(info[p]!, maxLines: 3, overflow: TextOverflow.ellipsis)),
      ])),
    ]);
  }
}

// ======================= MONITOR =======================
class MonTarget {
  final String host;
  final List<double?> hist = [];
  int sent = 0, ok = 0, fails = 0;
  double? last;
  MonTarget(this.host);
}

class Monitor extends StatefulWidget {
  const Monitor({super.key});
  @override
  State<Monitor> createState() => _MonitorState();
}

class _MonitorState extends State<Monitor> {
  final c = TextEditingController();
  final targets = [MonTarget('8.8.8.8'), MonTarget('1.1.1.1')];
  Timer? timer;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 5), (_) => tick());
    tick();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> tick() async {
    if (busy || targets.isEmpty) return;
    busy = true;
    await Future.wait(targets.toList().map((t) async {
      final r = await pingOnce(t.host, timeoutMs: 1500);
      t.sent++;
      t.last = r;
      if (r != null) {
        t.ok++;
        t.fails = 0;
      } else {
        t.fails++;
        if (t.fails == 2 && mounted) snack(context, '⚠ ${t.host} is DOWN');
      }
      t.hist.add(r);
      if (t.hist.length > 60) t.hist.removeAt(0);
    }));
    busy = false;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => pad([
        Row(children: [
          Expanded(child: TextField(controller: c, decoration: dec('Add host / IP to monitor'))),
          const SizedBox(width: 8),
          FilledButton(
              onPressed: () {
                final h = c.text.trim();
                if (validHost(h) && !targets.any((t) => t.host == h)) {
                  setState(() => targets.add(MonTarget(h)));
                  c.clear();
                  tick();
                }
              },
              child: const Text('Add')),
        ]),
        const SizedBox(height: 4),
        const Text('Pings every 5 s while the app is open. Alerts after 2 consecutive failures.',
            style: TextStyle(fontSize: 12, color: Colors.grey)),
        const SizedBox(height: 8),
        Expanded(
            child: ListView(children: [
          for (final t in targets)
            Card(
                child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.circle, size: 12, color: t.sent == 0 ? Colors.grey : (t.last != null ? Colors.greenAccent : Colors.redAccent)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(t.host, style: const TextStyle(fontWeight: FontWeight.bold))),
                  Text(t.last == null ? (t.sent == 0 ? '…' : 'down') : '${t.last!.toStringAsFixed(1)} ms'),
                  IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() => targets.remove(t))),
                ]),
                SizedBox(height: 40, child: Spark(t.hist)),
                const SizedBox(height: 4),
                Text('Uptime ${t.sent == 0 ? '-' : (t.ok * 100 / t.sent).toStringAsFixed(1)}%  •  ${t.ok}/${t.sent} replies',
                    style: const TextStyle(fontSize: 12)),
              ]),
            )),
        ])),
      ]);
}
