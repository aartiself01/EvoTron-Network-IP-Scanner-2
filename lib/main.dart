import 'package:flutter/material.dart';
import 'pages_scan.dart';
import 'pages_passive.dart';
import 'pages_tools.dart';

final themeMode = ValueNotifier<ThemeMode>(ThemeMode.dark);

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
        valueListenable: themeMode,
        builder: (_, m, __) => MaterialApp(
          title: 'EvoTron Network IP Scanner',
          debugShowCheckedModeBanner: false,
          themeMode: m,
          theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
          darkTheme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true, brightness: Brightness.dark),
          home: const Shell(),
        ),
      );
}

class Tool {
  final String name;
  final IconData icon;
  final Widget Function() build;
  Tool(this.name, this.icon, this.build);
}

final tools = <Tool>[
  Tool('LAN Scanner', Icons.wifi_find, () => const LanScan()),
  Tool('Passive discovery', Icons.hearing, () => const PassivePage()),
  Tool('Port Scanner', Icons.search, () => const PortScan()),
  Tool('Ping (live)', Icons.network_check, () => const PingPage()),
  Tool('Traceroute', Icons.alt_route, () => const TracePage()),
  Tool('DNS Lookup', Icons.dns, () => const DnsPage()),
  Tool('Whois & IP Geo', Icons.travel_explore, () => const WhoisPage()),
  Tool('Subnet Calculator', Icons.calculate, () => const SubnetPage()),
  Tool('Wake-on-LAN', Icons.power_settings_new, () => const WolPage()),
  Tool('Web / SSL Inspector', Icons.lock_outline, () => const WebPage()),
  Tool('Speed Test', Icons.speed, () => const SpeedPage()),
  Tool('Monitor', Icons.monitor_heart, () => const Monitor()),
  Tool('My Network', Icons.info_outline, () => const MyNetPage()),
];

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int sel = 0;
  final built = <int>{0};

  Widget sidebar(bool drawer) => ListView(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('EvoTron',
                style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1,
                    color: Theme.of(context).colorScheme.primary)),
            const Text('Network IP Scanner', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const Text('IP Tools Suite', style: TextStyle(fontSize: 11, color: Colors.grey)),
          ]),
        ),
        for (var i = 0; i < tools.length; i++)
          ListTile(
            dense: true,
            leading: Icon(tools[i].icon),
            title: Text(tools[i].name),
            selected: i == sel,
            onTap: () {
              setState(() {
                sel = i;
                built.add(i);
              });
              if (drawer) Navigator.pop(context);
            },
          ),
      ]);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 800;
    final body = IndexedStack(
      index: sel,
      children: [for (var i = 0; i < tools.length; i++) built.contains(i) ? tools[i].build() : const SizedBox.shrink()],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text('EvoTron Network IP Scanner  |  ${tools[sel].name}'),
        actions: [
          IconButton(
            tooltip: 'Toggle theme',
            icon: Icon(Theme.of(context).brightness == Brightness.dark ? Icons.light_mode : Icons.dark_mode),
            onPressed: () => themeMode.value =
                Theme.of(context).brightness == Brightness.dark ? ThemeMode.light : ThemeMode.dark,
          ),
        ],
      ),
      drawer: wide ? null : Drawer(child: SafeArea(child: sidebar(true))),
      body: wide
          ? Row(children: [
              SizedBox(width: 230, child: sidebar(false)),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ])
          : body,
    );
  }
}
