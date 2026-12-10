/// Built-in strips, matrices, trees, stars, arches and circles: props with no
/// vendor .xmodel. The spec is kept with the model so its size can be changed
/// after it was added.
library;

import 'package:xml/xml.dart';

import '../models/wired_model.dart';
import '../services/geometry/arches_geometry.dart';
import '../services/geometry/circle_geometry.dart';
import '../services/geometry/star_geometry.dart';
import '../services/geometry/tree_geometry.dart';

enum ShapeKind { strip, matrix, tree, star, arch, circle }

class ShapeSpec {
  const ShapeSpec.strip(this.count)
    : kind = ShapeKind.strip,
      cols = count,
      rows = 1,
      serpentine = false,
      points = 0,
      degrees = 360,
      layers = const [];
  const ShapeSpec.matrix(this.cols, this.rows, {this.serpentine = true})
    : kind = ShapeKind.matrix,
      count = cols * rows,
      points = 0,
      degrees = 360,
      layers = const [];

  /// A mega tree: [cols] strings (branches), [rows] pixels per string, the
  /// strings spread over [degrees] (360 = a full round tree, 180/270 = a
  /// half or three-quarter tree against a wall).
  const ShapeSpec.tree(this.cols, this.rows, {this.degrees = 360})
    : kind = ShapeKind.tree,
      count = cols * rows,
      serpentine = false,
      points = 0,
      layers = const [];

  /// A [points]-pointed star outline traced by [count] pixels, plus one
  /// smaller star nested inside per entry of [layers] (pixel counts, outer
  /// to inner).
  const ShapeSpec.star(this.count, this.points, {this.layers = const []})
    : kind = ShapeKind.star,
      cols = count,
      rows = 1,
      serpentine = false,
      degrees = 360;

  /// [cols] side-by-side arches, each [rows] pixels.
  const ShapeSpec.arch(this.cols, this.rows)
    : kind = ShapeKind.arch,
      count = cols * rows,
      serpentine = false,
      points = 0,
      degrees = 360,
      layers = const [];

  /// A ring of [count] pixels, plus one smaller concentric ring per entry of
  /// [layers] (pixel counts, outer to inner).
  const ShapeSpec.circle(this.count, {this.layers = const []})
    : kind = ShapeKind.circle,
      cols = count,
      rows = 1,
      serpentine = false,
      points = 0,
      degrees = 360;

  final ShapeKind kind;
  final int count; // pixels (just the outer layer of a layered star/circle)
  final int cols, rows; // meaning depends on kind - see each constructor
  final bool serpentine;
  final int points; // star points; unused (0) for every other kind
  final int degrees; // tree spread; 360 for every other kind
  final List<int> layers; // star/circle inner layers; empty otherwise

  static const maxStripPixels = 5440;
  static const maxSide = 200;
  static const maxStarPoints = 20;
  static const maxLayers = 10; // outer layer included
  static const treeDegrees = [180, 270, 360];

  /// All the shape's pixels, inner layers included.
  int get pixels => layers.fold(count, (a, b) => a + b);

  bool get isStrip => kind == ShapeKind.strip;

  /// Name a new model of this shape gets.
  String get defaultName => switch (kind) {
    ShapeKind.strip => 'Strip $count',
    ShapeKind.matrix => 'Matrix ${cols}x$rows',
    ShapeKind.tree =>
      'Tree ${cols}x$rows${degrees == 360 ? '' : ' $degrees°'}',
    ShapeKind.star => 'Star ${points}pt',
    ShapeKind.arch => 'Arch ${cols}x$rows',
    ShapeKind.circle => 'Circle $count',
  };

  String get source => switch (kind) {
    ShapeKind.strip => 'Built-in strip',
    ShapeKind.matrix => 'Built-in matrix${serpentine ? ', serpentine' : ''}',
    ShapeKind.tree => 'Built-in tree',
    ShapeKind.star => 'Built-in star',
    ShapeKind.arch => 'Built-in arch',
    ShapeKind.circle => 'Built-in circle',
  };

  String get displayAs => switch (kind) {
    ShapeKind.strip => 'Single Line',
    ShapeKind.matrix => 'Matrix',
    ShapeKind.tree => 'Tree',
    ShapeKind.star => 'Star',
    ShapeKind.arch => 'Arches',
    ShapeKind.circle => 'Circle',
  };

  /// Nodes in wiring order. A matrix starts top-left and runs along rows from
  /// the top; serpentine reverses every other row. Tree, star and arch reuse
  /// the same geometry builders as importing a vendor .xmodel, fed a
  /// synthetic element carrying just the attributes each one reads.
  WiredModel toWired({String? name}) {
    final n = name ?? defaultName;
    switch (kind) {
      case ShapeKind.strip:
        final nodes = <WiredNode>[
          for (var i = 0; i < count; i++)
            WiredNode(node: i + 1, x: i.toDouble(), y: 0),
        ];
        return WiredModel.fromNodes(
          name: n,
          displayAs: displayAs,
          nodes: nodes,
        );
      case ShapeKind.matrix:
        final nodes = <WiredNode>[];
        for (var r = 0; r < rows; r++) {
          for (var c = 0; c < cols; c++) {
            final col = serpentine && r.isOdd ? cols - 1 - c : c;
            nodes.add(
              WiredNode(
                node: r * cols + c + 1,
                x: col.toDouble(),
                y: r.toDouble(),
              ),
            );
          }
        }
        return WiredModel.fromNodes(
          name: n,
          displayAs: displayAs,
          nodes: nodes,
        );
      case ShapeKind.tree:
        return buildTree(
          _syntheticModel(n, {
            'NumStrings': '$cols',
            'NodesPerString': '$rows',
            'TreeDegrees': '$degrees',
          }),
        );
      case ShapeKind.star:
        return buildStar(
          _syntheticModel(n, {
            'NumStrings': '1',
            'NodesPerString': '$count',
            'StarPoints': '$points',
            ..._layerAttrs('StarCenterPercent'),
          }),
        );
      case ShapeKind.arch:
        return buildArches(
          _syntheticModel(n, {'NumArches': '$cols', 'NodesPerArch': '$rows'}),
        );
      case ShapeKind.circle:
        return buildCircle(
          _syntheticModel(n, {
            'NumStrings': '1',
            'NodesPerString': '$count',
            ..._layerAttrs('CenterPercent'),
          }),
        );
    }
  }

  /// xLights' attributes for a layered star/circle: `LayerSizes` lists the
  /// layers innermost-first, and [centerKey] sizes the innermost layer as a
  /// percent of the outer one - in proportion to its pixel count, so the
  /// layers keep about the same pixel spacing.
  Map<String, String> _layerAttrs(String centerKey) => layers.isEmpty
      ? const {}
      : {
          'LayerSizes': [count, ...layers].reversed.join(','),
          centerKey: (100 * layers.last / count).toStringAsFixed(2),
        };

  /// A minimal `<model>` element carrying just [name] and [attrs] - enough
  /// for [buildTree]/[buildStar]/[buildArches], which read xLights model
  /// attributes by name and don't otherwise touch the document.
  XmlElement _syntheticModel(String name, Map<String, String> attrs) {
    String esc(String s) => s
        .replaceAll('&', '&amp;')
        .replaceAll('"', '&quot;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
    final rest = attrs.entries
        .map((e) => '${e.key}="${esc(e.value)}"')
        .join(' ');
    return XmlDocument.parse('<model name="${esc(name)}" $rest/>').rootElement;
  }

  Map<String, dynamic> toJson() => switch (kind) {
    ShapeKind.strip => {'kind': 'strip', 'count': count},
    ShapeKind.matrix => {
      'kind': 'matrix',
      'cols': cols,
      'rows': rows,
      'serpentine': serpentine,
    },
    ShapeKind.tree => {
      'kind': 'tree',
      'cols': cols,
      'rows': rows,
      'degrees': degrees,
    },
    ShapeKind.star => {
      'kind': 'star',
      'count': count,
      'points': points,
      if (layers.isNotEmpty) 'layers': layers,
    },
    ShapeKind.arch => {'kind': 'arch', 'cols': cols, 'rows': rows},
    ShapeKind.circle => {
      'kind': 'circle',
      'count': count,
      if (layers.isNotEmpty) 'layers': layers,
    },
  };

  static ShapeSpec? fromJson(Object? j) {
    if (j is! Map) return null;
    int n(String k, int d) => (j[k] as num? ?? d).toInt();
    final layers = [
      for (final v in (j['layers'] as List? ?? const []).take(maxLayers - 1))
        if (v is num) v.toInt().clamp(1, maxStripPixels),
    ];
    final degrees = n('degrees', 360);
    return switch (j['kind']) {
      'strip' => ShapeSpec.strip(n('count', 50).clamp(1, maxStripPixels)),
      'matrix' => ShapeSpec.matrix(
        n('cols', 16).clamp(1, maxSide),
        n('rows', 16).clamp(1, maxSide),
        serpentine: j['serpentine'] as bool? ?? true,
      ),
      'tree' => ShapeSpec.tree(
        n('cols', 8).clamp(1, maxSide),
        n('rows', 50).clamp(1, maxSide),
        degrees: treeDegrees.contains(degrees) ? degrees : 360,
      ),
      'star' => ShapeSpec.star(
        n('count', 50).clamp(1, maxStripPixels),
        n('points', 5).clamp(3, maxStarPoints),
        layers: layers,
      ),
      'arch' => ShapeSpec.arch(
        n('cols', 3).clamp(1, maxSide),
        n('rows', 50).clamp(1, maxSide),
      ),
      'circle' => ShapeSpec.circle(
        n('count', 50).clamp(1, maxStripPixels),
        layers: layers,
      ),
      _ => null,
    };
  }

  /// Works out the spec of a built-in shape saved before specs were stored,
  /// from its source text and node layout. Null if it isn't one.
  static ShapeSpec? infer(String source, int nodeCount, List<double> xy) {
    if (source == 'Built-in strip') return ShapeSpec.strip(nodeCount);
    if (!source.startsWith('Built-in matrix') || nodeCount == 0) return null;
    // Rows run along x, so the first row is the nodes before y changes.
    var cols = 1;
    while (cols < nodeCount && (xy[cols * 2 + 1] - xy[1]).abs() < 1e-9) {
      cols++;
    }
    if (nodeCount % cols != 0) return null;
    return ShapeSpec.matrix(
      cols,
      nodeCount ~/ cols,
      serpentine: source.contains('serpentine'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ShapeSpec &&
      other.kind == kind &&
      other.count == count &&
      other.cols == cols &&
      other.rows == rows &&
      other.serpentine == serpentine &&
      other.points == points &&
      other.degrees == degrees &&
      other.layers.length == layers.length &&
      Iterable<int>.generate(
        layers.length,
      ).every((i) => other.layers[i] == layers[i]);

  @override
  int get hashCode => Object.hash(
    kind,
    count,
    cols,
    rows,
    serpentine,
    points,
    degrees,
    Object.hashAll(layers),
  );
}
