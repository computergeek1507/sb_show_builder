import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'discovery.dart';

/// UDP discovery works on desktop and mobile.
const discoverySupported = true;

/// Where to send the request: the limited broadcast, plus the /24 broadcast of
/// each local IPv4 address (Windows sends 255.255.255.255 out of one adapter
/// only).
Future<List<InternetAddress>> broadcastTargets() async {
  final out = <String>{'255.255.255.255'};
  try {
    final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
    for (final i in ifaces) {
      for (final a in i.addresses) {
        final b = a.rawAddress;
        if (a.isLoopback || (b[0] == 169 && b[1] == 254)) continue;
        out.add('${b[0]}.${b[1]}.${b[2]}.255');
      }
    }
  } catch (_) {
    // No interface list: the limited broadcast alone.
  }
  return [for (final s in out) InternetAddress(s)];
}

/// Broadcasts [message] to [port] and collects every reply [parse] accepts,
/// for [timeout]. Asks three times in case a packet is lost. Shared by
/// [discoverDevices] and [discoverFppDevices], which each parse and dedupe
/// their own replies.
///
/// [bindPort] is the local port the listening/sending socket binds to -
/// 0 (the default) picks an ephemeral one, right for a device that replies
/// to the packet's source port. [discoverFppDevices] binds to a fixed port
/// instead, since FPP's own devices always reply to their well-known
/// control port, not to the prober's source port.
Future<List<T>> _broadcastAndCollect<T>({
  required int port,
  required List<int> message,
  required T? Function(List<int> data, String fromIp) parse,
  required Duration timeout,
  List<InternetAddress>? targets,
  int bindPort = 0,
}) async {
  RawDatagramSocket socket;
  try {
    socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      bindPort,
      reuseAddress: true,
    );
  } catch (_) {
    // The fixed port is already taken (e.g. a real FPP daemon running on
    // this machine): nothing to listen with, so no replies can arrive.
    return <T>[];
  }
  socket.broadcastEnabled = true;
  final found = <T>[];
  final sub = socket.listen((e) {
    if (e != RawSocketEvent.read) return;
    for (var d = socket.receive(); d != null; d = socket.receive()) {
      final dev = parse(d.data, d.address.address);
      if (dev != null) found.add(dev);
    }
  });
  final to = targets ?? await broadcastTargets();
  void ask() {
    for (final t in to) {
      try {
        socket.send(message, t, port);
      } catch (_) {
        // Unreachable network on one adapter: the others still go out.
      }
    }
  }

  ask();
  final timers = [
    Timer(Duration(milliseconds: timeout.inMilliseconds ~/ 6), ask),
    Timer(Duration(milliseconds: timeout.inMilliseconds ~/ 2), ask),
  ];
  await Future<void>.delayed(timeout);
  for (final t in timers) {
    t.cancel();
  }
  await sub.cancel();
  socket.close();
  return found;
}

/// Broadcasts a discovery request and collects the answers for [timeout].
/// One entry per device (by MAC, or by IP for a device without one), sorted
/// by kind then name.
Future<List<FoundDevice>> discoverDevices({
  Duration timeout = const Duration(seconds: 2),
  List<InternetAddress>? targets,
  int port = sbDiscoveryPort,
}) async {
  final replies = await _broadcastAndCollect<FoundDevice>(
    port: port,
    message: ascii.encode(sbDiscoveryMagic),
    parse: parseDiscoveryReply,
    timeout: timeout,
    targets: targets,
  );
  final found = <String, FoundDevice>{};
  for (final d in replies) {
    found[d.mac.isEmpty ? d.ip : d.mac] = d;
  }
  return found.values.toList()..sort((a, b) {
    final k = a.kind.index.compareTo(b.kind.index);
    return k != 0 ? k : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
}

/// Finds Falcon and Genius/Experience controllers using FPP's own ping
/// protocol (see [parseFppReply]). One entry per IP (this protocol carries
/// no MAC), sorted by name. [bindPort] defaults to [port] - FPP devices
/// reply to their fixed control port, not to the prober's source port, so
/// the two normally have to match.
Future<List<FoundDevice>> discoverFppDevices({
  Duration timeout = const Duration(seconds: 2),
  List<InternetAddress>? targets,
  int port = fppDiscoveryPort,
  int? bindPort,
}) async {
  final replies = await _broadcastAndCollect<FoundDevice>(
    port: port,
    bindPort: bindPort ?? port,
    message: buildFppDiscoverPing(),
    parse: parseFppReply,
    timeout: timeout,
    targets: targets,
  );
  final found = <String, FoundDevice>{};
  for (final d in replies) {
    found[d.ip] = d;
  }
  return found.values.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}
