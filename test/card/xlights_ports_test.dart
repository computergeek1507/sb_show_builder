import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/card/core/networks.dart';
import 'package:sb_show_builder/card/core/xlights_ports.dart';

const networks = '''
<Networks>
  <Controller Name="Other" Protocol="E131" IP="10.0.0.5" ActiveState="Active">
    <network NetworkType="E131" BaudRate="1" MaxChannels="510" NumUniverses="1"/>
  </Controller>
  <Controller Name="SB16" Protocol="E131" IP="10.0.0.7" ActiveState="Active"
      AutoSize="1" FullxLightsControl="TRUE" DefaultBrightnessUnderFullControl="40">
    <network NetworkType="E131" BaudRate="10" MaxChannels="510" NumUniverses="3"/>
  </Controller>
  <Controller Name="Ddp" Protocol="DDP" IP="10.0.0.8" ActiveState="Active" AutoSize="1">
    <network NetworkType="DDP" MaxChannels="300" KeepChannelNumbers="1"/>
  </Controller>
</Networks>''';

String effects(String models) => '<xrgb><models>$models</models></xrgb>';

String line(
  String name,
  String start,
  int port,
  int nodes, {
  String ctrl = 'SB16',
  int strings = 1,
  String conn = '',
}) =>
    '<model name="$name" DisplayAs="Single Line" StringType="RGB Nodes" '
    'parm1="$strings" parm2="$nodes" Controller="$ctrl" StartChannel="$start">'
    '<ControllerConnection Protocol="ws2811" Port="$port" $conn/></model>';

void main() {
  final all = parseNetworks(networks);
  final sb16 = all[1], ddp = all[2];

  test('ports from models: chained models, multi-string, settings', () {
    final plan = planPixel16(
      sb16,
      all,
      effects(
        line('A', '!SB16:1', 1, 50, conn: 'nullNodes="2" Brightness="70"') +
            line('B', '!SB16:151', 1, 20) +
            line('Tree', '!SB16:211', 2, 30, strings: 3) +
            line(
              'C',
              '!SB16:481',
              5,
              10,
              conn: 'ColorOrder="GRB" groupCount="2"',
            ) +
            line('Elsewhere', '!Other:1', 1, 10, ctrl: 'Other'),
      ),
    );
    expect(plan.errors, isEmpty);
    final used = plan.ports.where((p) => p.used).toList();
    expect([for (final p in used) p.port], [1, 2, 3, 4, 5]);
    expect([for (final p in used) p.pixels], [70, 30, 30, 30, 10]);
    expect(
      [for (final p in used) plan.startChannelOf(p)],
      [1, 211, 301, 391, 481],
    );
    final cfg = plan.configJson();
    expect(cfg['protocol'], 0);
    expect(cfg['universeStart'], 10);
    expect(cfg['universeSize'], 510);
    final ports = cfg['ports'] as List;
    expect(ports, hasLength(16));
    expect(ports[0], {
      'pixelCount': 70,
      'startChannel': 1,
      'nullPixels': 2,
      'grouping': 1,
      'brightness': 70,
    });
    // Controller default brightness, xLights color order, grouping.
    expect(ports[4], {
      'pixelCount': 10,
      'startChannel': 481,
      'nullPixels': 0,
      'grouping': 2,
      'brightness': 40,
      'colorOrder': 0,
    });
    expect(ports[5], {'pixelCount': 1, 'startChannel': 1, 'brightness': 0});
  });

  test('last model is sized from its shape, not the universe padding', () {
    final plan = planPixel16(sb16, all, effects(line('A', '!SB16:1', 1, 50)));
    expect(plan.ports[0].pixels, 50);
    expect(plan.warnings, isEmpty);
  });

  test('DDP keep channel numbers uses absolute channels; @ and # starts', () {
    final base = ddp.start; // after Other (510) and SB16 (1020)
    final plan = planPixel16(
      ddp,
      all,
      effects(
        line('A', '!Ddp:1', 1, 50, ctrl: 'Ddp') +
            line('B', '@A:151', 2, 50, ctrl: 'Ddp'),
      ),
    );
    expect(plan.errors, isEmpty);
    expect(plan.startChannelOf(plan.ports[0]), base + 1);
    expect(plan.startChannelOf(plan.ports[1]), base + 151);
    expect(plan.configJson().containsKey('universeStart'), false);

    final byUniverse = planPixel16(
      sb16,
      all,
      effects(
        '<model name="U" DisplayAs="Single Line" StringType="RGB Nodes" '
        'parm1="1" parm2="5" StartChannel="#11:1">'
        '<ControllerConnection Port="3"/></model>',
      ),
    );
    expect(byUniverse.startChannelOf(byUniverse.ports[2]), 511);
  });

  test('limits and broken port ranges are errors', () {
    final big = planPixel16(
      sb16,
      all,
      effects(line('A', '!SB16:1', 1, 200) + line('B', '!SB16:601', 1, 141)),
    );
    expect(big.errors.single, contains('at most 340'));

    final split = planPixel16(
      sb16,
      all,
      effects(
        line('A', '!SB16:1', 1, 10) +
            line('B', '!SB16:31', 2, 10) +
            line('C', '!SB16:61', 1, 10),
      ),
    );
    expect(split.errors.single, contains('not back to back'));

    final port17 = planPixel16(
      sb16,
      all,
      effects(line('A', '!SB16:1', 17, 10)),
    );
    expect(port17.errors.single, contains('port 17'));
  });

  test('custom model size from its grid', () {
    final plan = planPixel16(
      sb16,
      all,
      effects(
        '<model name="Flake" DisplayAs="Custom" StringType="RGB Nodes" '
        'CustomModel="1,,3;,2,;4,,5" Controller="SB16" StartChannel="!SB16:1">'
        '<ControllerConnection Port="1"/></model>',
      ),
    );
    expect(plan.ports[0].pixels, 5);
  });
}
