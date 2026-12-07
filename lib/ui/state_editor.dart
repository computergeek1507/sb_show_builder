import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;

import '../core/show.dart';
import '../core/states.dart';
import 'color_dialog.dart';

/// Edits [model]'s state definitions. Returns the new definitions, or null
/// if cancelled. [renamed] receives old → new names of renamed definitions.
Future<List<StateDef>?> showStateEditor(
  BuildContext context,
  LayoutModel model, {
  Map<String, String>? renamed,
}) => showDialog<List<StateDef>>(
  context: context,
  builder: (_) => _StateEditor(model: model, renamed: renamed),
);

class _StateDraft {
  _StateDraft(this.name, this.nodes, this.color);
  String name;
  Set<int> nodes;
  int? color;
}

class _DefDraft {
  _DefDraft(this.name, this.states, this.customColors, [this.original]);
  String name;
  final List<_StateDraft> states;
  bool customColors;
  final String? original;
}

/// Picks a name not in [taken]: [base], then "[base] 2", "[base] 3"...
String _unique(String base, Iterable<String> taken) {
  final t = taken.toSet();
  if (!t.contains(base)) return base;
  for (var i = 2; ; i++) {
    if (!t.contains('$base $i')) return '$base $i';
  }
}

class _StateEditor extends StatefulWidget {
  const _StateEditor({required this.model, this.renamed});
  final LayoutModel model;
  final Map<String, String>? renamed;

  @override
  State<_StateEditor> createState() => _StateEditorState();
}

class _StateEditorState extends State<_StateEditor> {
  late final List<_DefDraft> defs = [
    for (final d in widget.model.states)
      _DefDraft(
        d.name,
        [
          for (final s in d.states)
            _StateDraft(s.name, s.nodes.toSet(), s.color),
        ],
        d.customColors,
        d.name,
      ),
  ];
  int def = 0;
  int? sel;
  final spec = TextEditingController();

  /// The box being dragged over the preview, in preview coordinates.
  Rect? _box;
  Offset _boxStart = Offset.zero;

  _DefDraft? get _def => def < defs.length ? defs[def] : null;
  _StateDraft? get _state {
    final d = _def;
    final i = sel;
    return d == null || i == null || i >= d.states.length ? null : d.states[i];
  }

  int get nodeCount => widget.model.nodeCount;

  @override
  void initState() {
    super.initState();
    if (defs.isNotEmpty && defs.first.states.isNotEmpty) sel = 0;
    _syncSpec();
  }

  @override
  void dispose() {
    spec.dispose();
    super.dispose();
  }

  void _syncSpec() => spec.text = nodeSpec(_state?.nodes ?? const <int>{});

  void _selectState(int? i) => setState(() {
    sel = i;
    _syncSpec();
  });

  void _addDef() => setState(() {
    defs.add(
      _DefDraft(_unique('States', defs.map((d) => d.name)), [
        _StateDraft('1', {}, null),
      ], false),
    );
    def = defs.length - 1;
    sel = 0;
    _syncSpec();
  });

  void _addState() {
    final d = _def;
    if (d == null) return;
    // Next number after the highest one used, so Cycle steps to it.
    var next = 1;
    for (final s in d.states) {
      final v = int.tryParse(RegExp(r'(\d+)\s*$').firstMatch(s.name)?[1] ?? '');
      if (v != null && v >= next) next = v + 1;
    }
    setState(() {
      d.states.add(_StateDraft('$next', {}, d.customColors ? 0xFFFFFF : null));
      sel = d.states.length - 1;
      _syncSpec();
    });
  }

  /// The node nearest [p] in the preview of [size], if close enough.
  int? _nodeAt(Offset p, Size size) {
    final g = _Geometry(widget.model, size);
    int? best;
    var bestD = double.infinity;
    for (var i = 0; i < nodeCount; i++) {
      final d = (g.pos(i) - p).distanceSquared;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    final reach = math.max(g.radius * 1.6, 6.0);
    return bestD <= reach * reach ? best : null;
  }

  /// A click: toggles the node under [p].
  void _click(Offset p, Size size) {
    final s = _state;
    final n = _nodeAt(p, size);
    if (s == null || n == null) return;
    setState(() {
      s.nodes.contains(n) ? s.nodes.remove(n) : s.nodes.add(n);
      _syncSpec();
    });
  }

  /// The end of a box drag: adds the nodes inside it, or removes them when
  /// Ctrl or Alt is held.
  void _boxSelect(Size size) {
    final s = _state, box = _box;
    _box = null;
    if (s == null || box == null) return setState(() {});
    final keys = HardwareKeyboard.instance;
    final remove = keys.isControlPressed || keys.isAltPressed;
    final g = _Geometry(widget.model, size);
    final hit = box.inflate(g.radius * 0.5);
    setState(() {
      for (var i = 0; i < nodeCount; i++) {
        if (!hit.contains(g.pos(i))) continue;
        remove ? s.nodes.remove(i) : s.nodes.add(i);
      }
      _syncSpec();
    });
  }

  List<StateDef> _result() {
    final out = <StateDef>[];
    for (final d in defs) {
      final states = [
        for (final s in d.states)
          if (s.name.trim().isNotEmpty && s.nodes.isNotEmpty)
            ModelState(
              s.name.trim(),
              s.nodes.toList()..sort(),
              d.customColors ? s.color ?? 0xFFFFFF : null,
            ),
      ];
      final name = _unique(
        d.name.trim().isEmpty ? 'States' : d.name.trim(),
        out.map((o) => o.name),
      );
      if (d.original != null && d.original != name) {
        widget.renamed?[d.original!] = name;
      }
      out.add(StateDef(name, states, customColors: d.customColors));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final d = _def;
    final s = _state;
    return AlertDialog(
      title: Text('States of ${widget.model.name}'),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 980,
        height: 560,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── definitions ──
            SizedBox(
              width: 210,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Title('Definitions'),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final (i, x) in defs.indexed)
                          ListTile(
                            key: ObjectKey(x),
                            dense: true,
                            selected: i == def,
                            title: Text(x.name.isEmpty ? '(no name)' : x.name),
                            subtitle: Text(
                              '${x.states.length} state'
                              '${x.states.length == 1 ? '' : 's'}',
                            ),
                            onTap: () => setState(() {
                              def = i;
                              sel = x.states.isEmpty ? null : 0;
                              _syncSpec();
                            }),
                          ),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      TextButton.icon(
                        key: const ValueKey('addDef'),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Add'),
                        onPressed: _addDef,
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Delete this definition',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: d == null
                            ? null
                            : () => setState(() {
                                defs.removeAt(def);
                                def = math.max(0, def - 1);
                                final nd = _def;
                                sel = nd == null || nd.states.isEmpty
                                    ? null
                                    : 0;
                                _syncSpec();
                              }),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const VerticalDivider(width: 24),
            // ── states ──
            SizedBox(
              width: 300,
              child: d == null
                  ? const Center(
                      child: Text('Add a definition to start, e.g. "Faces".'),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextFormField(
                          key: ObjectKey(d),
                          initialValue: d.name,
                          decoration: const InputDecoration(
                            labelText: 'Definition name',
                            isDense: true,
                          ),
                          onChanged: (v) => setState(() => d.name = v),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text('Custom colors'),
                          subtitle: const Text(
                            'Each state has its own color; off lights them '
                            'in the effect color',
                          ),
                          value: d.customColors,
                          onChanged: (v) => setState(() {
                            d.customColors = v;
                            if (v) {
                              for (final x in d.states) {
                                x.color ??= 0xFFFFFF;
                              }
                            }
                          }),
                        ),
                        const _Title('States'),
                        Expanded(
                          child: ListView(
                            children: [
                              for (final (i, x) in d.states.indexed)
                                _StateRow(
                                  key: ObjectKey(x),
                                  state: x,
                                  selected: i == sel,
                                  customColors: d.customColors,
                                  onSelect: () => _selectState(i),
                                  onChanged: () => setState(() {}),
                                  onColor: () async {
                                    final c = await pickColor(
                                      context,
                                      x.color ?? 0xFFFFFF,
                                    );
                                    if (c != null) {
                                      setState(() => x.color = c);
                                    }
                                  },
                                  onDelete: () => setState(() {
                                    d.states.removeAt(i);
                                    if (sel != null && sel! >= i) {
                                      sel = d.states.isEmpty
                                          ? null
                                          : math.max(0, sel! - 1);
                                    }
                                    _syncSpec();
                                  }),
                                ),
                            ],
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: const ValueKey('addState'),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Add state'),
                            onPressed: _addState,
                          ),
                        ),
                      ],
                    ),
            ),
            const VerticalDivider(width: 24),
            // ── nodes ──
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Title(
                    s == null
                        ? 'Nodes'
                        : 'Nodes of "${s.name}": ${s.nodes.length} of '
                              '$nodeCount',
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, c) => GestureDetector(
                        key: const ValueKey('statePreview'),
                        onTapUp: (e) => _click(e.localPosition, c.biggest),
                        dragStartBehavior: DragStartBehavior.down,
                        onPanStart: (e) => setState(() {
                          _boxStart = e.localPosition;
                          _box = Rect.fromPoints(_boxStart, _boxStart);
                        }),
                        onPanUpdate: (e) => setState(
                          () => _box = Rect.fromPoints(
                            _boxStart,
                            e.localPosition,
                          ),
                        ),
                        onPanEnd: (_) => _boxSelect(c.biggest),
                        onPanCancel: () => setState(() => _box = null),
                        child: CustomPaint(
                          size: c.biggest,
                          painter: _NodesPainter(
                            widget.model,
                            d,
                            s,
                            scheme.primary,
                            _box,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('nodeSpec'),
                    controller: spec,
                    enabled: s != null,
                    decoration: const InputDecoration(
                      labelText: 'Nodes (e.g. 1-10,15)',
                      helperText:
                          'Click a node to add or remove it; drag a box to '
                          'add nodes (hold Ctrl to remove them)',
                      isDense: true,
                    ),
                    onChanged: (v) => setState(
                      () => s?.nodes = parseNodeSpec(v, nodeCount).toSet(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        Text(
          'States without a name or nodes are dropped.',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('saveStates'),
          onPressed: () => Navigator.pop(context, _result()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}

class _StateRow extends StatelessWidget {
  const _StateRow({
    super.key,
    required this.state,
    required this.selected,
    required this.customColors,
    required this.onSelect,
    required this.onChanged,
    required this.onColor,
    required this.onDelete,
  });
  final _StateDraft state;
  final bool selected, customColors;
  final VoidCallback onSelect, onChanged, onColor, onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.secondaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onSelect,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            children: [
              if (customColors)
                InkWell(
                  onTap: onColor,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: Color(0xFF000000 | (state.color ?? 0xFFFFFF)),
                      border: Border.all(color: scheme.outline),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  initialValue: state.name,
                  decoration: const InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: 'Name',
                  ),
                  onTap: onSelect,
                  onChanged: (v) {
                    state.name = v;
                    onChanged();
                  },
                ),
              ),
              Text(
                '${state.nodes.length}',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              IconButton(
                tooltip: 'Delete state',
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close),
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where the model's nodes sit in a preview of [size].
class _Geometry {
  _Geometry(this.model, Size size) {
    final n = math.max(1, model.nodeCount);
    const pad = 14.0;
    final w = size.width - pad * 2, h = size.height - pad * 2;
    final a = model.aspect;
    final fw = math.min(w, h * a), fh = fw / a;
    rect = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: math.max(fw, 1),
      height: math.max(fh, 1),
    );
    radius = (math.sqrt(rect.width * rect.height / n) * 0.32).clamp(2.0, 9.0);
  }

  final LayoutModel model;
  late final Rect rect;
  late final double radius;

  Offset pos(int i) => Offset(
    rect.left + model.xy[i * 2] * rect.width,
    rect.top + model.xy[i * 2 + 1] * rect.height,
  );
}

class _NodesPainter extends CustomPainter {
  _NodesPainter(this.model, this.def, this.state, this.accent, this.box);
  final LayoutModel model;
  final _DefDraft? def;
  final _StateDraft? state;
  final Color accent;
  final Rect? box;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(8)),
      Paint()..color = const Color(0xFF0B0B0F),
    );
    final g = _Geometry(model, size);
    final inOther = <int>{
      for (final s in def?.states ?? const <_StateDraft>[])
        if (s != state) ...s.nodes,
    };
    final off = Paint()..color = const Color(0xFF2A2A32);
    final other = Paint()..color = const Color(0xFF34405A);
    final on = Paint();
    final ring = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final custom = def?.customColors ?? false;
    final c = custom ? state?.color ?? 0xFFFFFF : null;
    on.color = c == null ? accent : Color(0xFF000000 | c);
    final dark = c != null && ((c >> 16) + (c >> 8 & 255) + (c & 255)) < 60;
    final sel = state?.nodes ?? const <int>{};
    for (var i = 0; i < model.nodeCount; i++) {
      final p = g.pos(i);
      if (sel.contains(i)) {
        canvas.drawCircle(p, g.radius, on);
        // A black state (switches pixels off) still needs to show.
        if (dark) canvas.drawCircle(p, g.radius, ring);
      } else {
        canvas.drawCircle(p, g.radius, inOther.contains(i) ? other : off);
      }
    }
    final b = box;
    if (b != null) {
      canvas.drawRect(b, Paint()..color = accent.withValues(alpha: 0.15));
      canvas.drawRect(b, ring..strokeWidth = 1);
    }
  }

  @override
  bool shouldRepaint(covariant _NodesPainter old) => true;
}
