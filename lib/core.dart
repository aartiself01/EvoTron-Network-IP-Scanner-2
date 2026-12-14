import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const lanPorts = [21, 22, 23, 53, 80, 135, 139, 443, 445, 554, 631, 3389, 5555, 8008, 8009, 8080, 9100, 62078];
const commonPorts = [
  20, 21, 22, 23, 25, 53, 67, 80, 110, 111, 123, 135, 139, 143, 161, 389, 443, 445, 465, 514, 554,
  587, 631, 993, 995, 1433, 1521, 1723, 1883, 2049, 3000, 3306, 3389, 5000, 5432, 5555, 5900, 6379,
  8000, 8008, 8009, 8080, 8443, 8888, 9000, 9100, 9200, 27017, 62078
];
const services = {
  20: 'FTP-data', 21: 'FTP', 22: 'SSH', 23: 'Telnet', 25: 'SMTP', 53: 'DNS', 67: 'DHCP', 80: 'HTTP',
  110: 'POP3', 111: 'RPC', 123: 'NTP', 135: 'MS-RPC', 139: 'NetBIOS', 143: 'IMAP', 161: 'SNMP',
  389: 'LDAP', 443: 'HTTPS', 445: 'SMB', 465: 'SMTPS', 514: 'Syslog', 554: 'RTSP', 587: 'SMTP-sub',
  631: 'IPP/CUPS', 993: 'IMAPS', 995: 'POP3S', 1433: 'MSSQL', 1521: 'Oracle', 1723: 'PPTP',
  1883: 'MQTT', 2049: 'NFS', 3000: 'Dev-HTTP', 3306: 'MySQL', 3389: 'RDP', 5000: 'UPnP/Dev',
  5432: 'PostgreSQL', 5555: 'ADB', 5900: 'VNC', 6379: 'Redis', 8000: 'HTTP-alt', 8008: 'Cast/HTTP',
  8009: 'Chromecast', 8080: 'HTTP-proxy', 8443: 'HTTPS-alt', 8888: 'HTTP-alt', 9000: 'Dev',
  9100: 'Printer(JetDirect)', 9200: 'Elasticsearch', 27017: 'MongoDB', 62078: 'iOS-sync',
};

// Starter OUI list (not complete). Use online lookup in device sheet for the rest.
const oui = {
  '000C29': 'VMware', '005056': 'VMware', '080027': 'VirtualBox', '525400': 'QEMU/KVM',
  'B827EB': 'Raspberry Pi', 'DCA632': 'Raspberry Pi', 'E45F01': 'Raspberry Pi', '28CDC1': 'Raspberry Pi',
  'F4F5D8': 'Google', '3C5AB4': 'Google', '546009': 'Google',
  '3C0754': 'Apple', 'F01898': 'Apple', 'A45E60': 'Apple', '000393': 'Apple', '001CB3': 'Apple',
  '8C7712': 'Samsung', '5C0A5B': 'Samsung', '001247': 'Samsung',
  '50C7BF': 'TP-Link', '14CC20': 'TP-Link', 'F4F26D': 'TP-Link', '98DAC4': 'TP-Link', 'C006C3': 'TP-Link',
  '640980': 'Xiaomi', '286C07': 'Xiaomi', 'F8A45F': 'Xiaomi',
  '44650D': 'Amazon', '74C246': 'Amazon', 'FC65DE': 'Amazon',
  '3C970E': 'Intel', 'A434D9': 'Intel', '001B21': 'Intel',
  '00E0FC': 'Huawei', '4846FB': 'Huawei', '00055D': 'D-Link', '1C7EE5': 'D-Link',
  '00146C': 'Netgear', 'A00460': 'Netgear', '001422': 'Dell', 'F8BC12': 'Dell',
  '001A4B': 'HP', '3CD92B': 'HP', '001B54': 'Cisco', '00000C': 'Cisco',
  '240AC4': 'Espressif (IoT)', '30AEA4': 'Espressif (IoT)', '84CCA8': 'Espressif (IoT)', 'A4CF12': 'Espressif (IoT)',
};

final _hostRe = RegExp(r'^[A-Za-z0-9][A-Za-z0-9.\-]*$');
bool validHost(String s) => s.length <= 253 && _hostRe.hasMatch(s);

// ---------- IPv4 helpers ----------
int? ipToInt(String s) {
  final p = s.trim().split('.');
  if (p.length != 4) return null;
  var v = 0;
  for (final x in p) {
    final n = int.tryParse(x);
    if (n == null || n < 0 || n > 255) return null;
    v = (v << 8) | n;
  }
  return v;
}

String intToIp(int v) => '${(v >> 24) & 255}.${(v >> 16) & 255}.${(v >> 8) & 255}.${v & 255}';

/// "192.168.1.0/24" (min /20), "10.0.0.5-10.0.0.90", "10.0.0.5-90" or a single IP. Max 4096 hosts.
List<String>? _expandOne(String input) {
  final s = input.trim();
  if (s.endsWith('.*')) {
    final b = s.substring(0, s.length - 2);
    if (ipToInt('$b.0') == null) return null;
    return [for (var i = 1; i < 255; i++) '$b.$i'];
  }
  if (s.contains('/')) {
    final p = s.split('/');
    final ip = ipToInt(p[0]);
    final n = int.tryParse(p[1]);
    if (ip == null || n == null || n < 20 || n > 32) return null;
    final mask = (0xFFFFFFFF << (32 - n)) & 0xFFFFFFFF;
    final net = ip & mask;
    final bc = net | (~mask & 0xFFFFFFFF);
    final start = n >= 31 ? net : net + 1;
    final end = n >= 31 ? bc : bc - 1;
    return [for (var i = start; i <= end; i++) intToIp(i)];
  }
  if (s.contains('-')) {
    final p = s.split('-');
    final a = ipToInt(p[0]);
    var b = ipToInt(p[1]);
    if (b == null && a != null) {
      final last = int.tryParse(p[1].trim());
      if (last != null && last >= 0 && last <= 255) b = (a & 0xFFFFFF00) | last;
    }
    if (a == null || b == null || b < a || b - a > 4095) return null;
    return [for (var i = a; i <= b; i++) intToIp(i)];
  }
  return ipToInt(s) == null ? null : [s];
}

Future<String?> localIp() async {
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    for (final a in i.addresses) {
      final s = a.address;
      if (!a.isLoopback && (s.startsWith('192.168.') || s.startsWith('10.') || s.startsWith('172.'))) return s;
    }
  }
  return null;
}

// ---------- probing ----------
class Probe {
  final int state; // 1 open, 0 refused (host alive), -1 no answer
  final int ms;
  const Probe(this.state, this.ms);
}

Future<Probe> probe(String ip, int port, {int ms = 500}) async {
  final sw = Stopwatch()..start();
  try {
    final s = await Socket.connect(ip, port, timeout: Duration(milliseconds: ms));
    s.destroy();
    return Probe(1, sw.elapsedMilliseconds);
  } on SocketException catch (e) {
    final c = e.osError?.errorCode;
    if (c == 111 || c == 10061 || c == 61) return Probe(0, sw.elapsedMilliseconds);
    return Probe(-1, sw.elapsedMilliseconds);
  } catch (_) {
    return Probe(-1, sw.elapsedMilliseconds);
  }
}

Future<String> grabBanner(String ip, int port, {int ms = 1500}) async {
  if (port == 443 || port == 8443 || port == 993 || port == 995 || port == 465) return '(TLS)';
  try {
    final s = await Socket.connect(ip, port, timeout: Duration(milliseconds: ms));
    final buf = <int>[];
    final done = Completer<void>();
    void fin() {
      if (!done.isCompleted) done.complete();
    }

    final sub = s.listen((d) {
      buf.addAll(d);
      if (buf.length > 512) fin();
    }, onDone: fin, onError: (_) => fin());
    if ([80, 8000, 8008, 8080, 8888, 3000, 5000, 9000].contains(port)) {
      s.write('HEAD / HTTP/1.0\r\nHost: $ip\r\n\r\n');
    }
    await done.future.timeout(Duration(milliseconds: ms), onTimeout: () {});
    await sub.cancel();
    s.destroy();
    final txt = utf8.decode(buf, allowMalformed: true);
    return txt.split(RegExp(r'[\r\n]+')).where((l) => l.trim().isNotEmpty).take(4).join(' | ');
  } catch (_) {
    return '';
  }
}

/// Returns latency in ms, or null on timeout / failure.
Future<double?> pingOnce(String host, {int timeoutMs = 2000}) async {
  try {
    final args = Platform.isWindows
        ? ['-n', '1', '-w', '$timeoutMs', host]
        : ['-c', '1', '-W', '${(timeoutMs / 1000).ceil()}', host];
    final r = await Process.run('ping', args);
    final t = '${r.stdout}';
    if (!RegExp(r'ttl=', caseSensitive: false).hasMatch(t)) return null;
    final m = RegExp(r'time([=<])\s*([\d.]+)\s*ms', caseSensitive: false).firstMatch(t);
    if (m == null) return null;
    return m.group(1) == '<' ? 0.5 : double.parse(m.group(2)!);
  } catch (_) {
    return null;
  }
}

// ---------- ARP / MAC ----------
Future<Map<String, String>> readArp() async {
  final m = <String, String>{};
  final ipRe = RegExp(r'^\d+\.\d+\.\d+\.\d+$');
  void add(String ip, String mac) {
    final x = mac.toUpperCase().replaceAll('-', ':');
    if (x != '00:00:00:00:00:00' && x.length == 17) m[ip] = x;
  }

  if (Platform.isWindows) {
    try {
      final r = await Process.run('arp', ['-a']);
      final re = RegExp(r'(\d+\.\d+\.\d+\.\d+)\s+([0-9a-fA-F]{2}(?:-[0-9a-fA-F]{2}){5})');
      for (final l in r.stdout.toString().split('\n')) {
        final x = re.firstMatch(l);
        if (x != null) add(x.group(1)!, x.group(2)!);
      }
    } catch (_) {}
    return m;
  }
  // Android / Linux: /proc/net/arp, then "ip neigh"
  try {
    for (final l in await File('/proc/net/arp').readAsLines()) {
      final c = l.split(RegExp(r'\s+'));
      if (c.length >= 4 && ipRe.hasMatch(c[0])) add(c[0], c[3]);
    }
  } catch (_) {}
  if (m.isEmpty) {
    final re = RegExp(r'(\d+\.\d+\.\d+\.\d+)\s+.*?(?:lladdr\s+|\s)([0-9a-fA-F]{2}(?::[0-9a-fA-F]{2}){5})');
    for (final exe in ['ip', '/system/bin/ip']) {
      try {
        final r = await Process.run(exe, ['neigh']);
        for (final l in r.stdout.toString().split('\n')) {
          final x = re.firstMatch(l);
          if (x != null) add(x.group(1)!, x.group(2)!);
        }
        if (m.isNotEmpty) break;
      } catch (_) {}
    }
  }
  return m;
}

String vendorOf(String mac) {
  final h = mac.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
  if (h.length < 6) return '';
  final first = int.parse(h.substring(0, 2), radix: 16);
  if ((first & 2) != 0) return 'Private/random MAC';
  return oui[h.substring(0, 6)] ?? '';
}

String guessType(List<int> p, String vendor) {
  bool h(int x) => p.contains(x);
  if (h(62078)) return 'iPhone/iPad';
  if (h(5555)) return 'Android (ADB)';
  if (h(9100) || h(631)) return 'Printer';
  if (h(554)) return 'IP Camera/DVR';
  if (h(8009) || h(8008)) return 'Chromecast/Smart TV';
  if (h(3389) || h(445) || h(135) || h(139)) return 'Windows PC/Server';
  if (h(53) && (h(80) || h(443))) return 'Router/Gateway';
  if (vendor.contains('Raspberry') || vendor.contains('Espressif')) return 'IoT/Embedded';
  if (h(22) && !h(80)) return 'Linux/Server';
  if (h(80) || h(443) || h(8080)) return 'Web device';
  return '';
}

// ---------- HTTP-based helpers ----------
Future<String> httpGet(String url, {Map<String, String>? headers, int timeoutSec = 8}) async {
  final cl = HttpClient()..connectionTimeout = Duration(seconds: timeoutSec);
  try {
    final req = await cl.getUrl(Uri.parse(url));
    headers?.forEach((k, v) => req.headers.set(k, v));
    final res = await req.close().timeout(Duration(seconds: timeoutSec));
    return await res.transform(utf8.decoder).join();
  } finally {
    cl.close(force: true);
  }
}

Future<String> vendorOnline(String mac) => httpGet('https://api.macvendors.com/${Uri.encodeComponent(mac)}');

Future<String> dnsQuery(String name, String type) async {
  final body = await httpGet(
      'https://cloudflare-dns.com/dns-query?name=${Uri.encodeComponent(name)}&type=$type',
      headers: {'accept': 'application/dns-json'});
  final j = jsonDecode(body) as Map<String, dynamic>;
  final ans = (j['Answer'] as List?) ?? [];
  if (ans.isEmpty) return 'No $type records (status ${j['Status']})';
  return ans.map((a) => '${a['name']}  TTL ${a['TTL']}  ${a['data']}').join('\n');
}

Future<String> ipInfo(String ip) async {
  final b = await httpGet(
      'http://ip-api.com/json/${Uri.encodeComponent(ip)}?fields=status,message,country,regionName,city,zip,lat,lon,timezone,isp,org,as,reverse,proxy,hosting,query');
  final j = jsonDecode(b) as Map<String, dynamic>;
  if (j['status'] != 'success') return 'Failed: ${j['message']}';
  return j.entries.where((e) => e.key != 'status').map((e) => '${e.key.padRight(12)} ${e.value}').join('\n');
}

Future<String> whois(String q) async {
  Future<String> ask(String server, String query) async {
    final s = await Socket.connect(server, 43, timeout: const Duration(seconds: 6));
    s.write('$query\r\n');
    final b = BytesBuilder();
    await for (final d in s) {
      b.add(d);
    }
    return utf8.decode(b.takeBytes(), allowMalformed: true);
  }

  return Future(() async {
    final first = await ask('whois.iana.org', q);
    final ref = RegExp(r'refer:\s*(\S+)', caseSensitive: false).firstMatch(first)?.group(1);
    var out = first;
    if (ref != null) out = '── $ref ──\n${await ask(ref, q)}';
    return out.length > 8000 ? '${out.substring(0, 8000)}\n…(truncated)' : out;
  }).timeout(const Duration(seconds: 15));
}

// ---------- Wake-on-LAN ----------
Future<String> wakeOnLan(String mac, String broadcast) async {
  final hex = mac.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
  if (hex.length != 12) return 'Invalid MAC address';
  final bytes = [for (var i = 0; i < 12; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
  final pkt = <int>[...List.filled(6, 0xFF), for (var i = 0; i < 16; i++) ...bytes];
  final target = InternetAddress.tryParse(broadcast);
  if (target == null) return 'Invalid broadcast address';
  final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  s.broadcastEnabled = true;
  for (final port in [9, 7]) {
    s.send(pkt, target, port);
  }
  await Future.delayed(const Duration(milliseconds: 200));
  s.close();
  return 'Magic packet sent to $broadcast (UDP 9 & 7)';
}

/// Comma / space / semicolon separated targets, e.g. "192.168.1.0/24, 10.0.0.0/24, 172.16.5.10-50".
/// Max 8192 unique hosts in total.
List<String>? expandTargets(String input) {
  final parts = input.split(RegExp(r'[,;\s]+')).where((x) => x.isNotEmpty);
  final seen = <String>{};
  final out = <String>[];
  for (final p in parts) {
    final r = _expandOne(p);
    if (r == null) return null;
    for (final ip in r) {
      if (seen.add(ip)) out.add(ip);
    }
    if (out.length > 8192) return null;
  }
  return out.isEmpty ? null : out;
}

/// LAN ranges of this device as x.y.z.0/24. Skips mobile-data (192.0.0.x CLAT), VPN, virtual adapters
/// and anything that is not a private address (10.x, 172.16-31.x, 192.168.x).
Future<List<String>> localSubnets() async {
  const exact = ['lo'];
  const prefix = ['rmnet', 'ccmni', 'v4-', 'clat', 'tun', 'dummy', 'p2p', 'docker', 'veth', 'pseudo'];
  const contains = ['vethernet', 'vmware', 'virtualbox', 'vbox', 'wsl', 'hyper-v', 'loopback', 'tailscale', 'zerotier'];
  bool priv(String s) {
    final p = s.split('.').map(int.tryParse).toList();
    if (p.length != 4 || p.contains(null)) return false;
    final a = p[0]!, b = p[1]!;
    return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
  }

  final out = <String>[];
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    final n = i.name.toLowerCase();
    if (exact.contains(n) || prefix.any(n.startsWith) || contains.any(n.contains)) continue;
    for (final a in i.addresses) {
      if (a.isLoopback || !priv(a.address)) continue;
      final c = '${a.address.split('.').take(3).join('.')}.0/24';
      if (!out.contains(c)) out.add(c);
    }
  }
  return out;
}

// ---------- hostname discovery (same code on Windows and Android) ----------
Future<String> reverseName(String ip) async {
  try {
    final h = (await InternetAddress(ip).reverse().timeout(const Duration(seconds: 2))).host;
    return h == ip ? '' : h;
  } catch (_) {
    return '';
  }
}

int _skipName(List<int> b, int p) {
  while (p < b.length) {
    final l = b[p];
    if (l == 0) return p + 1;
    if ((l & 0xC0) == 0xC0) return p + 2;
    p += l + 1;
  }
  return p;
}

String _readName(List<int> b, int start) {
  final labels = <String>[];
  var p = start, jumps = 0;
  while (p < b.length && jumps < 10) {
    final l = b[p];
    if (l == 0) break;
    if ((l & 0xC0) == 0xC0) {
      p = ((l & 0x3F) << 8) | b[p + 1];
      jumps++;
      continue;
    }
    labels.add(String.fromCharCodes(b.sublist(p + 1, p + 1 + l)));
    p += l + 1;
  }
  return labels.join('.');
}

class NbInfo {
  final String name, mac;
  const NbInfo(this.name, this.mac);
}

/// NetBIOS node-status query (UDP 137). Windows PCs answer with their computer name AND MAC address.
Future<NbInfo?> netbiosQuery(String ip, {int ms = 700}) async {
  try {
    final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      final q = <int>[0x13, 0x37, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0x20, 0x43, 0x4B, ...List.filled(30, 0x41), 0, 0, 0x21, 0, 1];
      s.send(q, InternetAddress(ip), 137);
      final c = Completer<NbInfo?>();
      final sub = s.listen((e) {
        if (e != RawSocketEvent.read) return;
        final d = s.receive();
        if (d == null || c.isCompleted) return;
        try {
          c.complete(_parseNbstat(d.data));
        } catch (_) {
          c.complete(null);
        }
      });
      final r = await c.future.timeout(Duration(milliseconds: ms), onTimeout: () => null);
      await sub.cancel();
      return r;
    } finally {
      s.close();
    }
  } catch (_) {
    return null;
  }
}

NbInfo? _parseNbstat(List<int> b) {
  if (b.length < 57) return null;
  var p = 12;
  p = (b[p] & 0xC0) == 0xC0 ? p + 2 : _skipName(b, p);
  p += 10;
  final n = b[p];
  var off = p + 1;
  var name = '';
  for (var i = 0; i < n && off + 18 <= b.length; i++, off += 18) {
    final nm = String.fromCharCodes(b.sublist(off, off + 15)).trim();
    final suffix = b[off + 15];
    final flags = (b[off + 16] << 8) | b[off + 17];
    if (name.isEmpty && suffix == 0 && (flags & 0x8000) == 0) name = nm;
  }
  var mac = '';
  if (off + 6 <= b.length) {
    mac = b.sublist(off, off + 6).map((x) => x.toRadixString(16).padLeft(2, '0')).join(':').toUpperCase();
    if (mac == '00:00:00:00:00:00') mac = '';
  }
  return NbInfo(name, mac);
}

/// Unicast mDNS reverse lookup (UDP 5353). Apple devices, Linux (avahi), printers, Chromecast answer this.
Future<String> mdnsName(String ip, {int ms = 700}) async {
  try {
    final q = <int>[0x42, 0x42, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0];
    for (final l in '${ip.split('.').reversed.join('.')}.in-addr.arpa'.split('.')) {
      q.add(l.length);
      q.addAll(l.codeUnits);
    }
    q.addAll([0, 0, 12, 0, 1]);
    final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      s.send(q, InternetAddress(ip), 5353);
      final c = Completer<String>();
      final sub = s.listen((e) {
        if (e != RawSocketEvent.read) return;
        final d = s.receive();
        if (d == null || c.isCompleted) return;
        c.complete(_ptrName(d.data));
      });
      final r = await c.future.timeout(Duration(milliseconds: ms), onTimeout: () => '');
      await sub.cancel();
      return r;
    } finally {
      s.close();
    }
  } catch (_) {
    return '';
  }
}

String _ptrName(List<int> b) {
  try {
    final qd = (b[4] << 8) | b[5], an = (b[6] << 8) | b[7];
    if (an == 0) return '';
    var p = 12;
    for (var i = 0; i < qd; i++) {
      p = _skipName(b, p) + 4;
    }
    p = _skipName(b, p);
    final type = (b[p] << 8) | b[p + 1];
    p += 10;
    if (type != 12) return '';
    var n = _readName(b, p);
    if (n.endsWith('.local')) n = n.substring(0, n.length - 6);
    return n;
  } catch (_) {
    return '';
  }
}
