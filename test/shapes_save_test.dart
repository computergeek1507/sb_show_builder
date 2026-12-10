import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/core/effects.dart';
import 'package:sb_show_builder/core/show.dart';

void main() {
  test('strips and matrices survive save and load (autosave)', () {
    final strip = LayoutModel.fromShape(const ShapeSpec.strip(120))
      ..x = 300
      ..y = 200
      ..width = 500
      ..startPort = 2
      ..portCount = 1
      ..pixelsPerPort = 120
      ..brightness = 55
      ..nullPixels = 3
      ..effect = EffectSettings(effect: 'meteor', speed: 200);
    final serp = LayoutModel.fromShape(const ShapeSpec.matrix(20, 10))
      ..name = 'Sign';
    final plain = LayoutModel.fromShape(
      const ShapeSpec.matrix(8, 4, serpentine: false),
    );
    final tree = LayoutModel.fromShape(const ShapeSpec.tree(8, 50));
    final star = LayoutModel.fromShape(const ShapeSpec.star(50, 5));
    final arch = LayoutModel.fromShape(const ShapeSpec.arch(3, 50));
    final circle = LayoutModel.fromShape(const ShapeSpec.circle(50));
    final show = Show(models: [strip, serp, plain, tree, star, arch, circle]);

    final back = Show.fromProjectJson(show.toProjectJson());
    expect(back.models, hasLength(7));
    for (final (a, b) in [
      (strip, back.models[0]),
      (serp, back.models[1]),
      (plain, back.models[2]),
      (tree, back.models[3]),
      (star, back.models[4]),
      (arch, back.models[5]),
      (circle, back.models[6]),
    ]) {
      expect(b.shape, a.shape, reason: a.name);
      expect(b.name, a.name);
      expect(b.nodeCount, a.nodeCount);
      expect(b.displayAs, a.displayAs);
      expect(b.x, a.x);
      expect(b.y, a.y);
      expect(b.width, a.width);
      expect(b.startPort, a.startPort);
      expect(b.portCount, a.portCount);
      expect(b.pixelsPerPort, a.pixelsPerPort);
      expect(b.brightness, a.brightness);
      expect(b.nullPixels, a.nullPixels);
      expect(b.effect.toJson(), a.effect.toJson());
      for (var i = 0; i < a.xy.length; i++) {
        expect(b.xy[i], closeTo(a.xy[i], 1e-4));
      }
    }
    expect(back.models[1].shape!.serpentine, isTrue);
    expect(back.models[2].shape!.serpentine, isFalse);
    expect(back.models[3].displayAs, 'Tree');
    expect(back.models[4].displayAs, 'Star');
    expect(back.models[5].displayAs, 'Arches');
    expect(back.models[6].displayAs, 'Circle');

    // Still editable as a shape after loading: resize keeps place and effect.
    final resized = back.models[1].withShape(const ShapeSpec.matrix(30, 10));
    expect(resized.nodeCount, 300);
    expect(resized.x, serp.x);
  });

  test('tree, star, arch and circle build the right pixel counts', () {
    expect(LayoutModel.fromShape(const ShapeSpec.tree(8, 50)).nodeCount, 400);
    expect(LayoutModel.fromShape(const ShapeSpec.star(50, 5)).nodeCount, 50);
    expect(LayoutModel.fromShape(const ShapeSpec.arch(3, 50)).nodeCount, 150);
    expect(LayoutModel.fromShape(const ShapeSpec.circle(50)).nodeCount, 50);
  });
}
