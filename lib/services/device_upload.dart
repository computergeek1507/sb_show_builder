/// Configures controllers and copies a show to SB devices over the network.
///
/// Desktop only: none of these devices send CORS headers, so a browser can't
/// read their replies.
///
/// - SB Pixel 16 and SB Player: POST /api/files (SD card), POST /api/config,
///   POST /api/reboot.
/// - Falcon V4/V5: PUT /api with {T,M,B,E,I,P} commands, following xLights
///   src-core/controllers/Falcon.cpp (V4_SetInputMode, V4_SendInputs,
///   V4_SendOutputs).
/// - Genius: GET /api/state, GET + PUT /api/config, following xLights
///   src-core/controllers/Experience.cpp (SetInputUniverses, SetOutputs).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/controllers.dart';
import '../core/schedule.dart';
import '../core/show.dart';

class UploadException implements Exception {
  UploadException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Most bytes per second sent to an SB device. Their web server (AsyncTCP) has
/// no backpressure, so an unpaced upload can exhaust the heap and reset them.
const sbUploadBytesPerSecond = 256 * 1024;

class HttpDevice {
  HttpDevice(
    this.ip, {
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
  }) : client = client ?? http.Client();
  final String ip;
  final http.Client client;
  final Duration timeout;

  Uri url(String path, [Map<String, String>? query]) =>
      Uri.http(ip, path, query);

  Never _fail(String what, Object e) =>
      throw UploadException('$ip: $what failed ($e).');

  dynamic _decode(String what, http.Response r) {
    if (r.statusCode != 200) {
      _fail(what, 'HTTP ${r.statusCode}${r.body.isEmpty ? '' : ': ${r.body}'}');
    }
    if (r.body.trim().isEmpty) return null;
    try {
      return jsonDecode(r.body);
    } catch (_) {
      return r.body;
    }
  }

  Future<dynamic> getJson(String path) async {
    try {
      return _decode('GET $path', await client.get(url(path)).timeout(timeout));
    } on UploadException {
      rethrow;
    } catch (e) {
      _fail('GET $path', e);
    }
  }

  Future<dynamic> sendJson(String method, String path, Object body) async {
    try {
      final req = http.Request(method, url(path))
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body);
      final r = await http.Response.fromStream(
        await client.send(req).timeout(timeout),
      );
      return _decode('$method $path', r);
    } on UploadException {
      rethrow;
    } catch (e) {
      _fail('$method $path', e);
    }
  }

  /// POSTs a body-less request; a dropped connection counts as success
  /// (devices reboot straight after replying).
  Future<void> postNoBody(String path) async {
    try {
      await client.post(url(path)).timeout(timeout);
    } catch (_) {}
  }

  /// Uploads [bytes] as one multipart file to [path] (with [query]), at most
  /// [bytesPerSecond] (unpaced, as fast as the connection allows, when null -
  /// right for any device but an SB one, whose AsyncTCP web server has no
  /// backpressure of its own). [onProgress] gets 0..1. [fieldName] is the
  /// form field the server expects the file under; [headers] are added to
  /// the request.
  Future<void> postFile(
    String path,
    Map<String, String> query,
    String fileName,
    Uint8List bytes, {
    int? bytesPerSecond,
    void Function(double)? onProgress,
    String fieldName = 'file',
    Map<String, String> headers = const {},
  }) async {
    final boundary = '----sbshow${math.Random().nextInt(1 << 32)}';
    final head = utf8.encode(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="$fieldName"; filename="$fileName"\r\n'
      'Content-Type: application/octet-stream\r\n\r\n',
    );
    final tail = utf8.encode('\r\n--$boundary--\r\n');
    final req = http.StreamedRequest('POST', url(path, query))
      ..headers.addAll(headers)
      ..headers['Content-Type'] = 'multipart/form-data; boundary=$boundary'
      ..contentLength = head.length + bytes.length + tail.length;
    final sent = client.send(req);
    final clock = Stopwatch()..start();
    req.sink.add(head);
    const chunk = 8192;
    for (var o = 0; o < bytes.length; o += chunk) {
      final end = math.min(o + chunk, bytes.length);
      req.sink.add(bytes.sublist(o, end));
      onProgress?.call(end / bytes.length);
      if (bytesPerSecond == null) continue;
      final due = Duration(microseconds: end * 1000000 ~/ bytesPerSecond);
      if (due > clock.elapsed) await Future<void>.delayed(due - clock.elapsed);
    }
    req.sink.add(tail);
    unawaited(req.sink.close());
    try {
      final r = await http.Response.fromStream(
        await sent.timeout(timeout + Duration(seconds: bytes.length ~/ 8192)),
      );
      _decode('upload of $fileName', r);
    } catch (e) {
      // A reset/aborted write, or a gateway/timeout status with no body (a
      // Falcon returns a bare HTTP 504 this way), means the controller
      // couldn't actually write the file - almost always missing,
      // unformatted or full local storage (confirmed live against a real
      // Falcon with no SD card inserted), rather than a network problem.
      final detail = e is UploadException
          ? e.message
          : '$ip: upload of $fileName failed ($e).';
      throw UploadException(
        '$detail Check that the controller has working, formatted local '
        'storage (an SD card, on most) - that is the most common cause of '
        'an upload failing partway through or timing out.',
      );
    }
  }
}

// ── SB Pixel 16 / SB Player ─────────────────────────────────────────────────

class SbDevice extends HttpDevice {
  SbDevice(super.ip, {super.client});

  /// Checks the device answers /api/status.
  Future<void> ping() => getJson('/api/status');

  /// Writes [bytes] to [cardPath] on the device's SD card (POST /api/files).
  Future<void> writeFile(
    String cardPath,
    Uint8List bytes, {
    void Function(double)? onProgress,
  }) => postFile(
    '/api/files',
    {'path': cardPath.startsWith('/') ? cardPath : '/$cardPath'},
    cardPath.split('/').last,
    bytes,
    bytesPerSecond: sbUploadBytesPerSecond,
    onProgress: onProgress,
  );

  /// SB Pixel 16: merges [configJson] into its saved config (POST /api/config).
  Future<void> postConfig(String configJson) async {
    await sendJson('POST', '/api/config', jsonDecode(configJson) as Object);
  }

  Future<void> reboot() => postNoBody('/api/reboot');
}

// ── Falcon V4 / V5 ──────────────────────────────────────────────────────────

/// A model spanning several ports gets "Name-st1", "Name-st2"... (one per
/// port, in port order, [port] 1-based); the name is truncated to 20
/// characters first. A single-port model just gets its (truncated) name.
String controllerStringName(LayoutModel m, int port) {
  final base = m.name.length > 20 ? m.name.substring(0, 20) : m.name;
  return m.portCount > 1 ? '$base-st${port - m.startPort + 1}' : base;
}

/// Builds the strings ("SP") a Falcon V4 needs for [cp], one per port.
///
/// [addressing] is the controller's "A" status value: 0 = absolute channels,
/// 1 = universe + channel. [existing] are the strings the controller reported,
/// used to keep each bank's pixel protocol and each port's gamma.
List<Map<String, dynamic>> falconV4Strings(
  ControllerPlan cp,
  int addressing,
  List<Map<String, dynamic>> existing,
) {
  int protocolOf(int bank) =>
      existing
          .where((s) => _int(s['p']) ~/ 16 == bank && s['l'] != null)
          .map((s) => _int(s['l']))
          .firstOrNull ??
      14; // V4_PIXEL_PROTOCOL_WS2811
  int gammaOf(int port) =>
      existing
          .where((s) => _int(s['p']) == port && s['g'] != null)
          .map((s) => _int(s['g']))
          .firstOrNull ??
      10;
  (int, int) address(int channel) {
    // channel: 1-based, as the controller numbers its input.
    if (addressing == 1 && !cp.ddp) {
      final (u, c) = cp.universeOf(channel);
      return (u, c - 1);
    }
    return (0, channel - 1);
  }

  return [
    for (final s in cp.slots)
      () {
        final p = s.port - 1;
        final m = s.model;
        final (u, sc) = address(
          m == null ? cp.inputBase + 1 : cp.controllerChannel(s),
        );
        return <String, dynamic>{
          'l': protocolOf(p ~/ 16),
          'p': p,
          'r': 0,
          's': 0,
          'v': 0,
          'u': u,
          'sc': sc,
          'n': m == null ? 0 : s.pixelCount,
          'z': 0,
          'ns': m == null ? 0 : s.nullPixels,
          'ne': 0,
          'g': gammaOf(p),
          'o': m == null ? 0 : falconColorOrder(colorOrders[s.colorOrder]),
          'b': falconBrightness(m == null ? 100 : s.brightness),
          'gp': 1,
          'nm': m == null
              ? 'Port ${s.port}'
              : _ascii(controllerStringName(m, s.port)),
          'bl': 0,
        };
      }(),
  ];
}

/// V4_EncodeColourOrder.
int falconColorOrder(String order) => math.max(
  0,
  const ['RGB', 'RBG', 'GRB', 'GBR', 'BRG', 'BGR'].indexOf(order),
);

/// V4_ValidBrightness: the steps the Falcon accepts.
int falconBrightness(int b) {
  for (final (above, v) in const [
    (95, 100),
    (85, 90),
    (75, 80),
    (65, 70),
    (55, 60),
    (45, 50),
    (35, 40),
    (25, 30),
    (18, 20),
    (12, 15),
    (7, 10),
  ]) {
    if (b > above) return v;
  }
  return 5;
}

class FalconV4Device extends HttpDevice {
  FalconV4Device(super.ip, {super.client});

  /// One /api call. Returns the reply ("R" 200) or throws.
  Future<Map<String, dynamic>> call(
    String type,
    String method, {
    int batch = 0,
    int expected = 0,
    int index = 0,
    Map<String, dynamic> params = const {},
  }) async {
    // POST, despite the device's menu being called "PUT /api" by some docs:
    // xLights' own Falcon::PutURL (src-core/controllers/BaseController.cpp)
    // calls CurlManager::doPost, and the controller's own web UI
    // (js/cntrlr_38.js, doSendHTTP) opens a POST too. A PUT 404s.
    final r = await sendJson('POST', '/api', {
      'T': type,
      'M': method,
      'B': batch,
      'E': expected,
      'I': index,
      'P': params,
    });
    if (r is! Map || _int(r['R']) != 200) {
      throw UploadException(
        '$ip: Falcon refused $type/$method, sent ${jsonEncode(params)} ($r).',
      );
    }
    return r.cast<String, dynamic>();
  }

  /// Merged "ST" status over all batches (B, O, ps, A, ...).
  Future<Map<String, dynamic>> status() async {
    final st = <String, dynamic>{};
    for (var b = 0; b < 8; b++) {
      final r = await call('Q', 'ST', batch: b);
      if (r['P'] is Map) st.addAll((r['P'] as Map).cast<String, dynamic>());
      if (_int(r['F']) == 1) break;
    }
    return st;
  }

  Future<List<Map<String, dynamic>>> strings() async {
    final out = <Map<String, dynamic>>[];
    for (var b = 0; b < 64; b++) {
      final r = await call('Q', 'SP', batch: b);
      final a = r['P'] is Map ? (r['P'] as Map)['A'] : null;
      if (a is List) {
        out.addAll(a.whereType<Map>().map((s) => s.cast<String, dynamic>()));
      }
      if (_int(r['F']) == 1 || a is! List || a.isEmpty) break;
    }
    return out;
  }

  /// V4_CONTROLLERMODE_FPPPLAYER: plays its own uploaded sequence(s) in a
  /// loop, with no E1.31/DDP input needed.
  static const _controllerModePlayer = 5;

  /// Uploads [bytes] (a plain FSEQ v2, as [convertFseq] makes) as [fileName]
  /// (POST /upload.cgi, following Falcon::UploadSequence), then waits for the
  /// controller to finish importing it (Q/WD).
  Future<void> uploadSequence(
    Uint8List bytes,
    String fileName, {
    void Function(double)? onProgress,
  }) async {
    await postFile(
      '/upload.cgi',
      const {},
      fileName,
      bytes,
      fieldName: 'avatar',
      headers: const {'X-Requested-With': 'FPPConnect'},
      onProgress: onProgress,
    );
    for (var i = 0; i < 300; i++) {
      final r = await call('Q', 'WD');
      final d = r['P'] is Map ? (r['P'] as Map)['D'] : null;
      if (d is! int || d == 1) return;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    throw UploadException('$ip: the controller is still importing the file.');
  }

  /// Playlist filenames (with ".plst") already on the controller, following
  /// playlists.html's own getPlaylists() (T=Q/M="PS").
  Future<List<String>> playlists() async {
    final out = <String>[];
    for (var b = 0; b < 64; b++) {
      final r = await call('Q', 'PS', batch: b);
      final a = r['P'] is Map ? (r['P'] as Map)['A'] : null;
      if (a is List) out.addAll(a.cast<String>());
      if (_int(r['F']) == 1 || a is! List) break;
    }
    return out;
  }

  /// Creates playlist [name] (no ".plst"; the controller adds it), following
  /// playlists.html's own doAddPlaylist() (T=S/M="AP").
  Future<void> addPlaylist(String name) =>
      call('S', 'AP', params: {'PL': name});

  /// Replaces playlist [fileName] (with ".plst")'s steps with [steps] -
  /// following playlists.html's own SavePlaylist() (T=S/M="PL"). Each step
  /// plays `fseq` (its own `audio`, if any, is a separate WAV/MP3 already on
  /// the controller) or, when `fseq` is empty, pauses `pauseSeconds`.
  Future<void> savePlaylist(
    String fileName,
    List<({String fseq, String audio, int pauseSeconds})> steps, {
    bool firstSongOnce = false,
    bool lastSongOnce = false,
  }) => call(
    'S',
    'PL',
    expected: steps.length,
    params: {
      'PL': fileName,
      'FS': firstSongOnce ? 1 : 0,
      'LS': lastSongOnce ? 1 : 0,
      'A': [
        for (final s in steps) {'F': s.fseq, 'A': s.audio, 'P': s.pauseSeconds},
      ],
    },
  );

  /// Deletes playlist [fileName] (with ".plst"), following playlists.html's
  /// own DeletePlaylist() (T=S/M="DP").
  Future<void> deletePlaylist(String fileName) =>
      call('S', 'DP', params: {'PL': fileName});

  /// Sets the controller's Continuous Player (Player > Continuous) to loop
  /// playlist [fileName] (with ".plst") forever, following continuous.html's
  /// own code (T=S/M="CP").
  Future<void> setContinuousPlaylist(String fileName) =>
      call('S', 'CP', params: {'CP': fileName});

  /// Makes playlist [playlistName] (".plst" appended here) hold just
  /// [fseqFileName] as its only step, creating the playlist first if it
  /// doesn't exist. Returns the playlist's file name (with ".plst"). Pair
  /// with [setContinuousPlaylist] to loop it, or [setSchedules] to play it on
  /// a schedule - the Falcon web UI's own standalone-play mechanism (Player >
  /// Playlists, Player > Continuous, Player > Schedules; reverse-engineered
  /// from their own /api calls rather than xLights', which uses neither),
  /// distinct from - and more precise than - board mode 5's "loop whatever
  /// .fseq files are on the card, in filename order" behaviour set by
  /// [configure].
  Future<String> ensurePlaylist(
    String playlistName,
    String fseqFileName,
  ) async {
    final fileName = '$playlistName.plst';
    if (!(await playlists()).contains(fileName)) {
      await addPlaylist(playlistName);
    }
    await savePlaylist(fileName, [
      (fseq: fseqFileName, audio: '', pauseSeconds: 0),
    ]);
    return fileName;
  }

  /// Every schedule entry (Player > Schedules), following schedules.html's
  /// own getSchedules() (T=Q/M="SC"). Times come back "HH:MM".
  Future<List<FalconScheduleEntry>> schedules() async {
    final out = <FalconScheduleEntry>[];
    for (var b = 0; b < 64; b++) {
      final r = await call('Q', 'SC', batch: b);
      final a = r['P'] is Map ? (r['P'] as Map)['A'] : null;
      if (a is List) {
        out.addAll(
          a.whereType<Map>().map(
            (e) => (
              playlist: '${e['PL']}',
              startDate: '${e['SD']}',
              endDate: '${e['ED']}',
              startTime: '${e['ST']}'.substring(0, 5),
              endTime: '${e['ET']}'.substring(0, 5),
              repeat: _int(e['R']) == 1,
              priority: _int(e['P']),
              daysMask: _int(e['WD']),
            ),
          ),
        );
      }
      if (_int(r['F']) == 1 || a is! List) break;
    }
    return out;
  }

  /// Replaces every schedule entry with [entries] (5 per /api call, as
  /// schedules.html's own SavePlaylist-style batch sender does; T=S/M="SC").
  Future<void> setSchedules(List<FalconScheduleEntry> entries) async {
    const batchSize = 5;
    for (var i = 0; i == 0 || i < entries.length; i += batchSize) {
      await call(
        'S',
        'SC',
        batch: i ~/ batchSize,
        expected: entries.length,
        index: i,
        params: {
          'A': [
            for (final e in entries.skip(i).take(batchSize))
              {
                'PL': e.playlist,
                'SD': e.startDate,
                'ED': e.endDate,
                'ST': e.startTime,
                'ET': e.endTime,
                'R': e.repeat ? 1 : 0,
                'P': e.priority,
                'WD': e.daysMask,
              },
          ],
        },
      );
    }
  }

  /// Makes playlist [playlistName] hold just [fseqFileName] (see
  /// [ensurePlaylist]), then either loops it forever ([schedule] null or
  /// disabled - [setContinuousPlaylist], clearing any schedule entries for
  /// it) or plays it on [schedule]'s window ([setSchedules], clearing the
  /// continuous playlist if it was this one).
  Future<void> setPlayback(
    String playlistName,
    String fseqFileName,
    ShowSchedule? schedule,
  ) async {
    final fileName = await ensurePlaylist(playlistName, fseqFileName);
    final existing = await schedules();
    final others = existing.where((e) => e.playlist != fileName).toList();
    if (schedule == null || !schedule.enabled) {
      if (others.length != existing.length) await setSchedules(others);
      await setContinuousPlaylist(fileName);
    } else {
      final st = await status();
      if ('${st['CP']}' == fileName) await setContinuousPlaylist('');
      await setSchedules([...others, schedule.falconEntry(fileName)]);
    }
  }

  /// Sets up [cp]'s controller: its pixel ports, and either E1.31/DDP input
  /// ([standalone] false, following V4_SetInputMode/V4_SendInputs) or
  /// standalone player mode ([standalone] true, so it loops whatever
  /// sequence(s) are on it - see [uploadSequence]).
  Future<void> configure(
    ControllerPlan cp,
    void Function(String) log, {
    Duration rebootWait = const Duration(seconds: 20),
    bool standalone = false,
  }) async {
    final model = cp.controller.model;
    var st = await status();
    final board = model.falconBoardMode ?? _int(st['B']);
    final mode = standalone
        ? _controllerModePlayer
        : (cp.ddp ? 2 : 0); // V4_CONTROLLERMODE_DDP / _E131_ARTNET
    final ps = cp.inputBase; // start channel - 1
    if (_int(st['B']) != board ||
        _int(st['O']) != mode ||
        _int(st['ps']) != ps) {
      log(
        standalone
            ? 'Setting standalone player mode, ${model.ports} ports…'
            : 'Setting ${cp.ddp ? 'DDP' : 'E1.31'} input, ${model.ports} ports…',
      );
      final r = await call(
        'S',
        'BM',
        params: {'B': board, 'O': mode, 'ps': ps},
      );
      if (_int(r['RB']) == 1) {
        log('Controller is rebooting…');
        await Future<void>.delayed(rebootWait);
        st = await _waitForStatus();
      } else {
        st = await status();
      }
    }
    if (!standalone && !cp.ddp) {
      log('Setting universes ${cp.universeStart}-${cp.universeEnd}…');
      await call(
        'S',
        'IN',
        expected: 1,
        params: {
          'A': [
            {
              'u': cp.universeStart,
              'c': cp.universeSize,
              'uc': cp.universeCount,
              'p': 0,
            },
          ],
        },
      );
    }
    final existing = await strings();
    final addressing = _int(st['A']);
    final strs = falconV4Strings(cp, addressing, existing);
    log('Sending ${strs.length} ports…');
    for (final (i, s) in strs.indexed) {
      await call(
        'S',
        'SP',
        batch: i,
        expected: strs.length,
        index: i,
        params: {
          'AD': addressing,
          'B': 255, // board mode 255 = leave unchanged
          'ps': -10,
          'A': [s],
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<Map<String, dynamic>> _waitForStatus() async {
    for (var i = 0; i < 20; i++) {
      try {
        return await status();
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    throw UploadException('$ip: Falcon did not come back after rebooting.');
  }
}

// ── Genius ──────────────────────────────────────────────────────────────────

/// Experience::EncodeBrightness.
int geniusBrightness(int b) {
  if (b < 30) {
    final i = b + 2;
    return i - i % 5;
  }
  final i = b + 5;
  return i - i % 10;
}

/// Applies [cp] to a Genius /api/config document ([localOutputs] ports).
/// Long-range outputs (after the local ones) are left as they are.
/// [standalone] (following xLights' Experience.cpp, which calls this mode
/// "standalone") sets it to loop whatever it has been sent, with no E1.31/DDP
/// input needed.
Map<String, dynamic> geniusConfig(
  Map<String, dynamic> config,
  ControllerPlan cp,
  int localOutputs, {
  bool hasEfuses = false,
  bool standalone = false,
}) {
  final cfg = jsonDecode(jsonEncode(config)) as Map<String, dynamic>;
  final sys = (cfg['system'] as Map? ?? {}).cast<String, dynamic>();
  sys['friendly_name'] = cp.controller.name;
  sys['auto_chain_all_outputs'] = false;
  if (standalone) {
    sys['operating_mode'] = 'standalone';
  } else if (cp.ddp) {
    sys['operating_mode'] = 'ddp';
    sys['start_channel'] = cp.channelStart + 1;
  } else {
    sys['operating_mode'] = 'e1.31';
    cfg['inputs'] = [
      {
        'start_universe': cp.universeStart,
        'number_of_universes': cp.universeCount,
        'channels_per_universe': cp.universeSize,
        'start_channel': 1,
      },
    ];
  }
  cfg['system'] = sys;

  final outputs = [...(cfg['outputs'] as List? ?? const [])];
  while (outputs.length < localOutputs) {
    outputs.add(<String, dynamic>{});
  }
  for (var p = 0; p < localOutputs; p++) {
    final s = p < cp.slots.length ? cp.slots[p] : null;
    final m = s?.model;
    outputs[p] = <String, dynamic>{
      'long_range_port_index': null,
      if (hasEfuses) 'power_enabled': true,
      'virtual_strings': [
        if (s != null && m != null)
          {
            'n': controllerStringName(m, s.port),
            'sc': cp.controllerChannel(s),
            'ec': s.pixelCount,
            'b': geniusBrightness(s.brightness),
            'st': colorOrders[s.colorOrder].toLowerCase(),
            if (s.nullPixels > 0) 'sn': s.nullPixels,
          }
        else
          {'sc': 0, 'ec': 0},
      ],
      if (m != null) 'disabled': false,
    };
  }
  cfg['outputs'] = outputs;
  return cfg;
}

class GeniusDevice extends HttpDevice {
  GeniusDevice(super.ip, {super.client});

  /// Uploads [bytes] (a plain FSEQ v2, as [convertFseq] makes) as [fileName]
  /// (POST /upload, following Experience::UploadSequence).
  Future<void> uploadSequence(
    Uint8List bytes,
    String fileName, {
    void Function(double)? onProgress,
  }) => postFile(
    '/upload',
    const {},
    fileName,
    bytes,
    fieldName: 'avatar',
    headers: const {'X-Requested-With': 'FPPConnect'},
    onProgress: onProgress,
  );

  /// Sets up [cp]'s controller: its pixel ports, and either E1.31/DDP input
  /// ([standalone] false) or standalone player mode ([standalone] true, so
  /// it loops whatever sequence(s) it has - see [uploadSequence]).
  Future<void> configure(
    ControllerPlan cp,
    void Function(String) log, {
    bool standalone = false,
  }) async {
    final state = await getJson('/api/state');
    final sys = state is Map && state['system'] is Map
        ? (state['system'] as Map).cast<String, dynamic>()
        : throw UploadException(
            '$ip: not a Genius controller (no /api/state).',
          );
    final local = _int(sys['number_of_local_outputs']);
    final usedPorts = cp.slots.where((s) => s.model != null).map((s) => s.port);
    if (usedPorts.any((p) => p > local)) {
      throw UploadException(
        '$ip: this ${sys['controller_model_name'] ?? 'Genius'} has $local '
        'local outputs, but the show uses port ${usedPorts.reduce(math.max)}.',
      );
    }
    final config = await getJson('/api/config');
    if (config is! Map) {
      throw UploadException('$ip: could not read /api/config.');
    }
    log(
      standalone
          ? 'Setting standalone player mode and $local outputs…'
          : 'Sending ${cp.ddp ? 'DDP' : 'E1.31'} input and $local outputs…',
    );
    // POST: a PUT 404s against the real device, confirmed live.
    await sendJson(
      'POST',
      '/api/config',
      geniusConfig(
        config.cast<String, dynamic>(),
        cp,
        local,
        hasEfuses: sys['has_efuses'] == true,
        standalone: standalone,
      ),
    );
  }

  /// The standalone (SD card) playlist/schedule (Data Sources > SD Card),
  /// following that page's own GET /api/standalone/playlist.
  Future<Map<String, dynamic>> playlist() async {
    final r = await getJson('/api/standalone/playlist');
    if (r is! Map) {
      throw UploadException('$ip: could not read the SD card playlist.');
    }
    return r.cast<String, dynamic>();
  }

  /// Replaces the standalone playlist with just [fseqFileName], looping
  /// forever ([schedule] null or disabled) or playing on [schedule]'s window
  /// - following the same page's own POST /api/standalone/playlist.
  Future<void> setPlaylist(String fseqFileName, ShowSchedule? schedule) async {
    final body = (schedule ?? ShowSchedule()).geniusPlaylistJson(fseqFileName);
    final r = await sendJson('POST', '/api/standalone/playlist', body);
    if (r is! Map || r['success'] != true) {
      throw UploadException('$ip: Genius refused the playlist ($r).');
    }
  }
}

// ── ESPixelStick V4 ──────────────────────────────────────────────────────────
// Reverse engineered from the V4 web UI itself (fs/www/js/script.js), since
// V4 speaks neither xLights' nor FPP's network protocols: GET/PUT
// /conf/input_config.json and /conf/output_config.json, each holding
// {"input_config"|"output_config": {"channels": [...one per physical input
// or output...]}}. Each channel is itself {"type": <key>, "<key>": {"type":
// "<name>", ...its fields}, ...one entry per mode the channel can run}; the
// web UI reads the option list from these keys, so the available modes and
// their numeric keys are not fixed and must come from the device's own
// reply (confirmed against xLights' own ESPixelStick.cpp, which reads these
// the same way: inputConfig["channels"]["0"], an object keyed by string
// index, never a JSON array).

/// [channels]' primary (index "0") entry.
Map<String, dynamic> _firstChannel(Object? channels) {
  if (channels is Map && channels['0'] is Map) {
    return (channels['0'] as Map).cast<String, dynamic>();
  }
  throw UploadException('no channels in its config');
}

/// [channels]' entries in index order, skipping any non-numeric key (some
/// firmware builds keep extra metadata, e.g. "scan", alongside the channel
/// indices).
List<Map<String, dynamic>> _channelEntries(Object? channels) {
  if (channels is! Map) return const [];
  final keys =
      channels.keys
          .map((k) => '$k')
          .where((k) => int.tryParse(k) != null)
          .toList()
        ..sort((a, b) => int.parse(a).compareTo(int.parse(b)));
  return [for (final k in keys) (channels[k] as Map).cast<String, dynamic>()];
}

/// The key, in one "channels" entry (`{"type":…, "0":{...}, "1":{...}, …}`),
/// of the first mode whose own config has [field] - e.g. a local-FSEQ-player
/// input (found by its "fseqfilename" field) or a pixel output (found by its
/// "pixel_count" field). Mode names vary across ESPixelStick boards and
/// firmware builds, so this goes by the shape of each mode's config instead
/// of its name.
String? _espModeWithField(Map<String, dynamic> channel, String field) {
  for (final k in channel.keys) {
    if (k == 'type') continue;
    final v = channel[k];
    if (v is Map && v.containsKey(field)) return k;
  }
  return null;
}

/// Switches an ESPixelStick V4 /conf/input_config.json document's primary
/// input to whichever of its modes plays a local FSEQ (found by its
/// "fseqfilename" field - typically called "FPP Remote"), and selects
/// [fileName] there. Per the firmware's own wiki, setting this ("FSEQ File
/// to Play" in its web UI) makes the ESP "play that file on an endless
/// loop" with no separate repeat flag needed - it only stops looping while
/// it is actually receiving E1.31/DDP/FPP sync data.
Map<String, dynamic> espixelStickInputConfig(
  Map<String, dynamic> config,
  String fileName,
) {
  final cfg = jsonDecode(jsonEncode(config)) as Map<String, dynamic>;
  final ic = (cfg['input_config'] as Map?)?.cast<String, dynamic>();
  if (ic == null) {
    throw UploadException('not an ESPixelStick (no input_config)');
  }
  final ch = _firstChannel(ic['channels']);
  final key = _espModeWithField(ch, 'fseqfilename');
  if (key == null) {
    throw UploadException('does not offer a local FSEQ player input mode');
  }
  final mode = (ch[key] as Map).cast<String, dynamic>();
  mode['fseqfilename'] = fileName;
  mode['FPPoverride'] = true;
  mode['SendFppSync'] = false;
  ch['type'] = int.parse(key);
  return cfg;
}

/// Applies [cp] to an ESPixelStick V4 /conf/output_config.json document: each
/// output already set to a pixel-driver mode (found by its "pixel_count"
/// field) gets that port's slot from [cp]; others (Serial, Relay, Disabled,
/// …) are left as they are.
Map<String, dynamic> espixelStickOutputConfig(
  Map<String, dynamic> config,
  ControllerPlan cp,
) {
  final cfg = jsonDecode(jsonEncode(config)) as Map<String, dynamic>;
  final oc = (cfg['output_config'] as Map?)?.cast<String, dynamic>();
  if (oc == null) {
    throw UploadException('not an ESPixelStick (no output_config)');
  }
  final channels = _channelEntries(oc['channels']);
  for (final (i, ch) in channels.indexed) {
    if (i >= cp.slots.length) break;
    final key = _espModeWithField(ch, 'pixel_count');
    if (key == null) continue; // not a pixel output; leave it
    final s = cp.slots[i];
    final m = s.model;
    final mode = (ch[key] as Map).cast<String, dynamic>();
    mode['pixel_count'] = m == null ? 0 : s.pixelCount;
    mode['group_size'] = 1;
    mode['brightness'] = m == null ? 0 : s.brightness;
    mode['prependnullcount'] = m == null ? 0 : s.nullPixels;
    if (m != null) {
      mode['color_order'] = colorOrders[s.colorOrder].toLowerCase();
    }
    ch['type'] = int.parse(key);
  }
  return cfg;
}

class EspixelStickDevice extends HttpDevice {
  EspixelStickDevice(super.ip, {super.client});

  /// Uploads [bytes] as [fileName] (POST /upload, field "file" - its web
  /// UI's own file manager, a plain Dropzone upload). Paced like an SB
  /// device's: this firmware is ESPAsyncWebServer-based too, so it likely
  /// has the same no-backpressure risk.
  Future<void> uploadSequence(
    Uint8List bytes,
    String fileName, {
    void Function(double)? onProgress,
  }) => postFile(
    '/upload',
    const {},
    fileName,
    bytes,
    bytesPerSecond: sbUploadBytesPerSecond,
    onProgress: onProgress,
  );

  /// Sets up [cp]'s controller: its pixel outputs, and its primary input to
  /// play [fseqFileName] standalone (see [espixelStickOutputConfig] and
  /// [espixelStickInputConfig]).
  Future<void> configure(
    ControllerPlan cp,
    String fseqFileName,
    void Function(String) log,
  ) async {
    final outputConfig = await getJson('/conf/output_config.json');
    if (outputConfig is! Map) {
      throw UploadException('$ip: could not read /conf/output_config.json.');
    }
    log('Sending pixel outputs…');
    await sendJson(
      'PUT',
      '/conf/output_config.json',
      espixelStickOutputConfig(outputConfig.cast<String, dynamic>(), cp),
    );
    final inputConfig = await getJson('/conf/input_config.json');
    if (inputConfig is! Map) {
      throw UploadException('$ip: could not read /conf/input_config.json.');
    }
    log('Setting it to play $fseqFileName…');
    await sendJson(
      'PUT',
      '/conf/input_config.json',
      espixelStickInputConfig(
        inputConfig.cast<String, dynamic>(),
        fseqFileName,
      ),
    );
  }
}

// ── FPP (Falcon Player) ──────────────────────────────────────────────────────
// FPP's REST API (FalconChristmas/fpp www/api/index.php), used the way
// xLights' FPP Connect uses it (src-core/controllers/FPP.cpp).

/// Bytes per chunk of an FPP upload. FPP joins the chunks when they add up
/// to Upload-Length; xLights sends 16 MB ones, smaller ones show progress.
const fppUploadChunk = 1 << 20;

class FppDevice extends HttpDevice {
  FppDevice(super.ip, {super.client});

  /// /api/system/info: its version, platform and "Mode" ("player",
  /// "remote", ...). Fails if it isn't an FPP.
  Future<Map<String, dynamic>> info() async {
    final j = await getJson('/api/system/info');
    if (j is! Map || (j['Version'] == null && j['Mode'] == null)) {
      throw UploadException('$ip: not an FPP (no /api/system/info).');
    }
    return j.cast<String, dynamic>();
  }

  /// Uploads [bytes] to FPP's [dir] ("sequences") as [fileName]: PATCH
  /// `/api/file/<dir>` in chunks with Upload-Name, Upload-Offset and
  /// Upload-Length headers (FPP 7+; xLights' uploadFileV7). Older FPP
  /// without it gets POST `/api/file/uploads/<name>` and a move.
  Future<void> uploadFile(
    String dir,
    String fileName,
    Uint8List bytes, {
    void Function(double)? onProgress,
  }) async {
    for (var o = 0; o < bytes.length || o == 0; o += fppUploadChunk) {
      final end = math.min(o + fppUploadChunk, bytes.length);
      final req = http.Request('PATCH', url('/api/file/$dir'))
        ..headers.addAll({
          'Content-Type': 'application/offset+octet-stream',
          'X-Requested-With': 'FPPConnect',
          'Upload-Name': fileName,
          'Upload-Offset': '$o',
          'Upload-Length': '${bytes.length}',
        })
        ..bodyBytes = bytes.sublist(o, end);
      final http.Response r;
      try {
        r = await http.Response.fromStream(
          await client.send(req).timeout(timeout * 6),
        );
      } catch (e) {
        _fail('upload of $fileName', e);
      }
      if (o == 0 && (r.statusCode == 404 || r.statusCode == 405)) {
        return _uploadLegacy(fileName, bytes, onProgress);
      }
      final j = _decode('upload of $fileName', r);
      onProgress?.call(bytes.isEmpty ? 1 : end / bytes.length);
      if (end >= bytes.length) {
        final size = j is Map ? '${j['size']}' : '';
        if (size != '${bytes.length}') {
          throw UploadException(
            '$ip: upload of $fileName did not complete (${r.body}).',
          );
        }
        return;
      }
    }
  }

  Future<void> _uploadLegacy(
    String fileName,
    Uint8List bytes,
    void Function(double)? onProgress,
  ) async {
    final name = fileName; // url() encodes the path
    try {
      final r = await client
          .post(
            url('/api/file/uploads/$name'),
            headers: const {
              'Content-Type': 'application/octet-stream',
              'X-Requested-With': 'FPPConnect',
            },
            body: bytes,
          )
          .timeout(timeout * 6);
      _decode('upload of $fileName', r);
    } on UploadException {
      rethrow;
    } catch (e) {
      _fail('upload of $fileName', e);
    }
    onProgress?.call(1);
    await getJson('/api/file/move/$name');
  }

  /// Replaces FPP's E1.31/DDP output list with [plan]'s controllers (other
  /// kinds of channel output are kept).
  Future<void> setOutputs(PortPlan plan) async {
    Object? current;
    try {
      current = await getJson('/api/channel/output/universeOutputs');
    } on UploadException {
      current = null; // none yet
    }
    await sendJson(
      'POST',
      '/api/channel/output/universeOutputs',
      mergeFppUniverseOutputs(current, plan),
    );
  }

  /// Creates or replaces playlist [name].
  Future<void> setPlaylist(String name, Map<String, dynamic> playlist) =>
      sendJson('POST', '/api/playlist/$name', playlist);

  /// Puts [schedule]'s entry for [playlist] in FPP's schedule (keeping the
  /// other entries) and has the scheduler reload it.
  /// Replaces this show's schedule entries with one for [schedule], or
  /// removes them when it is null.
  Future<void> setSchedule(String playlist, ShowSchedule? schedule) async {
    final current = await getJson('/api/schedule');
    await sendJson(
      'POST',
      '/api/schedule',
      mergeFppSchedule(current, playlist, schedule),
    );
  }

  Future<void> stopPlaylists() => postNoBody('/api/playlists/stop');

  /// Makes fppd loop sequence [fseqName] (without .fseq) as an effect from
  /// start-up, through an FPPD_STARTED command preset; null removes it.
  /// FPP reloads the presets file as soon as it changes.
  Future<void> setStartupEffect(String? fseqName) async {
    const path = '/api/configfile/commandPresets.json';
    final http.Response r;
    try {
      r = await client.get(url(path)).timeout(timeout);
    } catch (e) {
      _fail('GET $path', e);
    }
    // Only a missing file starts empty: anything else unreadable stops here
    // rather than overwrite the user's presets.
    final current = r.statusCode == 404 ? null : _decode('GET $path', r);
    if (current != null && current is! Map) {
      throw UploadException(
        '$ip: commandPresets.json is not what FPP normally writes; '
        'left it alone.',
      );
    }
    await sendJson('POST', path, mergeFppStartupEffect(current, fseqName));
  }

  /// Restarts fppd so the new outputs apply (as xLights does), then waits
  /// for it to answer again.
  Future<void> restartFppd() async {
    try {
      await getJson('/api/system/fppd/restart');
    } on UploadException {
      // It may drop the connection while restarting.
    }
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      try {
        final s = await getJson('/api/fppd/status');
        if (s is Map && s['fppd'] != 'Not Running') return;
      } on UploadException {
        // not back yet
      }
    }
    throw UploadException('$ip: fppd did not come back after a restart.');
  }

  /// Starts playlist [name] now, repeating.
  Future<void> startPlaylist(String name) async {
    try {
      final r = await client
          .post(url('/api/playlist/$name/start/true'))
          .timeout(timeout);
      _decode('starting $name', r);
    } on UploadException {
      rethrow;
    } catch (e) {
      _fail('starting $name', e);
    }
  }
}

int _int(Object? v) => switch (v) {
  int i => i,
  num n => n.toInt(),
  String s => int.tryParse(s) ?? 0,
  _ => 0,
};

String _ascii(String s) => s.replaceAll(RegExp(r'[^\x20-\x7E]'), '');

/// Configures [cp]'s controller over the network. Returns false for
/// controllers that can't be configured this way (use the setup sheet).
Future<bool> configureController(
  ControllerPlan cp,
  void Function(String) log, {
  http.Client? client,
}) async {
  final c = cp.controller;
  switch (c.model.autoConfig) {
    case AutoConfig.sbPixel16:
      final d = SbDevice(c.ip, client: client);
      final json = buildControllerNetConfigJson(cp);
      log('Sending port setup…');
      await d.postConfig(json);
      // A config.json on its SD card overrides the saved config at boot, so
      // replace it too. No card is fine.
      try {
        await d.writeFile(
          '/config.json',
          Uint8List.fromList(utf8.encode(json)),
        );
      } on UploadException catch (e) {
        if (!e.message.contains('no SD card')) rethrow;
      }
      log('Rebooting…');
      await d.reboot();
      return true;
    case AutoConfig.falconV4:
      await FalconV4Device(c.ip, client: client).configure(cp, log);
      return true;
    case AutoConfig.genius:
      await GeniusDevice(c.ip, client: client).configure(cp, log);
      return true;
    case AutoConfig.espixelStick:
      // Standalone only (its own "FPP Remote" input mode playing an uploaded
      // FSEQ, not an E1.31/DDP receiver) - see EspixelStickDevice, used
      // directly by the upload dialog's ESPixelStick branch.
      return false;
    case AutoConfig.none:
      return false;
  }
}
