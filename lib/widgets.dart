import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const mono = TextStyle(fontFamily: 'monospace', fontSize: 13);

Widget pad(List<Widget> kids) => Padding(
    padding: const EdgeInsets.all(12),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: kids));

InputDecoration dec(String label, {String? hint}) =>
    InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder(), isDense: true);

Widget chip(String t) => Chip(label: Text(t), visualDensity: VisualDensity.compact);

void snack(BuildContext c, String m) => ScaffoldMessenger.of(c)
    .showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 3)));

void copy(BuildContext c, String t, [String m = 'Copied']) {
  Clipboard.setData(ClipboardData(text: t));
  snack(c, m);
}

Widget kv(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 90, child: Text(k, style: const TextStyle(color: Colors.grey))),
      Expanded(child: SelectableText(v)),
    ]));

class Out extends StatelessWidget {
  final String text;
  const Out(this.text, {super.key});
  @override
  Widget build(BuildContext c) => SingleChildScrollView(child: SelectableText(text, style: mono));
}

/// Latency sparkline. null values = packet loss (red tick).
class Spark extends StatelessWidget {
  final List<double?> data;
  const Spark(this.data, {super.key});
  @override
  Widget build(BuildContext c) => Container(
        decoration: BoxDecoration(
            border: Border.all(color: Colors.grey.withOpacity(0.4)), borderRadius: BorderRadius.circular(6)),
        child: CustomPaint(
            painter: _SparkPainter(data, Theme.of(c).colorScheme.primary), size: Size.infinite),
      );
}

class _SparkPainter extends CustomPainter {
  final List<double?> d;
  final Color color;
  _SparkPainter(this.d, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final vals = d.whereType<double>().toList();
    if (d.isEmpty) return;
    final maxV = max(vals.isEmpty ? 1.0 : vals.reduce(max) * 1.2, 1.0);
    final step = size.width / max(d.length - 1, 1);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final loss = Paint()
      ..color = Colors.redAccent
      ..strokeWidth = 2;
    final path = Path();
    var started = false;
    for (var i = 0; i < d.length; i++) {
      final x = i * step;
      final v = d[i];
      if (v == null) {
        started = false;
        canvas.drawLine(Offset(x, size.height), Offset(x, size.height - 8), loss);
        continue;
      }
      final y = size.height - (v / maxV) * (size.height - 4) - 2;
      if (!started) {
        path.moveTo(x, y);
        started = true;
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(covariant _SparkPainter o) => true;
}
