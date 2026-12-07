import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/core/effects.dart';
import 'package:sb_show_builder/core/render.dart';
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/services/xmodel_importer.dart';

// A 6-node custom model in one row, with a NodeRange definition (custom
// colors) and a SingleNode definition that names nodes.
const xmodel = '''
<custommodel name="Face" CustomWidth="6" CustomHeight="1"
  CustomModel="1,2,3,4,5,6" NodeNames="Left,Mid,,,,Right">
  <stateInfo Name="Mood" Type="NodeRange" CustomColors="1"
    s1="1-2" s1-Name="Happy" s1-Color="#00ff00"
    s2="6-4" s2-Name="Sad" s2-Color="#0000FF"
    s3="" s3-Name="Empty"
    s10="3" s10-Name="Ten" />
  <stateInfo Name="Named" Type="SingleNode"
    s1="Left,Right" s1-Name="Ends" s2="Mid, 5" s2-Name="Middle" />
</custommodel>
''';

void main() {
  test('reads stateInfo from an xmodel', () {
    final m = LayoutModel.fromWired(importXModel(xmodel), source: 'test');
    expect(m.states.map((d) => d.name), ['Mood', 'Named']);
    final mood = m.states[0];
    expect(mood.customColors, isTrue);
    // Empty state skipped; s10 sorts after s2.
    expect(mood.states.map((s) => s.name), ['Happy', 'Sad', 'Ten']);
    expect(mood.states[0].nodes, [0, 1]);
    expect(mood.states[0].color, 0x00FF00);
    expect(mood.states[1].nodes, [3, 4, 5]);
    final named = m.states[1];
    expect(named.customColors, isFalse);
    expect(named.named('Ends').single.nodes, [0, 5]);
    expect(named.named('Middle').single.nodes, [1, 4]);
  });

  test('states survive saving the show', () {
    final m = LayoutModel.fromWired(importXModel(xmodel), source: 'test');
    final back = LayoutModel.fromJson(
      jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>,
    );
    expect(back.states.length, 2);
    expect(back.states[0].states[1].nodes, [3, 4, 5]);
    expect(back.states[0].states[1].color, 0x0000FF);
  });

  test('State effect lights the chosen state', () {
    final m = LayoutModel.fromWired(importXModel(xmodel), source: 'test');
    List<int> lit(EffectSettings e, [double t = 0]) {
      m.effect = e;
      final px = ModelRenderer(m).render(FrameTime(0, t, 30, 0.025));
      return [
        for (var i = 0; i < m.nodeCount; i++)
          px[i * 3] << 16 | px[i * 3 + 1] << 8 | px[i * 3 + 2],
      ];
    }

    // Custom colors come from the state.
    expect(
      lit(EffectSettings(effect: 'state', stateDef: 'Mood', stateName: 'Sad')),
      [0, 0, 0, 0xFF, 0xFF, 0xFF],
    );
    // Or Color 1 when the state colors are turned off.
    expect(
      lit(
        EffectSettings(
          effect: 'state',
          stateDef: 'Mood',
          stateName: 'Sad',
          stateColors: false,
          colors: [0xFF8000, 0, 0],
        ),
      ),
      [0, 0, 0, 0xFF8000, 0xFF8000, 0xFF8000],
    );
    expect(
      EffectSettings.fromJson(
        EffectSettings(effect: 'state', stateColors: false).toJson(),
      ).stateColors,
      isFalse,
    );
    // A definition without colors always uses Color 1.
    expect(
      lit(
        EffectSettings(
          effect: 'state',
          stateDef: 'Named',
          stateName: 'Ends',
          colors: [0xFF0000, 0, 0],
        ),
      ),
      [0xFF0000, 0, 0, 0, 0, 0xFF0000],
    );
    // An unknown state shows nothing.
    expect(
      lit(EffectSettings(effect: 'state', stateDef: 'Mood', stateName: 'X')),
      everyElement(0),
    );
    // All: every state at once; "Ten" has no color of its own: Color 1.
    expect(lit(EffectSettings(effect: 'state', stateDef: 'Mood')), [
      0x00FF00,
      0x00FF00,
      0xFF0000,
      0xFF,
      0xFF,
      0xFF,
    ]);
    // Cycle: one at a time, s1 first.
    final cycle = EffectSettings(
      effect: 'state',
      stateDef: 'Mood',
      stateName: stateCycle,
    );
    expect(lit(cycle), [0x00FF00, 0x00FF00, 0, 0, 0, 0]);
    final seen = {for (var t = 0.0; t < 30; t += 0.25) lit(cycle, t).join(',')};
    expect(seen.length, 3);
  });

  test('State effect on a model without states is dark', () {
    final m = LayoutModel.fromWired(
      importXModel(
        '<custommodel name="A" CustomWidth="2" CustomHeight="1" '
        'CustomModel="1,2"/>',
      ),
      source: 'test',
    )..effect = EffectSettings(effect: 'state');
    expect(m.states, isEmpty);
    final px = ModelRenderer(m).render(const FrameTime(0, 0, 30, 0.025));
    expect(px, everyElement(0));
  });

  test('Cycle lights every state of a name together, by end number', () {
    // Two entries per name, names out of order, a gap at 3, and a name
    // without a number.
    const clock = '''
<custommodel name="Clock" CustomWidth="8" CustomHeight="1"
  CustomModel="1,2,3,4,5,6,7,8">
  <stateInfo Name="Digits" Type="NodeRange"
    s001="1" s001-Name="Digit 4" s002="2" s002-Name="Digit 4"
    s003="3" s003-Name="Off"
    s004="4" s004-Name="Digit 2" s005="5" s005-Name="Digit 2"
    s006="6" s006-Name="1" s007="7" s007-Name="1" />
  <stateInfo Name="Base" Type="NodeRange" s1="1-8" s1-Name="all" />
</custommodel>
''';
    final m = LayoutModel.fromWired(importXModel(clock), source: 'test');
    final def = m.states.first;
    expect(def.names, ['1', 'Digit 2', 'Digit 4', 'Off']);
    // Number 3 has no state: a step with nothing lit, as in xLights.
    expect(def.cycle(), ['1', 'Digit 2', '', 'Digit 4', 'Off']);
    expect(def.cycle((1, 6)), ['1', 'Digit 2', '', 'Digit 4', '', '', 'Off']);
    expect(def.named('Digit 2').length, 2);

    String litAt(double t) {
      final px = ModelRenderer(m).render(FrameTime(0, t, 30, 0.025));
      return [
        for (var i = 0; i < m.nodeCount; i++)
          px[i * 3] > 0
              ? '#'
              : px[i * 3 + 2] > 0
              ? 'b'
              : '.',
      ].join();
    }

    List<String> steps(int count) {
      final order = <String>[];
      for (var t = 0.0; t < 30 && order.length < count; t += 0.05) {
        final p = litAt(t);
        if (order.isEmpty || order.last != p) order.add(p);
      }
      return order;
    }

    m.effect = EffectSettings(
      effect: 'state',
      stateDef: 'Digits',
      stateName: stateCycle,
      colors: [0xFF0000, 0, 0],
    );
    expect(steps(6), [
      '.....##.',
      '...##...',
      '........',
      '##......',
      '..#.....',
      '.....##.',
    ]);

    // Drawn over another definition: the base shows where the state is off.
    m.effect = EffectSettings(
      effect: 'state',
      stateDef: 'Digits',
      stateName: 'Digit 4',
      stateBase: 'Base',
      colors: [0xFF0000, 0, 0],
    );
    expect(litAt(0), '########');

    // Picking one name lights all its entries.
    m.effect = EffectSettings(effect: 'state', stateName: 'Digit 4');
    expect(litAt(0), '##......');
  });

  test('black states switch the base off (penguin-style overlay)', () {
    const penguin = '''
<custommodel name="P" CustomWidth="4" CustomHeight="1" CustomModel="1,2,3,4">
  <stateInfo Name="Flap" Type="NodeRange" CustomColors="1"
    s1="1" s1-Name="1" s1-Color="#000000"
    s2="2" s2-Name="1" s2-Color="#0000ff" />
  <stateInfo Name="Static" Type="NodeRange" CustomColors="1"
    s1="1,3,4" s1-Name="body" s1-Color="#0000ff" />
</custommodel>
''';
    final m = LayoutModel.fromWired(importXModel(penguin), source: 'test')
      ..effect = EffectSettings(
        effect: 'state',
        stateDef: 'Flap',
        stateName: '1',
        stateBase: 'Static',
      );
    final px = ModelRenderer(m).render(const FrameTime(0, 0, 30, 0.025));
    expect([for (var i = 0; i < 4; i++) px[i * 3 + 2]], [0, 0xFF, 0xFF, 0xFF]);
  });

  test('an all-black definition draws over Static automatically', () {
    const penguin = '''
<custommodel name="P" CustomWidth="4" CustomHeight="1" CustomModel="1,2,3,4">
  <stateInfo Name="Waddle" Type="NodeRange" CustomColors="1"
    s1="1" s1-Name="1" s1-Color="#000000"
    s2="4" s2-Name="2" s2-Color="#000000" />
  <stateInfo Name="Static" Type="NodeRange" CustomColors="1"
    s1="1-4" s1-Name="body" s1-Color="#0000ff" />
</custommodel>
''';
    final m = LayoutModel.fromWired(importXModel(penguin), source: 'test');
    List<int> blue(EffectSettings e) {
      m.effect = e;
      final px = ModelRenderer(m).render(const FrameTime(0, 0, 30, 0.025));
      return [for (var i = 0; i < 4; i++) px[i * 3 + 2]];
    }

    final e = EffectSettings(
      effect: 'state',
      stateDef: 'Waddle',
      stateName: '1',
    );
    expect(stateBaseOf(m.states, e)?.name, 'Static');
    expect(blue(e), [0, 0xFF, 0xFF, 0xFF]);
    // Nothing chosen on purpose: all dark.
    expect(blue(e..stateBase = stateNoBase), everyElement(0));
    // With Color 1 instead of the state colors there is nothing to go over.
    e
      ..stateBase = ''
      ..stateColors = false
      ..colors = [0x0000FF, 0, 0];
    expect(stateBaseOf(m.states, e), isNull);
    expect(blue(e), [0xFF, 0, 0, 0]);
    // A definition with colors draws over nothing by default.
    expect(
      stateBaseOf(
        m.states,
        EffectSettings(effect: 'state', stateDef: 'Static'),
      ),
      isNull,
    );
  });
}
