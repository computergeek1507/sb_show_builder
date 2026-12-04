/// An xLights controller's port wiring (from `xlights_rgbeffects.xml`) turned
/// into an SB Pixel 16 config: input protocol, universes, and each port's
/// pixel count, start channel, null pixels, grouping, brightness and color
/// order.
///
/// Port sizes come from the gaps between the models' start channels on the
/// controller (xLights auto layout packs them in port order), so no model
/// shape has to be measured. The last model ends at the controller's channel
/// count, which is exact when xLights sizes the controller (Auto Size).
library;

import 'package:xml/xml.dart';

import 'networks.dart';

// SB Pixel 16 limits (SBPixel16.h)
const pixel16Ports = 16;
const pixel16MaxPixels = 340; // MAX_PIXELS
const pixel16MaxNulls = 50; // MAX_NULL_PIXELS
const pixel16MaxGroup = 8; // MAX_GROUPING

/// SB Pixel 16 color order codes (CO_GRB ... CO_BRG).
const pixel16ColorOrders = {
  'GRB': 0,
  'RGB': 1,
  'BGR': 2,
  'RBG': 3,
  'GBR': 4,
  'BRG': 5,
};

/// One string (a model, or one string of a multi-string model) on a port.
class PortString {
  PortString(this.model, this.port, this.start, this.channels, this.conn);
  final String model;
  final int port; // 1-based
  final int start; // 0-based absolute channel
  final int channels;
  final XmlElement? conn; // the model's ControllerConnection
  int get end => start + channels;
}

class PortSetup {
  PortSetup(this.port);
  final int port; // 1-based
  final strings = <PortString>[];
  int start = 0; // 0-based absolute channel of the first string
  int pixels = 0;
  int? nullPixels, grouping, brightness, colorOrder;

  bool get used => strings.isNotEmpty;
  String get models => strings.map((s) => s.model).join(', ');
}

class Pixel16Plan {
  Pixel16Plan(this.controller);
  final Controller controller;
  final ports = [for (var i = 1; i <= pixel16Ports; i++) PortSetup(i)];
  final warnings = <String>[];
  final errors = <String>[];

  bool get ddp => controller.protocol == 'DDP';

  /// SB Pixel 16 start channels: counted from 1 at the controller's first
  /// channel, except DDP with "Keep Channel Numbers", which uses xLights'
  /// absolute numbers.
  int startChannelOf(PortSetup p) =>
      p.start - (ddp && controller.keepNumbers ? 0 : controller.start) + 1;

  /// POST /api/config body. Only what xLights decides is sent; settings it
  /// leaves alone (network, DMX, schedule) stay as they are on the controller.
  Map<String, dynamic> configJson() => {
    'protocol': ddp ? 1 : 0, // PROTO_DDP / PROTO_E131
    if (!ddp) 'universeStart': controller.universes.first.$1,
    if (!ddp) 'universeSize': controller.universes.first.$2,
    'ports': [
      for (final p in ports)
        if (p.used)
          {
            'pixelCount': p.pixels,
            'startChannel': startChannelOf(p),
            'nullPixels': p.nullPixels ?? 0,
            'grouping': p.grouping ?? 1,
            'brightness': p.brightness ?? 100,
            'colorOrder': ?p.colorOrder,
          }
        else
          // Unused: one pixel at 0% so it stays dark (as SB Show Builder does).
          {'pixelCount': 1, 'startChannel': 1, 'brightness': 0},
    ],
  };
}

int? _attrInt(XmlElement? el, List<String> names) {
  if (el == null) return null;
  for (final n in names) {
    final v = int.tryParse(el.getAttribute(n) ?? '');
    if (v != null) return v;
  }
  return null;
}

String? _attr(XmlElement? el, List<String> names) {
  if (el == null) return null;
  for (final n in names) {
    final v = el.getAttribute(n);
    if (v != null && v.isNotEmpty) return v;
  }
  return null;
}

/// Channels per node for an xLights StringType.
int _channelsPerNode(String type) {
  final t = type.toLowerCase();
  if (t.contains('rgbw') || t.startsWith('4 channel')) return 4;
  if (t.contains('single color') || t.contains('strobe')) return 1;
  return 3;
}

/// Pixels (nodes) in a model, from its shape; 0 when not worked out here.
int _modelNodes(XmlElement m, String display) {
  int parm(int i) => _attrInt(m, ['parm$i']) ?? 0;
  if (display == 'Custom') {
    var max = 0;
    final packed = m.getAttribute('CustomModelCompressed');
    if (packed != null && packed.isNotEmpty) {
      // "node,row,col;node,row,col;..." (layers as "node,row,col,layer")
      for (final e in packed.split(';')) {
        final n = int.tryParse(e.split(',').first) ?? 0;
        if (n > max) max = n;
      }
      return max;
    }
    for (final t in (m.getAttribute('CustomModel') ?? '').split(
      RegExp(r'[,;|]'),
    )) {
      final n = int.tryParse(t.trim()) ?? 0;
      if (n > max) max = n;
    }
    return max;
  }
  if (display == 'Window Frame') return parm(1) + 2 * parm(2) + parm(3);
  if (display == 'Spinner' || display == 'Sphere') return 0; // not simple
  if (_parm1Strings.contains(display)) return parm(1) * parm(2);
  return 0;
}

/// Display types whose parm1 is the number of strings (each on its own port).
const _parm1Strings = {
  'Single Line',
  'Arches',
  'Horiz Matrix',
  'Vert Matrix',
  'Matrix',
  'Tree',
  'Tree 360',
  'Tree 270',
  'Tree 180',
  'Tree Flat',
  'Tree Ribbon',
  'Star',
  'Icicles',
  'Circle',
  'Candy Canes',
  'Wreath',
  'Spinner',
  'Sphere',
};

/// Plans [c] (one of [all], from parseNetworks) as an SB Pixel 16 from the
/// show's `xlights_rgbeffects.xml` text.
Pixel16Plan planPixel16(
  Controller c,
  List<Controller> all,
  String rgbEffectsXml,
) {
  final plan = Pixel16Plan(c);
  if (!c.usable) {
    plan.errors.add(
      '${c.name} uses ${c.protocol}; the SB Pixel 16 takes '
      'E1.31 or DDP.',
    );
    return plan;
  }
  if (c.protocol == 'E131') {
    final u = c.universes;
    if (u.isEmpty) {
      plan.errors.add('${c.name} has no universes.');
      return plan;
    }
    for (var i = 1; i < u.length; i++) {
      if (u[i].$1 != u[0].$1 + i || u[i].$2 != u[0].$2) {
        plan.errors.add(
          '${c.name}: the SB Pixel 16 needs consecutive '
          'universes of one size (${c.universeText}).',
        );
        return plan;
      }
    }
  }

  final root = XmlDocument.parse(rgbEffectsXml).rootElement;
  final models = <String, XmlElement>{
    for (final m in root.findAllElements('model'))
      if (m.getAttribute('DisplayAs') != 'ModelGroup')
        m.getAttribute('name') ?? '': m,
  };
  final byName = {for (final x in all) x.name: x};

  // Absolute 0-based start of "#universe:ch" / "#ip:universe:ch".
  int? universeStart(int universe, String? ip) {
    for (final x in all) {
      if (x.protocol != 'E131' || (ip != null && x.ip != ip)) continue;
      var ch = x.start;
      for (final (n, size) in x.universes) {
        if (n == universe) return ch;
        ch += size;
      }
    }
    return null;
  }

  final resolving = <String>{};
  int? resolve(String spec) {
    spec = spec.trim();
    final n = int.tryParse(spec);
    if (n != null) return n - 1;
    final colon = spec.lastIndexOf(':');
    if (colon < 1) return null;
    final off = int.tryParse(spec.substring(colon + 1));
    if (off == null) return null;
    final head = spec.substring(0, colon);
    switch (head[0]) {
      case '!':
        final x = byName[head.substring(1)];
        return x == null ? null : x.start + off - 1;
      case '@':
        final name = head.substring(1);
        final m = models[name];
        if (m == null || !resolving.add(name)) return null;
        final base = resolve(m.getAttribute('StartChannel') ?? '');
        resolving.remove(name);
        return base == null ? null : base + off - 1;
      case '#':
        final parts = head.substring(1).split(':');
        final u = int.tryParse(parts.last);
        if (u == null) return null;
        final base = universeStart(u, parts.length > 1 ? parts.first : null);
        return base == null ? null : base + off - 1;
      default: // ">Model:N" (after a model) needs its size: not supported
        return null;
    }
  }

  // Each wired model on this controller, split into strings with known
  // starts ("heads"). Sizes come from the next head.
  final heads =
      <
        (
          int start,
          String model,
          int port,
          int strings,
          XmlElement conn,
          int cpn,
          int? known, // channels from the model's shape, when simple
        )
      >[];
  final cEnd = c.start + c.channels;
  for (final MapEntry(key: name, value: m) in models.entries) {
    final conn = m.getElement('ControllerConnection');
    final port = _attrInt(conn, ['Port']);
    final ctrl = m.getAttribute('Controller');
    final start = resolve(m.getAttribute('StartChannel') ?? '');
    final mine =
        ctrl == c.name ||
        ((ctrl == null || ctrl.isEmpty || ctrl == 'Use Start Channel') &&
            start != null &&
            start >= c.start &&
            start < cEnd);
    if (!mine) continue;
    if (port == null || port < 1) {
      plan.warnings.add('$name is on ${c.name} but has no port: skipped.');
      continue;
    }
    if (start == null) {
      plan.errors.add(
        "$name: can't work out its start channel "
        '(${m.getAttribute('StartChannel')}).',
      );
      continue;
    }
    if (_attrInt(conn, ['SmartRemote']) case final sr? when sr > 0) {
      plan.warnings.add(
        '$name is on a smart remote; the SB Pixel 16 has '
        'none, so it is treated as port $port.',
      );
    }
    final cpn = _channelsPerNode(m.getAttribute('StringType') ?? '');
    final display = m.getAttribute('DisplayAs') ?? '';
    if (m.getAttribute('Advanced') == '1') {
      // Individual start channel per string, each on the next port.
      for (var k = 1; ; k++) {
        final spec = m.getAttribute('String$k');
        if (spec == null) break;
        final s = resolve(spec);
        if (s == null) {
          plan.errors.add(
            "$name string $k: can't work out its start "
            'channel ($spec).',
          );
          continue;
        }
        heads.add((
          s,
          k == 1 ? name : '$name #$k',
          port + k - 1,
          1,
          conn!,
          cpn,
          null,
        ));
      }
      continue;
    }
    final strings = display == 'Custom'
        ? _attrInt(m, ['CustomStrings']) ?? 1
        : _parm1Strings.contains(display)
        ? _attrInt(m, ['parm1']) ?? 1
        : 1;
    heads.add((
      start,
      name,
      port,
      strings < 1 ? 1 : strings,
      conn!,
      cpn,
      _modelNodes(m, display) * cpn,
    ));
  }
  heads.sort((a, b) => a.$1.compareTo(b.$1));

  final strings = <PortString>[];
  for (var i = 0; i < heads.length; i++) {
    final (start, name, port, n, conn, cpn, known) = heads[i];
    if (i > 0 && heads[i - 1].$1 == start) {
      plan.warnings.add(
        '$name starts on the same channel as '
        '${heads[i - 1].$2}: skipped.',
      );
      continue;
    }
    final last = i + 1 == heads.length;
    final gap = (last ? cEnd : heads[i + 1].$1) - start;
    var size = gap;
    if (known != null && known > 0) {
      size = known;
      if (known > gap) {
        plan.warnings.add(
          '$name has ${known ~/ cpn} pixels but the next model starts after '
          '${gap ~/ cpn}; using ${gap ~/ cpn}.',
        );
        size = gap;
      }
    } else if (last && (!c.autoSize || c.protocol == 'E131')) {
      // E1.31 controllers are sized in whole universes, so the end of the
      // last model is a guess.
      plan.warnings.add(
        "$name is the last model on ${c.name} and its size can't be worked "
        "out from its shape, so it runs to the controller's last channel "
        '(${gap ~/ cpn} pixels): check it.',
      );
    }
    if (cpn != 3) {
      plan.warnings.add(
        '$name has $cpn channels per node; the SB Pixel 16 '
        'drives 3-channel RGB pixels.',
      );
    }
    if (size % n != 0) {
      plan.warnings.add(
        '$name: $size channels do not split evenly into $n '
        'strings.',
      );
    }
    final per = size ~/ n;
    for (var k = 0; k < n; k++) {
      strings.add(
        PortString(
          k == 0 ? name : '$name #${k + 1}',
          port + k,
          start + k * per,
          per,
          conn,
        ),
      );
    }
  }

  for (final s in strings) {
    if (s.port > pixel16Ports) {
      plan.errors.add(
        '${s.model} is on port ${s.port}; the SB Pixel 16 has '
        '$pixel16Ports.',
      );
      continue;
    }
    plan.ports[s.port - 1].strings.add(s);
  }

  for (final p in plan.ports.where((p) => p.used)) {
    p.strings.sort((a, b) => a.start.compareTo(b.start));
    final first = p.strings.first;
    p.start = first.start;
    final end = p.strings.map((s) => s.end).reduce((a, b) => a > b ? a : b);
    final span = end - p.start;
    for (var k = 1; k < p.strings.length; k++) {
      final a = p.strings[k - 1], b = p.strings[k];
      if (a.end != b.start) {
        plan.errors.add(
          'Port ${p.port}: ${a.model} (channels ${a.start + 1}-${a.end}) and '
          '${b.model} (from ${b.start + 1}) are not back to back. An SB Pixel '
          '16 port takes one channel range: in xLights, put the models on '
          'this port in order with nothing from another port between them.',
        );
        break;
      }
    }
    p.pixels = (span + 2) ~/ 3;
    if (p.pixels > pixel16MaxPixels) {
      plan.errors.add(
        'Port ${p.port}: ${p.pixels} pixels; the SB Pixel 16 '
        'takes at most $pixel16MaxPixels per port.',
      );
    }
    // Physical settings come from the first model on the port.
    final conn = first.conn;
    p.nullPixels = _attrInt(conn, ['nullNodes', 'NullNodes']);
    if ((p.nullPixels ?? 0) > pixel16MaxNulls) {
      plan.errors.add(
        'Port ${p.port}: ${p.nullPixels} null pixels; at most '
        '$pixel16MaxNulls.',
      );
    }
    p.grouping = _attrInt(conn, ['groupCount', 'GroupCount']);
    if ((p.grouping ?? 1) > pixel16MaxGroup || (p.grouping ?? 1) < 1) {
      plan.errors.add(
        'Port ${p.port}: grouping ${p.grouping}; 1 to '
        '$pixel16MaxGroup.',
      );
    }
    p.brightness =
        _attrInt(conn, ['brightness', 'Brightness']) ?? c.defaultBrightness;
    final order = _attr(conn, ['colorOrder', 'ColorOrder'])?.toUpperCase();
    if (order != null) {
      p.colorOrder = pixel16ColorOrders[order];
      if (p.colorOrder == null) {
        plan.warnings.add(
          'Port ${p.port}: color order $order is not one the '
          'SB Pixel 16 has; left as it is.',
        );
      }
    }
    for (final s in p.strings.skip(1)) {
      if (_attrInt(s.conn, ['nullNodes', 'NullNodes']) case final n?
          when n > 0) {
        plan.warnings.add(
          'Port ${p.port}: ${s.model} has $n null pixels, '
          'but only the first model on a port can have them.',
        );
      }
    }
    for (final s in p.strings) {
      if (_attrInt(s.conn, ['endNullNodes']) case final n? when n > 0) {
        plan.warnings.add(
          'Port ${p.port}: ${s.model} has $n end nulls; the '
          'SB Pixel 16 has no end nulls, so they are not sent.',
        );
      }
    }
  }
  if (!plan.ports.any((p) => p.used) && plan.errors.isEmpty) {
    plan.errors.add('No models are wired to ports on ${c.name}.');
  }
  return plan;
}
