import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/core/effects.dart';
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/models/wired_model.dart';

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

  test('a five-point star points up', () {
    final w = const ShapeSpec.star(100, 5).toWired();
    // y is down: the topmost pixel is the upper point's tip, on the axis.
    final top = w.nodes.reduce((a, b) => a.y < b.y ? a : b);
    final bottom = w.nodes.reduce((a, b) => a.y > b.y ? a : b);
    expect(top.x.abs(), lessThan(1e-6));
    expect(top.y.abs(), greaterThan(bottom.y.abs()));
  });

  test('tree degrees and star/circle layers survive save and load', () {
    final shapes = [
      const ShapeSpec.tree(8, 50, degrees: 180),
      const ShapeSpec.tree(8, 50, degrees: 270),
      const ShapeSpec.star(50, 5, layers: [30, 20]),
      const ShapeSpec.circle(60, layers: [40]),
    ];
    final show = Show(models: [for (final s in shapes) LayoutModel.fromShape(s)]);
    final back = Show.fromProjectJson(show.toProjectJson());
    for (var i = 0; i < shapes.length; i++) {
      expect(back.models[i].shape, shapes[i]);
      expect(back.models[i].nodeCount, shapes[i].pixels);
    }
    expect(shapes[2].pixels, 100);
    expect(shapes[3].pixels, 100);
    expect(shapes[0], isNot(const ShapeSpec.tree(8, 50)));
    expect(shapes[2], isNot(const ShapeSpec.star(50, 5, layers: [30])));
  });

  test('a 180 degree tree is wired differently from a round one', () {
    final round = LayoutModel.fromShape(const ShapeSpec.tree(16, 20));
    final half = LayoutModel.fromShape(
      const ShapeSpec.tree(16, 20, degrees: 180),
    );
    expect(half.nodeCount, round.nodeCount);
    expect(half.xy, isNot(round.xy));
  });

  test('layered star wires the outer star first; layers shrink inward', () {
    final w = const ShapeSpec.star(50, 5, layers: [30]).toWired();
    double maxR(Iterable<WiredNode> ns) =>
        ns.map((n) => n.x * n.x + n.y * n.y).reduce((a, b) => a > b ? a : b);
    expect(maxR(w.nodes.take(50)), greaterThan(maxR(w.nodes.skip(50))));
  });
}
