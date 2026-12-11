import 'dart:io';

import 'package:flutter/material.dart';

import '../alpha_test.dart';
import '../oddball.dart';
import '../test_runs.dart';
import 'alpha_panel.dart';
import 'oddball_panel.dart';
import 'saved_runs.dart';

const _ink = Color(0xFF111216);
const _muted = Color(0xFF69707D);
const _line = Color(0xFFD9DCE3);

/// The tests a saved run can come from.
enum DataLogTest {
  oddball('Oddball', Color(0xFF4F39F6)),
  alpha('Alpha', Color(0xFF7B57D1)),
  focus('Focus', Color(0xFFE0772B));

  const DataLogTest(this.label, this.color);

  final String label;
  final Color color;
}

/// One saved run in the data log.
class DataLogEntry {
  const DataLogEntry({
    required this.test,
    required this.started,
    required this.folder,
    required this.detail,
    this.participant,
    this.oddballRun,
    this.alphaRun,
  });

  final DataLogTest test;
  final DateTime started;

  /// The run's folder: `run.json` and `eeg.csv`.
  final String folder;
  final String detail;
  final String? participant;

  /// The run itself, for oddball and alpha runs, so "Open in test" can show it.
  final OddballRun? oddballRun;
  final AlphaRun? alphaRun;
}

/// Every saved run, of every test, in one list, newest first.
///
/// Oddball and alpha runs come from their sessions (which load them from
/// disk at start-up and add new ones as they finish); focus calibrations are
/// read from the run folders.
Future<List<DataLogEntry>> loadDataLog({
  required OddballSession oddball,
  required AlphaSession alpha,
  TestRunStore? store,
}) async {
  final entries = <DataLogEntry>[
    for (final r in oddball.runs)
      if (r.folder != null && !identical(r, oddball.current))
        DataLogEntry(
          test: DataLogTest.oddball,
          started: r.started,
          folder: r.folder!,
          participant: r.participant,
          detail: oddballRunDetail(r),
          oddballRun: r,
        ),
    for (final r in alpha.runs)
      if (r.folder != null && !identical(r, alpha.current))
        DataLogEntry(
          test: DataLogTest.alpha,
          started: r.started,
          folder: r.folder!,
          participant: r.participant,
          detail: alphaRunDetail(r),
          alphaRun: r,
        ),
  ];
  if (store != null) {
    try {
      for (final (folder, json) in await store.load('focus-calibration')) {
        final started = DateTime.tryParse(json['started'] as String? ?? '');
        if (started == null) continue;
        entries.add(
          DataLogEntry(
            test: DataLogTest.focus,
            started: started,
            folder: folder,
            participant: json['participant'] as String?,
            detail: focusCalibrationDetail(json),
          ),
        );
      }
    } catch (e) {
      debugPrint('[data log] could not list focus calibrations: $e');
    }
  }
  entries.sort((a, b) => b.started.compareTo(a.started));
  return entries;
}

/// One line about a saved focus calibration.
String focusCalibrationDetail(Map<String, Object?> json) {
  final blocks = (json['blocks'] as List?)?.length;
  final model = json['model'];
  final auc = model is Map ? (model['cvAuc'] as num?)?.toDouble() : null;
  return [
    'Calibration',
    if (blocks != null) '$blocks blocks',
    if (auc != null) 'AUC ${auc.toStringAsFixed(2)}',
  ].join(' · ');
}

/// The files every saved run has; a copy without both is not made.
const runCopyRequiredFiles = ['eeg.csv', 'run.json'];

/// Copies a run's folder into the Downloads folder (to send or analyse
/// elsewhere) and returns the copy's path.
///
/// An earlier copy of the same run is replaced only once the new one is
/// complete: the files go to a temporary folder first, and if the run's
/// folder or one of [runCopyRequiredFiles] is missing, or a file fails to
/// copy, the earlier copy is left as it was and this throws.
/// [copyFile] is for tests.
Future<String> saveRunCopy(
  String folder, {
  Map<String, String>? environment,
  Future<void> Function(File source, String destination)? copyFile,
}) async {
  final env = environment ?? Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE'] ?? '.';
  final name = folder.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).last;
  final copy = copyFile ?? (File source, String destination) => source.copy(destination);

  final source = Directory(folder);
  if (!await source.exists()) throw FileSystemException('The run folder is missing', folder);
  final files = [await for (final e in source.list()) if (e is File) e];
  final names = {for (final f in files) f.uri.pathSegments.last};
  for (final required in runCopyRequiredFiles) {
    if (!names.contains(required)) throw FileSystemException('The run has no $required', folder);
  }

  final downloads = Directory('$home/Downloads');
  await downloads.create(recursive: true);
  final target = Directory('${downloads.path}/MW75 $name');
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final staging = Directory('${downloads.path}/.MW75 $name.partial-$stamp');
  final backup = Directory('${downloads.path}/.MW75 $name.previous-$stamp');
  try {
    await staging.create();
    for (final f in files) {
      await copy(f, '${staging.path}/${f.uri.pathSegments.last}');
    }
  } catch (_) {
    await _deleteQuietly(staging);
    rethrow;
  }

  // Swap: move the earlier copy aside, put the new one in its place, then drop
  // the earlier one. Windows cannot rename onto an existing folder, hence the
  // backup instead of a direct replace.
  final hadEarlier = await target.exists();
  if (hadEarlier) await target.rename(backup.path);
  try {
    await staging.rename(target.path);
  } catch (_) {
    if (hadEarlier) await backup.rename(target.path);
    await _deleteQuietly(staging);
    rethrow;
  }
  if (hadEarlier) await _deleteQuietly(backup);
  return target.path;
}

Future<void> _deleteQuietly(Directory dir) async {
  try {
    if (await dir.exists()) await dir.delete(recursive: true);
  } catch (e) {
    debugPrint('[data log] could not remove ${dir.path}: $e');
  }
}

Future<void> _reveal(String path) async {
  if (Platform.isWindows) {
    await Process.run('explorer.exe', [path.replaceAll('/', r'\')]);
  } else {
    await Process.run('open', [path]);
  }
}

/// The Data log tab: all runs, each tagged with its test, with a filter by
/// test, a button that opens the run in its test's screen, and buttons to
/// show its files or save a copy to Downloads.
class DataLogView extends StatefulWidget {
  const DataLogView({
    super.key,
    required this.oddball,
    required this.alpha,
    this.store,
    required this.onOpen,
    this.reveal = _reveal,
    this.saveCopy = saveRunCopy,
  });

  final OddballSession oddball;
  final AlphaSession alpha;
  final TestRunStore? store;

  /// Shows [entry] in its test's screen.
  final ValueChanged<DataLogEntry> onOpen;

  /// Opens a folder in Finder or Explorer.
  final Future<void> Function(String path) reveal;
  final Future<String> Function(String folder) saveCopy;

  @override
  State<DataLogView> createState() => _DataLogViewState();
}

class _DataLogViewState extends State<DataLogView> {
  List<DataLogEntry>? _entries;
  DataLogTest? _filter;
  int _load = 0;

  @override
  void initState() {
    super.initState();
    widget.oddball.addListener(_refresh);
    widget.alpha.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    widget.oddball.removeListener(_refresh);
    widget.alpha.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final load = ++_load;
    final entries = await loadDataLog(oddball: widget.oddball, alpha: widget.alpha, store: widget.store);
    if (!mounted || load != _load) return;
    setState(() => _entries = entries);
  }

  Future<void> _save(DataLogEntry e) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final path = await widget.saveCopy(e.folder);
      messenger?.showSnackBar(
        SnackBar(
          content: Text('Saved a copy to $path'),
          action: SnackBarAction(label: 'Show', onPressed: () => widget.reveal(path)),
        ),
      );
    } catch (err) {
      messenger?.showSnackBar(SnackBar(content: Text('Could not save a copy: $err')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = _entries;
    final shown = all?.where((e) => _filter == null || e.test == _filter).toList();
    final folder = widget.store?.directory.path;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _FilterChip(
                    label: 'All${all == null ? '' : ' (${all.length})'}',
                    selected: _filter == null,
                    onTap: () => setState(() => _filter = null),
                  ),
                  for (final t in DataLogTest.values)
                    _FilterChip(
                      label: '${t.label}${all == null ? '' : ' (${all.where((e) => e.test == t).length})'}',
                      color: t.color,
                      selected: _filter == t,
                      onTap: () => setState(() => _filter = t),
                    ),
                ],
              ),
            ),
            if (folder != null)
              TextButton.icon(
                onPressed: () async {
                  await Directory(folder).create(recursive: true);
                  await widget.reveal(folder);
                },
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: Text(
                  Platform.isWindows ? 'Open runs folder' : 'Show runs in Finder',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: shown == null
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : shown.isEmpty
              ? const Center(
                  child: Text(
                    'No saved runs yet. Finished oddball and alpha runs and focus calibrations are listed here.',
                    style: TextStyle(fontSize: 12, color: _muted),
                  ),
                )
              : ListView.separated(
                  itemCount: shown.length,
                  separatorBuilder: (context, _) => const Divider(height: 1, color: Color(0xFFEEF0F3)),
                  itemBuilder: (context, i) => _EntryRow(
                    entry: shown[i],
                    onOpen: () => widget.onOpen(shown[i]),
                    onShowFiles: () => widget.reveal(shown[i].folder),
                    onSave: () => _save(shown[i]),
                  ),
                ),
        ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.selected, required this.onTap, this.color = _ink});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(14),
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: selected ? color.withValues(alpha: 0.12) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: selected ? color : _line),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: selected ? color : _ink),
      ),
    ),
  );
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry, required this.onOpen, required this.onShowFiles, required this.onSave});

  final DataLogEntry entry;
  final VoidCallback onOpen;
  final VoidCallback onShowFiles;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final when = RunChecklist.when(e.started);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 64,
            padding: const EdgeInsets.symmetric(vertical: 3),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: e.test.color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              e.test.label,
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: e.test.color),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  e.participant == null ? '$when · no participant' : '${e.participant} · $when',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _ink),
                ),
                const SizedBox(height: 2),
                Text(
                  e.detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5, color: _muted, height: 1.3),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: e.test == DataLogTest.focus
                ? 'Go to the focus screen'
                : 'Show this run alone in the ${e.test.label.toLowerCase()} screen\'s graphs',
            child: OutlinedButton(
              onPressed: onOpen,
              style: OutlinedButton.styleFrom(
                foregroundColor: _ink,
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 30),
                side: const BorderSide(color: _line),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
              ),
              child: Text(
                e.test == DataLogTest.focus ? 'Go to test' : 'Open in test',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          IconButton(
            tooltip: Platform.isWindows ? 'Open its folder' : 'Show its files in Finder',
            onPressed: onShowFiles,
            icon: const Icon(Icons.folder_open_rounded, size: 18),
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            tooltip: 'Save a copy (EEG and results) to Downloads',
            onPressed: onSave,
            icon: const Icon(Icons.download_rounded, size: 18),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
