import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/core/controllers.dart';
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/services/discovery.dart';
import 'package:sb_show_builder/ui/discover_dialog.dart';

const _pixelReply =
    '{"sb":1,"type":"sbpixel16","name":"SBPixel16-A1B2","mac":"aa:bb:cc:dd:a1:b2",'
    '"version":"1.0.0","build":22,"port":80}';

void main() {
  test('parses a reply; IP comes from the sender', () {
    final d = parseDiscoveryReply(utf8.encode(_pixelReply), '10.0.0.7')!;
    expect(d.kind, DeviceKind.sbPixel16);
    expect(d.ip, '10.0.0.7');
    expect(d.name, 'SBPixel16-A1B2');
    expect(d.mac, 'AA:BB:CC:DD:A1:B2');
    expect(d.firmware, 'v1.0.0 build 22');
  });

  test('ignores anything that is not a reply', () {
    expect(parseDiscoveryReply(utf8.encode('SBDISCOVER'), '1.2.3.4'), isNull);
    expect(parseDiscoveryReply(utf8.encode('{"sb":2}'), '1.2.3.4'), isNull);
    expect(parseDiscoveryReply([0xff, 0xfe], '1.2.3.4'), isNull);
  });

  // A real FPP v4 ping reply, built the way CreatePingPacket does (see
  // MultiSync.cpp): 7-byte header, then a 359-byte fixed-layout payload.
  List<int> fppReply({
    required int type,
    String hostname = '',
    String model = '',
    String version = '',
    int discover = 0,
  }) {
    const extraLen = 294 + 64 + 1;
    final out = List<int>.filled(7 + extraLen, 0);
    out[0] = 0x46;
    out[1] = 0x50;
    out[2] = 0x50;
    out[3] = 0x44;
    out[4] = 4;
    out[5] = extraLen & 0xFF;
    out[6] = (extraLen >> 8) & 0xFF;
    final extra = 7;
    out[extra] = 4;
    out[extra + 1] = discover;
    out[extra + 2] = type;
    void putStr(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        out[extra + offset + i] = s.codeUnitAt(i);
      }
    }

    putStr(12, hostname);
    putStr(77, version);
    putStr(118, model);
    return out;
  }

  test('parses a Falcon FPP ping reply', () {
    final d = parseFppReply(
      fppReply(
        type: 0x88, // kSysTypeFalconF16v4
        hostname: 'Falcon-ABCD',
        model: 'Falcon F16V4',
        version: '5.11',
      ),
      '10.0.0.30',
    )!;
    expect(d.kind, DeviceKind.falcon);
    expect(d.ip, '10.0.0.30');
    expect(d.name, 'Falcon-ABCD');
    expect(d.model, 'Falcon F16V4');
    expect(d.version, '5.11');
    expect(d.mac, '');
    expect(d.kindLabel, 'Falcon F16V4');
  });

  test('parses a Genius/Experience FPP ping reply', () {
    final d = parseFppReply(
      fppReply(
        type: 0xA3,
        model: 'Experience G16Pro',
      ), // kSysTypeExperienceG16Pro
      '10.0.0.31',
    )!;
    expect(d.kind, DeviceKind.genius);
    expect(d.model, 'Experience G16Pro');
  });

  test('finds a real FPP; ignores other non-configurable replies', () {
    // Below 0x80 is a real FPP instance (here a Pi), usable as the player.
    expect(
      parseFppReply(fppReply(type: 0x0d), '1.2.3.4')!.kind,
      DeviceKind.fpp,
    );
    // WLED and Twinkly also speak this protocol but aren't configurable here.
    expect(parseFppReply(fppReply(type: 0xFB), '1.2.3.4'), isNull);
  });

  test('ignores a discover probe (not a reply) and malformed packets', () {
    expect(
      parseFppReply(fppReply(type: 0x88, discover: 1), '1.2.3.4'),
      isNull,
      reason: 'our own broadcast, looped back',
    );
    expect(parseFppReply(utf8.encode('SBDISCOVER'), '1.2.3.4'), isNull);
    expect(parseFppReply([0xff, 0xfe], '1.2.3.4'), isNull);
  });

  test('finds a Falcon answering FPP discovery on the loopback', () async {
    final dev = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    // A free port for our own replies: real FPP devices reply to their
    // fixed control port, not to the probe's source port, so this uses a
    // *different* fixed port than dev's own, matching that.
    final probe = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final ourPort = probe.port;
    probe.close();
    dev.listen((e) {
      final d = dev.receive();
      if (d != null && d.data[4] == 4) {
        dev.send(
          fppReply(type: 0x88, hostname: 'Falcon-ABCD', model: 'Falcon F16V4'),
          InternetAddress.loopbackIPv4,
          ourPort,
        );
      }
    });
    final found = await discoverFppDevices(
      timeout: const Duration(milliseconds: 400),
      targets: [InternetAddress.loopbackIPv4],
      port: dev.port,
      bindPort: ourPort,
    );
    dev.close();
    expect(found, hasLength(1));
    expect(found.single.kind, DeviceKind.falcon);
    expect(found.single.model, 'Falcon F16V4');
  });

  test('assigns a Falcon model id from its FPP model name', () {
    final show = Show();
    final c = show.controllers.first;
    final d = parseFppReply(
      fppReply(type: 0x89, model: 'Falcon F48V4'), // kSysTypeFalconF48v4
      '10.0.0.32',
    )!;
    assignController(c, d);
    expect(c.ip, '10.0.0.32');
    expect(c.modelId, 'falcon_f48v4');
  });

  test('normalizeMac', () {
    expect(normalizeMac('aabbccddeeff'), 'AA:BB:CC:DD:EE:FF');
    expect(normalizeMac('AA-BB-CC-DD-EE-FF'), 'AA:BB:CC:DD:EE:FF');
    expect(normalizeMac('nope'), '');
  });

  test('finds a device answering on the loopback', () async {
    // A fake device: answers "SBDISCOVER" like the firmware does.
    final dev = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    dev.listen((e) {
      final d = dev.receive();
      if (d != null && ascii.decode(d.data) == sbDiscoveryMagic) {
        dev.send(utf8.encode(_pixelReply), d.address, d.port);
      }
    });
    final found = await discoverDevices(
      timeout: const Duration(milliseconds: 400),
      targets: [InternetAddress.loopbackIPv4],
      port: dev.port,
    );
    dev.close();
    expect(found, hasLength(1)); // asked 3 times, listed once
    expect(found.single.ip, '127.0.0.1');
    expect(found.single.name, 'SBPixel16-A1B2');
  });

  test('matches a controller by MAC after its IP changed', () {
    final show = Show();
    final c = show.controllers.first
      ..ip = '10.0.0.5'
      ..mac = 'AA:BB:CC:DD:A1:B2';
    final d = parseDiscoveryReply(utf8.encode(_pixelReply), '10.0.0.9')!;
    expect(controllerFor(show, d), same(c));
    assignController(c, d);
    expect(c.ip, '10.0.0.9');
    expect(c.modelId, sbPixel16Id);
    // Saved with the show.
    final back = Controller.fromJson(c.toJson());
    expect(back.mac, 'AA:BB:CC:DD:A1:B2');
  });

  test('a controller without a MAC matches by IP', () {
    final show = Show();
    show.controllers.first.ip = '10.0.0.7';
    final d = parseDiscoveryReply(utf8.encode(_pixelReply), '10.0.0.7')!;
    expect(controllerFor(show, d), same(show.controllers.first));
    show.controllers.first.ip = '10.0.0.8';
    expect(controllerFor(show, d), isNull);
  });

  test('SB Player is remembered by MAC', () {
    final show = Show();
    final p = parseDiscoveryReply(
      utf8.encode(
        '{"sb":1,"type":"sbplayer","name":"sb-player-0C1D","mac":"11:22:33:44:0C:1D","version":"1.0.0","build":2}',
      ),
      '10.0.0.20',
    )!;
    expect(p.kind, DeviceKind.sbPlayer);
    expect(isShowPlayer(show, p), isFalse);
    assignPlayer(show, p);
    expect(show.settings.playerIp, '10.0.0.20');
    final s = ShowSettings.fromJson(show.settings.toJson());
    expect(s.playerMac, '11:22:33:44:0C:1D');
    final moved = parseDiscoveryReply(
      utf8.encode(
        '{"sb":1,"type":"sbplayer","name":"x","mac":"11:22:33:44:0c:1d"}',
      ),
      '10.0.0.21',
    )!;
    expect(isShowPlayer(show, moved), isTrue);
  });
}
