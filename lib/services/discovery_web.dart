import 'discovery.dart';

/// Browsers can't send UDP: discovery finds nothing on the web.
const discoverySupported = false;

Future<List<FoundDevice>> discoverDevices({
  Duration timeout = const Duration(seconds: 3),
  List<Object>? targets,
  List<String> also = const [],
  int port = sbDiscoveryPort,
}) async => const [];

Future<List<FoundDevice>> discoverFppDevices({
  Duration timeout = const Duration(seconds: 3),
  List<Object>? targets,
  List<String> also = const [],
  int port = fppDiscoveryPort,
  int? bindPort,
}) async => const [];
