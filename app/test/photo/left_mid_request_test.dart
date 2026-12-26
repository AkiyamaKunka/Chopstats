// iPhone: iOS stops an app about 30 s after the user has left it, and the
// request that was on its way has failed by the time the user is back. A
// photo the user picked or shared is then sent again
// (photo_pipeline.dart _turnOf); it used to be dropped, and the photos picked
// after it with it.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/photo/background_time.dart'
    show appEngineBackgrounded;
import 'package:calorie_tracker/services/photo/photo_hash.dart'
    show originalBytesMd5;
import 'package:calorie_tracker/services/photo/share_intake.dart';
import 'package:calorie_tracker/ui/ai_consent.dart'
    show SharedPhotoConsentGate, aiConsentNeeded;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/picked_photo_queue.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../ui/fakes.dart' show FakeAnalyzer, FakeSettings;
import 'share_intake_test.dart' show FakeShareSource;

const _meal = AnalysisOutcome(
    analysis: {
      'is_food': true,
      'meal_description': 'Beef noodles',
      'total_calories': 620,
    },
    isFood: true,
    wall: Duration.zero);

/// What a request past its 90 s deadline gives.
const _late = AnalysisOutcome(
    error: 'Error contacting Gemini (network or service issue). '
        'Please try again.',
    retryable: true,
    wall: Duration(seconds: 90));

/// What a photo gives that only the graphics chip could have decoded, which
/// an app in the background may not use.
const _undecoded = AnalysisOutcome(
    error: 'Could not process this photo (decode failed: unsupported)',
    wall: Duration.zero);

/// Holds the first request until [first] is completed; [then] answers the
/// others.
class _Service extends FakeAnalyzer {
  final first = Completer<AnalysisOutcome>();
  AnalysisOutcome Function(int request) then = (_) => _meal;
  int asked = 0;

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    asked++;
    return asked == 1 ? first.future : then(asked);
  }
}

void _go(List<AppLifecycleState> states) =>
    states.forEach(WidgetsBinding.instance.handleAppLifecycleStateChanged);

void _leave() => _go([
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);

void _comeBack() => _go([
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);

Uint8List _photo(int n) =>
    Uint8List.fromList(List.generate(256, (i) => (i * 31 + n * 7) & 0xFF));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late _Service service;
  late FakeSettings settings;
  late List<PhotoOutcome> said;

  setUp(() async {
    _go([AppLifecycleState.resumed]);
    db = await openAppDatabase(path: inMemoryDatabasePath);
    service = _Service();
    settings = FakeSettings()..apiKey = 'EXAMPLE-key';
    said = [];
  });
  tearDown(() => db.close());

  Future<void> until(bool Function() done, String what) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) fail('timed out waiting: $what');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  // Long enough for a request that should not be made.
  Future<void> aMoment() =>
      Future<void>.delayed(const Duration(milliseconds: 200));

  PhotoPipeline pipeline({bool iPhone = true}) => PhotoPipeline(
      dao: SqfliteMealsDao(db),
      analyzer: service,
      backgrounded: iPhone ? appEngineBackgrounded : null,
      notify: said.add,
      sendGate: AiSendGate(allowed: () => !aiConsentNeeded(settings)),
      hasher: (bytes) async => originalBytesMd5(bytes),
      thumbnailer: (_) async => null);

  Future<int> meals() async => (await db.query('meals')).length;

  /// [count] photos picked, the page closed.
  PickedPhotoQueue pick(int count, PhotoPipeline pipeline) {
    final line = PickedPhotoQueue(
        loadOriginal: (asset) async => IntakePhoto(
            _photo(int.parse(asset.id)), asset.id, '',
            deliberate: true),
        process: pipeline.enqueue,
        settings: settings,
        announce: said.add);
    bool page(PickedPhotoAnswer _) => false;
    line.enter(page);
    for (var i = 1; i <= count; i++) {
      line.add(RecentAsset('$i', '', DateTime.now()), onUnreadable: () {});
    }
    line.leave(page);
    return line;
  }

  test('picked photos: the one that was cut off is sent again, and the line '
      'goes on', () async {
    final line = pick(5, pipeline());
    await until(() => service.asked == 1, 'the first request');
    _leave();
    _comeBack();
    service.first.complete(_late);
    await until(() => !line.checking, 'the end of the line');
    expect(service.asked, 6, reason: 'the first photo twice');
    expect(await meals(), 5);
    expect([for (final o in said) o.kind],
        everyElement(PhotoOutcomeKind.saved));
  });

  test('it fails while the user is still away: sent again on the return, '
      'not before', () async {
    final line = pick(2, pipeline());
    await until(() => service.asked == 1, 'the first request');
    _leave();
    service.first.complete(_late);
    await aMoment();
    expect(service.asked, 1);
    expect(line.checking, isTrue);
    expect(said, isEmpty);
    _comeBack();
    await until(() => !line.checking, 'the end of the line');
    expect(await meals(), 2);
  });

  test('a photo that could not be decoded while the app was away is tried '
      'again on the return', () async {
    final line = pick(3, pipeline());
    await until(() => service.asked == 1, 'the first request');
    _leave();
    service.first.complete(_undecoded);
    await aMoment();
    expect(service.asked, 1);
    _comeBack();
    await until(() => !line.checking, 'the end of the line');
    expect(service.asked, 4);
    expect(await meals(), 3);
  });

  test('shared photos: the copy of the one that was cut off is kept until it '
      'is logged', () async {
    final group = Directory.systemTemp.createTempSync('share_left_');
    addTearDown(() => group.deleteSync(recursive: true));
    final folder = '${group.path}/shared_photos';
    final copies = [
      for (var n = 1; n <= 3; n++)
        File('$folder/u$n/IMG_700$n.jpg')
          ..createSync(recursive: true)
          ..writeAsBytesSync(_photo(n))
    ];
    final intake = ShareIntake(
        source: FakeShareSource()..initial = [for (final c in copies) c.path],
        readBytes: (path) => File(path).readAsBytes(),
        sharedFolder: () async => folder);
    final app = pipeline();
    app.bindStream(SharedPhotoConsentGate(settings)
        .gate(intake.photos(), deliveries: intake));
    addTearDown(app.dispose);
    await until(() => service.asked == 1, 'the first request');
    _leave();
    service.first.complete(_late);
    await aMoment();
    expect(copies.first.existsSync(), isTrue,
        reason: 'an app closed now takes it again at its next start');
    _comeBack();
    await until(() => said.length == 3, 'three answers');
    expect(await meals(), 3);
    await until(
        () => copies.every((c) => !c.existsSync()), 'the copies to go');
  });

  test('a failure with the app in front all the time is the answer', () async {
    final line = pick(3, pipeline());
    await until(() => service.asked == 1, 'the first request');
    // Control Center or an alert over the app is not leaving it.
    _go([AppLifecycleState.inactive, AppLifecycleState.resumed]);
    service.first.complete(_late);
    await until(() => !line.checking, 'the end of the line');
    await aMoment();
    expect(service.asked, 1);
    expect(said.single.kind, PhotoOutcomeKind.failed);
  });

  test('still no connection on the return: it is said, and not tried for '
      'ever', () async {
    service.then = (_) => _late;
    final line = pick(1, pipeline());
    await until(() => service.asked == 1, 'the first request');
    _leave();
    _comeBack();
    service.first.complete(_late);
    await until(() => !line.checking, 'the end of the line');
    expect(service.asked, 2, reason: 'the second failed in front of the user');
    expect(said.single.kind, PhotoOutcomeKind.failed);
  });

  test('the user leaves each time: three requests at most', () async {
    service.then = (_) {
      _leave();
      _comeBack();
      return _late;
    };
    final line = pick(1, pipeline());
    await until(() => service.asked == 1, 'the first request');
    _leave();
    _comeBack();
    service.first.complete(_late);
    await until(() => !line.checking, 'the end of the line');
    expect(service.asked, PhotoPipeline.maxSends);
  });

  test('sending was forbidden meanwhile: it is not sent again', () async {
    final line = pick(1, pipeline());
    await until(() => service.asked == 1, 'the first request');
    _leave();
    settings.aiConsent = {};
    _comeBack();
    service.first.complete(_late);
    await until(() => !line.checking, 'the end of the line');
    expect(service.asked, 1);
    expect(await meals(), 0);
  });

  test('Android keeps the app running instead: sent once', () async {
    final line = pick(1, pipeline(iPhone: false));
    await until(() => service.asked == 1, 'the first request');
    _leave();
    _comeBack();
    service.first.complete(_late);
    await until(() => !line.checking, 'the end of the line');
    expect(service.asked, 1);
  });
}
