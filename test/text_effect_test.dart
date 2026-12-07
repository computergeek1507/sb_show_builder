import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/core/effects.dart';
import 'package:sb_show_builder/core/render.dart';
import 'package:sb_show_builder/core/show.dart';

/// A plain cols x rows grid, like a Matrix model, so the Text effect's
/// column/row reconstruction lines up with these exact coordinates.
LayoutModel grid(EffectSettings e, {int cols = 10, int rows = 8}) {
  final xy = Float64List(cols * rows * 2);
  var i = 0;
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < cols; c++) {
      xy[i++] = cols == 1 ? 0.5 : c / (cols - 1);
      xy[i++] = rows == 1 ? 0.5 : r / (rows - 1);
    }
  }
  return LayoutModel(
    id: 'g',
    name: 'grid',
    source: '',
    displayAs: 'Matrix',
    xy: xy,
    aspect: cols / rows,
  )..effect = e;
}

Uint8List frameAt(LayoutModel m, double t, [double loop = 30]) =>
    ModelRenderer(m).render(FrameTime((t * 40).round(), t, loop, 1 / 40));

bool anyLit(Uint8List px) {
  for (final v in px) {
    if (v > 0) return true;
  }
  return false;
}

/// Distinct row indices that have at least one lit pixel, for a frame
/// rendered over a [cols] x [rows] grid (see [grid]).
int litRows(Uint8List px, {int cols = 10, int rows = 8}) {
  final rowsLit = <int>{};
  var i = 0;
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < cols; c++) {
      if (px[i] > 0 || px[i + 1] > 0 || px[i + 2] > 0) rowsLit.add(r);
      i += 3;
    }
  }
  return rowsLit.length;
}

/// Distinct column indices that have at least one lit pixel, for a frame
/// rendered over a [cols] x [rows] grid (see [grid]).
int litCols(Uint8List px, {int cols = 10, int rows = 8}) {
  final colsLit = <int>{};
  var i = 0;
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < cols; c++) {
      if (px[i] > 0 || px[i + 1] > 0 || px[i + 2] > 0) colsLit.add(c);
      i += 3;
    }
  }
  return colsLit.length;
}

/// Brightness-weighted average column and row, for a frame rendered over a
/// [cols] x [rows] grid (see [grid]): a simple centroid, to tell whether a
/// position slider actually moved the text.
(double, double) centroid(Uint8List px, {int cols = 10, int rows = 8}) {
  var sx = 0.0, sy = 0.0, sw = 0.0;
  var i = 0;
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < cols; c++) {
      final w = (px[i] + px[i + 1] + px[i + 2]).toDouble();
      sx += c * w;
      sy += r * w;
      sw += w;
      i += 3;
    }
  }
  return sw == 0 ? (-1, -1) : (sx / sw, sy / sw);
}

void main() {
  group('Text effect', () {
    for (final font in ['pixel', 'picopixel', 'block5x7']) {
      test('the $font font also lights up nodes', () {
        final m = grid(
          EffectSettings(
            effect: 'text',
            text: 'HI',
            textMode: 'static',
            textFont: font,
            colors: [0xFFFFFF, 0, 0],
          ),
        );
        expect(anyLit(frameAt(m, 0)), isTrue);
      });
    }

    test('an unknown font name falls back to the default', () {
      final e = EffectSettings.fromJson({'effect': 'text', 'textFont': 'nope'});
      expect(e.textFont, 'smooth');
    });

    test('the block font draws lowercase text as capitals, not blank', () {
      final m = grid(
        EffectSettings(
          effect: 'text',
          text: 'hi',
          textMode: 'static',
          textFont: 'block5x7',
          colors: [0xFFFFFF, 0, 0],
        ),
      );
      expect(anyLit(frameAt(m, 0)), isTrue);
    });

    test('empty text shows only the background color', () {
      final m = grid(
        EffectSettings(
          effect: 'text',
          text: '',
          colors: [0xFF0000, 0x00FF00, 0],
        ),
      );
      final px = frameAt(m, 0);
      for (var i = 0; i < px.length; i += 3) {
        expect([px[i], px[i + 1], px[i + 2]], [0, 0xFF, 0]);
      }
    });

    test('non-empty text lights at least one node', () {
      final m = grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'static', // centered and visible, unlike mid-scroll
          colors: [0xFFFFFF, 0, 0],
        ),
      );
      expect(anyLit(frameAt(m, 0)), isTrue);
    });

    test('static text does not move between frames', () {
      final m = grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'static',
          speed: 200, // ignored in static mode
          colors: [0xFFFFFF, 0, 0],
        ),
      );
      expect(frameAt(m, 0), frameAt(m, 12));
    });

    test('scrolling text changes between frames and loops seamlessly', () {
      final m = grid(
        EffectSettings(
          effect: 'text',
          text: 'HELLO THERE',
          textMode: 'left',
          speed: 150,
          colors: [0xFFFFFF, 0, 0],
        ),
      );
      final a = frameAt(m, 0);
      final mid = frameAt(m, 3);
      final end = frameAt(m, 30); // a full loop later: back to the start
      expect(mid, isNot(equals(a)), reason: 'it should move');
      expect(end, a, reason: 'the loop should be seamless');
    });

    test('left and right scroll oppositely', () {
      final left = grid(
        EffectSettings(
          effect: 'text',
          text: 'HELLO',
          textMode: 'left',
          speed: 128,
          colors: [0xFFFFFF, 0, 0],
        ),
      );
      final right = grid(
        EffectSettings(
          effect: 'text',
          text: 'HELLO',
          textMode: 'right',
          speed: 128,
          colors: [0xFFFFFF, 0, 0],
        ),
      );
      // At the same moment (away from the midpoint, where both directions
      // pass through the same centered position), the two should differ.
      expect(frameAt(left, 3), isNot(equals(frameAt(right, 3))));
    });

    test('up and down scroll vertically, not sharing left/right columns', () {
      final up = grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'up',
          speed: 128,
          colors: [0xFFFFFF, 0, 0],
        ),
      );
      final left = grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'left',
          speed: 128,
          colors: [0xFFFFFF, 0, 0],
        ),
      );
      expect(frameAt(up, 3), isNot(equals(frameAt(left, 3))));
    });

    test('Size (intensity) changes how many rows light up', () {
      final small = grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'static',
          intensity: 0,
          colors: [0xFFFFFF, 0, 0],
        ),
      );
      final large = grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'static',
          intensity: 255,
          colors: [0xFFFFFF, 0, 0],
        ),
      );
      expect(
        litRows(frameAt(large, 0)),
        greaterThan(litRows(frameAt(small, 0))),
      );
    });

    test('a second line adds more lit rows than a single line', () {
      final oneLine = grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'static',
          colors: [0xFFFFFF, 0, 0],
        ),
        rows: 16,
      );
      final twoLines = grid(
        EffectSettings(
          effect: 'text',
          text: 'HI\nYO',
          textMode: 'static',
          colors: [0xFFFFFF, 0, 0],
        ),
        rows: 16,
      );
      expect(
        litRows(frameAt(twoLines, 0), rows: 16),
        greaterThan(litRows(frameAt(oneLine, 0), rows: 16)),
      );
    });

    test('vertical text stacks its letters top to bottom, upright, taking '
        'more rows than side by side', () {
      final horizontal = grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'static',
          colors: [0xFFFFFF, 0, 0],
        ),
        rows: 20,
      );
      final vertical = grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'static',
          textVertical: true,
          colors: [0xFFFFFF, 0, 0],
        ),
        rows: 20,
      );
      expect(anyLit(frameAt(horizontal, 0)), isTrue);
      expect(anyLit(frameAt(vertical, 0)), isTrue);
      expect(
        litRows(frameAt(vertical, 0), rows: 20),
        greaterThan(litRows(frameAt(horizontal, 0), rows: 20)),
        reason: 'H then I stacked takes much more height than H next to I',
      );
    });

    test('vertical text still shows up a narrow, tall prop', () {
      // Too narrow for the letters to sit side by side (5 columns), but
      // exactly the shape a vertical sign is for.
      final m = grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'static',
          textVertical: true,
          colors: [0xFFFFFF, 0, 0],
        ),
        cols: 5,
        rows: 40,
      );
      expect(anyLit(frameAt(m, 0)), isTrue);
    });

    test('a pixel font keeps both strokes of a vertical H at an odd target '
        'width (regression: non-integer nearest-neighbour scaling used to '
        'erase a 1px stroke)', () {
      final m = grid(
        EffectSettings(
          effect: 'text',
          text: 'H',
          textMode: 'static',
          textVertical: true,
          textFont: 'pixel',
          colors: [0xFFFFFF, 0, 0],
        ),
        cols: 12,
        rows: 32,
      );
      expect(litCols(frameAt(m, 0), cols: 12, rows: 32), greaterThan(1));
    });

    test('Horizontal position nudges static text left and right', () {
      LayoutModel at(int textX) => grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'static',
          textX: textX,
          colors: [0xFFFFFF, 0, 0],
        ),
      );
      final (leftX, leftY) = centroid(frameAt(at(0), 0));
      final (midX, midY) = centroid(frameAt(at(128), 0));
      final (rightX, rightY) = centroid(frameAt(at(255), 0));
      expect(leftX, lessThan(midX));
      expect(midX, lessThan(rightX));
      // It should only move sideways, not up or down.
      expect(leftY, closeTo(midY, 0.5));
      expect(rightY, closeTo(midY, 0.5));
    });

    test(
      'Vertical position also nudges ordinary horizontal text up and down',
      () {
        LayoutModel at(int textY) => grid(
          EffectSettings(
            effect: 'text',
            text: 'HI',
            textMode: 'static',
            textY: textY,
            colors: [0xFFFFFF, 0, 0],
          ),
        );
        final (topX, topY) = centroid(frameAt(at(0), 0));
        final (midX, midY) = centroid(frameAt(at(128), 0));
        final (botX, botY) = centroid(frameAt(at(255), 0));
        expect(topY, lessThan(midY));
        expect(midY, lessThan(botY));
        expect(topX, closeTo(midX, 0.5));
        expect(botX, closeTo(midX, 0.5));
      },
    );

    test('Vertical position nudges vertical text up and down, independently '
        'of Horizontal position', () {
      LayoutModel at(int textY) => grid(
        EffectSettings(
          effect: 'text',
          text: 'HI',
          textMode: 'static',
          textVertical: true,
          textY: textY,
          colors: [0xFFFFFF, 0, 0],
        ),
        rows: 20,
      );
      // Moderate, not extreme, offsets: pushing a two-letter stack all the
      // way to 0/255 on a short grid can clip one letter off the edge
      // entirely, which would (correctly) skew the X centroid too - that's
      // not what this test is about.
      final (topX, topY) = centroid(frameAt(at(96), 0), rows: 20);
      final (midX, midY) = centroid(frameAt(at(128), 0), rows: 20);
      final (botX, botY) = centroid(frameAt(at(160), 0), rows: 20);
      expect(topY, lessThan(midY));
      expect(midY, lessThan(botY));
      expect(topX, closeTo(midX, 0.5));
      expect(botX, closeTo(midX, 0.5));
    });
  });
}
