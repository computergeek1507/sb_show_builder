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
      points = 0;
  const ShapeSpec.matrix(this.cols, this.rows, {this.serpentine = true})
    : kind = ShapeKind.matrix,
      count = cols * rows,
      points = 0;

  /// A round mega tree: [cols] strings (branches), [rows] pixels per string.
  const ShapeSpec.tree(this.cols, this.rows)
    : kind = ShapeKind.tree,
      count = cols * rows,
      serpentine = false,
      points = 0;

  /// A [points]-pointed star outline traced by [count] pixels.
  const ShapeSpec.star(this.count, this.points)
    : kind = ShapeKind.star,
      cols = count,
      rows = 1,
      serpentine = false;

  /// [cols] side-by-side arches, each [rows] pixels.
  const ShapeSpec.arch(this.cols, this.rows)
    : kind = ShapeKind.arch,
      count = cols * rows,
      serpentine = false,
      points = 0;

  /// A single ring of [count] pixels.
  const ShapeSpec.circle(this.count)
    : kind = ShapeKind.circle,
      cols = count,
      rows = 1,
      serpentine = false,
      points = 0;

  final ShapeKind kind;
  final int count; // pixels
  final int cols, rows; // meaning depends on kind - see each constructor
  final bool serpentine;
  final int points; // star points; unused (0) for every other kind

  static const maxStripPixels = 5440;
  static const maxSide = 200;
  static const maxStarPoints = 20;

  bool get isStrip => kind == ShapeKind.strip;

  /// Name a new model of this shape gets.
  String get defaultName => switch (kind) {
    ShapeKind.strip => 'Strip $count',
    ShapeKind.matrix => 'Matrix ${cols}x$rows',
    ShapeKind.tree => 'Tree ${cols}x$rows',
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
          }),
        );
      case ShapeKind.star:
        return buildStar(
          _syntheticModel(n, {
            'NumStrings': '1',
            'NodesPerString': '$count',
            'StarPoints': '$points',
          }),
        );
      case ShapeKind.arch:
        return buildArches(
          _syntheticModel(n, {'NumArches': '$cols', 'NodesPerArch': '$rows'}),
        );
      case ShapeKind.circle:
        return buildCircle(
          _syntheticModel(n, {'NumStrings': '1', 'NodesPerString': '$count'}),
        );
    }
  }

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
    ShapeKind.tree => {'kind': 'tree', 'cols': cols, 'rows': rows},
    ShapeKind.star => {'kind': 'star', 'count': count, 'points': points},
    ShapeKind.arch => {'kind': 'arch', 'cols': cols, 'rows': rows},
    ShapeKind.circle => {'kind': 'circle', 'count': count},
  };

  static ShapeSpec? fromJson(Object? j) {
    if (j is! Map) return null;
    int n(String k, int d) => (j[k] as num? ?? d).toInt();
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
      ),
      'star' => ShapeSpec.star(
        n('count', 50).clamp(1, maxStripPixels),
        n('points', 5).clamp(3, maxStarPoints),
      ),
      'arch' => ShapeSpec.arch(
        n('cols', 3).clamp(1, maxSide),
        n('rows', 50).clamp(1, maxSide),
      ),
      'circle' => ShapeSpec.circle(n('count', 50).clamp(1, maxStripPixels)),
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
      other.points == points;

  @override
  int get hashCode => Object.hash(kind, count, cols, rows, serpentine, points);
}
