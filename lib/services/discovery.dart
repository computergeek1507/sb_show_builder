import 'dart:convert';
import 'dart:math' as math;

export 'discovery_web.dart' if (dart.library.io) 'discovery_io.dart';

/// Finds SB Pixel 16 controllers and SB Players on the local network.
///
/// Sends the 10 bytes "SBDISCOVER" as a UDP broadcast to [sbDiscoveryPort];
/// every device answers with one JSON datagram (see sb_discovery.h in the
/// firmware). The device's IP is the reply's source address. Not available on
/// the web (browsers can't send UDP).
const sbDiscoveryPort = 48950;
const sbDiscoveryMagic = 'SBDISCOVER';

enum DeviceKind { sbPixel16, sbPlayer, fpp, falcon, genius, other }

class FoundDevice {
  const FoundDevice({
    required this.ip,
    required this.kind,
    required this.name,
    required this.mac,
    this.version = '',
    this.build = 0,
    this.model = '',
  });

  final String ip;
  final DeviceKind kind;

  /// Hostname, e.g. "SBPixel16-A1B2"; also `<name>.local` over mDNS.
  final String name;

  /// "AA:BB:CC:DD:EE:FF", upper case: identifies the board when its IP changes.
  /// Empty for a device found by FPP discovery (its ping carries no MAC), so
  /// those are matched by IP alone.
  final String mac;
  final String version;
  final int build;

  /// The board's own free-text model name (e.g. "Falcon F16V4"), from FPP
  /// discovery. Empty for a device found by SBDISCOVER.
  final String model;

  String get kindLabel => switch (kind) {
    DeviceKind.sbPixel16 => 'SB Pixel 16',
    DeviceKind.sbPlayer => 'SB Player',
    DeviceKind.fpp => model.isEmpty ? 'FPP' : 'FPP ($model)',
    DeviceKind.falcon => model.isEmpty ? 'Falcon' : model,
    DeviceKind.genius => model.isEmpty ? 'Genius' : model,
    DeviceKind.other => 'SB device',
  };

  String get firmware =>
      version.isEmpty ? '' : 'v$version${build > 0 ? ' build $build' : ''}';
}

/// Normalizes a MAC to "AA:BB:CC:DD:EE:FF"; '' if it isn't one.
String normalizeMac(String? mac) {
  final hex = (mac ?? '').replaceAll(RegExp('[^0-9A-Fa-f]'), '').toUpperCase();
  if (hex.length != 12) return '';
  return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join(':');
}

/// Parses one discovery reply; null if it isn't one.
FoundDevice? parseDiscoveryReply(List<int> data, String fromIp) {
  try {
    final j = jsonDecode(utf8.decode(data));
    if (j is! Map || j['sb'] != 1) return null;
    final type = j['type'];
    return FoundDevice(
      ip: fromIp,
      kind: type == 'sbpixel16'
          ? DeviceKind.sbPixel16
          : type == 'sbplayer'
          ? DeviceKind.sbPlayer
          : DeviceKind.other,
      name: (j['name'] as String? ?? '').trim(),
      mac: normalizeMac(j['mac'] as String?),
      version: (j['version'] as String? ?? '').trim(),
      build: (j['build'] as num? ?? 0).toInt(),
    );
  } catch (_) {
    return null;
  }
}

/// Finds Falcon and Genius/Experience controllers using FPP's own
/// "MultiSync" ping protocol (UDP, port [fppDiscoveryPort]): the same
/// discovery Falcon Player and xLights use. Sends a v4 ping packet with the
/// discover flag set (see FalconChristmas/fpp's MultiSync.h/.cpp -
/// `ControlPkt`, `CreatePingPacket`, `ProcessPingPacket`); every board that
/// speaks the protocol answers with the same-shaped packet, discover flag
/// cleared. ESPixelStick V4 does not speak it, so it never answers this way.
const fppDiscoveryPort = 32320;

const _fppPingV3Len = 294;
const _fppPingUuidMax = 64;
const _fppPingV4Len = _fppPingV3Len + _fppPingUuidMax + 1; // 359

/// Below this, a MultiSyncSystemType is a real FPP instance, not a
/// third-party controller (MultiSync.h).
const _fppFirstThirdPartyType = 0x80;

/// Builds an FPP v4 discover ping: a 7-byte header ("FPPD" + packet type 4
/// for a ping + a little-endian extra-data length - [ControlPkt] is a
/// packed C struct with no byte-swapping, so this matches FPP's own native
/// order), then a fixed-layout, NUL-padded payload. Every field but the
/// ping version and the discover flag describes the sender, which this app
/// isn't, so the rest stays zero.
List<int> buildFppDiscoverPing() {
  final out = List<int>.filled(7 + _fppPingV4Len, 0);
  out[0] = 0x46; // 'F'
  out[1] = 0x50; // 'P'
  out[2] = 0x50; // 'P'
  out[3] = 0x44; // 'D'
  out[4] = 4; // CTRL_PKT_PING
  out[5] = _fppPingV4Len & 0xFF; // extraDataLen, low byte first
  out[6] = (_fppPingV4Len >> 8) & 0xFF;
  out[7] = 4; // ping payload version
  out[8] = 1; // discover
  return out;
}

/// Parses one FPP ping reply; null if it isn't one, it's a discover probe
/// rather than a reply (the discover flag is still set - true of our own
/// ping, looped back by a broadcast), or its vendor type isn't one this app
/// configures (Falcon or Genius/Experience). Below [_fppFirstThirdPartyType]
/// is a real FPP instance (e.g. a Raspberry Pi); at or above it but outside
/// both vendors' ranges is some other third-party system, e.g. WLED or
/// Twinkly.
FoundDevice? parseFppReply(List<int> data, String fromIp) {
  if (data.length < 7 + 169) return null;
  if (data[0] != 0x46 ||
      data[1] != 0x50 ||
      data[2] != 0x50 ||
      data[3] != 0x44) {
    return null;
  }
  if (data[4] != 4) return null; // not a ping packet
  final extraLen = data[5] | (data[6] << 8);
  if (data.length < 7 + extraLen) return null;
  final extra = data.sublist(7, 7 + extraLen);
  if (extra[1] != 0) return null; // a probe, not a reply
  final type = extra[2];
  final kind = type > 0 && type < _fppFirstThirdPartyType
      ? DeviceKind.fpp
      : type >= _fppFirstThirdPartyType && type <= 0x8f
      ? DeviceKind.falcon
      : type >= 0xa0 && type <= 0xaf
      ? DeviceKind.genius
      : null;
  if (kind == null) return null;

  String field(int offset, int length) {
    if (offset >= extra.length) return '';
    final bytes = extra.sublist(
      offset,
      math.min(offset + length, extra.length),
    );
    final nul = bytes.indexOf(0);
    return latin1.decode(nul >= 0 ? bytes.sublist(0, nul) : bytes).trim();
  }

  return FoundDevice(
    ip: fromIp,
    kind: kind,
    name: field(12, 64),
    mac: '',
    version: field(77, 40),
    model: field(118, 40),
  );
}
