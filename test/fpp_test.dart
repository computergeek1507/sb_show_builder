import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sb_show_builder/core/controllers.dart';
import 'package:sb_show_builder/core/schedule.dart';
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/models/wired_model.dart';
import 'package:sb_show_builder/services/device_upload.dart';

LayoutModel strip(int n, String name) => LayoutModel.fromWired(
  WiredModel.fromNodes(
    name: name,
    displayAs: 'Single Line',
    nodes: [
      for (var i = 0; i < n; i++) WiredNode(node: i + 1, x: i.toDouble(), y: 0),
    ],
  ),
  source: 'test',
);

/// Garage: SB Pixel 16 on E1.31 (300 px = 900 ch, 2 universes of 510).
/// Roof: Falcon on DDP (100 px). Yard: Falcon, E1.31 multicast (no IP).
Show fppShow() {
  final g = Controller(name: 'Garage', ip: '10.0.0.1');
  final r = Controller(
    name: 'Roof',
    ip: '10.0.0.2',
    modelId: 'falcon_f16v4',
    protocol: InputProtocol.ddp,
  );
  final y = Controller(name: 'Yard', modelId: 'falcon_f16v4');
  return Show(
    controllers: [g, r, y],
    settings: ShowSettings(target: ExportTarget.fpp, playerIp: '10.0.0.50'),
    models: [
      strip(300, 'A')
        ..controllerId = g.id
        ..startPort = 1
        ..portCount = 1
        ..pixelsPerPort = 300,
      strip(100, 'B')
        ..controllerId = r.id
        ..startPort = 1
        ..portCount = 1
        ..pixelsPerPort = 100,
      strip(50, 'C')
        ..controllerId = y.id
        ..startPort = 1
        ..portCount = 1
        ..pixelsPerPort = 50,
    ],
  );
}

void main() {
  test('FPP streams like the SB Player, without its output limits', () {
    final plan = planPorts(fppShow());
    expect(plan.errors, isEmpty);
    expect(plan.warnings.where((w) => w.contains('SB Player')), isEmpty);
    expect(ExportTarget.fpp.streams, isTrue);
    expect(ExportTarget.pixel16.streams, isFalse);
  });

  test('universe outputs: E1.31 unicast/multicast and DDP', () {
    final plan = planPorts(fppShow());
    final out = buildFppUniverseOutput(plan);
    expect(out['type'], 'universes');
    final u = (out['universes'] as List).cast<Map<String, dynamic>>();
    expect(u, hasLength(3));
    final g = plan.used.firstWhere((p) => p.controller.name == 'Garage');
    expect(u[0], containsPair('type', 1));
    expect(u[0], containsPair('address', '10.0.0.1'));
    expect(u[0], containsPair('id', g.universeStart));
    expect(u[0], containsPair('universeCount', g.universeCount));
    expect(u[0], containsPair('startChannel', 1));
    expect(u[1], containsPair('type', 4)); // DDP, keep channel numbers
    expect(u[1], containsPair('address', '10.0.0.2'));
    expect(u[1], containsPair('startChannel', 901));
    expect(u[1], containsPair('channelCount', 300));
    expect(u[2], containsPair('type', 0)); // multicast
    expect(u[2], containsPair('address', ''));
    expect(u[2], containsPair('startChannel', 1201));
  });

  test('merging keeps FPP\'s other channel outputs', () {
    final plan = planPorts(fppShow());
    final merged = mergeFppUniverseOutputs({
      'channelOutputs': [
        {'type': 'universes', 'universes': []},
        {'type': 'ArtNet-only-thing', 'x': 1},
      ],
    }, plan);
    final outs = merged['channelOutputs'] as List;
    expect(outs, hasLength(2));
    expect((outs[0] as Map)['type'], 'universes');
    expect((outs[1] as Map)['x'], 1);
  });

  test('schedule entries and day codes', () {
    final off = ShowSchedule();
    expect(off.fppEntry('show'), containsPair('day', 7));
    expect(off.fppEntry('show'), containsPair('startTime', '00:00:00'));
    expect(off.fppEntry('show'), containsPair('endTime', '24:00:00'));
    final on = ShowSchedule(enabled: true, start: 17 * 60, end: 23 * 60 + 30);
    expect(on.fppEntry('show'), containsPair('startTime', '17:00:00'));
    expect(on.fppEntry('show'), containsPair('endTime', '23:30:00'));
    expect((on..days = 0x3E).fppDay, 8);
    expect((on..days = 0x41).fppDay, 9);
    expect((on..days = 1 << 5).fppDay, 5); // Friday
    expect((on..days = 0x23).fppDay, 0x10000 | 0x4000 | 0x2000 | 0x0200);

    final merged = mergeFppSchedule(
      [
        {'playlist': 'show', 'day': 1},
        {'playlist': 'Other', 'day': 2},
      ],
      'show',
      off,
    );
    expect(merged, hasLength(2));
    expect((merged[0] as Map)['playlist'], 'Other');
    expect((merged[1] as Map)['day'], 7);
  });

  test('upload sends chunks with Upload-* headers until complete', () async {
    final seen = <(String, String, int)>[];
    final client = MockClient((r) async {
      expect(r.method, 'PATCH');
      expect(r.url.path, '/api/file/sequences');
      expect(r.headers['Upload-Name'], 'show.fseq');
      expect(r.headers['Upload-Length'], '${fppUploadChunk + 10}');
      seen.add((r.headers['Upload-Offset']!, r.url.path, r.bodyBytes.length));
      final done = seen.fold(0, (a, s) => a + s.$3);
      return http.Response(jsonEncode({'status': 'OK', 'size': done}), 200);
    });
    final progress = <double>[];
    await FppDevice('10.0.0.50', client: client).uploadFile(
      'sequences',
      'show.fseq',
      Uint8List(fppUploadChunk + 10),
      onProgress: progress.add,
    );
    expect(seen.map((s) => s.$1), ['0', '$fppUploadChunk']);
    expect(seen.map((s) => s.$3), [fppUploadChunk, 10]);
    expect(progress.last, 1);
  });

  test('upload falls back to the old route on older FPP', () async {
    final calls = <String>[];
    final client = MockClient((r) async {
      calls.add('${r.method} ${r.url.path}');
      if (r.method == 'PATCH') return http.Response('', 404);
      return http.Response('{"status":"OK"}', 200);
    });
    await FppDevice(
      '10.0.0.50',
      client: client,
    ).uploadFile('sequences', 'my show.fseq', Uint8List(5));
    expect(calls, [
      'PATCH /api/file/sequences',
      'POST /api/file/uploads/my%20show.fseq',
      'GET /api/file/move/my%20show.fseq',
    ]);
  });

  test('outputs, playlist and schedule go to the right routes', () async {
    final posts = <String, Object?>{};
    final client = MockClient((r) async {
      if (r.method == 'GET' && r.url.path == '/api/schedule') {
        return http.Response(
          jsonEncode([
            {'playlist': 'Other'},
          ]),
          200,
        );
      }
      if (r.method == 'GET') return http.Response('{"channelOutputs":[]}', 200);
      posts[r.url.path] = jsonDecode(r.body);
      return http.Response('{"status":"OK"}', 200);
    });
    final d = FppDevice('10.0.0.50', client: client);
    final plan = planPorts(fppShow());
    await d.setOutputs(plan);
    await d.setPlaylist('show', buildFppPlaylist('show', 'show.fseq', 30));
    await d.setSchedule('show', ShowSchedule());
    final outs = posts['/api/channel/output/universeOutputs'] as Map;
    expect((outs['channelOutputs'] as List).single['type'], 'universes');
    final pl = posts['/api/playlist/show'] as Map;
    expect((pl['mainPlaylist'] as List).single['sequenceName'], 'show.fseq');
    expect(posts['/api/schedule'], hasLength(2));
  });

  test('loop mode takes the show off the schedule', () {
    final merged = mergeFppSchedule(
      [
        {'playlist': 'show'},
        {'playlist': 'other'},
      ],
      'show',
      null,
    );
    expect(merged, [
      {'playlist': 'other'},
    ]);
  });

  test('start-up preset loops the sequence; the user\'s presets stay', () {
    final user = {
      'name': 'FPPD_STARTED',
      'command': 'Volume Set',
      'args': ['70'],
    };
    final other = {'name': 'Lights off', 'command': 'Stop Effects'};
    final old = {
      'name': 'FPPD_STARTED',
      'command': 'FSEQ Effect Start',
      'args': ['old show', 'true', 'true', 'true', 'false'],
      'sbShowBuilder': true,
    };
    final merged = mergeFppStartupEffect({
      'commands': [user, other, old],
    }, 'show');
    final cmds = merged['commands'] as List;
    expect(cmds, hasLength(3));
    expect(cmds.take(2), [user, other]);
    final ours = cmds.last as Map;
    expect(ours['name'], fppStartedPreset);
    expect(ours['command'], 'FSEQ Effect Start');
    expect(ours['args'], ['show', 'true', 'true', 'true', 'false']);
    expect(ours['presetSlot'], 0);

    // Scheduled again: ours is removed, theirs kept.
    expect(mergeFppStartupEffect(merged, null)['commands'], [user, other]);
    // No file yet.
    expect(
      (mergeFppStartupEffect(null, 'show')['commands'] as List).single,
      isA<Map>(),
    );
  });

  test('start-up preset: reads, merges and saves the presets file', () async {
    Object? saved;
    var status = 200;
    final client = MockClient((r) async {
      expect(r.url.path, '/api/configfile/commandPresets.json');
      if (r.method == 'GET') {
        return http.Response(
          status == 200
              ? jsonEncode({
                  'commands': [
                    {'name': 'Mine', 'command': 'Stop Effects'},
                  ],
                })
              : 'not found',
          status,
        );
      }
      saved = jsonDecode(r.body);
      return http.Response('{"Status":"OK"}', 200);
    });
    final d = FppDevice('10.0.0.50', client: client);
    await d.setStartupEffect('show');
    expect(((saved as Map)['commands'] as List).length, 2);
    status = 404;
    await d.setStartupEffect('show');
    expect(((saved as Map)['commands'] as List).length, 1);
    // Any other failure leaves the file alone.
    status = 500;
    saved = null;
    await expectLater(d.setStartupEffect('show'), throwsA(isA<Exception>()));
    expect(saved, isNull);
  });
}
