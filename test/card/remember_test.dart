import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/card/card_state.dart';
import 'package:sb_show_builder/card/io/fs.dart';

void main() {
  test(
    'xLights page settings name the folders, controllers and choices',
    () async {
      final show = await Directory.systemTemp.createTemp('sbshow');
      final card = await Directory.systemTemp.createTemp('sbcard');
      addTearDown(() async {
        await show.delete(recursive: true);
        await card.delete(recursive: true);
      });
      await File('${show.path}/xlights_networks.xml')
          .writeAsString('''<Networks>
  <Controller Name="Tree" ActiveState="Active" IP="10.0.0.5" Protocol="E131">
    <network NetworkType="E131" ComPort="10.0.0.5" BaudRate="1" MaxChannels="510"/>
  </Controller>
  <Controller Name="Roof" ActiveState="Active" IP="10.0.0.6" Protocol="DDP">
    <network NetworkType="DDP" ComPort="10.0.0.6" MaxChannels="900"/>
  </Controller>
</Networks>''');
      for (final n in ['a.fseq', 'b.fseq']) {
        await File('${show.path}/$n').writeAsBytes([0]);
      }

      final s = CardState(); // remember off: nothing written to app data
      await s.openShow(IoDir(show.path));
      await s.openCard(IoDir(card.path));
      expect(s.controllers.map((c) => c.name), ['Tree', 'Roof']);
      s
        ..toggle(0, false)
        ..setTarget(1)
        ..setOptions(trim: false)
        ..select(0, false);
      final j = s.settingsJson();
      expect(j['show'], show.path);
      expect(j['card'], card.path);
      expect(j['use'], {'Tree': false, 'Roof': s.use[1]});
      expect(j['target'], 'Roof');
      expect(j['trim'], isFalse);
      expect(j['unselected'], ['a.fseq']);
    },
  );
}
