import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/app_state.dart';
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/ui/layout_canvas.dart';

void main() {
  testWidgets('selected model: move, corner and edge handles', (t) async {
    final state = ShowState();
    addTearDown(state.dispose);
    state.add(LayoutModel.fromShape(const ShapeSpec.matrix(10, 10)));
    final m = state.show.models.single
      ..x = stageWidth / 2
      ..y = stageHeight / 2
      ..width = 200;
    await t.binding.setSurfaceSize(const Size(stageWidth, stageHeight));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LayoutCanvas(state: state)),
      ),
    );
    final canvas = t.getTopLeft(find.byType(LayoutCanvas));
    // The canvas fills the surface, so its scale is 1 and stage = screen.
    final box = t.getSize(find.byType(LayoutCanvas));
    expect(box, const Size(stageWidth, stageHeight));
    Offset at(int i) => canvas + handlesOf(m, 1, Offset.zero).resize[i];

    // Corner (bottom right): proportional; the top left stays put.
    final aspect = m.aspect;
    final left = m.x - m.width / 2, top = m.y - m.height / 2;
    await t.dragFrom(at(2), const Offset(100, 20));
    await t.pump();
    expect(m.width, greaterThan(250));
    expect(m.aspect, closeTo(aspect, 1e-9));
    expect(m.x - m.width / 2, closeTo(left, 1e-6));
    expect(m.y - m.height / 2, closeTo(top, 1e-6));

    // Edge (right middle): stretches the width only.
    final h = m.height, w = m.width;
    await t.dragFrom(at(5), const Offset(60, 30));
    await t.pump();
    expect(m.width, closeTo(w + 60, 1e-6));
    expect(m.height, closeTo(h, 1e-6));

    // Move handle.
    final x = m.x, y = m.y;
    await t.dragFrom(
      canvas + handlesOf(m, 1, Offset.zero).move,
      const Offset(-50, 40),
    );
    await t.pump();
    expect(m.x, closeTo(x - 50, 1e-6));
    expect(m.y, closeTo(y + 40, 1e-6));
    expect(m.width, closeTo(w + 60, 1e-6));

    // The stretch is saved.
    final back = LayoutModel.fromJson(m.toJson());
    expect(back.aspect, closeTo(m.aspect, 1e-9));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
