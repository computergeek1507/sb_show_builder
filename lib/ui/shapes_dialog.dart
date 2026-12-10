import 'package:flutter/material.dart';

import '../core/show.dart';
import 'model_panel.dart' show IntField;

/// A plain strip, matrix, tree, star, arch or circle, for props that have no
/// vendor .xmodel.
Future<LayoutModel?> addShapeDialog(BuildContext context) =>
    showDialog<LayoutModel>(
      context: context,
      builder: (_) => const _ShapeDialog(),
    );

class _ShapeDialog extends StatefulWidget {
  const _ShapeDialog();
  @override
  State<_ShapeDialog> createState() => _ShapeDialogState();
}

class _ShapeDialogState extends State<_ShapeDialog> {
  String _kind = 'strip';
  int _count = 50, _cols = 16, _rows = 16;
  bool _serpentine = true;
  int _treeStrings = 8, _treeNodes = 50;
  int _starCount = 50, _starPoints = 5;
  int _archCount = 3, _archNodes = 50;
  int _circleCount = 50;

  LayoutModel _build() => LayoutModel.fromShape(switch (_kind) {
    'matrix' => ShapeSpec.matrix(_cols, _rows, serpentine: _serpentine),
    'tree' => ShapeSpec.tree(_treeStrings, _treeNodes),
    'star' => ShapeSpec.star(_starCount, _starPoints),
    'arch' => ShapeSpec.arch(_archCount, _archNodes),
    'circle' => ShapeSpec.circle(_circleCount),
    _ => ShapeSpec.strip(_count),
  });

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add a shape'),
    content: SizedBox(
      width: 560,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                  value: 'strip',
                  label: Text('Strip'),
                  icon: Icon(Icons.linear_scale),
                ),
                ButtonSegment(
                  value: 'matrix',
                  label: Text('Matrix'),
                  icon: Icon(Icons.grid_on),
                ),
                ButtonSegment(
                  value: 'tree',
                  label: Text('Tree'),
                  icon: Icon(Icons.park),
                ),
                ButtonSegment(
                  value: 'star',
                  label: Text('Star'),
                  icon: Icon(Icons.star),
                ),
                ButtonSegment(
                  value: 'arch',
                  label: Text('Arch'),
                  icon: Icon(Icons.gesture),
                ),
                ButtonSegment(
                  value: 'circle',
                  label: Text('Circle'),
                  icon: Icon(Icons.circle_outlined),
                ),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
          ),
          const SizedBox(height: 12),
          if (_kind == 'strip')
            IntField(
              label: 'Pixels',
              value: _count,
              min: 1,
              max: ShapeSpec.maxStripPixels,
              onChanged: (v) => _count = v,
            )
          else if (_kind == 'matrix') ...[
            Row(
              children: [
                Expanded(
                  child: IntField(
                    label: 'Columns',
                    value: _cols,
                    min: 1,
                    max: ShapeSpec.maxSide,
                    onChanged: (v) => _cols = v,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: IntField(
                    label: 'Rows',
                    value: _rows,
                    min: 1,
                    max: ShapeSpec.maxSide,
                    onChanged: (v) => _rows = v,
                  ),
                ),
              ],
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Serpentine (zig-zag) wiring'),
              value: _serpentine,
              onChanged: (v) => setState(() => _serpentine = v ?? true),
            ),
          ] else if (_kind == 'tree')
            Row(
              children: [
                Expanded(
                  child: IntField(
                    label: 'Strings',
                    value: _treeStrings,
                    min: 1,
                    max: ShapeSpec.maxSide,
                    onChanged: (v) => _treeStrings = v,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: IntField(
                    label: 'Pixels/string',
                    value: _treeNodes,
                    min: 1,
                    max: ShapeSpec.maxSide,
                    onChanged: (v) => _treeNodes = v,
                  ),
                ),
              ],
            )
          else if (_kind == 'star')
            Row(
              children: [
                Expanded(
                  child: IntField(
                    label: 'Points',
                    value: _starPoints,
                    min: 3,
                    max: ShapeSpec.maxStarPoints,
                    onChanged: (v) => _starPoints = v,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: IntField(
                    label: 'Pixels',
                    value: _starCount,
                    min: 1,
                    max: ShapeSpec.maxStripPixels,
                    onChanged: (v) => _starCount = v,
                  ),
                ),
              ],
            )
          else if (_kind == 'arch')
            Row(
              children: [
                Expanded(
                  child: IntField(
                    label: 'Arches',
                    value: _archCount,
                    min: 1,
                    max: ShapeSpec.maxSide,
                    onChanged: (v) => _archCount = v,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: IntField(
                    label: 'Pixels/arch',
                    value: _archNodes,
                    min: 1,
                    max: ShapeSpec.maxSide,
                    onChanged: (v) => _archNodes = v,
                  ),
                ),
              ],
            )
          else if (_kind == 'circle')
            IntField(
              label: 'Pixels',
              value: _circleCount,
              min: 1,
              max: ShapeSpec.maxStripPixels,
              onChanged: (v) => _circleCount = v,
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _build()),
        child: const Text('Add'),
      ),
    ],
  );
}
