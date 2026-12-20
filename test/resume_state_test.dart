import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/utils/database.dart';
import 'package:kplay/utils/resume_state.dart';

void main()
{
  late AppDatabase db;

  setUpAll(()
  {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async
  {
    db = AppDatabase(NativeDatabase.memory());
    expect(await db.databaseCheck(), isTrue);
  });

  tearDown(() async
  {
    await db.close();
  });

  test('nothing saved yet', () async
  {
    expect(await loadResumeState(db), isNull);
  });

  test('keeps the track, position, playlist and album', () async
  {
    const ResumeState album = ResumeState(trackId: 7, position: 95, playlist: 'album', album: 'Abbey Road');
    await saveResumeState(db, album);
    expect(await loadResumeState(db), album);

    const ResumeState favorites = ResumeState(trackId: 3, position: 0, playlist: 'favorite');
    await saveResumeState(db, favorites);
    final ResumeState? loaded = await loadResumeState(db);
    expect(loaded, favorites);
    expect(loaded!.album, isNull);
  });

  test('an unreadable saved value counts as nothing saved', () async
  {
    await db.setSetting('resume.state', 'not json');
    expect(await loadResumeState(db), isNull);
    await db.setSetting('resume.state', '{"track": "seven"}');
    expect(await loadResumeState(db), isNull);
  });
}
