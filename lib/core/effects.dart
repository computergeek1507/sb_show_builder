/// WLED-style effects rendered offline into frames.
///
/// Every effect works on a model's nodes in wiring order. A "mapping" decides
/// what 1D position each node gets (wiring order, left-to-right, bottom-to-top
/// or distance from the center), so the usual strip effects also sweep across a
/// 2D prop. Periodic effects are quantised to a whole number of cycles per
/// loop so the 30 s sequence repeats without a visible jump.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'media.dart';
import 'states.dart';

// ── Settings ─────────────────────────────────────────────────────────────────

class EffectSettings {
  EffectSettings({
    this.effect = 'rainbow',
    this.speed = 128,
    this.intensity = 128,
    List<int>? colors,
    this.palette = 'default',
    this.mapping = 'order',
    this.reverse = false,
    this.mediaId,
    this.fit = 'stretch',
    this.stateDef = '',
    this.stateName = '',
    this.stateColors = true,
    this.stateBase = '',
    this.text = '',
    this.textMode = 'left',
    this.textVertical = false,
    this.textX = 128,
    this.textY = 128,
    this.textFont = 'smooth',
    this.ssMode = 'chase',
    this.chaseType = 'lr',
    this.chases = 1,
    this.chaseSize = 10,
    this.chaseFade = false,
    this.band = 3,
    this.skip = 3,
  }) : colors = colors ?? [0xFF0000, 0x000000, 0x0000FF];

  String effect;
  int speed; // 0-255, 0 = frozen
  int intensity; // 0-255, meaning depends on effect (width, density, ...)
  List<int> colors; // 3 x 0xRRGGBB: primary, secondary/background, tertiary
  String palette;
  String mapping; // order | horizontal | vertical | radial
  bool reverse;
  String? mediaId; // MediaClip id for the media effect
  String fit; // how media maps onto the model, see [mediaFits]

  /// The model state definition the State effect shows, and the state in it:
  /// empty lights every state at once, [stateCycle] steps through them.
  String stateDef;
  String stateName;

  /// Use the colors set on the states in xLights, when it has them; off
  /// lights every state in Color 1.
  bool stateColors;

  /// Another state definition lit (all at once) underneath, e.g. the
  /// "Static" full picture an animation's states draw over; '' for none.
  String stateBase;

  /// The Text effect's message, and how it moves; see [textModes].
  String text;
  String textMode;

  /// Stacks the Text effect's message one upright letter per row, so it
  /// reads top to bottom up a narrow or tall prop instead of across a wide
  /// one. The letters themselves are not rotated.
  bool textVertical;

  /// Shifts the Text effect off center: 0-255, 128 = centered. [textX] moves
  /// it left/right; [textY] moves it up/down.
  int textX, textY;

  /// Which glyph set the Text effect draws with; see [textFonts].
  String textFont;

  /// Single Strand (after xLights' effect): 'chase' or 'skips'.
  String ssMode;

  /// Chase: direction, see [chaseTypes]; how many chases; each one's length
  /// as a percent of the line; and whether its tail fades (xLights' "3D
  /// Fade"). Speed sets how fast they go round (xLights' "Rotations").
  String chaseType;
  int chases, chaseSize;
  bool chaseFade;

  /// Skips: [band] lit pixels, then [skip] dark ones, repeating; the
  /// pattern advances one pixel per beat at the speed setting.
  int band, skip;

  Map<String, dynamic> toJson() => {
    'effect': effect,
    'speed': speed,
    'intensity': intensity,
    'colors': colors,
    'palette': palette,
    'mapping': mapping,
    'reverse': reverse,
    'mediaId': ?mediaId,
    'fit': fit,
    if (stateDef.isNotEmpty) 'stateDef': stateDef,
    if (stateName.isNotEmpty) 'stateName': stateName,
    if (!stateColors) 'stateColors': false,
    if (stateBase.isNotEmpty) 'stateBase': stateBase,
    if (text.isNotEmpty) 'text': text,
    'textMode': textMode,
    if (textVertical) 'textVertical': true,
    if (textX != 128) 'textX': textX,
    if (textY != 128) 'textY': textY,
    if (textFont != 'smooth') 'textFont': textFont,
    'ssMode': ssMode,
    'chaseType': chaseType,
    'chases': chases,
    'chaseSize': chaseSize,
    'chaseFade': chaseFade,
    'band': band,
    'skip': skip,
  };

  factory EffectSettings.fromJson(Map<String, dynamic> j) => EffectSettings(
    effect: effectById(j['effect'] as String? ?? '').id,
    speed: (j['speed'] as num? ?? 128).toInt().clamp(0, 255),
    intensity: (j['intensity'] as num? ?? 128).toInt().clamp(0, 255),
    colors: [
      for (final c in [
        ...(j['colors'] as List? ?? const [0xFF0000, 0, 0x0000FF]),
        0,
        0,
        0,
      ].take(3))
        (c as num).toInt() & 0xFFFFFF,
    ],
    palette: palettes.containsKey(j['palette'])
        ? j['palette'] as String
        : 'default',
    mapping: mappings.containsKey(j['mapping'])
        ? j['mapping'] as String
        : 'order',
    reverse: j['reverse'] == true,
    mediaId: j['mediaId'] as String?,
    fit: mediaFits.containsKey(j['fit']) ? j['fit'] as String : 'stretch',
    stateDef: j['stateDef'] as String? ?? '',
    stateName: j['stateName'] as String? ?? '',
    stateColors: j['stateColors'] != false,
    stateBase: j['stateBase'] as String? ?? '',
    text: j['text'] as String? ?? '',
    textMode: textModes.containsKey(j['textMode'])
        ? j['textMode'] as String
        : 'left',
    textVertical: j['textVertical'] == true,
    textX: (j['textX'] as num? ?? 128).toInt().clamp(0, 255),
    textY: (j['textY'] as num? ?? 128).toInt().clamp(0, 255),
    textFont: textFonts.containsKey(j['textFont'])
        ? j['textFont'] as String
        : 'smooth',
    ssMode: j['ssMode'] == 'skips' ? 'skips' : 'chase',
    chaseType: chaseTypes.containsKey(j['chaseType'])
        ? j['chaseType'] as String
        : 'lr',
    chases: (j['chases'] as num? ?? 1).toInt().clamp(1, 20),
    chaseSize: (j['chaseSize'] as num? ?? 10).toInt().clamp(1, 100),
    chaseFade: j['chaseFade'] == true,
    band: (j['band'] as num? ?? 3).toInt().clamp(1, 50),
    skip: (j['skip'] as num? ?? 3).toInt().clamp(0, 50),
  );

  EffectSettings copy() => EffectSettings.fromJson(toJson());
}

/// How the Text effect's message moves across the model.
const textModes = {
  'static': 'Static',
  'left': 'Scroll left',
  'right': 'Scroll right',
  'up': 'Scroll up',
  'down': 'Scroll down',
};

/// Glyph sets the Text effect can draw with.
const textFonts = {
  'smooth': 'Smooth',
  'pixel': 'Pixel (Tom Thumb)',
  'picopixel': 'Pixel, narrow (Picopixel)',
  'block5x7': 'Pixel, bold (5x7, caps)',
};

const mappings = {
  'order': 'Wiring order',
  'horizontal': 'Left → right',
  'vertical': 'Bottom → top',
  'radial': 'Center → out',
};

/// Single Strand chase directions, as xLights names them.
const chaseTypes = {
  'lr': 'Left-Right',
  'rl': 'Right-Left',
  'bounceL': 'Bounce from Left',
  'bounceR': 'Bounce from Right',
  'dual': 'Dual Chase',
  'fromMiddle': 'From Middle',
  'toMiddle': 'To Middle',
};

const mediaFits = {
  'stretch': 'Stretch to model',
  'fit': 'Fit (keep shape)',
  'fill': 'Fill (crop)',
  'layout': 'Across whole layout',
};

// ── Geometry handed to an effect ─────────────────────────────────────────────

class EffectInput {
  EffectInput._(
    this.n,
    this.p,
    this.k,
    this.len,
    this.x,
    this.y,
    this.sx,
    this.sy,
    this.aspect,
    this.col,
    this.cols,
    this.row,
    this.rows,
  );

  final int n; // node count
  final Float64List p; // mapped position 0..1 per node
  final Int32List k; // discrete index along the mapping, 0..len-1
  final int len; // distinct positions along the mapping
  final Float64List x, y; // normalised node position (y down)
  final Float64List sx, sy; // node position on the whole stage, 0..1
  final double aspect; // model width / height as placed

  /// Node position as a whole-pixel grid cell, for effects (Text) that need
  /// the model's own resolution rather than a continuous 0..1 position: the
  /// rank of each node's (rounded) x among the distinct x's seen, and
  /// likewise for y. For a Matrix model this is exactly its column/row; for
  /// other shapes it is only an approximation.
  final Int32List col, row;
  final int cols, rows;

  /// Rank of each (rounded) value in [v] among the distinct values seen, and
  /// how many distinct values there are.
  static (Int32List, int) _rankOf(Float64List v) {
    final n = v.length;
    final keys = [for (var i = 0; i < n; i++) (v[i] * 1000).round()];
    final distinct = keys.toSet().toList()..sort();
    final rank = {for (var i = 0; i < distinct.length; i++) distinct[i]: i};
    final r = Int32List(n);
    for (var i = 0; i < n; i++) {
      r[i] = rank[keys[i]]!;
    }
    return (r, math.max(1, distinct.length));
  }

  /// [xy] is x0,y0,x1,y1,... normalised to 0..1 with y pointing down.
  /// [stage] is the model's box on the stage as fractions of the stage.
  factory EffectInput.build(
    Float64List xy,
    String mapping,
    bool reverse, {
    double aspect = 1,
    (double, double, double, double) stage = (0, 0, 1, 1),
  }) {
    final n = xy.length ~/ 2;
    final x = Float64List(n), y = Float64List(n), p = Float64List(n);
    for (var i = 0; i < n; i++) {
      x[i] = xy[i * 2];
      y[i] = xy[i * 2 + 1];
    }
    for (var i = 0; i < n; i++) {
      p[i] = switch (mapping) {
        'horizontal' => x[i],
        'vertical' => 1 - y[i],
        'radial' => math.min(
          1.0,
          math.sqrt(math.pow(x[i] - .5, 2) + math.pow(y[i] - .5, 2)) / 0.7071,
        ),
        _ => n > 1 ? i / (n - 1) : 0.0,
      };
      if (reverse) p[i] = 1 - p[i];
    }
    // Discrete index: rank of each distinct (rounded) position.
    final (k, len) = _rankOf(p);
    final (col, cols) = _rankOf(x);
    final (row, rows) = _rankOf(y);
    final (sl, st, sw, sh) = stage;
    final sx = Float64List(n), sy = Float64List(n);
    for (var i = 0; i < n; i++) {
      sx[i] = sl + x[i] * sw;
      sy[i] = st + y[i] * sh;
    }
    return EffectInput._(
      n,
      p,
      k,
      len,
      x,
      y,
      sx,
      sy,
      aspect,
      col,
      cols,
      row,
      rows,
    );
  }
}

/// Time of one frame. [t] seconds into a loop of [loop] seconds.
class FrameTime {
  const FrameTime(this.frame, this.t, this.loop, this.dt);
  final int frame;
  final double t, loop, dt;
}

// ── Color helpers ───────────────────────────────────────────────────────────

int _r(int c) => (c >> 16) & 0xFF;
int _g(int c) => (c >> 8) & 0xFF;
int _b(int c) => c & 0xFF;

int mix(int a, int b, double f) {
  f = f.clamp(0.0, 1.0);
  int ch(int x, int y) => (x + (y - x) * f).round();
  return ch(_r(a), _r(b)) << 16 | ch(_g(a), _g(b)) << 8 | ch(_b(a), _b(b));
}

int scale(int c, double f) => mix(0, c, f);

int addSat(int a, int b) =>
    math.min(255, _r(a) + _r(b)) << 16 |
    math.min(255, _g(a) + _g(b)) << 8 |
    math.min(255, _b(a) + _b(b));

int hsv(double h, [double s = 1, double v = 1]) {
  h = (h % 1.0) * 6;
  final i = h.floor(), f = h - i;
  final p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
  final (r, g, b) = switch (i) {
    0 => (v, t, p),
    1 => (q, v, p),
    2 => (p, v, t),
    3 => (p, q, v),
    4 => (t, p, v),
    _ => (v, p, q),
  };
  return (r * 255).round() << 16 | (g * 255).round() << 8 | (b * 255).round();
}

double _fract(double v) => v - v.floorToDouble();

/// Integer hash → 0..1. Stateless randomness keeps preview and export identical.
double hash01(int a, [int b = 0, int c = 0]) {
  var h = (a * 374761393 + b * 668265263 + c * 2147483647) & 0x7FFFFFFF;
  h = ((h ^ (h >> 13)) * 1274126177) & 0x7FFFFFFF;
  h ^= h >> 16;
  return (h & 0xFFFFFF) / 0x1000000;
}

// ── Palettes ─────────────────────────────────────────────────────────────────

/// Gradient stops as (position 0..1, color). Color stop values below 0 are
/// placeholders for the effect's color slots: -1 = color 1, -2 = 2, -3 = 3.
const Map<String, (String, List<(double, int)>)> palettes = {
  'default': ('Default', []),
  'color1': ('Color 1', [(0, -1), (1, -1)]),
  'colors12': ('Colors 1 & 2', [(0, -1), (.5, -2), (1, -1)]),
  'colors123': ('Colors 1, 2 & 3', [(0, -1), (.33, -2), (.67, -3), (1, -1)]),
  'rainbow': ('Rainbow', []),
  'party': (
    'Party',
    [
      (0, 0x5500AB),
      (.2, 0x84007C),
      (.4, 0xB5004B),
      (.55, 0xE50019),
      (.7, 0xE81700),
      (.85, 0xAB7700),
      (1, 0x5500AB),
    ],
  ),
  'ocean': (
    'Ocean',
    [
      (0, 0x000040),
      (.3, 0x0040A0),
      (.55, 0x00A0C0),
      (.75, 0x40E0D0),
      (1, 0x000040),
    ],
  ),
  'forest': (
    'Forest',
    [
      (0, 0x006400),
      (.3, 0x228B22),
      (.6, 0x9ACD32),
      (.8, 0x6B8E23),
      (1, 0x006400),
    ],
  ),
  'lava': (
    'Lava',
    [
      (0, 0x000000),
      (.3, 0x800000),
      (.55, 0xFF0000),
      (.75, 0xFFA500),
      (.9, 0xFFFFFF),
      (1, 0x000000),
    ],
  ),
  'heat': (
    'Heat',
    [(0, 0x000000), (.35, 0xFF0000), (.7, 0xFFC800), (1, 0xFFFFFF)],
  ),
  'sunset': (
    'Sunset',
    [
      (0, 0x780000),
      (.25, 0xB31600),
      (.5, 0xFF6800),
      (.7, 0xA7166F),
      (.85, 0x64009A),
      (1, 0x780000),
    ],
  ),
  'ice': (
    'Ice',
    [
      (0, 0x000020),
      (.4, 0x0040FF),
      (.7, 0x80C0FF),
      (.9, 0xFFFFFF),
      (1, 0x000020),
    ],
  ),
  'candy': (
    'Candy cane',
    [
      (0, 0xFF0000),
      (.25, 0xFF0000),
      (.26, 0xFFFFFF),
      (.5, 0xFFFFFF),
      (.51, 0xFF0000),
      (.75, 0xFF0000),
      (.76, 0xFFFFFF),
      (1, 0xFFFFFF),
    ],
  ),
};

class Pal {
  Pal(String id, List<int> colors) {
    if (id == 'rainbow') {
      _rainbow = true;
      return;
    }
    final stops = palettes[id]?.$2 ?? const [];
    _stops = [for (final (p, c) in stops) (p, c < 0 ? colors[-c - 1] : c)];
    if (_stops.isEmpty) _rainbow = true;
  }

  bool _rainbow = false;
  List<(double, int)> _stops = const [];

  /// Color at [pos], wrapping.
  int at(double pos) {
    pos = _fract(pos);
    if (_rainbow) return hsv(pos);
    for (var i = 1; i < _stops.length; i++) {
      final (p1, c1) = _stops[i];
      if (pos <= p1) {
        final (p0, c0) = _stops[i - 1];
        return mix(c0, c1, p1 == p0 ? 0 : (pos - p0) / (p1 - p0));
      }
    }
    return _stops.last.$2;
  }
}

// ── Effect plumbing ──────────────────────────────────────────────────────────

class Ctx {
  Ctx(this.g, this.s, this.f, this.out, this.pal, [this.media]);
  final EffectInput g;
  final EffectSettings s;
  final FrameTime f;
  final Uint8List out;
  final Pal pal;
  final MediaClip? media;

  /// The model's state definitions, for the State effect.
  List<StateDef> states = const [];

  int get c1 => s.colors[0];
  int get c2 => s.colors[1];
  int get c3 => s.colors[2];
  double get speed01 => s.speed / 255;
  double get int01 => s.intensity / 255;

  /// Cycles elapsed at a rate of [hz] at full speed setting. The rate is
  /// rounded so a whole number of cycles fits in one loop.
  double cycles([double mult = 1]) {
    if (s.speed == 0) return 0;
    final hz = 0.03 * math.pow(100, speed01) * mult; // 0.03 .. 3 Hz
    final n = math.max(1, (hz * f.loop).round());
    return f.t * n / f.loop;
  }

  double phase([double mult = 1]) => _fract(cycles(mult));

  /// Whole cycles elapsed, wrapped so the count restarts with the loop. Use it
  /// to seed per-cycle randomness.
  int cycleIndex([double mult = 1]) {
    if (s.speed == 0) return 0;
    final hz = 0.03 * math.pow(100, speed01) * mult;
    final n = math.max(1, (hz * f.loop).round());
    return cycles(mult).floor() % n;
  }

  void set(int i, int c) {
    out[i * 3] = _r(c);
    out[i * 3 + 1] = _g(c);
    out[i * 3 + 2] = _b(c);
  }

  int get(int i) => out[i * 3] << 16 | out[i * 3 + 1] << 8 | out[i * 3 + 2];

  void fill(int c) {
    for (var i = 0; i < g.n; i++) {
      set(i, c);
    }
  }
}

abstract class Effect {
  void render(Ctx c);
}

class _Fn extends Effect {
  _Fn(this.fn);
  final void Function(Ctx) fn;
  @override
  void render(Ctx c) => fn(c);
}

class EffectInfo {
  const EffectInfo(
    this.id,
    this.name,
    this.make, {
    this.defaultPalette = 'color1',
    this.intensityLabel = 'Intensity',
    this.colorSlots = const [0, 1],
    this.usesPalette = true,
  });
  final String id, name;
  final Effect Function() make;
  final String defaultPalette;
  final String intensityLabel;

  /// Color slots (0 = Color 1, 1 = Color 2, 2 = Color 3) the effect reads
  /// itself. Its palette may pull in more; see [usedColorSlots].
  final List<int> colorSlots;

  /// Whether the effect draws from its palette at all.
  final bool usesPalette;
}

/// Color slots [e] actually shows: the effect's own, plus any its palette
/// refers to (e.g. "Colors 1, 2 & 3" pulls in Color 3).
Set<int> usedColorSlots(EffectSettings e) {
  final info = effectById(e.effect);
  final used = {...info.colorSlots};
  if (info.usesPalette) {
    final id = e.palette == 'default' ? info.defaultPalette : e.palette;
    for (final (_, c) in palettes[id]?.$2 ?? const <(double, int)>[]) {
      if (c < 0) used.add(-c - 1);
    }
  }
  return used;
}

EffectInfo effectById(String id) =>
    effects.firstWhere((e) => e.id == id, orElse: () => effects.first);

// ── Effects ──────────────────────────────────────────────────────────────────

final List<EffectInfo> effects = [
  EffectInfo(
    'solid',
    'Solid',
    () => _Fn((c) {
      for (var i = 0; i < c.g.n; i++) {
        c.set(i, c.s.palette == 'default' ? c.c1 : c.pal.at(c.g.p[i]));
      }
    }),
    colorSlots: const [0],
  ),

  EffectInfo(
    'blink',
    'Blink',
    () => _Fn((c) {
      // Each blink shows the next color: 1, 2, 3, 1, ... One cycle at a third
      // of the rate is three blinks, so the loop always ends on a whole set.
      final step = (c.phase(2 / 3) * 3).floor().clamp(0, 2);
      c.fill(c.s.colors[step]);
    }),
    intensityLabel: '—',
    colorSlots: const [0, 1, 2],
    usesPalette: false,
  ),

  EffectInfo(
    'strobe',
    'Strobe',
    () => _Fn((c) {
      final on = c.phase(8) < 0.04 + 0.2 * c.int01;
      c.fill(on ? c.c1 : c.c2);
    }),
    intensityLabel: 'Flash length',
    usesPalette: false,
  ),

  EffectInfo(
    'breathe',
    'Breathe',
    () => _Fn((c) {
      final v = 0.5 - 0.5 * math.cos(2 * math.pi * c.phase());
      c.fill(mix(c.c2, c.c1, 0.05 + 0.95 * v));
    }),
    intensityLabel: '—',
    usesPalette: false,
  ),

  EffectInfo(
    'fade',
    'Fade',
    () => _Fn((c) {
      final ph = c.phase();
      final tri = ph < .5 ? ph * 2 : 2 - ph * 2;
      c.fill(mix(c.c1, c.c2, tri));
    }),
    intensityLabel: '—',
    usesPalette: false,
  ),

  EffectInfo(
    'wipe',
    'Color Wipe',
    () => _Fn((c) {
      final ph = c.phase();
      for (var i = 0; i < c.g.n; i++) {
        final p = c.g.p[i];
        final first = ph < .5;
        final edge = first ? ph * 2 : ph * 2 - 1;
        final lit = p <= edge;
        c.set(i, first ? (lit ? c.c1 : c.c2) : (lit ? c.c2 : c.c1));
      }
    }),
    intensityLabel: '—',
    usesPalette: false,
  ),

  EffectInfo(
    'scan',
    'Scanner',
    () => _Fn((c) {
      final ph = c.phase();
      final eye = ph < .5 ? ph * 2 : 2 - ph * 2;
      final w = 0.02 + 0.25 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final d = (c.g.p[i] - eye).abs();
        c.set(
          i,
          mix(
            c.c2,
            c.s.palette == 'default' ? c.c1 : c.pal.at(eye),
            math.max(0, 1 - d / w),
          ),
        );
      }
    }),
    intensityLabel: 'Eye width',
  ),

  EffectInfo(
    'colorloop',
    'Colorloop',
    () => _Fn((c) {
      final col = c.pal.at(c.phase(0.5));
      c.fill(scale(col, 0.4 + 0.6 * c.int01));
    }),
    defaultPalette: 'rainbow',
    intensityLabel: 'Saturation',
    colorSlots: const <int>[],
  ),

  EffectInfo(
    'rainbow',
    'Rainbow',
    () => _Fn((c) {
      final ph = c.phase();
      final reps = 0.5 + 4 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        c.set(i, c.pal.at(c.g.p[i] * reps - ph));
      }
    }),
    defaultPalette: 'rainbow',
    intensityLabel: 'Size',
    colorSlots: const <int>[],
  ),

  EffectInfo(
    'palette',
    'Palette',
    () => _Fn((c) {
      final ph = c.phase(0.5);
      final reps = 0.25 + 2 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        c.set(i, c.pal.at(c.g.p[i] * reps - ph));
      }
    }),
    defaultPalette: 'party',
    intensityLabel: 'Size',
    colorSlots: const <int>[],
  ),

  EffectInfo(
    'theater',
    'Theater Chase',
    () => _Fn((c) {
      final gap = 2 + (c.int01 * 6).round();
      final step = (c.cycles(4) * gap).floor();
      for (var i = 0; i < c.g.n; i++) {
        final on = (c.g.k[i] + step) % gap == 0;
        c.set(
          i,
          on ? (c.s.palette == 'default' ? c.c1 : c.pal.at(c.g.p[i])) : c.c2,
        );
      }
    }),
    intensityLabel: 'Gap',
  ),

  EffectInfo(
    'running',
    'Running Lights',
    () => _Fn((c) {
      final ph = c.phase();
      final waves = 1 + 15 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final v = 0.5 + 0.5 * math.sin(2 * math.pi * (c.g.p[i] * waves - ph));
        c.set(
          i,
          mix(c.c2, c.s.palette == 'default' ? c.c1 : c.pal.at(c.g.p[i]), v),
        );
      }
    }),
    intensityLabel: 'Wave count',
  ),

  EffectInfo(
    'twinkle',
    'Twinkle',
    () => _Fn((c) {
      final base = c.cycles(0.5);
      final density = 0.1 + 0.9 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        if (hash01(i, 7) > density) {
          c.set(i, c.c2);
          continue;
        }
        final mult = 1 + (hash01(i, 3) * 3).floor(); // integer → still loops
        final v = math.max(
          0.0,
          math.sin(2 * math.pi * (base * mult + hash01(i, 5))),
        );
        final col = c.s.palette == 'default' ? c.c1 : c.pal.at(hash01(i, 11));
        c.set(i, mix(c.c2, col, v * v));
      }
    }),
    intensityLabel: 'Density',
  ),

  EffectInfo(
    'sparkle',
    'Sparkle',
    () => _Fn((c) {
      final step = c.cycleIndex(10);
      final chance = 0.005 + 0.15 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final bg = c.s.palette == 'default' ? c.c2 : c.pal.at(c.g.p[i]);
        c.set(i, hash01(i, step, 1) < chance ? c.c1 : bg);
      }
    }),
    intensityLabel: 'Density',
  ),

  EffectInfo(
    'dissolve',
    'Dissolve',
    () => _Fn((c) {
      // Each node switches to color 1 at a random time in the first half of the
      // cycle and back in the second half.
      final ph = c.phase(0.5);
      final spread = 0.1 + 0.4 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final on = 0.5 - spread + hash01(i, 21) * spread;
        final off = 1 - spread + hash01(i, 22) * spread;
        c.set(i, ph >= on && ph < off ? c.c1 : c.c2);
      }
    }),
    intensityLabel: 'Spread',
    usesPalette: false,
  ),

  EffectInfo(
    'fire',
    'Fire 2012',
    _Fire.new,
    defaultPalette: 'heat',
    intensityLabel: 'Sparking',
    colorSlots: const <int>[],
  ),

  EffectInfo('meteor', 'Meteor', _Meteor.new, intensityLabel: 'Trail length'),

  EffectInfo(
    'sinelon',
    'Sinelon',
    () => _Fn((c) {
      final head = 0.5 + 0.5 * math.sin(2 * math.pi * c.phase());
      final w = 0.01 + 0.15 * c.int01;
      final col = c.s.palette == 'default' ? c.c1 : c.pal.at(c.phase(0.25));
      for (var i = 0; i < c.g.n; i++) {
        final d = (c.g.p[i] - head).abs();
        c.set(i, mix(c.c2, col, math.exp(-d / w)));
      }
    }),
    intensityLabel: 'Glow width',
  ),

  EffectInfo(
    'juggle',
    'Juggle',
    () => _Fn((c) {
      final base = c.cycles(0.5);
      final dots = 2 + (c.int01 * 8).round();
      final w = 0.015 + 0.03 / dots;
      for (var i = 0; i < c.g.n; i++) {
        var col = c.c2;
        for (var d = 0; d < dots; d++) {
          final pos = 0.5 + 0.5 * math.sin(2 * math.pi * base * (d + 1) + d);
          final v = math.exp(-(c.g.p[i] - pos).abs() / w);
          if (v > 0.02) col = addSat(col, scale(c.pal.at(d / dots), v));
        }
        c.set(i, col);
      }
    }),
    defaultPalette: 'rainbow',
    intensityLabel: 'Dots',
    colorSlots: const [1],
  ),

  EffectInfo(
    'lightning',
    'Lightning',
    () => _Fn((c) {
      final n = c.cycleIndex(0.5);
      final ph = c.phase(0.5);
      final start = hash01(n, 31) * 0.5;
      final flashes = 1 + (hash01(n, 32) * 3).floor();
      var v = 0.0;
      for (var k = 0; k < flashes; k++) {
        final at = start + k * 0.04;
        if (ph >= at && ph < at + 0.02 + 0.03 * c.int01) v = k == 0 ? 0.4 : 1.0;
      }
      final a = hash01(n, 33), b = a + 0.2 + hash01(n, 34) * 0.8;
      for (var i = 0; i < c.g.n; i++) {
        final p = c.g.p[i];
        c.set(i, v > 0 && p >= a && p <= b ? scale(c.c1, v) : c.c2);
      }
    }),
    intensityLabel: 'Flash length',
    usesPalette: false,
  ),

  EffectInfo(
    'candle',
    'Candle',
    () => _Fn((c) {
      // Periodic value noise: lattice of m points per loop, so it repeats.
      final m = math.max(1, (c.f.loop * (0.5 + 10 * c.speed01)).round());
      final x = c.s.speed == 0 ? 0.0 : c.f.t / c.f.loop * m;
      final x0 = x.floor(), fr = x - x0;
      final sm = fr * fr * (3 - 2 * fr);
      final depth = 0.15 + 0.7 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final seed = c.s.mapping == 'order'
            ? 0
            : i; // whole-prop flicker in wiring order
        final a = hash01(x0 % m, seed, 41), b = hash01((x0 + 1) % m, seed, 41);
        final v = 1 - depth * (a + (b - a) * sm);
        c.set(
          i,
          scale(c.s.palette == 'default' ? c.c1 : c.pal.at(c.g.p[i]), v),
        );
      }
    }),
    intensityLabel: 'Flicker depth',
    colorSlots: const [0],
  ),

  EffectInfo(
    'plasma',
    'Plasma',
    () => _Fn((c) {
      final a = 2 * math.pi * c.cycles(0.5);
      final sc = 2 + 10 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final x = c.g.x[i] * sc, y = c.g.y[i] * sc;
        final v =
            math.sin(x + a) +
            math.sin(y * 1.3 - a) +
            math.sin((x + y) * 0.7 + 2 * a);
        c.set(i, c.pal.at(v / 6 + 0.5));
      }
    }),
    defaultPalette: 'rainbow',
    intensityLabel: 'Scale',
    colorSlots: const <int>[],
  ),

  EffectInfo(
    'text',
    'Text',
    _Text.new,
    intensityLabel: 'Size',
    colorSlots: const [0, 1],
    usesPalette: false,
  ),

  EffectInfo(
    'media',
    'Image / GIF / Video',
    () => _Fn(_renderMedia),
    intensityLabel: '—',
    colorSlots: const <int>[],
    usesPalette: false,
  ),

  EffectInfo(
    'state',
    'State (from xModel)',
    () => _Fn(_renderState),
    intensityLabel: '—',
    colorSlots: const [0],
    usesPalette: false,
  ),

  EffectInfo(
    'singleStrand',
    'Single Strand (xLights)',
    () => _Fn(_renderSingleStrand),
    intensityLabel: '—',
    colorSlots: const [0, 1, 2],
  ),

  EffectInfo(
    'wave',
    'Color Waves',
    () => _Fn((c) {
      final ph = c.phase(0.5);
      final reps = 0.5 + 3 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final p = c.g.p[i];
        final v = 0.5 + 0.5 * math.sin(2 * math.pi * (p * reps * 2 - ph * 2));
        c.set(i, scale(c.pal.at(p * reps - ph), 0.15 + 0.85 * v));
      }
    }),
    defaultPalette: 'ocean',
    intensityLabel: 'Size',
    colorSlots: const <int>[],
  ),
];

/// xLights' Single Strand effect along the line (the Direction setting picks
/// which way the "line" runs on a 2D prop).
///
/// Chase: [EffectSettings.chases] chases, each [EffectSettings.chaseSize]
/// percent of the line, going round at the speed setting in the chosen
/// [chaseTypes] pattern; Color 1 (or the palette across each chase, when one
/// is chosen), with an optional fading tail, over Color 2.
///
/// Skips: [EffectSettings.band] lit pixels then [EffectSettings.skip] in
/// Color 2, repeating, the bands alternating Colors 1 and 3, advancing one
/// pixel per beat.
void _renderSingleStrand(Ctx c) {
  final s = c.s;
  final bg = c.c2;
  if (s.ssMode == 'skips') {
    final period = s.band + s.skip;
    final shift = s.speed == 0 ? 0 : c.cycles(4).floor();
    for (var i = 0; i < c.g.n; i++) {
      final k = c.g.k[i] - shift;
      final inPeriod = k % period;
      final bandNo = (k / period).floor();
      c.set(i, inPeriod < s.band ? (bandNo.isEven ? c.c1 : c.c3) : bg);
    }
    return;
  }

  final size = s.chaseSize / 100;
  final n = s.chases;
  final ph = c.phase();
  final usePal = s.palette != 'default';
  // Bouncing chases go there and back in one cycle; the rest start again.
  final bounce = s.chaseType == 'bounceL' || s.chaseType == 'bounceR';
  for (var i = 0; i < c.g.n; i++) {
    var x = c.g.p[i];
    switch (s.chaseType) {
      case 'rl' || 'bounceR':
        x = 1 - x;
      case 'fromMiddle':
        x = (x - .5).abs() * 2;
      case 'toMiddle':
        x = 1 - (x - .5).abs() * 2;
      case 'dual':
        x = math.min(x, 1 - x) * 2;
    }
    // How far behind a chase's head this pixel is, 0 (head) .. size (tail);
    // the nearest chase wins.
    var best = double.infinity;
    var bestChase = 0;
    for (var j = 0; j < n; j++) {
      final double head;
      if (bounce) {
        // Head sweeps 0 → 1 + size → 0, so the chase fully leaves each end.
        final t = _fract(ph + j / n);
        final tri = t < .5 ? t * 2 : 2 - t * 2;
        head = tri * (1 + size);
      } else {
        head = _fract(ph + j / n) * (1 + size);
      }
      // The head runs on past the end by [size], so a chase leaves fully
      // before it starts again: no wrapping round.
      final d = head - x;
      if (d >= 0 && d < size && d < best) {
        best = d;
        bestChase = j;
      }
    }
    if (best == double.infinity) {
      c.set(i, bg);
      continue;
    }
    final along = size <= 0 ? 0.0 : best / size; // 0 head .. 1 tail
    final col = usePal ? c.pal.at(along + bestChase / n) : c.c1;
    c.set(i, s.chaseFade ? mix(bg, col, 1 - along) : col);
  }
}

/// [EffectSettings.stateName] that steps through the states one at a time.
const stateCycle = '<cycle>';

/// [EffectSettings.stateBase] for drawing over nothing; '' picks one
/// automatically (see [stateBaseOf]).
const stateNoBase = '<none>';

/// The model state definition [s] names: the one called [EffectSettings.stateDef],
/// else the model's first.
StateDef? stateDefOf(List<StateDef> defs, EffectSettings s) {
  for (final d in defs) {
    if (d.name == s.stateDef) return d;
  }
  return defs.isEmpty ? null : defs.first;
}

/// Whether [d] only switches pixels off when drawn with [s]: every state is
/// black (an xLights animation meant to go over a full picture).
bool _onlyBlack(StateDef d, EffectSettings s) =>
    s.stateColors &&
    d.customColors &&
    d.states.every((st) {
      final c = st.color;
      return c != null && (c >> 16) + (c >> 8 & 255) + (c & 255) < 24;
    });

/// The definition drawn under the State effect's: the one named by
/// [EffectSettings.stateBase]; none for [stateNoBase]; and when it is ''
/// (automatic), none unless the chosen definition only switches pixels off,
/// then "Static" if the model has it, else its largest definition that
/// lights something.
StateDef? stateBaseOf(List<StateDef> defs, EffectSettings s) {
  final def = stateDefOf(defs, s);
  if (def == null || s.stateBase == stateNoBase) return null;
  for (final d in defs) {
    if (d.name == s.stateBase && d != def) return d;
  }
  if (!_onlyBlack(def, s)) return null;
  final lit = [
    for (final d in defs)
      if (d != def && !_onlyBlack(d, s)) d,
  ];
  if (lit.isEmpty) return null;
  for (final d in lit) {
    if (d.name.trim().toLowerCase() == 'static') return d;
  }
  int size(StateDef d) => d.states.fold(0, (n, st) => n + st.nodes.length);
  return lit.reduce((a, b) => size(b) > size(a) ? b : a);
}

/// Lights the nodes of the chosen model state, in its own color when the
/// definition has custom colors and [EffectSettings.stateColors] is on, else
/// Color 1. States are chosen by name, so every `sN` with that name lights
/// together. No name lights them all at once (a later state wins where they
/// share nodes); [stateCycle] steps through [StateDef.cycle], one per beat at
/// the speed setting. [EffectSettings.stateBase] is drawn underneath.
void _renderState(Ctx c) {
  c.fill(0);
  final def = stateDefOf(c.states, c.s);
  if (def == null || def.states.isEmpty) return;
  void draw(StateDef d, Iterable<ModelState> states) {
    for (final st in states) {
      final own = c.s.stateColors && d.customColors && st.color != null;
      final color = own ? st.color! : c.c1;
      for (final i in st.nodes) {
        if (i < c.g.n) c.set(i, color);
      }
    }
  }

  // The base picture first; the chosen states (black ones too) draw over it.
  final base = stateBaseOf(c.states, c.s);
  if (base != null) draw(base, base.states);
  if (c.s.stateName.isEmpty) {
    draw(def, def.states);
  } else if (c.s.stateName == stateCycle) {
    // Count as far as any of the model's definitions does, so a sparse one
    // (only 1 and 3) keeps the same beat as the rest.
    (int, int)? range;
    for (final d in c.states) {
      final r = d.numberRange;
      if (r == null) continue;
      range = range == null
          ? r
          : (
              r.$1 < range.$1 ? r.$1 : range.$1,
              r.$2 > range.$2 ? r.$2 : range.$2,
            );
    }
    final steps = def.cycle(range);
    final step = steps[c.cycles(2).floor() % steps.length];
    if (step.isNotEmpty) draw(def, def.named(step));
  } else {
    draw(def, def.named(c.s.stateName));
  }
}

/// Samples the clip at each node. Speed 128 plays at the clip's own rate
/// (0.25x .. 4x either side); the rate is nudged so a whole number of plays
/// fits the loop, which keeps the sequence seamless.
void _renderMedia(Ctx c) {
  final m = c.media;
  if (m == null) {
    c.fill(0);
    return;
  }
  var ms = 0;
  if (m.animated && c.s.speed > 0) {
    final rate = math.pow(2, (c.s.speed - 128) / 64);
    final plays = math.max(1, (c.f.loop * 1000 * rate / m.durationMs).round());
    ms = (c.f.t / c.f.loop * plays * m.durationMs).floor();
  }
  final frame = m.frameAt(ms);
  final w = m.width, h = m.height;
  final a = c.g.aspect, ma = m.aspect;
  for (var i = 0; i < c.g.n; i++) {
    var u = c.g.x[i], v = c.g.y[i];
    switch (c.s.fit) {
      case 'layout':
        u = c.g.sx[i];
        v = c.g.sy[i];
      case 'fit':
        if (ma > a) {
          v = (v - (1 - a / ma) / 2) / (a / ma);
        } else {
          u = (u - (1 - ma / a) / 2) / (ma / a);
        }
      case 'fill':
        if (ma > a) {
          u = (1 - a / ma) / 2 + u * (a / ma);
        } else {
          v = (1 - ma / a) / 2 + v * (ma / a);
        }
    }
    if (u < 0 || u > 1 || v < 0 || v > 1) {
      c.set(i, 0);
      continue;
    }
    final px = math.min(w - 1, (u * w).floor()),
        py = math.min(h - 1, (v * h).floor());
    final o = (py * w + px) * 3;
    c.set(i, frame[o] << 16 | frame[o + 1] << 8 | frame[o + 2]);
  }
}

// ── Stateful effects ─────────────────────────────────────────────────────────

/// Classic Fire2012 (Mark Kriegsman) along the mapping. The fire rises from
/// position 0, so in "Bottom → top" mapping it burns upwards.
class _Fire extends Effect {
  Float64List _heat = Float64List(0);
  final _rnd = math.Random(2012);
  double _acc = 0;

  @override
  void render(Ctx c) {
    final len = c.g.len;
    if (_heat.length != len) _heat = Float64List(len);
    // Simulation steps per second scale with speed (~15..90).
    _acc += c.f.dt * (15 + 75 * c.speed01);
    while (_acc >= 1) {
      _acc -= 1;
      final cooling = 55 * 10 / math.max(len, 10) + 2;
      for (var i = 0; i < len; i++) {
        _heat[i] = math.max(0, _heat[i] - _rnd.nextDouble() * cooling);
      }
      for (var i = len - 1; i >= 2; i--) {
        _heat[i] = (_heat[i - 1] + _heat[i - 2] * 2) / 3;
      }
      if (_rnd.nextDouble() < 0.2 + 0.7 * c.int01) {
        final y = _rnd.nextInt(math.max(1, math.min(7, len)));
        _heat[y] = math.min(255, _heat[y] + 160 + _rnd.nextInt(95));
      }
    }
    for (var i = 0; i < c.g.n; i++) {
      final h = _heat[c.g.k[i]] / 255;
      c.set(i, c.pal.at(math.min(h, 0.999) * 0.999));
    }
  }
}

class _Meteor extends Effect {
  Float64List _trail = Float64List(0);
  final _rnd = math.Random(7);

  @override
  void render(Ctx c) {
    final len = c.g.len;
    if (_trail.length != len) _trail = Float64List(len);
    final decay = 0.25 - 0.22 * c.int01; // longer trail = slower decay
    for (var i = 0; i < len; i++) {
      if (_rnd.nextDouble() < 0.6) {
        _trail[i] = math.max(0, _trail[i] - decay * _trail[i] - 0.004);
      }
    }
    final size = math.max(1, (len * 0.03).round());
    final head = (c.phase() * (len * 1.4)).floor();
    for (var j = 0; j < size; j++) {
      final k = head - j;
      if (k >= 0 && k < len) _trail[k] = 1;
    }
    for (var i = 0; i < c.g.n; i++) {
      final k = c.g.k[i];
      final col = c.s.palette == 'default' ? c.c1 : c.pal.at(k / len);
      c.set(i, mix(c.c2, col, _trail[k]));
    }
  }
}

// Tom Thumb bitmap font, in the Adafruit GFX GFXfont layout (packed
// MSB-first bits, one fresh byte per glyph; see _drawTomThumb below).
// A tiny (3-4px wide) pixel font, for props too small for the smooth font
// to read cleanly.
//
// Original 3x5 font: Copyright 1999 Brian J. Swetland, Copyright 1999
// Vassilii Khachaturov, portions (of vt100.c/vt100.h) copyright Dan Marks.
// Modifications for readability by Robey Pointer (both released under a
// 3-clause BSD license). Converted to this bitmap layout by William
// Skellenger and Andreas Merkle. From the Adafruit-GFX-Library (BSD
// 3-Clause), src/Fonts/TomThumb.h:
// https://github.com/adafruit/Adafruit-GFX-Library
const _tomThumbFirst = 0x20;
final Uint8List _tomThumbBitmap = Uint8List.fromList(const [
  0x00,
  0xE8,
  0xB4,
  0xBE,
  0xFA,
  0x79,
  0xE4,
  0x85,
  0x42,
  0xDB,
  0xD6,
  0xC0,
  0x6A,
  0x40,
  0x95,
  0x80,
  0xAA,
  0x80,
  0x5D,
  0x00,
  0x60,
  0xE0,
  0x80,
  0x25,
  0x48,
  0x76,
  0xDC,
  0x75,
  0x40,
  0xC5,
  0x4E,
  0xC5,
  0x1C,
  0xB7,
  0x92,
  0xF3,
  0x1C,
  0x73,
  0xDE,
  0xE5,
  0x48,
  0xF7,
  0xDE,
  0xF7,
  0x9C,
  0xA0,
  0x46,
  0x2A,
  0x22,
  0xE3,
  0x80,
  0x88,
  0xA8,
  0xE5,
  0x04,
  0x57,
  0xC6,
  0x57,
  0xDA,
  0xD7,
  0x5C,
  0x72,
  0x46,
  0xD6,
  0xDC,
  0xF3,
  0xCE,
  0xF3,
  0xC8,
  0x73,
  0xD6,
  0xB7,
  0xDA,
  0xE9,
  0x2E,
  0x24,
  0xD4,
  0xB7,
  0x5A,
  0x92,
  0x4E,
  0xBF,
  0xDA,
  0xBF,
  0xFA,
  0x56,
  0xD4,
  0xD7,
  0x48,
  0x56,
  0xF6,
  0xD7,
  0xEA,
  0x71,
  0x1C,
  0xE9,
  0x24,
  0xB6,
  0xD6,
  0xB6,
  0xA4,
  0xB7,
  0xFA,
  0xB5,
  0x5A,
  0xB5,
  0x24,
  0xE5,
  0x4E,
  0xF2,
  0x4E,
  0x88,
  0x80,
  0xE4,
  0x9E,
  0x54,
  0xE0,
  0x90,
  0xCE,
  0xF0,
  0x9A,
  0xDC,
  0x72,
  0x30,
  0x2E,
  0xD6,
  0x77,
  0x30,
  0x2B,
  0xA4,
  0x77,
  0x94,
  0x9A,
  0xDA,
  0xB8,
  0x20,
  0x9A,
  0x80,
  0x97,
  0x6A,
  0xC9,
  0x2E,
  0xFF,
  0xD0,
  0xD6,
  0xD0,
  0x56,
  0xA0,
  0xD6,
  0xE8,
  0x76,
  0xB2,
  0x72,
  0x40,
  0x79,
  0xE0,
  0x5D,
  0x26,
  0xB6,
  0xB0,
  0xB7,
  0xA0,
  0xBF,
  0xF0,
  0xA9,
  0x50,
  0xB5,
  0x94,
  0xEF,
  0x70,
  0x6A,
  0x26,
  0xD8,
  0xC8,
  0xAC,
  0x78,
]);

// (bitmapOffset, width, height, xAdvance, xOffset, yOffset), index =
// character code - _tomThumbFirst. Covers 0x20 space through 0x7E "~".
const _tomThumbGlyphs = <List<int>>[
  [0, 1, 1, 2, 0, -5],
  [1, 1, 5, 2, 0, -5],
  [2, 3, 2, 4, 0, -5],
  [3, 3, 5, 4, 0, -5],
  [5, 3, 5, 4, 0, -5],
  [7, 3, 5, 4, 0, -5],
  [9, 3, 5, 4, 0, -5],
  [11, 1, 2, 2, 0, -5],
  [12, 2, 5, 3, 0, -5],
  [14, 2, 5, 3, 0, -5],
  [16, 3, 3, 4, 0, -5],
  [18, 3, 3, 4, 0, -4],
  [20, 2, 2, 3, 0, -2],
  [21, 3, 1, 4, 0, -3],
  [22, 1, 1, 2, 0, -1],
  [23, 3, 5, 4, 0, -5],
  [25, 3, 5, 4, 0, -5],
  [27, 2, 5, 3, 0, -5],
  [29, 3, 5, 4, 0, -5],
  [31, 3, 5, 4, 0, -5],
  [33, 3, 5, 4, 0, -5],
  [35, 3, 5, 4, 0, -5],
  [37, 3, 5, 4, 0, -5],
  [39, 3, 5, 4, 0, -5],
  [41, 3, 5, 4, 0, -5],
  [43, 3, 5, 4, 0, -5],
  [45, 1, 3, 2, 0, -4],
  [46, 2, 4, 3, 0, -4],
  [47, 3, 5, 4, 0, -5],
  [49, 3, 3, 4, 0, -4],
  [51, 3, 5, 4, 0, -5],
  [53, 3, 5, 4, 0, -5],
  [55, 3, 5, 4, 0, -5],
  [57, 3, 5, 4, 0, -5],
  [59, 3, 5, 4, 0, -5],
  [61, 3, 5, 4, 0, -5],
  [63, 3, 5, 4, 0, -5],
  [65, 3, 5, 4, 0, -5],
  [67, 3, 5, 4, 0, -5],
  [69, 3, 5, 4, 0, -5],
  [71, 3, 5, 4, 0, -5],
  [73, 3, 5, 4, 0, -5],
  [75, 3, 5, 4, 0, -5],
  [77, 3, 5, 4, 0, -5],
  [79, 3, 5, 4, 0, -5],
  [81, 3, 5, 4, 0, -5],
  [83, 3, 5, 4, 0, -5],
  [85, 3, 5, 4, 0, -5],
  [87, 3, 5, 4, 0, -5],
  [89, 3, 5, 4, 0, -5],
  [91, 3, 5, 4, 0, -5],
  [93, 3, 5, 4, 0, -5],
  [95, 3, 5, 4, 0, -5],
  [97, 3, 5, 4, 0, -5],
  [99, 3, 5, 4, 0, -5],
  [101, 3, 5, 4, 0, -5],
  [103, 3, 5, 4, 0, -5],
  [105, 3, 5, 4, 0, -5],
  [107, 3, 5, 4, 0, -5],
  [109, 3, 5, 4, 0, -5],
  [111, 3, 3, 4, 0, -4],
  [113, 3, 5, 4, 0, -5],
  [115, 3, 2, 4, 0, -5],
  [116, 3, 1, 4, 0, -1],
  [117, 2, 2, 3, 0, -5],
  [118, 3, 4, 4, 0, -4],
  [120, 3, 5, 4, 0, -5],
  [122, 3, 4, 4, 0, -4],
  [124, 3, 5, 4, 0, -5],
  [126, 3, 4, 4, 0, -4],
  [128, 3, 5, 4, 0, -5],
  [130, 3, 5, 4, 0, -4],
  [132, 3, 5, 4, 0, -5],
  [134, 1, 5, 2, 0, -5],
  [135, 3, 6, 4, 0, -5],
  [138, 3, 5, 4, 0, -5],
  [140, 3, 5, 4, 0, -5],
  [142, 3, 4, 4, 0, -4],
  [144, 3, 4, 4, 0, -4],
  [146, 3, 4, 4, 0, -4],
  [148, 3, 5, 4, 0, -4],
  [150, 3, 5, 4, 0, -4],
  [152, 3, 4, 4, 0, -4],
  [154, 3, 4, 4, 0, -4],
  [156, 3, 5, 4, 0, -5],
  [158, 3, 4, 4, 0, -4],
  [160, 3, 4, 4, 0, -4],
  [162, 3, 4, 4, 0, -4],
  [164, 3, 4, 4, 0, -4],
  [166, 3, 5, 4, 0, -4],
  [168, 3, 4, 4, 0, -4],
  [170, 3, 5, 4, 0, -5],
  [172, 1, 5, 2, 0, -5],
  [173, 3, 5, 4, 0, -5],
  [175, 3, 2, 4, 0, -5],
];

// Picopixel: another tiny Adafruit GFX font, narrower than Tom Thumb (most
// letters 3px wide, same ~6px height) so a message in it packs into less
// width. By Sebastian Weber; carries no license comment of its own in the
// Adafruit-GFX-Library repo, so it is covered by that repo's own license
// (BSD, Copyright (c) 2012 Adafruit Industries). From
// src/Fonts/Picopixel.h: https://github.com/adafruit/Adafruit-GFX-Library
const _picopixelFirst = 0x20;
final Uint8List _picopixelBitmap = Uint8List.fromList(const [
  0xE8,
  0xB4,
  0x57,
  0xD5,
  0xF5,
  0x00,
  0x4E,
  0x3E,
  0x80,
  0xA5,
  0x4A,
  0x4A,
  0x5A,
  0x50,
  0xC0,
  0x6A,
  0x40,
  0x95,
  0x80,
  0xAA,
  0x80,
  0x5D,
  0x00,
  0x60,
  0xE0,
  0x80,
  0x25,
  0x48,
  0x56,
  0xD4,
  0x75,
  0x40,
  0xC5,
  0x4E,
  0xC5,
  0x1C,
  0x97,
  0x92,
  0xF3,
  0x1C,
  0x53,
  0x54,
  0xE5,
  0x48,
  0x55,
  0x54,
  0x55,
  0x94,
  0xA0,
  0x46,
  0x64,
  0xE3,
  0x80,
  0x98,
  0xC5,
  0x04,
  0x56,
  0xC6,
  0x57,
  0xDA,
  0xD7,
  0x5C,
  0x72,
  0x46,
  0xD6,
  0xDC,
  0xF3,
  0xCE,
  0xF3,
  0x48,
  0x72,
  0xD4,
  0xB7,
  0xDA,
  0xF8,
  0x24,
  0xD4,
  0xBB,
  0x5A,
  0x92,
  0x4E,
  0x8E,
  0xEB,
  0x58,
  0x80,
  0x9D,
  0xB9,
  0x90,
  0x56,
  0xD4,
  0xD7,
  0x48,
  0x56,
  0xD4,
  0x40,
  0xD7,
  0x5A,
  0x71,
  0x1C,
  0xE9,
  0x24,
  0xB6,
  0xD4,
  0xB6,
  0xA4,
  0x8C,
  0x6B,
  0x55,
  0x00,
  0xB5,
  0x5A,
  0xB5,
  0x24,
  0xE5,
  0x4E,
  0xEA,
  0xC0,
  0x91,
  0x12,
  0xD5,
  0xC0,
  0x54,
  0xF0,
  0x90,
  0xC7,
  0xF0,
  0x93,
  0x5E,
  0x71,
  0x80,
  0x25,
  0xDE,
  0x5E,
  0x30,
  0x6E,
  0x80,
  0x77,
  0x9C,
  0x93,
  0x5A,
  0xB8,
  0x45,
  0x60,
  0x92,
  0xEA,
  0xAA,
  0x40,
  0xD5,
  0x6A,
  0xD6,
  0x80,
  0x55,
  0x00,
  0xD7,
  0x40,
  0x75,
  0x90,
  0xE8,
  0x71,
  0xE0,
  0xBA,
  0x40,
  0xB5,
  0x80,
  0xB5,
  0x00,
  0x8D,
  0x54,
  0xAA,
  0x80,
  0xAC,
  0xE0,
  0xE5,
  0x70,
  0x6A,
  0x26,
  0xFC,
  0xC8,
  0xAC,
  0x5A,
]);

const _picopixelGlyphs = <List<int>>[
  [0, 0, 0, 2, 0, 1],
  [0, 1, 5, 2, 0, -4],
  [1, 3, 2, 4, 0, -4],
  [2, 5, 5, 6, 0, -4],
  [6, 3, 6, 4, 0, -4],
  [9, 3, 5, 4, 0, -4],
  [11, 4, 5, 5, 0, -4],
  [14, 1, 2, 2, 0, -4],
  [15, 2, 5, 3, 0, -4],
  [17, 2, 5, 3, 0, -4],
  [19, 3, 3, 4, 0, -3],
  [21, 3, 3, 4, 0, -3],
  [23, 2, 2, 3, 0, 0],
  [24, 3, 1, 4, 0, -2],
  [25, 1, 1, 2, 0, 0],
  [26, 3, 5, 4, 0, -4],
  [28, 3, 5, 4, 0, -4],
  [30, 2, 5, 3, 0, -4],
  [32, 3, 5, 4, 0, -4],
  [34, 3, 5, 4, 0, -4],
  [36, 3, 5, 4, 0, -4],
  [38, 3, 5, 4, 0, -4],
  [40, 3, 5, 4, 0, -4],
  [42, 3, 5, 4, 0, -4],
  [44, 3, 5, 4, 0, -4],
  [46, 3, 5, 4, 0, -4],
  [48, 1, 3, 2, 0, -3],
  [49, 2, 4, 3, 0, -3],
  [50, 2, 3, 3, 0, -3],
  [51, 3, 3, 4, 0, -3],
  [53, 2, 3, 3, 0, -3],
  [54, 3, 5, 4, 0, -4],
  [56, 3, 5, 4, 0, -4],
  [58, 3, 5, 4, 0, -4],
  [60, 3, 5, 4, 0, -4],
  [62, 3, 5, 4, 0, -4],
  [64, 3, 5, 4, 0, -4],
  [66, 3, 5, 4, 0, -4],
  [68, 3, 5, 4, 0, -4],
  [70, 3, 5, 4, 0, -4],
  [72, 3, 5, 4, 0, -4],
  [74, 1, 5, 2, 0, -4],
  [75, 3, 5, 4, 0, -4],
  [77, 3, 5, 4, 0, -4],
  [79, 3, 5, 4, 0, -4],
  [81, 5, 5, 6, 0, -4],
  [85, 4, 5, 5, 0, -4],
  [88, 3, 5, 4, 0, -4],
  [90, 3, 5, 4, 0, -4],
  [92, 3, 6, 4, 0, -4],
  [95, 3, 5, 4, 0, -4],
  [97, 3, 5, 4, 0, -4],
  [99, 3, 5, 4, 0, -4],
  [101, 3, 5, 4, 0, -4],
  [103, 3, 5, 4, 0, -4],
  [105, 5, 5, 6, 0, -4],
  [109, 3, 5, 4, 0, -4],
  [111, 3, 5, 4, 0, -4],
  [113, 3, 5, 4, 0, -4],
  [115, 2, 5, 3, 0, -4],
  [117, 3, 5, 4, 0, -4],
  [119, 2, 5, 3, 0, -4],
  [121, 3, 2, 4, 0, -4],
  [122, 4, 1, 4, 0, 1],
  [123, 2, 2, 3, 0, -4],
  [124, 3, 4, 4, 0, -3],
  [126, 3, 5, 4, 0, -4],
  [128, 3, 3, 4, 0, -2],
  [130, 3, 5, 4, 0, -4],
  [132, 3, 4, 4, 0, -3],
  [134, 2, 5, 3, 0, -4],
  [136, 3, 5, 4, 0, -3],
  [138, 3, 5, 4, 0, -4],
  [140, 1, 5, 2, 0, -4],
  [141, 2, 6, 3, 0, -4],
  [143, 3, 5, 4, 0, -4],
  [145, 2, 5, 3, 0, -4],
  [147, 5, 3, 6, 0, -2],
  [149, 3, 3, 4, 0, -2],
  [151, 3, 3, 4, 0, -2],
  [153, 3, 4, 4, 0, -2],
  [155, 3, 4, 4, 0, -2],
  [157, 2, 3, 3, 0, -2],
  [158, 3, 4, 4, 0, -3],
  [160, 2, 5, 3, 0, -4],
  [162, 3, 3, 4, 0, -2],
  [164, 3, 3, 4, 0, -2],
  [166, 5, 3, 6, 0, -2],
  [168, 3, 3, 4, 0, -2],
  [170, 3, 4, 4, 0, -2],
  [172, 3, 4, 4, 0, -3],
  [174, 3, 5, 4, 0, -4],
  [176, 1, 6, 2, 0, -4],
  [177, 3, 5, 4, 0, -4],
  [179, 4, 2, 5, 0, -3],
];

/// Renders [text] with a tiny Adafruit-GFX-style bitmap font into a fresh
/// greyscale canvas (white glyphs on black), mirroring Adafruit GFX's own
/// custom-font draw loop: bits packed MSB-first, a fresh byte boundary at
/// each glyph. Characters outside [glyphs] (anything but 0x20-0x7E) are
/// skipped.
img.Image _drawGfxFont(
  String text,
  Uint8List bitmap,
  List<List<int>> glyphs,
  int first,
) {
  final lines = text.split(RegExp(r'[\n\r]'));
  final lineGlyphs = <List<List<int>>>[];
  var top = 0, bottom = 0, maxW = 0;
  for (final line in lines) {
    final lineOf = <List<int>>[];
    var w = 0;
    for (final cu in line.codeUnits) {
      final i = cu - first;
      if (i < 0 || i >= glyphs.length) continue;
      final g = glyphs[i];
      lineOf.add(g);
      w += g[3];
      if (g[5] < top) top = g[5];
      if (g[5] + g[2] > bottom) bottom = g[5] + g[2];
    }
    lineGlyphs.add(lineOf);
    if (w > maxW) maxW = w;
  }
  final lineHeight = math.max(1, bottom - top);
  final canvas = img.Image(
    width: math.max(1, maxW),
    height: lineHeight * lines.length,
  );
  img.fill(canvas, color: img.ColorRgb8(0, 0, 0));
  for (var li = 0; li < lineGlyphs.length; li++) {
    var x = 0;
    final baseY = li * lineHeight - top;
    for (final g in lineGlyphs[li]) {
      final offset = g[0], gw = g[1], gh = g[2];
      final xOffset = g[4], yOffset = g[5];
      var byteIdx = offset, bit = 8, cur = 0;
      for (var yy = 0; yy < gh; yy++) {
        for (var xx = 0; xx < gw; xx++) {
          if (bit == 8) {
            cur = bitmap[byteIdx++];
            bit = 0;
          }
          if ((cur & 0x80) != 0) {
            canvas.setPixelRgb(
              x + xOffset + xx,
              baseY + yOffset + yy,
              255,
              255,
              255,
            );
          }
          cur = (cur << 1) & 0xFF;
          bit++;
        }
      }
      x += g[3];
    }
  }
  return canvas;
}

// An original 5x7 "block" pixel font (own work, not copied from anywhere),
// in the chunky, bold style of xLights' bigger fonts (its "7-7x9 Bold" and
// "8-8x8 Thin" sizes). Caps, digits and a handful of punctuation only -
// lowercase input is drawn as capitals. Unsupported characters draw as a
// blank cell rather than disappearing, so spacing is kept.
const _block5x7Width = 5, _block5x7Height = 7, _block5x7Gap = 1;
const _block5x7 = <String, List<String>>{
  'A': ['.###.', '#...#', '#...#', '#####', '#...#', '#...#', '#...#'],
  'B': ['####.', '#...#', '#...#', '####.', '#...#', '#...#', '####.'],
  'C': ['.####', '#....', '#....', '#....', '#....', '#....', '.####'],
  'D': ['####.', '#...#', '#...#', '#...#', '#...#', '#...#', '####.'],
  'E': ['#####', '#....', '#....', '####.', '#....', '#....', '#####'],
  'F': ['#####', '#....', '#....', '####.', '#....', '#....', '#....'],
  'G': ['.####', '#....', '#....', '#.###', '#...#', '#...#', '.####'],
  'H': ['#...#', '#...#', '#...#', '#####', '#...#', '#...#', '#...#'],
  'I': ['#####', '..#..', '..#..', '..#..', '..#..', '..#..', '#####'],
  'J': ['..###', '...#.', '...#.', '...#.', '...#.', '#..#.', '.##..'],
  'K': ['#...#', '#..#.', '#.#..', '##...', '#.#..', '#..#.', '#...#'],
  'L': ['#....', '#....', '#....', '#....', '#....', '#....', '#####'],
  'M': ['#...#', '##.##', '#.#.#', '#...#', '#...#', '#...#', '#...#'],
  'N': ['#...#', '##..#', '#.#.#', '#..##', '#...#', '#...#', '#...#'],
  'O': ['.###.', '#...#', '#...#', '#...#', '#...#', '#...#', '.###.'],
  'P': ['####.', '#...#', '#...#', '####.', '#....', '#....', '#....'],
  'Q': ['.###.', '#...#', '#...#', '#...#', '#.#.#', '#..#.', '.##.#'],
  'R': ['####.', '#...#', '#...#', '####.', '#.#..', '#..#.', '#...#'],
  'S': ['.####', '#....', '#....', '.###.', '....#', '....#', '####.'],
  'T': ['#####', '..#..', '..#..', '..#..', '..#..', '..#..', '..#..'],
  'U': ['#...#', '#...#', '#...#', '#...#', '#...#', '#...#', '.###.'],
  'V': ['#...#', '#...#', '#...#', '#...#', '#...#', '.#.#.', '..#..'],
  'W': ['#...#', '#...#', '#...#', '#.#.#', '#.#.#', '##.##', '#...#'],
  'X': ['#...#', '#...#', '.#.#.', '..#..', '.#.#.', '#...#', '#...#'],
  'Y': ['#...#', '#...#', '.#.#.', '..#..', '..#..', '..#..', '..#..'],
  'Z': ['#####', '....#', '...#.', '..#..', '.#...', '#....', '#####'],
  '0': ['.###.', '#...#', '#..##', '#.#.#', '##..#', '#...#', '.###.'],
  '1': ['..#..', '.##..', '..#..', '..#..', '..#..', '..#..', '.###.'],
  '2': ['.###.', '#...#', '....#', '...#.', '..#..', '.#...', '#####'],
  '3': ['#####', '...#.', '..#..', '...#.', '....#', '#...#', '.###.'],
  '4': ['#...#', '#...#', '#...#', '#####', '....#', '....#', '....#'],
  '5': ['#####', '#....', '#....', '####.', '....#', '....#', '####.'],
  '6': ['.###.', '#....', '#....', '####.', '#...#', '#...#', '.###.'],
  '7': ['#####', '....#', '...#.', '..#..', '.#...', '.#...', '.#...'],
  '8': ['.###.', '#...#', '#...#', '.###.', '#...#', '#...#', '.###.'],
  '9': ['.###.', '#...#', '#...#', '.####', '....#', '....#', '.###.'],
  ' ': ['.....', '.....', '.....', '.....', '.....', '.....', '.....'],
  '.': ['.....', '.....', '.....', '.....', '.....', '.....', '..#..'],
  ',': ['.....', '.....', '.....', '.....', '.....', '..#..', '.#...'],
  '!': ['..#..', '..#..', '..#..', '..#..', '..#..', '.....', '..#..'],
  '?': ['.###.', '#...#', '....#', '...#.', '..#..', '.....', '..#..'],
  ':': ['.....', '..#..', '.....', '.....', '..#..', '.....', '.....'],
  '-': ['.....', '.....', '.....', '#####', '.....', '.....', '.....'],
  "'": ['..#..', '..#..', '.....', '.....', '.....', '.....', '.....'],
};

/// Renders [text] with the 5x7 block font into a fresh greyscale canvas
/// (white glyphs on black). Lowercase is folded to upper case; a character
/// with no glyph draws as a blank cell, so spacing is preserved.
img.Image _drawBlockFont(String text) {
  final lines = text.toUpperCase().split(RegExp(r'[\n\r]'));
  const w = _block5x7Width, h = _block5x7Height, gap = _block5x7Gap;
  var maxW = 0;
  for (final line in lines) {
    final lw = line.isEmpty ? 0 : line.length * (w + gap) - gap;
    if (lw > maxW) maxW = lw;
  }
  final lineHeight = h + gap;
  final canvas = img.Image(
    width: math.max(1, maxW),
    height: math.max(1, lineHeight * lines.length - gap),
  );
  img.fill(canvas, color: img.ColorRgb8(0, 0, 0));
  for (var li = 0; li < lines.length; li++) {
    var x = 0;
    final baseY = li * lineHeight;
    for (final ch in lines[li].split('')) {
      final rows = _block5x7[ch];
      if (rows != null) {
        for (var yy = 0; yy < h; yy++) {
          final row = rows[yy];
          for (var xx = 0; xx < w; xx++) {
            if (row[xx] == '#') {
              canvas.setPixelRgb(x + xx, baseY + yy, 255, 255, 255);
            }
          }
        }
      }
      x += w + gap;
    }
  }
  return canvas;
}

/// User-entered text (one line or several, stacked top to bottom; or one
/// upright letter per line when [EffectSettings.textVertical]), rasterised
/// once with a bitmap font (see [EffectSettings.textFont]/[textFonts]) and
/// then sampled by brightness, static or scrolling across the model's own
/// pixel grid (see [EffectInput.col]/[EffectInput.row]).
class _Text extends Effect {
  String _key = '';
  Uint8List _bright = Uint8List(1);
  int _bw = 1, _bh = 1;

  void _rebuild(String text, int target, bool vertical, String fontKey) {
    if (text.isEmpty) {
      _bw = 1;
      _bh = 1;
      _bright = Uint8List(1);
      return;
    }
    // Vertical: one upright character per line, stacked top to bottom
    // (existing line breaks are dropped - there is only one column).
    final msg = vertical
        ? text.replaceAll(RegExp(r'[\n\r]'), '').split('').join('\n')
        : text;
    img.Image canvas;
    img.Interpolation interp;
    switch (fontKey) {
      case 'pixel':
        canvas = _drawGfxFont(
          msg,
          _tomThumbBitmap,
          _tomThumbGlyphs,
          _tomThumbFirst,
        );
        interp = img.Interpolation.nearest;
      case 'picopixel':
        canvas = _drawGfxFont(
          msg,
          _picopixelBitmap,
          _picopixelGlyphs,
          _picopixelFirst,
        );
        interp = img.Interpolation.nearest;
      case 'block5x7':
        canvas = _drawBlockFont(msg);
        interp = img.Interpolation.nearest;
      default:
        final font = img.arial48;
        final lines = msg.split(RegExp(r'[\n\r]'));
        // Mirrors drawString's own layout: every line advances by the same
        // height (tallest glyph used anywhere in the text), so a multi-line
        // canvas sized this way lines up with what it draws, with no clipping
        // or extra blank space.
        var lineHeight = 0;
        for (final cu in msg.codeUnits) {
          final ch = font.characters[cu];
          if (ch != null && ch.height + ch.yOffset > lineHeight) {
            lineHeight = ch.height + ch.yOffset;
          }
        }
        var w = 0;
        for (final line in lines) {
          var lw = 0;
          for (final cu in line.codeUnits) {
            lw += font.characterXAdvance(String.fromCharCode(cu));
          }
          if (lw > w) w = lw;
        }
        final h = math.max(1, lineHeight * lines.length);
        canvas = img.Image(width: math.max(1, w), height: h);
        img.fill(canvas, color: img.ColorRgb8(0, 0, 0));
        img.drawString(
          canvas,
          msg,
          font: font,
          x: 0,
          y: 0,
          color: img.ColorRgb8(255, 255, 255),
        );
        interp = img.Interpolation.average;
    }
    // Horizontal: Size sets the letter height (a fraction of the model's row
    // count), width follows. Vertical: letters stay upright, so Size instead
    // sets the letter width (a fraction of the model's column count, the
    // narrow axis they must fit across), height (the full stacked message)
    // follows.
    img.Image sized;
    if (interp == img.Interpolation.nearest) {
      // A pixel font: scale by a whole number only. A fractional nearest-
      // neighbour scale duplicates some source pixels and drops others,
      // which on a font this small can erase a 1px stroke entirely or
      // stretch one side of a glyph more than the other.
      final native = vertical ? canvas.width : canvas.height;
      final scale = math.max(1, (target / native).round());
      sized = img.copyResize(
        canvas,
        width: canvas.width * scale,
        height: canvas.height * scale,
        interpolation: interp,
      );
    } else {
      sized = vertical
          ? img.copyResize(
              canvas,
              width: math.max(1, target),
              interpolation: interp,
            )
          : img.copyResize(
              canvas,
              height: math.max(1, target),
              interpolation: interp,
            );
    }
    _bw = sized.width;
    _bh = sized.height;
    _bright = Uint8List(_bw * _bh);
    var o = 0;
    for (var y = 0; y < _bh; y++) {
      for (var x = 0; x < _bw; x++) {
        _bright[o++] = sized.getPixel(x, y).r.toInt();
      }
    }
  }

  @override
  void render(Ctx c) {
    final gw = math.max(1, c.g.cols), gh = math.max(1, c.g.rows);
    // Intensity sets the text's size as a fraction of whichever grid axis it
    // must fit across (rows normally, columns when vertical), so it always
    // fits regardless of font size. The low end goes small enough to show a
    // pixel font near its native size even on a tall/wide grid.
    final targetH = math.max(
      1,
      ((c.s.textVertical ? gw : gh) * (0.15 + 1.35 * c.int01)).round(),
    );
    final key = '${c.s.text}|$targetH|${c.s.textVertical}|${c.s.textFont}';
    if (key != _key) {
      _rebuild(c.s.text, targetH, c.s.textVertical, c.s.textFont);
      _key = key;
    }
    if (c.s.text.isEmpty) {
      c.fill(c.c2);
      return;
    }
    final ph = c.s.textMode == 'static' ? 0.0 : c.phase();
    // A nudge off center, each 0-255 (128 = centered); moves the whole text
    // block without affecting how it scrolls.
    final shiftX = (c.s.textX / 255 - 0.5) * gw;
    final shiftY = (c.s.textY / 255 - 0.5) * gh;
    // Grid position of the bitmap's own (0,0): the text travels fully off
    // one edge and fully off the other, so it reads cleanly start to end.
    double ox, oy;
    switch (c.s.textMode) {
      case 'left':
        ox = gw - ph * (_bw + gw);
        oy = (gh - _bh) / 2;
      case 'right':
        ox = -_bw + ph * (_bw + gw);
        oy = (gh - _bh) / 2;
      case 'up':
        ox = (gw - _bw) / 2;
        oy = gh - ph * (_bh + gh);
      case 'down':
        ox = (gw - _bw) / 2;
        oy = -_bh + ph * (_bh + gh);
      default: // static
        ox = (gw - _bw) / 2;
        oy = (gh - _bh) / 2;
    }
    final offX = (ox + shiftX).round(), offY = (oy + shiftY).round();
    for (var i = 0; i < c.g.n; i++) {
      final bx = c.g.col[i] - offX, by = c.g.row[i] - offY;
      final lit = bx >= 0 && bx < _bw && by >= 0 && by < _bh;
      final v = lit ? _bright[by * _bw + bx] / 255 : 0.0;
      c.set(i, mix(c.c2, c.c1, v));
    }
  }
}
