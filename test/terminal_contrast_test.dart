import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/src/ui/painter.dart' show ensureContrast;

double _l(Color c) {
  double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _ratio(Color a, Color b) {
  final x = _l(a), y = _l(b);
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

void main() {
  const black = Color(0xFF0A0A0A);
  const white = Color(0xFFF7F7F7);

  test('dark default text on a black panel becomes light', () {
    final c = ensureContrast(const Color(0xFF1F2420), black, 4.5);
    expect(_ratio(c, black), greaterThanOrEqualTo(4.5));
    expect(_l(c), greaterThan(_l(black)));
  });

  test('light default text on a white panel becomes dark', () {
    final c = ensureContrast(const Color(0xFFE0E0E0), white, 4.5);
    expect(_ratio(c, white), greaterThanOrEqualTo(4.5));
    expect(_l(c), lessThan(_l(white)));
  });

  test('readable colours are left alone', () {
    const orange = Color(0xFFF5A623);
    expect(ensureContrast(orange, black, 4.5), orange);
    expect(ensureContrast(black, white, 4.5), black);
  });

  test('ratio 1 turns it off', () {
    const c = Color(0xFF111111);
    expect(ensureContrast(c, black, 1), c);
  });
}
