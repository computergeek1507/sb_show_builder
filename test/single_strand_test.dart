import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/core/effects.dart';
import 'package:sb_show_builder/core/render.dart';
import 'package:sb_show_builder/core/show.dart';

LayoutModel line(int n) => LayoutModel(
  id: 'x',
  name: 'line',
  source: '',
  displayAs: '',
  xy: Float64List.fromList([
    for (var i = 0; i < n; i++) ...[i / (n - 1), 0.5],
  ]),
  aspect: 20,
);

/// '#' Color 1 (red), 'c' Color 3 (blue), '.' Color 2 (black), '~' other.
String frame(LayoutModel m, double t) {
  final px = ModelRenderer(m).render(FrameTime(0, t, 30, 0.025));
  return [
    for (var i = 0; i < m.nodeCount; i++)
      switch (px[i * 3] << 16 | px[i * 3 + 1] << 8 | px[i * 3 + 2]) {
        0xFF0000 => '#',
        0x0000FF => 'c',
        0 => '.',
        _ => '~',
      },
  ].join();
}

EffectSettings ss({
  String mode = 'chase',
  String type = 'lr',
  int chases = 1,
  int size = 20,
  bool fade = false,
  int band = 2,
  int skip = 3,
  int speed = 128,
}) => EffectSettings(
  effect: 'singleStrand',
  ssMode: mode,
  chaseType: type,
  chases: chases,
  chaseSize: size,
  chaseFade: fade,
  band: band,
  skip: skip,
  speed: speed,
  colors: [0xFF0000, 0, 0x0000FF],
);

void main() {
  test('Left-Right chase moves right and keeps its length', () {
    final m = line(20)..effect = ss();
    final seen = <String>[];
    for (var t = 0.0; t < 30 && seen.length < 12; t += 0.05) {
      final f = frame(m, t);
      if (seen.isEmpty || seen.last != f) seen.add(f);
    }
    // Every frame is one unbroken run of at most 20% (4 px), no stray color.
    for (final f in seen) {
      expect(f, matches(RegExp(r'^\.*#{0,4}\.*$')), reason: f);
    }
    // The run's first lit pixel moves right.
    final firsts = [
      for (final f in seen)
        if (f.contains('#')) f.indexOf('#'),
    ];
    expect(firsts.first, lessThan(firsts.last));
  });

  test('Right-Left mirrors Left-Right', () {
    final lr = line(20)..effect = ss();
    final rl = line(20)..effect = ss(type: 'rl');
    for (final t in [0.4, 1.3, 2.2]) {
      expect(frame(rl, t), frame(lr, t).split('').reversed.join());
    }
  });

  test('From Middle is symmetric; several chases light more', () {
    final m = line(21)..effect = ss(type: 'fromMiddle');
    for (final t in [0.3, 0.9, 1.7]) {
      final f = frame(m, t);
      expect(f, f.split('').reversed.join());
    }
    final one = line(40)..effect = ss(size: 5);
    final four = line(40)..effect = ss(size: 5, chases: 4);
    int lit(String f) => '#'.allMatches(f).length;
    expect(lit(frame(four, 0.5)), greaterThan(lit(frame(one, 0.5))));
  });

  test('3D fade dims the tail', () {
    final m = line(40)..effect = ss(size: 50, fade: true);
    final px = ModelRenderer(m).render(const FrameTime(0, 0.7, 30, 0.025));
    final reds = [
      for (var i = 0; i < 40; i++)
        if (px[i * 3] > 0) px[i * 3],
    ];
    expect(reds.toSet().length, greaterThan(3)); // a gradient, not flat
  });

  test('Skips: bands of Color 1 / Color 3 with gaps, advancing', () {
    final m = line(15)..effect = ss(mode: 'skips', speed: 0);
    expect(frame(m, 0), '##...cc...##...');
    final moving = line(15)..effect = ss(mode: 'skips');
    final frames = {for (var t = 0.0; t < 3; t += 0.05) frame(moving, t)};
    expect(frames.length, greaterThan(1));
  });

  test('settings survive save and load', () {
    final e = ss(mode: 'skips', type: 'dual', chases: 3, band: 4, skip: 1);
    final back = EffectSettings.fromJson(e.toJson());
    expect(back.toJson(), e.toJson());
  });
}
