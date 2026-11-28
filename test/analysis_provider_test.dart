import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fitify/data/models/analysis.dart';
import 'package:fitify/data/services/analysis_server_config.dart';
import 'package:fitify/data/services/firestore_service.dart';
import 'package:fitify/features/app/providers/analysis_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Stands in for Firestore: hands back saved reports, counts writes.
class _FakeFirestore implements FirestoreService {
  _FakeFirestore([this.stored = const []]);
  final List<Map<String, dynamic>> stored;
  final saved = <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> loadAnalysisReports(
          {int limit = 50}) async =>
      stored;

  @override
  Future<void> saveAnalysisReport(
          String reportId, Map<String, dynamic> report) async =>
      saved.add(report);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

AnalysisReport report(String id, AnalyzableExercise ex, int score, int day,
        {AnalysisStatus status = AnalysisStatus.complete}) =>
    AnalysisReport(
      id: id,
      exercise: ex,
      createdAt: DateTime(2026, 11, day),
      status: status,
      overallScore: score,
    );

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late String clip;
  setUpAll(() {
    final dir = Directory.systemTemp.createTempSync('fitify_test');
    clip = '${dir.path}/clip.mp4';
    File(clip).writeAsBytesSync([0, 1, 2, 3]);
  });

  AnalysisProvider withServer(
    Future<http.Response> Function(http.Request req) handler, {
    _FakeFirestore? firestore,
  }) =>
      AnalysisProvider(
        firestore: firestore,
        client: MockClient(handler),
        pollEvery: Duration.zero,
      );

  group('personal best', () {
    test('compares only earlier, completed reports of the same exercise',
        () async {
      final squat1 = report('a', AnalyzableExercise.squat, 70, 1);
      final squat2 = report('b', AnalyzableExercise.squat, 65, 2);
      final squat3 = report('c', AnalyzableExercise.squat, 80, 3);
      final squat4 = report('d', AnalyzableExercise.squat, 80, 4);
      final pushUp = report('e', AnalyzableExercise.pushUp, 95, 2);
      final failed = report('f', AnalyzableExercise.squat, 99, 2,
          status: AnalysisStatus.failed);
      final p = AnalysisProvider(
          firestore: _FakeFirestore([
        for (final r in [squat1, squat2, squat3, squat4, pushUp, failed])
          r.toJson(),
      ]));
      await p.loadForCurrentUser();

      expect(p.bestScoreBefore(squat1), isNull, reason: 'first ever attempt');
      expect(p.isPersonalBest(squat1), isFalse,
          reason: 'nothing to beat yet, so no badge');
      expect(p.bestScoreBefore(squat2), 70);
      expect(p.isPersonalBest(squat2), isFalse);
      expect(p.bestScoreBefore(squat3), 70,
          reason: 'the failed 99 and the push-up 95 are ignored');
      expect(p.isPersonalBest(squat3), isTrue);
      expect(p.bestScoreBefore(squat4), 80);
      expect(p.isPersonalBest(squat4), isFalse, reason: 'a tie is not a best');
      expect(p.bestScoreBefore(pushUp), isNull);
    });
  });

  group('failures', () {
    test('a busy server (429) says so', () async {
      final p = withServer((_) async =>
          json({'error_code': 'busy', 'error': 'server busy'}, 429));
      expect(await p.submit(videoPath: clip), isNull);
      expect(p.failure, AnalysisProvider.msgBusy);
    });

    for (final c in {
      'no_person': AnalysisProvider.msgNoPerson,
      'no_reps': AnalysisProvider.msgNoReps,
      'unreadable': AnalysisProvider.msgUnreadable,
    }.entries) {
      test('a failed job with error_code ${c.key} gets its friendly text',
          () async {
        final p = withServer((req) async => req.method == 'POST'
            ? json({'job_id': 'j1'}, 202)
            : json({
                'status': 'failed',
                'reason': c.key,
                'error_code': c.key,
                'error': 'server text',
              }));
        expect(await p.submit(videoPath: clip), isNull);
        expect(p.failure, c.value);
      });
    }

    test('an unknown failure code shows the server sentence', () async {
      final p = withServer((req) async => req.method == 'POST'
          ? json({'job_id': 'j1'}, 202)
          : json({
              'status': 'failed',
              'error_code': 'error',
              'error': 'Something broke. Please try again.',
            }));
      expect(await p.submit(videoPath: clip), isNull);
      expect(p.failure, 'Something broke. Please try again.');
    });

    test('an unreachable server says so', () async {
      final p = withServer(
          (_) async => throw http.ClientException('Connection refused'));
      expect(await p.submit(videoPath: clip), isNull);
      expect(p.failure, AnalysisProvider.msgUnreachable);
    });

    test('polling gives up after ${AnalysisProvider.maxPollErrors} errors in '
        'a row', () async {
      var polls = 0;
      final p = withServer((req) async {
        if (req.method == 'POST') return json({'job_id': 'j1'}, 202);
        polls++;
        throw http.ClientException('network down');
      });
      expect(await p.submit(videoPath: clip), isNull);
      expect(polls, AnalysisProvider.maxPollErrors);
      expect(p.failure, AnalysisProvider.msgUnreachable);
    });
  });

  group('results', () {
    final done = {
      'status': 'done',
      'result': {
        'exercise': 'squat',
        'form_score': 82,
        'rep_count': 5,
        'overlay_url': '/video/abc',
      },
    };

    test('a finished job is kept, saved, and stores a portable video path',
        () async {
      final fs = _FakeFirestore();
      final p = withServer(
          (req) async =>
              req.method == 'POST' ? json({'job_id': 'abc'}, 202) : json(done),
          firestore: fs);
      final r = await p.submit(videoPath: clip);
      expect(r, isNotNull);
      expect(r!.overallScore, 82);
      expect(r.overlayVideoPath, '$kAnalysisServer/video/abc');
      expect(p.reports, hasLength(1));
      expect(fs.saved.single['overlayVideoPath'], '/video/abc',
          reason: 'Firestore gets the path, not this device\'s host');
    });

    test('a result that arrives after sign-out is dropped', () async {
      final fs = _FakeFirestore();
      final gate = Completer<http.Response>();
      final p = withServer(
          (req) async =>
              req.method == 'POST' ? json({'job_id': 'abc'}, 202) : gate.future,
          firestore: fs);
      final pending = p.submit(videoPath: clip);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      p.reset(); // signed out while the server was still working
      gate.complete(json(done));
      expect(await pending, isNull);
      expect(p.reports, isEmpty);
      expect(fs.saved, isEmpty, reason: 'never saved to the next account');
    });
  });

  group('stored overlay URLs', () {
    test('old absolute URLs and new paths both resolve to today\'s server', () {
      Map<String, dynamic> stored(String path) => {
            'id': 'r1',
            'exercise': 'squat',
            'status': 'complete',
            'overallScore': 70,
            'overlayVideoPath': path,
            'overlayIsNetwork': true,
          };
      const base = 'https://fitify.example.com';
      expect(
          AnalysisReport.fromJson(stored('http://10.0.2.2:8000/video/abc'),
                  serverBase: base)
              .overlayVideoPath,
          '$base/video/abc');
      expect(
          AnalysisReport.fromJson(stored('/video/abc'), serverBase: base)
              .overlayVideoPath,
          '$base/video/abc');
    });

    test('a local overlay file path is left alone', () {
      final r = AnalysisReport.fromJson({
        'id': 'r1',
        'exercise': 'squat',
        'overallScore': 70,
        'overlayVideoPath': '/var/mobile/overlay.mp4',
        'overlayIsNetwork': false,
      });
      expect(r.overlayVideoPath, '/var/mobile/overlay.mp4');
    });
  });
}
