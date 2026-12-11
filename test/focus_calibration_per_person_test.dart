import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mw75_neuro/mw75_neuro.dart';

FocusWindow _window(List<double> means, math.Random random) => FocusWindow(
  start: 0,
  end: 2,
  features: Float64List.fromList([for (final m in means) m + 0.25 * (random.nextDouble() - 0.5) * 3]),
  muscle: 0.5,
  broadband: 1,
  lostFraction: 0,
);

FocusModel _model(DateTime created) {
  final random = math.Random(3);
  final rest = List.filled(36, 1.0);
  final focused = [for (var i = 0; i < 36; i++) i % 3 == 1 && i ~/ 3 >= 6 ? 0.5 : (i % 3 == 0 ? 1.2 : 1.0)];
  return FocusModel.train(
    focusBlocks: [
      for (var b = 0; b < 4; b++) [for (var w = 0; w < 40; w++) _window(focused, random)],
    ],
    restBlocks: [
      for (var b = 0; b < 4; b++) [for (var w = 0; w < 40; w++) _window(rest, random)],
    ],
    now: created,
  );
}

void main() {
  late Directory dir;
  late TestRunStore store;
  late FocusSession session;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('focus_people');
    store = TestRunStore(dir);
    session = FocusSession(headset: Mw75Headset(), store: store, publishToLsl: false);
  });
  tearDown(() {
    session.dispose();
    dir.deleteSync(recursive: true);
  });

  void save(String participant, DateTime created) {
    final file = File('${dir.path}/focus models/${FocusSession.modelFileName(participant)}')
      ..createSync(recursive: true);
    file.writeAsStringSync(jsonEncode({'participant': participant, 'model': _model(created).toJson()}));
  }

  // Elizabeth: save the focus calibration for each person. Before, the app
  // kept one model and used it for whoever came next.
  test('each participant gets their own calibration back', () async {
    save('P01', DateTime(2026, 12, 1, 10));
    save('P02', DateTime(2026, 12, 2, 11));

    store.participant = 'P01';
    await session.loadSaved();
    expect(session.modelParticipant, 'P01');
    expect(session.model!.created, DateTime(2026, 12, 1, 10));
    expect(session.statusText, contains("P01's calibration from 2026-12-01"));

    store.participant = 'P02';
    await session.loadSaved();
    expect(session.modelParticipant, 'P02');
    expect(session.model!.created, DateTime(2026, 12, 2, 11));

    store.participant = 'P03';
    await session.loadSaved();
    expect(session.model, isNull, reason: 'P03 was never calibrated, so they do not get P02\'s score');
    expect(session.modelParticipant, isNull);
    expect(session.statusText, contains('No calibration for P03 yet'));

    store.participant = '';
    await session.loadSaved();
    expect(session.model, isNull);
  });

  test('switching people clears the last person\'s score', () async {
    save('P01', DateTime(2026, 12, 1, 10));
    store.participant = 'P01';
    await session.loadSaved();
    session
      ..score = 70
      ..history.add(FocusPoint(1, 70, noisy: false, target: 50));

    store.participant = 'P02';
    await session.loadSaved();
    expect(session.score, isNull);
    expect(session.history, isEmpty);
  });

  test('typing a name loads only the name it ends with', () async {
    save('P1', DateTime(2026, 12, 1, 10));
    save('P12', DateTime(2026, 12, 3, 9));
    store.participant = 'P1';
    final first = session.loadSaved();
    store.participant = 'P12';
    final second = session.loadSaved();
    await Future.wait([first, second]);
    expect(session.modelParticipant, 'P12');
    expect(session.model!.created, DateTime(2026, 12, 3, 9));
  });

  // Review of PR #24 (P1): "A/B" and "A_B" both became "A_B.json", and
  // macOS/Windows file names ignore case, so one participant could get or
  // overwrite another's calibration.
  test('file names differ for every participant ID, also ignoring case', () {
    final ids = ['P01', 'p01', 'A/B', 'A_B', 'a_b', 'A B', 'A:B', 'P01 ', 'é', 'e', '_41'];
    final names = [for (final id in ids) FocusSession.modelFileName(id)];
    expect({for (final n in names) n.toLowerCase()}, hasLength(ids.length));
    for (final n in names) {
      expect(n, matches(RegExp(r'^[a-z0-9_-]+\.json$')), reason: n);
    }
    expect(FocusSession.modelFileName('p01'), 'p01.json');
    expect(FocusSession.modelFileName('P01'), '_5001.json');
  });

  test('of two IDs that used to share a file, only the saved one has a calibration', () async {
    save('A/B', DateTime(2026, 12, 1, 10));

    store.participant = 'A_B';
    await session.loadSaved();
    expect(session.model, isNull);
    expect(session.statusText, contains('No calibration for A_B yet'));

    store.participant = 'A/B';
    await session.loadSaved();
    expect(session.modelParticipant, 'A/B');
    expect(session.model!.created, DateTime(2026, 12, 1, 10));
  });

  test('when both are saved, each gets its own calibration back', () async {
    save('A/B', DateTime(2026, 12, 1, 10));
    save('A_B', DateTime(2026, 12, 2, 11));
    save('P01', DateTime(2026, 12, 3, 12));
    save('p01', DateTime(2026, 12, 4, 13));

    for (final (id, created) in [
      ('A/B', DateTime(2026, 12, 1, 10)),
      ('A_B', DateTime(2026, 12, 2, 11)),
      ('P01', DateTime(2026, 12, 3, 12)),
      ('p01', DateTime(2026, 12, 4, 13)),
    ]) {
      store.participant = id;
      await session.loadSaved();
      expect(session.modelParticipant, id, reason: id);
      expect(session.model!.created, created, reason: id);
    }
  });

  test('IDs that differ only by case do not share a calibration', () async {
    save('P01', DateTime(2026, 12, 3, 12));
    store.participant = 'p01';
    await session.loadSaved();
    expect(session.model, isNull);
  });

  test('a file saved for someone else is not loaded, whatever its name', () async {
    File('${dir.path}/focus models/${FocusSession.modelFileName('P02')}')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'participant': 'P01', 'model': _model(DateTime(2026, 12, 1)).toJson()}));
    store.participant = 'P02';
    await session.loadSaved();
    expect(session.model, isNull);
    expect(session.modelParticipant, isNull);
  });

  test('a calibration saved under the old file name moves to the new one, only for its own participant', () async {
    File('${dir.path}/focus models/${FocusSession.legacyModelFileName('A/B')}')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'participant': 'A/B', 'model': _model(DateTime(2026, 12, 7, 9)).toJson()}));

    // Same old file name, other participant: not theirs.
    store.participant = 'A_B';
    await session.loadSaved();
    expect(session.model, isNull);

    store.participant = 'A/B';
    await session.loadSaved();
    expect(session.model!.created, DateTime(2026, 12, 7, 9));
    expect(File('${dir.path}/focus models/${FocusSession.modelFileName('A/B')}').existsSync(), isTrue);
  });
}
