/// xLights model states: named sets of nodes defined on a model (Model >
/// States in xLights) and saved in its .xmodel as `<stateInfo>` elements,
/// e.g. the digits of a countdown clock or the faces of a pumpkin.
library;

import 'package:xml/xml.dart';

/// One state: the nodes it lights and, if the definition has custom colors,
/// its color.
class ModelState {
  ModelState(this.name, this.nodes, [this.color]);

  final String name;

  /// 0-based node indexes in wiring order.
  final List<int> nodes;

  /// 0xRRGGBB, or null to use the effect's color.
  final int? color;

  Map<String, dynamic> toJson() => {
    'name': name,
    'nodes': nodes,
    'color': ?color,
  };

  static ModelState? fromJson(Object? j) {
    if (j is! Map) return null;
    return ModelState(j['name'] as String? ?? '', [
      for (final n in j['nodes'] as List? ?? const [])
        if (n is num) n.toInt(),
    ], (j['color'] as num?)?.toInt());
  }
}

/// A state definition: a group of states, e.g. "Digits" with 0-9.
class StateDef {
  StateDef(this.name, this.states, {this.customColors = false});

  final String name;
  final List<ModelState> states;

  /// Whether each state's own color is used rather than the effect's.
  final bool customColors;

  /// Every state called [name]. Several `sN` entries may share a name (e.g.
  /// the segments of one digit) and light together.
  List<ModelState> named(String name) => [
    for (final s in states)
      if (s.name == name) s,
  ];

  /// The names Cycle steps through: every whole number from the lowest name
  /// ending in one to the highest, with '' (nothing lit) for a number no
  /// state has, as xLights counts through them; then the other names. So a
  /// "Flap" with only states 1 and 3 is up, down, up, down. [range] widens
  /// the count, e.g. to the numbers the model's other definitions use, so
  /// they all keep the same beat.
  List<String> cycle([(int, int)? range]) {
    final byNumber = <int, String>{};
    final other = <String>[];
    for (final n in names) {
      final v = _endNumber(n);
      if (v == null || byNumber.containsKey(v)) {
        other.add(n);
      } else {
        byNumber[v] = n;
      }
    }
    if (byNumber.isEmpty) return other;
    var (lo, hi) = numberRange!;
    if (range != null) {
      lo = range.$1 < lo ? range.$1 : lo;
      hi = range.$2 > hi ? range.$2 : hi;
    }
    return [
      if (hi - lo < 1000)
        for (var v = lo; v <= hi; v++) byNumber[v] ?? ''
      else
        ...byNumber.values,
      ...other,
    ];
  }

  /// Lowest and highest number the state names end with; null if none do.
  (int, int)? get numberRange {
    (int, int)? r;
    for (final s in states) {
      final v = _endNumber(s.name);
      if (v == null) continue;
      r = r == null ? (v, v) : (v < r.$1 ? v : r.$1, v > r.$2 ? v : r.$2);
    }
    return r;
  }

  /// The distinct state names, sorted by the number they end with ("Digit 2"
  /// before "Digit 10"); names without one follow in their xLights order.
  List<String> get names {
    final seen = <String>[];
    for (final s in states) {
      if (!seen.contains(s.name)) seen.add(s.name);
    }
    const end = _endNumber;
    final order = {for (final (i, n) in seen.indexed) n: i};
    return seen..sort((a, b) {
      final x = end(a), y = end(b);
      if (x != null && y != null && x != y) return x - y;
      if (x != null && y == null) return -1;
      if (x == null && y != null) return 1;
      return order[a]! - order[b]!;
    });
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    if (customColors) 'customColors': true,
    'states': [for (final s in states) s.toJson()],
  };

  static StateDef? fromJson(Object? j) {
    if (j is! Map) return null;
    return StateDef(j['name'] as String? ?? '', [
      for (final s in j['states'] as List? ?? const []) ?ModelState.fromJson(s),
    ], customColors: j['customColors'] == true);
  }
}

int? _endNumber(String n) =>
    int.tryParse(RegExp(r'(\d+)\s*$').firstMatch(n)?[1] ?? '');

/// [nodes] (0-based) as xLights writes them: 1-based numbers and ranges,
/// e.g. "1-3,7".
String nodeSpec(Iterable<int> nodes) {
  final sorted = nodes.toSet().toList()..sort();
  final parts = <String>[];
  for (var i = 0; i < sorted.length; i++) {
    final a = sorted[i];
    var b = a;
    while (i + 1 < sorted.length && sorted[i + 1] == b + 1) {
      b = sorted[++i];
    }
    parts.add(a == b ? '${a + 1}' : '${a + 1}-${b + 1}');
  }
  return parts.join(',');
}

/// Reads node numbers and ranges ("1-3,7") into 0-based indexes below
/// [nodeCount].
List<int> parseNodeSpec(String spec, int nodeCount) =>
    _nodes(spec, null, nodeCount);

List<StateDef> statesFromJson(Object? j) => [
  if (j is List)
    for (final d in j) ?StateDef.fromJson(d),
];

/// Reads the `<stateInfo>` definitions of an xLights model element.
///
/// Each state is an attribute `sN` with its nodes, `sN-Name` and optionally
/// `sN-Color`. A "NodeRange" definition lists node numbers and ranges
/// ("1-10,15"); a "SingleNode" definition lists node names from the model's
/// `NodeNames`, falling back to numbers when a name isn't found. States with
/// no name or no nodes are skipped, as xLights does.
List<StateDef> parseStateInfo(XmlElement model, int nodeCount) {
  final names = <String, int>{};
  final nodeNames = (model.getAttribute('NodeNames') ?? '').split(',');
  for (var i = 0; i < nodeNames.length; i++) {
    final n = nodeNames[i].trim();
    if (n.isNotEmpty) names.putIfAbsent(n, () => i);
  }
  final defs = <StateDef>[];
  for (final e in model.childElements) {
    if (e.name.local.toLowerCase() != 'stateinfo') continue;
    final attrs = {for (final a in e.attributes) a.name.local: a.value};
    final custom = attrs['CustomColors'] == '1';
    final byName = (attrs['Type'] ?? 'SingleNode') == 'SingleNode';
    final keys = attrs.keys.where((k) => RegExp(r'^s\d+$').hasMatch(k)).toList()
      ..sort((a, b) => int.parse(a.substring(1)) - int.parse(b.substring(1)));
    final states = <ModelState>[];
    for (final k in keys) {
      final name = (attrs['$k-Name'] ?? '').trim();
      if (name.isEmpty) continue;
      final nodes = _nodes(attrs[k]!, byName ? names : null, nodeCount);
      if (nodes.isEmpty) continue;
      states.add(ModelState(name, nodes, _color(attrs['$k-Color'])));
    }
    if (states.isEmpty) continue;
    defs.add(
      StateDef(
        attrs['Name'] ?? 'States ${defs.length + 1}',
        states,
        customColors: custom,
      ),
    );
  }
  return defs;
}

List<int> _nodes(String spec, Map<String, int>? names, int nodeCount) {
  final out = <int>{};
  void add(int node) {
    if (node >= 1 && node <= nodeCount) out.add(node - 1);
  }

  for (var part in spec.split(',')) {
    part = part.trim();
    if (part.isEmpty) continue;
    final named = names?[part];
    if (named != null) {
      if (named < nodeCount) out.add(named);
      continue;
    }
    final m = RegExp(r'^(\d+)\s*-\s*(\d+)$').firstMatch(part);
    if (m != null) {
      final a = int.parse(m[1]!), b = int.parse(m[2]!);
      for (var n = a < b ? a : b; n <= (a < b ? b : a); n++) {
        add(n);
      }
    } else if (int.tryParse(part) case final n?) {
      add(n);
    }
  }
  return out.toList()..sort();
}

int? _color(String? c) {
  if (c == null) return null;
  final hex = c.trim().replaceFirst('#', '');
  if (hex.length != 6) return null;
  return int.tryParse(hex, radix: 16);
}
