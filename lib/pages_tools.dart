import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'core.dart';
import 'widgets.dart';

// ======================= PING (live) =======================
class PingPage extends StatefulWidget {
  const PingPage({super.key});
  @override
  State<PingPage> createState() => _PingPageState();
}

class _PingPageState extends State<PingPage> {
  final h = TextEditingController(text: '8.8.8.8');
  final hist = <double?>[];
  final log = <String>[];
  bool running = false;
  int sent = 0, ok = 0;
  double sum = 0;
  double? mn, mx;

  @override
  void dispose() {
    running = false;
    super.dispose();
  }

  Future<void> start() async {
    final host = h.text.trim();
    if (!validHost(host)) {
      snack(context, 'Invalid host');
      return;
    }
    setState(() {
      running = true;
      hist.clear();
      log.clear();
      sent = 0;
      ok = 0;
      sum = 0;
      mn = null;
      mx = null;
    });
    while (running && mounted) {
      final r = await pingOnce(host, timeoutMs: 2000);
      if (!mounted) return;
      setState(() {
        sent++;
        hist.add(r);
        if (hist.length > 120) hist.removeAt(0);
        if (r != null) {
          ok++;
          sum += r;
          mn = mn == null ? r : min(mn!, r);
          mx = mx == null ? r : max(mx!, r);
          log.insert(0, 'reply from $host  ${r.toStringAsFixed(1)} ms');
        } else {
          log.insert(0, 'request timed out');
        }
        if (log.length > 200) log.removeLast();
      });
      await Future.delayed(const Duration(milliseconds: 700));
    }
  }

  double jitter() {
    final v = hist.whereType<double>().toList();
    if (v.length < 2) return 0;
    var s = 0.0;
    for (var i = 1; i < v.length; i++) {
      s += (v[i] - v[i - 1]).abs();
    }
    return s / (v.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final loss = sent == 0 ? 0 : (sent - ok) * 100 / sent;
    return pad([
      Row(children: [
        Expanded(
            child: TextField(
                controller: h, decoration: dec('Host / IP'),
                onSubmitted: (_) {
                  if (!running) start();
                })),
        const SizedBox(width: 8),
        FilledButton(
            onPressed: running ? () => setState(() => running = false) : start,
            child: Text(running ? 'Stop' : 'Start')),
      ]),
      const SizedBox(height: 12),
      SizedBox(height: 110, child: Spark(hist)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 4, children: [
        chip('Sent $sent'),
        chip('Recv $ok'),
        chip('Loss ${loss.toStringAsFixed(0)}%'),
        chip('Min ${mn?.toStringAsFixed(1) ?? '-'}'),
        chip('Avg ${ok == 0 ? '-' : (sum / ok).toStringAsFixed(1)}'),
        chip('Max ${mx?.toStringAsFixed(1) ?? '-'}'),
        chip('Jitter ${jitter().toStringAsFixed(1)}'),
      ]),
      const SizedBox(height: 8),
      Expanded(child: ListView.builder(itemCount: log.length, itemBuilder: (_, i) => Text(log[i], style: mono))),
    ]);
  }
}

// ======================= TRACEROUTE =======================
class TracePage extends StatefulWidget {
  const TracePage({super.key});
  @override
  State<TracePage> createState() => _TracePageState();
}

class _TracePageState extends State<TracePage> {
  final h = TextEditingController(text: 'google.com');
  final lines = <String>[];
  bool running = false;
  Process? proc;

  @override
  void dispose() {
    running = false;
    proc?.kill();
    super.dispose();
  }

  void add(String l) {
    if (mounted) setState(() => lines.add(l));
  }

  Future<void> go() async {
    final host = h.text.trim();
    if (!validHost(host)) {
      snack(context, 'Invalid host');
      return;
    }
    setState(() {
      lines.clear();
      running = true;
    });
    try {
      if (Platform.isWindows) {
        proc = await Process.start('tracert', ['-d', '-h', '30', '-w', '1000', host]);
        await for (final l in proc!.stdout.transform(const SystemEncoding().decoder).transform(const LineSplitter())) {
          if (l.trim().isNotEmpty) add(l);
        }
      } else {
        // Android/Linux: emulate traceroute using ping with increasing TTL
        for (var ttl = 1; ttl <= 30 && running; ttl++) {
          final r = await Process.run('ping', ['-c', '1', '-W', '2', '-t', '$ttl', host]);
          final t = '${r.stdout}${r.stderr}';
          final m = RegExp(r'[Ff]rom\s+([0-9.]+)').firstMatch(t);
          final tm = RegExp(r'time[=<]\s*([\d.]+)').firstMatch(t);
          add('${'$ttl'.padRight(3)} ${(m?.group(1) ?? '*').padRight(16)} ${tm != null ? '${tm.group(1)} ms' : ''}');
          if (t.contains('bytes from')) break;
        }
      }
    } catch (e) {
      add('Error: $e');
    }
    if (mounted) setState(() => running = false);
  }

  @override
  Widget build(BuildContext context) => pad([
        Row(children: [
          Expanded(child: TextField(controller: h, decoration: dec('Host / IP'))),
          const SizedBox(width: 8),
          FilledButton(
              onPressed: running
                  ? () {
                      proc?.kill();
                      setState(() => running = false);
                    }
                  : go,
              child: Text(running ? 'Stop' : 'Trace')),
        ]),
        const SizedBox(height: 12),
        Expanded(child: Out(lines.join('\n'))),
      ]);
}

// ======================= DNS (DoH) =======================
class DnsPage extends StatefulWidget {
  const DnsPage({super.key});
  @override
  State<DnsPage> createState() => _DnsPageState();
}

class _DnsPageState extends State<DnsPage> {
  final c = TextEditingController(text: 'google.com');
  String type = 'A', out = '';
  bool busy = false;

  String name() {
    final s = c.text.trim();
    final ip = ipToInt(s);
    return ip == null ? s : '${s.split('.').reversed.join('.')}.in-addr.arpa';
  }

  Future<void> run(List<String> types) async {
    final n = name();
    if (n.isEmpty) return;
    final isPtr = n.endsWith('.in-addr.arpa');
    setState(() {
      busy = true;
      out = '';
    });
    for (final t in (isPtr ? ['PTR'] : types)) {
      try {
        out += '── $t\n${await dnsQuery(n, t)}\n\n';
      } catch (e) {
        out += '── $t\nerror: $e\n\n';
      }
      if (mounted) setState(() {});
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => pad([
        TextField(controller: c, decoration: dec('Domain or IPv4 (auto reverse/PTR)')),
        const SizedBox(height: 8),
        Row(children: [
          SizedBox(
              width: 130,
              child: DropdownButtonFormField<String>(
                value: type,
                decoration: dec('Type'),
                items: [for (final t in ['A', 'AAAA', 'CNAME', 'MX', 'NS', 'TXT', 'SOA', 'CAA']) DropdownMenuItem(value: t, child: Text(t))],
                onChanged: (v) => setState(() => type = v ?? 'A'),
              )),
          const SizedBox(width: 8),
          FilledButton(onPressed: busy ? null : () => run([type]), child: const Text('Query')),
          const SizedBox(width: 8),
          FilledButton.tonal(
              onPressed: busy ? null : () => run(['A', 'AAAA', 'CNAME', 'MX', 'NS', 'TXT', 'SOA']),
              child: const Text('All records')),
        ]),
        const SizedBox(height: 4),
        const Text('Uses Cloudflare DNS-over-HTTPS (1.1.1.1).', style: TextStyle(fontSize: 12, color: Colors.grey)),
        const SizedBox(height: 8),
        Expanded(child: Out(out)),
      ]);
}

// ======================= WHOIS & IP INFO =======================
class WhoisPage extends StatefulWidget {
  const WhoisPage({super.key});
  @override
  State<WhoisPage> createState() => _WhoisPageState();
}

class _WhoisPageState extends State<WhoisPage> {
  final c = TextEditingController(text: 'example.com');
  String out = '';
  bool busy = false;

  Future<void> run(Future<String> Function(String) f) async {
    setState(() {
      busy = true;
      out = 'Working…';
    });
    try {
      final r = await f(c.text.trim());
      if (mounted) setState(() => out = r);
    } catch (e) {
      if (mounted) setState(() => out = 'Error: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<String> geo(String q) async {
    var ip = q;
    if (q.isNotEmpty && ipToInt(q) == null) {
      if (!validHost(q)) return 'Invalid host';
      ip = (await InternetAddress.lookup(q, type: InternetAddressType.IPv4)).first.address;
    }
    return '${q.isEmpty ? '(your public IP)\n' : ''}${await ipInfo(ip)}';
  }

  @override
  Widget build(BuildContext context) => pad([
        TextField(controller: c, decoration: dec('Domain or IP (empty = your public IP for Geo)')),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          FilledButton(
              onPressed: busy ? null : () => run((q) => q.isEmpty ? Future.value('Enter a domain/IP') : whois(q)),
              child: const Text('Whois')),
          FilledButton.tonal(onPressed: busy ? null : () => run(geo), child: const Text('IP Geo / ISP')),
        ]),
        const SizedBox(height: 4),
        const Text('Geo lookup uses ip-api.com (third-party, rate limited).', style: TextStyle(fontSize: 12, color: Colors.grey)),
        const SizedBox(height: 8),
        Expanded(child: Out(out)),
      ]);
}

// ======================= SUBNET CALC =======================
class SubnetPage extends StatefulWidget {
  const SubnetPage({super.key});
  @override
  State<SubnetPage> createState() => _SubnetPageState();
}

class _SubnetPageState extends State<SubnetPage> {
  final c = TextEditingController(text: '192.168.1.10/24');
  final sp = TextEditingController();
  String out = '';

  String bin(int m) => [for (var i = 24; i >= 0; i -= 8) ((m >> i) & 255).toRadixString(2).padLeft(8, '0')].join('.');

  String calc() {
    final p = c.text.trim().split('/');
    final ip = ipToInt(p[0]);
    final n = p.length == 2 ? int.tryParse(p[1]) : null;
    if (ip == null || n == null || n < 0 || n > 32) return 'Format: 192.168.1.10/24';
    final mask = n == 0 ? 0 : (0xFFFFFFFF << (32 - n)) & 0xFFFFFFFF;
    final net = ip & mask, bc = net | (~mask & 0xFFFFFFFF);
    final hosts = n >= 31 ? (n == 32 ? 1 : 2) : (1 << (32 - n)) - 2;
    final a = ip >> 24, b = (ip >> 16) & 255;
    final cls = a < 128 ? 'A' : a < 192 ? 'B' : a < 224 ? 'C' : a < 240 ? 'D (multicast)' : 'E (reserved)';
    String kind = 'Public';
    if (a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168)) {
      kind = 'Private (RFC1918)';
    } else if (a == 127) {
      kind = 'Loopback';
    } else if (a == 169 && b == 254) {
      kind = 'Link-local (APIPA)';
    } else if (a == 100 && b >= 64 && b <= 127) {
      kind = 'CGNAT (100.64/10)';
    }
    final sb = StringBuffer()
      ..writeln('Address    ${intToIp(ip)}/$n')
      ..writeln('Netmask    ${intToIp(mask)}')
      ..writeln('Wildcard   ${intToIp(~mask & 0xFFFFFFFF)}')
      ..writeln('Mask bin   ${bin(mask)}')
      ..writeln('Network    ${intToIp(net)}')
      ..writeln('Broadcast  ${intToIp(bc)}')
      ..writeln('First host ${intToIp(n >= 31 ? net : net + 1)}')
      ..writeln('Last host  ${intToIp(n >= 31 ? bc : bc - 1)}')
      ..writeln('Hosts      $hosts')
      ..writeln('Class      $cls')
      ..writeln('Type       $kind');
    final s = int.tryParse(sp.text.trim());
    if (s != null) {
      if (s <= n || s > 30 || s - n > 8) {
        sb.writeln('\nSplit: prefix must be > /$n, ≤ /30 and at most 8 bits deeper.');
      } else {
        final size = 1 << (32 - s);
        final count = 1 << (s - n);
        sb.writeln('\nSplit into $count x /$s (${size - 2} hosts each):');
        for (var i = 0; i < count; i++) {
          final sn = net + i * size;
          sb.writeln('  ${intToIp(sn)}/$s   ${intToIp(sn + 1)} - ${intToIp(sn + size - 2)}   bc ${intToIp(sn + size - 1)}');
        }
      }
    }
    return sb.toString();
  }

  @override
  Widget build(BuildContext context) => pad([
        Row(children: [
          Expanded(flex: 3, child: TextField(controller: c, decoration: dec('IP/CIDR'))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: sp, keyboardType: TextInputType.number, decoration: dec('Split /'))),
          const SizedBox(width: 8),
          FilledButton(onPressed: () => setState(() => out = calc()), child: const Text('Calc')),
        ]),
        const SizedBox(height: 12),
        Expanded(child: Out(out)),
      ]);
}

// ======================= WAKE ON LAN =======================
class WolPage extends StatefulWidget {
  const WolPage({super.key});
  @override
  State<WolPage> createState() => _WolPageState();
}

class _WolPageState extends State<WolPage> {
  final mac = TextEditingController();
  final bc = TextEditingController(text: '255.255.255.255');
  String out = '';

  @override
  Widget build(BuildContext context) => pad([
        TextField(controller: mac, decoration: dec('MAC address', hint: 'AA:BB:CC:DD:EE:FF')),
        const SizedBox(height: 8),
        TextField(controller: bc, decoration: dec('Broadcast address (e.g. 192.168.1.255)')),
        const SizedBox(height: 8),
        FilledButton(
            onPressed: () async {
              final r = await wakeOnLan(mac.text, bc.text.trim());
              if (mounted) setState(() => out = r);
            },
            child: const Text('Send magic packet')),
        const SizedBox(height: 12),
        Text(out),
        const SizedBox(height: 8),
        const Text('Target PC must have Wake-on-LAN enabled in BIOS/NIC settings and be on the same network.',
            style: TextStyle(fontSize: 12, color: Colors.grey)),
      ]);
}

// ======================= WEB / SSL INSPECTOR =======================
class WebPage extends StatefulWidget {
  const WebPage({super.key});
  @override
  State<WebPage> createState() => _WebPageState();
}

class _WebPageState extends State<WebPage> {
  final c = TextEditingController(text: 'https://example.com');
  String out = '';

  Future<String> inspect(String input) async {
    final u = Uri.parse(input.contains('://') ? input : 'https://$input');
    final sb = StringBuffer();
    final sw = Stopwatch()..start();
    try {
      final a = await InternetAddress.lookup(u.host);
      sb.writeln('DNS      ${a.map((x) => x.address).join(', ')}  (${sw.elapsedMilliseconds} ms)');
    } catch (e) {
      return 'DNS failed: $e';
    }
    X509Certificate? cert;
    var bad = false;
    final cl = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..badCertificateCallback = (x, h, p) {
        cert = x;
        bad = true;
        return true; // inspector only: allow, but flag it
      };
    try {
      sw.reset();
      final req = await cl.getUrl(u);
      req.followRedirects = false;
      final res = await req.close().timeout(const Duration(seconds: 10));
      sb.writeln('Status   ${res.statusCode} ${res.reasonPhrase}  (${sw.elapsedMilliseconds} ms)');
      sb.writeln('\nHeaders');
      res.headers.forEach((k, v) => sb.writeln('  $k: ${v.join(', ')}'));
      await res.drain();
      final c0 = cert ?? res.certificate;
      if (c0 != null) {
        sb.writeln('\nCertificate${bad ? '  ⚠ INVALID / UNTRUSTED' : '  ✓ trusted'}');
        sb.writeln('  Subject : ${c0.subject}');
        sb.writeln('  Issuer  : ${c0.issuer}');
        sb.writeln('  Valid   : ${c0.startValidity.toLocal()}  →  ${c0.endValidity.toLocal()}');
        sb.writeln('  Days left: ${c0.endValidity.difference(DateTime.now()).inDays}');
      }
    } catch (e) {
      sb.writeln('Request failed: $e');
    } finally {
      cl.close(force: true);
    }
    return sb.toString();
  }

  @override
  Widget build(BuildContext context) => pad([
        Row(children: [
          Expanded(child: TextField(controller: c, decoration: dec('URL or domain'))),
          const SizedBox(width: 8),
          FilledButton(
              onPressed: () async {
                setState(() => out = 'Working…');
                final r = await inspect(c.text.trim());
                if (mounted) setState(() => out = r);
              },
              child: const Text('Inspect')),
        ]),
        const SizedBox(height: 12),
        Expanded(child: Out(out)),
      ]);
}

// ======================= SPEED TEST =======================
class SpeedPage extends StatefulWidget {
  const SpeedPage({super.key});
  @override
  State<SpeedPage> createState() => _SpeedPageState();
}

class _SpeedPageState extends State<SpeedPage> {
  double? dl, ul, lat;
  String msg = 'Tap Start (uses ~35 MB of data, Cloudflare servers)';
  bool busy = false;

  Future<void> run() async {
    setState(() {
      busy = true;
      dl = ul = lat = null;
      msg = 'Latency…';
    });
    try {
      final t = <int>[];
      for (var i = 0; i < 5; i++) {
        final p = await probe('speed.cloudflare.com', 443, ms: 2000);
        if (p.state == 1 && i > 0) t.add(p.ms);
      }
      if (t.isNotEmpty) lat = t.reduce((a, b) => a + b) / t.length;
      setState(() => msg = 'Download…');
      await down();
      setState(() => msg = 'Upload…');
      await up();
      msg = 'Done';
    } catch (e) {
      msg = 'Error: $e';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> down() async {
    final cl = HttpClient();
    try {
      final req = await cl.getUrl(Uri.parse('https://speed.cloudflare.com/__down?bytes=25000000'));
      final res = await req.close();
      var n = 0, last = 0;
      final sw = Stopwatch()..start();
      await for (final ch in res) {
        n += ch.length;
        if (sw.elapsedMilliseconds - last > 150 && mounted) {
          last = sw.elapsedMilliseconds;
          setState(() => dl = n * 8 / 1e6 / (sw.elapsedMilliseconds / 1000 + 0.001));
        }
      }
      if (mounted) setState(() => dl = n * 8 / 1e6 / (sw.elapsedMilliseconds / 1000 + 0.001));
    } finally {
      cl.close(force: true);
    }
  }

  Future<void> up() async {
    final cl = HttpClient();
    try {
      const total = 10 * 1024 * 1024;
      final req = await cl.postUrl(Uri.parse('https://speed.cloudflare.com/__up'));
      req.contentLength = total;
      final chunk = List<int>.filled(65536, 0);
      var sent = 0, last = 0;
      final sw = Stopwatch()..start();
      while (sent < total) {
        req.add(chunk);
        sent += chunk.length;
        await req.flush();
        if (sw.elapsedMilliseconds - last > 150 && mounted) {
          last = sw.elapsedMilliseconds;
          setState(() => ul = sent * 8 / 1e6 / (sw.elapsedMilliseconds / 1000 + 0.001));
        }
      }
      final res = await req.close();
      await res.drain();
      if (mounted) setState(() => ul = sent * 8 / 1e6 / (sw.elapsedMilliseconds / 1000 + 0.001));
    } finally {
      cl.close(force: true);
    }
  }

  Widget big(String label, double? v, String unit) => Expanded(
          child: Card(
              child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(children: [
          Text(label, style: const TextStyle(color: Colors.grey)),
          const SizedBox(height: 6),
          Text(v == null ? '–' : v.toStringAsFixed(1), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.bold)),
          Text(unit),
        ]),
      )));

  @override
  Widget build(BuildContext context) => pad([
        Row(children: [big('Download', dl, 'Mbps'), big('Upload', ul, 'Mbps'), big('Latency', lat, 'ms')]),
        const SizedBox(height: 12),
        Center(child: FilledButton(onPressed: busy ? null : run, child: Text(busy ? 'Testing…' : 'Start test'))),
        const SizedBox(height: 12),
        Center(child: Text(msg)),
      ]);
}

// ======================= MY NETWORK =======================
class MyNetPage extends StatefulWidget {
  const MyNetPage({super.key});
  @override
  State<MyNetPage> createState() => _MyNetPageState();
}

class _MyNetPageState extends State<MyNetPage> {
  String out = 'Loading…';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final sb = StringBuffer();
    String? lip;
    for (final i in await NetworkInterface.list()) {
      sb.writeln('■ ${i.name}');
      for (final a in i.addresses) {
        sb.writeln('   ${a.type == InternetAddressType.IPv6 ? 'IPv6' : 'IPv4'}  ${a.address}');
        if (lip == null && a.type == InternetAddressType.IPv4 && !a.isLoopback && !a.address.startsWith('169.254')) lip = a.address;
      }
    }
    if (lip != null) {
      sb.writeln('\nLikely gateway: ${lip.split('.').take(3).join('.')}.1  (guess)');
    }
    try {
      sb.writeln('\n── Public IP / ISP');
      sb.writeln(await ipInfo(''));
    } catch (_) {
      sb.writeln('(internet not reachable)');
    }
    if (mounted) setState(() => out = sb.toString());
  }

  @override
  Widget build(BuildContext context) => pad([
        Row(children: [
          FilledButton(onPressed: load, child: const Text('Refresh')),
          const SizedBox(width: 8),
          OutlinedButton(onPressed: () => copy(context, out), child: const Text('Copy')),
        ]),
        const SizedBox(height: 12),
        Expanded(child: Out(out)),
      ]);
}
