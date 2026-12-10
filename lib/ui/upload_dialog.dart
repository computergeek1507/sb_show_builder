import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/controllers.dart';
import '../core/show.dart';
import '../services/device_upload.dart';

/// Sends a rendered show to the devices: configures each controller, then
/// copies the card files to the SB Player (or the SB Pixel 16) and reboots it.
/// [files] are the card's files, as written to an SD card.
Future<void> showUploadDialog(
  BuildContext context, {
  required Show show,
  required PortPlan plan,
  required Map<String, Uint8List> files,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _UploadDialog(show: show, plan: plan, files: files),
);

class _UploadDialog extends StatefulWidget {
  const _UploadDialog({
    required this.show,
    required this.plan,
    required this.files,
  });
  final Show show;
  final PortPlan plan;
  final Map<String, Uint8List> files;

  @override
  State<_UploadDialog> createState() => _UploadDialogState();
}

enum _Status { running, ok, skipped, failed }

class _Step {
  _Step(this.title);
  final String title;
  _Status status = _Status.running;
  final lines = <String>[];
}

class _UploadDialogState extends State<_UploadDialog> {
  final _steps = <_Step>[];
  double? _progress;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  _Step _begin(String title) {
    final s = _Step(title);
    setState(() => _steps.add(s));
    return s;
  }

  void _log(_Step s, String line) => setState(() => s.lines.add(line));

  void _end(_Step s, _Status status, [String? line]) => setState(() {
    s.status = status;
    if (line != null) s.lines.add(line);
    _progress = null;
  });

  Future<void> _sendFiles(_Step s, SbDevice d, List<String> paths) async {
    for (final p in paths) {
      final bytes = widget.files[p]!;
      _log(s, 'Sending $p (${(bytes.length / 1024).toStringAsFixed(0)} KB)…');
      await d.writeFile(
        p,
        bytes,
        onProgress: (v) => setState(() => _progress = v),
      );
      setState(() => _progress = null);
    }
  }

  /// Sets up each controller the player streams to.
  Future<void> _configureControllers() async {
    for (final cp in widget.plan.used) {
      final c = cp.controller;
      final s = _begin(
        '${c.name} (${c.model.label}, ${cp.multicast ? 'multicast' : c.ip})',
      );
      if (cp.multicast) {
        _end(
          s,
          _Status.skipped,
          'No IP set, so it is fed by multicast and can\'t be set up over '
          'the network. Enter its IP to have it configured, or enter the '
          'settings from setup/${controllerFileNames(widget.plan)[cp]}.txt '
          'in its web page.',
        );
        continue;
      }
      try {
        final done = await configureController(cp, (l) => _log(s, l));
        if (done) {
          _end(s, _Status.ok, 'Configured.');
        } else {
          _end(
            s,
            _Status.skipped,
            'This controller can\'t be set up over the network. Enter the '
            'settings from setup/${controllerFileNames(widget.plan)[cp]}.txt '
            'in its web page.',
          );
        }
      } catch (e) {
        _end(s, _Status.failed, '$e');
      }
    }
  }

  /// Sends the show to FPP: sequence, E1.31/DDP outputs, playlist and
  /// schedule, then restarts fppd so the outputs apply.
  Future<void> _uploadToFpp() async {
    final st = widget.show.settings;
    final name = st.fileName;
    final s = _begin('FPP (${st.playerIp})');
    try {
      final d = FppDevice(st.playerIp);
      final info = await d.info();
      final mode = '${info['Mode'] ?? ''}';
      _log(
        s,
        'FPP ${info['Version'] ?? ''} on ${info['Platform'] ?? 'unknown'}'
        '${mode.isEmpty ? '' : ', $mode mode'}.',
      );
      if (mode.toLowerCase().contains('remote')) {
        _log(
          s,
          'It is in remote mode, so it only follows a master. Set it to '
          'player mode (FPP Settings) for it to play this show itself.',
        );
      }
      _log(s, 'Stopping what it plays…');
      await d.stopPlaylists();
      final loop = !st.schedule.enabled;
      final bytes = widget.files['sequences/$name.fseq']!;
      _log(
        s,
        'Sending $name.fseq (${(bytes.length / 1024).toStringAsFixed(0)} KB)…',
      );
      await d.uploadFile(
        'sequences',
        '$name.fseq',
        bytes,
        onProgress: (v) => setState(() => _progress = v),
      );
      setState(() => _progress = null);
      _log(
        s,
        'Setting its E1.31/DDP outputs to ${widget.plan.used.length} '
        'controller(s)…',
      );
      await d.setOutputs(widget.plan);
      _log(s, 'Saving playlist "$name"…');
      await d.setPlaylist(
        name,
        buildFppPlaylist(name, '$name.fseq', st.seconds),
      );
      if (loop) {
        _log(
          s,
          'Adding an FPPD_STARTED command preset that loops $name.fseq as an '
          'effect whenever fppd starts…',
        );
        await d.setStartupEffect(name);
        _log(s, 'Taking this show off its scheduler…');
        await d.setSchedule(name, null);
      } else {
        _log(s, 'Removing the loop-at-start-up preset, if there is one…');
        await d.setStartupEffect(null);
        _log(
          s,
          "Scheduling it: ${st.schedule.summary} (in FPP's own time zone)…",
        );
        await d.setSchedule(name, st.schedule);
      }
      _log(
        s,
        loop
            ? 'Restarting fppd so the outputs apply and the show starts…'
            : 'Restarting fppd so the outputs apply…',
      );
      await d.restartFppd();
      _end(
        s,
        _Status.ok,
        loop
            ? 'It loops the show as an effect from start-up, also after a '
                  'reboot. Stop it on its Effects page; remove the '
                  'FPPD_STARTED preset (Content Setup > Command Presets) to '
                  'stop it for good.'
            : 'Its scheduler plays the show ${st.schedule.summary}.',
      );
    } catch (e) {
      _end(s, _Status.failed, '$e');
    }
  }

  Future<void> _run() async {
    final st = widget.show.settings;
    final name = st.fileName;
    if (st.target == ExportTarget.player) {
      await _configureControllers();
      final s = _begin('SB Player (${st.playerIp})');
      try {
        final d = SbDevice(st.playerIp);
        await d.ping();
        await _sendFiles(s, d, [
          'sequences/$name.fseq',
          'playlists/$name.json',
          'schedule.json',
          'outputs.json',
        ]);
        if (st.schedule.enabled) {
          // Player time zone, so the schedule's hours are local. Older
          // firmware ignores the key.
          _log(s, 'Setting its time zone…');
          await d.postConfig(jsonEncode({'tz': st.schedule.tz}));
        }
        _log(s, 'Rebooting; it imports outputs.json and starts the show.');
        await d.reboot();
        _end(s, _Status.ok);
      } catch (e) {
        _end(
          s,
          _Status.failed,
          '$e\nThe player needs firmware with POST /api/files '
          '(sb_player_esp after the upload change).',
        );
      }
    } else if (st.target == ExportTarget.fpp) {
      await _configureControllers();
      await _uploadToFpp();
    } else if (st.target == ExportTarget.falcon) {
      final cp = widget.plan.used.first;
      final c = cp.controller;
      final s = _begin('${c.name} (${c.model.label}, ${c.ip})');
      try {
        final d = FalconV4Device(c.ip);
        final bytes = widget.files['sequences/$name.fseq']!;
        _log(
          s,
          'Sending $name.fseq (${(bytes.length / 1024).toStringAsFixed(0)} KB)…',
        );
        await d.uploadSequence(
          bytes,
          '$name.fseq',
          onProgress: (v) => setState(() => _progress = v),
        );
        setState(() => _progress = null);
        _log(s, 'Setting standalone player mode and pixel ports…');
        await d.configure(cp, (l) => _log(s, l), standalone: true);
        _log(
          s,
          st.schedule.enabled
              ? 'Building playlist "$name" and scheduling it…'
              : 'Building playlist "$name" and setting it to loop…',
        );
        await d.setPlayback(name, '$name.fseq', st.schedule);
        _end(
          s,
          _Status.ok,
          st.schedule.enabled
              ? 'Its scheduler plays "$name" ${st.schedule.summary}.'
              : 'It loops playlist "$name" (just this sequence) forever.',
        );
      } catch (e) {
        _end(s, _Status.failed, '$e');
      }
    } else if (st.target == ExportTarget.genius) {
      final cp = widget.plan.used.first;
      final c = cp.controller;
      final s = _begin('${c.name} (${c.model.label}, ${c.ip})');
      try {
        final d = GeniusDevice(c.ip);
        final bytes = widget.files['sequences/$name.fseq']!;
        _log(
          s,
          'Sending $name.fseq (${(bytes.length / 1024).toStringAsFixed(0)} KB)…',
        );
        await d.uploadSequence(
          bytes,
          '$name.fseq',
          onProgress: (v) => setState(() => _progress = v),
        );
        setState(() => _progress = null);
        _log(s, 'Setting standalone player mode and pixel ports…');
        await d.configure(cp, (l) => _log(s, l), standalone: true);
        _log(
          s,
          st.schedule.enabled
              ? 'Building the SD card playlist and scheduling it…'
              : 'Building the SD card playlist and setting it to loop…',
        );
        await d.setPlaylist('$name.fseq', st.schedule);
        _end(
          s,
          _Status.ok,
          st.schedule.enabled
              ? 'Its SD card plays "$name" ${st.schedule.summary}.'
              : 'It loops the sequence standalone.',
        );
      } catch (e) {
        _end(s, _Status.failed, '$e');
      }
    } else if (st.target == ExportTarget.espixelStick) {
      final cp = widget.plan.used.first;
      final c = cp.controller;
      final s = _begin('${c.name} (${c.model.label}, ${c.ip})');
      try {
        final d = EspixelStickDevice(c.ip);
        final bytes = widget.files['sequences/$name.fseq']!;
        _log(
          s,
          'Sending $name.fseq (${(bytes.length / 1024).toStringAsFixed(0)} KB)…',
        );
        await d.uploadSequence(
          bytes,
          '$name.fseq',
          onProgress: (v) => setState(() => _progress = v),
        );
        setState(() => _progress = null);
        await d.configure(cp, '$name.fseq', (l) => _log(s, l));
        if (st.schedule.enabled) {
          _log(
            s,
            'Note: an ESPixelStick has no scheduler - it just loops '
            'the sequence whenever it has no E1.31/DDP input.',
          );
        }
        _end(
          s,
          _Status.ok,
          'It loops the sequence standalone (FPP Remote input mode).',
        );
      } catch (e) {
        _end(s, _Status.failed, '$e');
      }
    } else {
      final cp = widget.plan.used.first;
      final c = cp.controller;
      final s = _begin('${c.name} (SB Pixel 16, ${c.ip})');
      try {
        final d = SbDevice(c.ip);
        await d.ping();
        await _sendFiles(s, d, ['sequences/$name.fseq', 'config.json']);
        _log(s, 'Saving the config…');
        await d.postConfig(utf8.decode(widget.files['config.json']!));
        _log(
          s,
          st.schedule.enabled
              ? 'Rebooting; it then plays on its schedule (${st.schedule.summary}).'
              : 'Rebooting; it then loops the show.',
        );
        await d.reboot();
        _end(
          s,
          _Status.ok,
          'Other .fseq files already on its card still play in turn.',
        );
      } catch (e) {
        _end(
          s,
          _Status.failed,
          '$e\nThe controller needs firmware with POST /api/files and an SD '
          'card.',
        );
      }
    }
    if (mounted) setState(() => _done = true);
  }

  @override
  Widget build(BuildContext context) {
    final failed = _steps.where((s) => s.status == _Status.failed).length;
    return AlertDialog(
      title: Text(
        !_done
            ? 'Uploading…'
            : failed == 0
            ? 'Upload finished'
            : 'Upload finished with $failed problem${failed == 1 ? '' : 's'}',
      ),
      content: SizedBox(
        width: 560,
        height: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                children: [
                  for (final s in _steps)
                    ListTile(
                      dense: true,
                      leading: switch (s.status) {
                        _Status.running => const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        _Status.ok => const Icon(
                          Icons.check_circle,
                          color: Colors.greenAccent,
                        ),
                        _Status.skipped => const Icon(
                          Icons.description_outlined,
                          color: Colors.amberAccent,
                        ),
                        _Status.failed => const Icon(
                          Icons.error,
                          color: Colors.redAccent,
                        ),
                      },
                      title: Text(s.title),
                      subtitle: SelectableText(s.lines.join('\n')),
                    ),
                ],
              ),
            ),
            if (!_done) LinearProgressIndicator(value: _progress),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: _done ? () => Navigator.pop(context) : null,
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// Why the show can't be uploaded yet, or null when it can.
String? uploadProblem(Show show, PortPlan plan) {
  if (!plan.ok) return 'Fix the problems in the bottom bar first.';
  final st = show.settings;
  if (st.target.streams) {
    if (!isValidIpv4(st.playerIp)) {
      if (st.target == ExportTarget.fpp) {
        return "Enter FPP's IP address in Controllers….";
      }
      return 'Enter the SB Player\'s IP address in Controllers….';
    }
    return null;
  }
  final c = plan.used.first.controller;
  if (!isValidIpv4(c.ip)) {
    return 'Enter ${c.name}\'s IP address in Controllers….';
  }
  if (st.target == ExportTarget.falcon) {
    return c.model.autoConfig == AutoConfig.falconV4
        ? null
        : 'Only a Falcon V4/V5 plays its own card this way.';
  }
  if (st.target == ExportTarget.genius) {
    return c.model.autoConfig == AutoConfig.genius
        ? null
        : 'Only a Genius plays its own card this way.';
  }
  if (st.target == ExportTarget.espixelStick) {
    return c.model.autoConfig == AutoConfig.espixelStick
        ? null
        : 'Only an ESPixelStick plays its own card this way.';
  }
  return c.model.autoConfig == AutoConfig.sbPixel16
      ? null
      : 'Only an SB Pixel 16 plays its own card.';
}
