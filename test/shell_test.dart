import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/app_state.dart';
import 'package:sb_show_builder/main.dart';

import 'app_state_test.dart' show strip;

void main() {
  testWidgets('rail switches pages; Delete only acts on the Show page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = ShowState()..add(strip(100));
    await tester.pumpWidget(SbShowBuilderApp(state: state));
    await tester.pump(const Duration(milliseconds: 500));
    state.select(state.show.models.single.id);

    await tester.tap(find.text('xLights'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Card from xLights'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(state.show.models, hasLength(1), reason: 'hidden page ignores keys');

    await tester.tap(find.text('Show'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(state.show.models, isEmpty);
    await tester.pump(const Duration(seconds: 10)); // snackbar, autosave
  });
}
