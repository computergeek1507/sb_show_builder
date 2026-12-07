import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/core/states.dart';
import 'package:sb_show_builder/ui/state_editor.dart';

void main() {
  test('node specs round-trip', () {
    expect(nodeSpec([4, 0, 1, 2, 9]), '1-3,5,10');
    expect(parseNodeSpec('1-3,5,10,99', 20), [0, 1, 2, 4, 9]);
    expect(nodeSpec(const <int>[]), '');
  });

  testWidgets('add a definition, box-select and click nodes, save', (t) async {
    await t.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    // One row of 10: node i at x = i/9.
    final m = LayoutModel.fromShape(const ShapeSpec.matrix(10, 2));
    List<StateDef>? result;
    final renamed = <String, String>{};
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                result = await showStateEditor(context, m, renamed: renamed),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('addDef')));
    await t.pumpAndSettle();

    // Drag a box over the left half of the preview: about half the nodes.
    final preview = find.byKey(const ValueKey('statePreview'));
    final r = t.getRect(preview);
    await t.dragFrom(
      r.topLeft + const Offset(2, 2),
      Offset(r.width / 2, r.height - 4),
    );
    await t.pumpAndSettle();
    final spec = t.widget<TextField>(find.byKey(const ValueKey('nodeSpec')));
    final picked = parseNodeSpec(spec.controller!.text, m.nodeCount);
    expect(picked, isNotEmpty);
    expect(picked.length, lessThan(m.nodeCount));

    // Typing replaces them.
    await t.enterText(find.byKey(const ValueKey('nodeSpec')), '1-3');
    await t.pumpAndSettle();
    // A second state.
    await t.tap(find.byKey(const ValueKey('addState')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('nodeSpec')), '20');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('saveStates')));
    await t.pumpAndSettle();

    expect(result, isNotNull);
    final def = result!.single;
    expect(def.name, 'States');
    expect(def.names, ['1', '2']);
    expect(def.named('1').single.nodes, [0, 1, 2]);
    expect(def.named('2').single.nodes, [19]);
    // Survives saving the show.
    m.states = result!;
    final back = LayoutModel.fromJson(m.toJson());
    expect(back.states.single.named('2').single.nodes, [19]);
  });
}
