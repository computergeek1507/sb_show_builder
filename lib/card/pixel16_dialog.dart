import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../services/device_upload.dart';
import '../services/discovery.dart';
import 'card_state.dart';
import 'core/networks.dart';
import 'core/xlights_ports.dart';
import 'io/fs.dart';

/// Reads the show's models, plans [controllers]'s choice as an SB Pixel 16
/// and sends the result to the controller over the network.
Future<void> showPixel16Dialog(BuildContext context, CardState state) async {
  final dir = state.show;
  if (dir == null) return;
  final fx = await dir.file('xlights_rgbeffects.xml');
  if (!context.mounted) return;
  if (fx == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('No xlights_rgbeffects.xml in ${dir.label}')),
    );
    return;
  }
  final xml = await readText(fx);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _Pixel16Dialog(state: state, rgbEffects: xml),
  );
}

class _Pixel16Dialog extends StatefulWidget {
  const _Pixel16Dialog({required this.state, required this.rgbEffects});
  final CardState state;
  final String rgbEffects;

  @override
  State<_Pixel16Dialog> createState() => _Pixel16DialogState();
}

class _Pixel16DialogState extends State<_Pixel16Dialog> {
  late final List<Controller> choices = [
    for (final c in widget.state.controllers)
      if (c.usable) c,
  ];
  late Controller ctrl = choices.firstWhere(
    (c) => c.ip.isNotEmpty,
    orElse: () => choices.first,
  );
  late Pixel16Plan plan;
  final ip = TextEditingController();
  bool sending = false, finding = false;
  String? result;
  bool resultOk = false;

  @override
  void initState() {
    super.initState();
    _plan();
  }

  @override
  void dispose() {
    ip.dispose();
    super.dispose();
  }

  void _plan() {
    try {
      plan = planPixel16(ctrl, widget.state.controllers, widget.rgbEffects);
    } catch (e) {
      plan = Pixel16Plan(ctrl)..errors.add('Could not read the models: $e');
    }
    ip.text = ctrl.ip;
    result = null;
  }

  Future<void> _find() async {
    setState(() => finding = true);
    try {
      final found = (await discoverDevices(also: [ip.text]))
          .where((d) => d.kind == DeviceKind.sbPixel16);
      if (!mounted) return;
      final pick = await showDialog<FoundDevice>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('SB Pixel 16s on the network'),
          children: [
            if (found.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('None answered.'),
              ),
            for (final d in found)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, d),
                child: Text('${d.name}  ${d.ip}'),
              ),
          ],
        ),
      );
      if (pick != null) ip.text = pick.ip;
    } catch (e) {
      if (mounted) setState(() => result = 'Discovery failed: $e');
    } finally {
      if (mounted) setState(() => finding = false);
    }
  }

  Future<void> _send() async {
    final addr = ip.text.trim();
    setState(() {
      sending = true;
      result = null;
    });
    try {
      final d = SbDevice(addr);
      await d.ping();
      final json = jsonEncode(plan.configJson());
      await d.postConfig(json);
      // A config.json on its SD card overrides the saved config at every
      // boot, so replace it too. No card is fine.
      try {
        await d.writeFile(
          '/config.json',
          Uint8List.fromList(utf8.encode(json)),
        );
      } on UploadException catch (e) {
        if (!e.message.contains('no SD card')) rethrow;
      }
      await d.reboot();
      resultOk = true;
      result =
          'Sent to $addr. It reboots with the new ports and '
          '${plan.ddp ? 'DDP' : 'E1.31'} input.';
      widget.state.say('SB Pixel 16 at $addr: ports from ${ctrl.name} sent');
    } catch (e) {
      resultOk = false;
      result = 'Could not send to $addr: $e';
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = ctrl;
    final ok = plan.errors.isEmpty;
    String opt(int? v) => v == null ? '–' : '$v';
    final orderName = {
      for (final e in pixel16ColorOrders.entries) e.value: e.key,
    };
    return AlertDialog(
      title: const Text('Set up an SB Pixel 16 from xLights'),
      content: SizedBox(
        width: 820,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DropdownButton<Controller>(
                  value: c,
                  items: [
                    for (final x in choices)
                      DropdownMenuItem(
                        value: x,
                        child: Text('${x.name} (${x.protocol})'),
                      ),
                  ],
                  onChanged: (v) => setState(() {
                    ctrl = v ?? ctrl;
                    _plan();
                  }),
                ),
                SizedBox(
                  width: 170,
                  child: TextField(
                    controller: ip,
                    decoration: const InputDecoration(
                      labelText: 'Controller IP',
                      isDense: true,
                    ),
                  ),
                ),
                if (discoverySupported)
                  TextButton.icon(
                    icon: const Icon(Icons.search, size: 18),
                    label: const Text('Find…'),
                    onPressed: finding ? null : _find,
                  ),
                Text(
                  c.protocol == 'DDP'
                      ? 'DDP${c.keepNumbers ? ', keep channel numbers' : ''}'
                      : 'E1.31 universes ${c.universeText}, '
                            '${c.universes.isEmpty ? 0 : c.universes.first.$2} each',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DataTable(
                      columnSpacing: 18,
                      headingRowHeight: 32,
                      dataRowMinHeight: 28,
                      dataRowMaxHeight: 40,
                      columns: const [
                        DataColumn(label: Text('Port'), numeric: true),
                        DataColumn(label: Text('Pixels'), numeric: true),
                        DataColumn(label: Text('Start ch'), numeric: true),
                        DataColumn(label: Text('Nulls'), numeric: true),
                        DataColumn(label: Text('Group'), numeric: true),
                        DataColumn(label: Text('Bright'), numeric: true),
                        DataColumn(label: Text('Order')),
                        DataColumn(label: Text('Models')),
                      ],
                      rows: [
                        for (final p in plan.ports.where((p) => p.used))
                          DataRow(
                            cells: [
                              DataCell(Text('${p.port}')),
                              DataCell(
                                Text(
                                  '${p.pixels}',
                                  style: p.pixels > pixel16MaxPixels
                                      ? TextStyle(color: scheme.error)
                                      : null,
                                ),
                              ),
                              DataCell(Text('${plan.startChannelOf(p)}')),
                              DataCell(Text(opt(p.nullPixels))),
                              DataCell(Text(opt(p.grouping))),
                              DataCell(
                                Text(
                                  p.brightness == null
                                      ? '–'
                                      : '${p.brightness}%',
                                ),
                              ),
                              DataCell(
                                Text(orderName[p.colorOrder] ?? 'as is'),
                              ),
                              DataCell(
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 300,
                                  ),
                                  child: Text(
                                    p.models,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                    for (final e in plan.errors)
                      Text('✖ $e', style: TextStyle(color: scheme.error)),
                    for (final w in plan.warnings)
                      Text(
                        '⚠ $w',
                        style: const TextStyle(color: Color(0xFFF8B84E)),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Sends the input protocol, universes and these port settings '
              'to the controller (unused ports are set dark), then reboots '
              'it. A config.json on its SD card is replaced too, since it '
              'would override them at the next boot. Its network, DMX and '
              'schedule settings are left alone. '
              'Unset values (–) go as 0 nulls, no grouping and 100%; '
              'a color order xLights doesn\'t set stays as it is.',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            if (result != null) ...[
              const SizedBox(height: 8),
              Text(
                result!,
                style: TextStyle(
                  color: resultOk ? scheme.tertiary : scheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: ok
              ? () => Clipboard.setData(
                  ClipboardData(
                    text: const JsonEncoder.withIndent('  ')
                        .convert(plan.configJson()),
                  ),
                )
              : null,
          child: const Text('Copy config JSON'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton.icon(
          key: const ValueKey('sendPixel16'),
          icon: sending
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.upload, size: 18),
          label: const Text('Send to controller'),
          onPressed: ok && !sending && ip.text.trim().isNotEmpty ? _send : null,
        ),
      ],
    );
  }
}
