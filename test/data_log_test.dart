import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mw75_neuro/mw75_neuro.dart';

import 'support/system_fonts.dart';

class _NoTones implements ToneOutput {
  @override
  Future<void> stop() async {}
  @override
  Future<void> speak(String? text) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late TestRunStore store;
  late OddballSession oddball;
  late AlphaSession alpha;
  late OddballRun oddballRun;
  late AlphaRun alphaRun;

  String runFolder(String name) => (Directory('${dir.path}/$name')..createSync(recursive: true)).path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('data_log');
    store = TestRunStore(dir);
    oddball = OddballSession(headset: Mw75Headset(), tones: _NoTones(), store: store, publishMarkers: false);
    alpha = AlphaSession(headset: Mw75Headset(), store: store);

    oddballRun = OddballRun(started: DateTime(2026, 12, 4, 15, 10), settings: const OddballSettings(), participant: 'P01')
      ..folder = runFolder('oddball 2026-12-04 15.10.00')
      ..trialsPlayed = 300;
    final older = OddballRun(started: DateTime(2026, 11, 20, 14), settings: const OddballSettings(), participant: 'P02')
      ..folder = runFolder('oddball 2026-11-20 14.00.00')
      ..trialsPlayed = 300;
    oddball.runs.addAll([oddballRun, older]);
    alphaRun = AlphaRun(started: DateTime(2026, 12, 4, 15, 30), settings: const AlphaSettings(), binHz: 500 / 512, participant: 'P01')
      ..folder = runFolder('alpha 2026-12-04 15.30.00');
    alpha.runs.add(alphaRun);

    final focusFolder = runFolder('focus-calibration 2026-12-04 15.45.00');
    File('$focusFolder/run.json').writeAsStringSync(
      jsonEncode({
        'kind': 'focus-calibration',
        'started': DateTime(2026, 12, 4, 15, 45).toIso8601String(),
        'participant': 'P01',
        'blocks': List.filled(8, {'focus': true}),
        'model': {'cvAuc': 0.81},
      }),
    );
    File('$focusFolder/eeg.csv').writeAsStringSync('lsl_time,ch1_uV\n1.0,2.0\n');
  });

  tearDown(() {
    oddball.dispose();
    alpha.dispose();
    dir.deleteSync(recursive: true);
  });

  test('lists every test\'s runs in one list, newest first, tagged by test', () async {
    final entries = await loadDataLog(oddball: oddball, alpha: alpha, store: store);
    expect([for (final e in entries) e.test], [
      DataLogTest.focus,
      DataLogTest.alpha,
      DataLogTest.oddball,
      DataLogTest.oddball,
    ]);
    expect(entries.first.participant, 'P01');
    expect(entries.first.detail, 'Calibration · 8 blocks · AUC 0.81');
    expect(entries[1].alphaRun, same(alphaRun));
    expect(entries[2].oddballRun, same(oddballRun));
  });

  test('a copy of a run, EEG and results, goes to Downloads', () async {
    final home = Directory('${dir.path}/home')..createSync();
    final entries = await loadDataLog(oddball: oddball, alpha: alpha, store: store);
    final copy = await saveRunCopy(entries.first.folder, environment: {'HOME': home.path});
    expect(copy, '${home.path}/Downloads/MW75 focus-calibration 2026-12-04 15.45.00');
    expect(File('$copy/eeg.csv').readAsStringSync(), contains('1.0,2.0'));
    expect(File('$copy/run.json').existsSync(), isTrue);
  });

  // Review of PR #24 (P2): the earlier copy was deleted before copying, so a
  // missing run or a failed copy lost it.
  group('saving a copy keeps the earlier copy unless the new one is complete', () {
    late Directory home;
    late String run;
    late Directory earlier;

    setUp(() {
      home = Directory('${dir.path}/home')..createSync();
      run = '${dir.path}/oddball 2026-12-04 15.10.00';
      File('$run/run.json').writeAsStringSync('{"kind":"oddball","v":2}');
      File('$run/eeg.csv').writeAsStringSync('lsl_time,ch1_uV\n2.0,3.0\n');
      earlier = Directory('${home.path}/Downloads/MW75 oddball 2026-12-04 15.10.00')..createSync(recursive: true);
      File('${earlier.path}/run.json').writeAsStringSync('{"kind":"oddball","v":1}');
      File('${earlier.path}/eeg.csv').writeAsStringSync('old eeg');
    });

    void expectEarlierIntact() {
      expect(File('${earlier.path}/eeg.csv').readAsStringSync(), 'old eeg');
      expect(File('${earlier.path}/run.json').readAsStringSync(), contains('"v":1'));
      final leftovers = home.listSync(recursive: true).where((e) => e.path.contains('.partial-') || e.path.contains('.previous-'));
      expect(leftovers, isEmpty);
    }

    test('a missing run folder leaves the earlier copy as it was', () async {
      Directory(run).deleteSync(recursive: true);
      await expectLater(saveRunCopy(run, environment: {'HOME': home.path}), throwsA(isA<FileSystemException>()));
      expectEarlierIntact();
    });

    test('a run without eeg.csv leaves the earlier copy as it was', () async {
      File('$run/eeg.csv').deleteSync();
      await expectLater(saveRunCopy(run, environment: {'HOME': home.path}), throwsA(isA<FileSystemException>()));
      expectEarlierIntact();
    });

    test('a failure while copying leaves the earlier copy as it was', () async {
      var copied = 0;
      await expectLater(
        saveRunCopy(
          run,
          environment: {'HOME': home.path},
          copyFile: (source, destination) async {
            if (copied++ == 1) throw const FileSystemException('disk full');
            await source.copy(destination);
          },
        ),
        throwsA(isA<FileSystemException>()),
      );
      expectEarlierIntact();
    });

    test('a complete copy replaces the earlier one with both eeg.csv and run.json', () async {
      final path = await saveRunCopy(run, environment: {'HOME': home.path});
      expect(path, earlier.path);
      expect(File('$path/eeg.csv').readAsStringSync(), contains('2.0,3.0'));
      expect(File('$path/run.json').readAsStringSync(), contains('"v":2'));
      final leftovers = home.listSync(recursive: true).where((e) => e.path.contains('.partial-') || e.path.contains('.previous-'));
      expect(leftovers, isEmpty);
    });
  });

  testWidgets('filters by test, and opens a run in its test', (tester) async {
    final opened = <DataLogEntry>[];
    final revealed = <String>[];
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DataLogView(
              oddball: oddball,
              alpha: alpha,
              store: store,
              onOpen: opened.add,
              reveal: (p) async => revealed.add(p),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();

    expect(find.text('All (4)'), findsOneWidget);
    expect(find.text('Oddball (2)'), findsOneWidget);
    expect(find.text('Open in test'), findsNWidgets(3));
    expect(find.text('Go to test'), findsOneWidget);

    await tester.tap(find.text('Alpha (1)'));
    await tester.pump();
    expect(find.text('Open in test'), findsOneWidget);
    expect(find.text('Go to test'), findsNothing);

    await tester.tap(find.text('Open in test'));
    expect(opened.single.alphaRun, same(alphaRun));

    await tester.tap(find.byIcon(Icons.folder_open_rounded).last);
    expect(revealed.single, alphaRun.folder);
    expect(tester.takeException(), isNull);
  });

  // MW75_RENDER=/path/to.png flutter test test/data_log_test.dart
  testWidgets('renders the data log for the weekly report', (tester) async {
    final renderPath = Platform.environment['MW75_RENDER'];
    if (renderPath == null) return;
    final loader = FontLoader('Roboto');
    for (final file in ['Arial.ttf', 'Arial Bold.ttf']) {
      loader.addFont(Future.value(ByteData.sublistView(File(systemFontPath(file)).readAsBytesSync())));
    }
    await loader.load();
    final key = GlobalKey();
    await tester.binding.setSurfaceSize(const Size(1000, 460));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'Roboto'),
          home: Scaffold(
            body: RepaintBoundary(
              key: key,
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(18),
                child: DataLogView(oddball: oddball, alpha: alpha, store: store, onOpen: (_) {}),
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    await tester.runAsync(() async {
      final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(key)).toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(renderPath).writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
