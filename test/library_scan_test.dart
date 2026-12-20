import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/utils/database.dart';
import 'package:kplay/utils/library_scan.dart';
import 'package:path/path.dart' as p;

void main()
{
  late Directory tempDir;
  late AppDatabase db;

  setUpAll(()
  {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async
  {
    tempDir = await Directory.systemTemp.createTemp('kplay_library_scan_test');
    db = AppDatabase(NativeDatabase.memory());
    expect(await db.databaseCheck(), isTrue);
  });

  tearDown(() async
  {
    await db.close();
    await tempDir.delete(recursive: true);
  });

  test('scan settings default to every type and recursive, and keep what was saved', () async
  {
    ScanSettings settings = await loadScanSettings(db);
    expect(settings.extensions, scanExtensions.toSet());
    expect(settings.recursive, isTrue);

    await saveScanSettings(db, (extensions: <String>{'.ogg', '.mp3'}, recursive: false));
    expect(await db.getSetting('scan.extensions'), '.mp3,.ogg');
    settings = await loadScanSettings(db);
    expect(settings.extensions, <String>{'.mp3', '.ogg'});
    expect(settings.recursive, isFalse);

    await saveScanSettings(db, (extensions: <String>{}, recursive: true));
    expect((await loadScanSettings(db)).extensions, isEmpty);
  });

  test('counts added, changed and removed files', () async
  {
    expect(await db.insertBaseFolder(tempDir.path), isTrue);
    final File a = await File(p.join(tempDir.path, 'Artist - A.mp3')).create();
    final File b = await File(p.join(tempDir.path, 'Artist - B.mp3')).create();

    expect(await scanLibrary(db: db), (added: 2, updated: 0, removed: 0));
    // Nothing changed: nothing is read again.
    expect(await scanLibrary(db: db), (added: 0, updated: 0, removed: 0));

    await a.writeAsString('changed');
    await b.delete();
    await File(p.join(tempDir.path, 'Artist - C.mp3')).create();
    expect(await scanLibrary(db: db), (added: 1, updated: 1, removed: 1));
    expect((await db.getAllTracks()).map((final TableTrack t) => t.title), <String>['A', 'C']);
  });

  test('scans started at the same time run one after the other', () async
  {
    expect(await db.insertBaseFolder(tempDir.path), isTrue);
    await File(p.join(tempDir.path, 'Artist - A.mp3')).create();
    final List<ScanResult> results = await Future.wait(<Future<ScanResult>>[scanLibrary(db: db), scanLibrary(db: db)]);
    // The second scan sees the first one's result, so the track is added once.
    expect(results, <ScanResult>[(added: 1, updated: 0, removed: 0), (added: 0, updated: 0, removed: 0)]);
  });

  test('a missing base folder fails the scan and changes nothing', () async
  {
    expect(await db.insertBaseFolder(tempDir.path), isTrue);
    await File(p.join(tempDir.path, 'Artist - A.mp3')).create();
    await scanLibrary(db: db);
    expect(await db.insertBaseFolder(p.join(Directory.systemTemp.path, 'kplay_missing_folder_${DateTime.now().microsecondsSinceEpoch}')), isTrue);
    await expectLater(scanLibrary(db: db), throwsA(isA<FileSystemException>()));
    expect(await db.getAllTracks(), hasLength(1));
    // A failed scan doesn't block the next one.
    await expectLater(scanLibrary(db: db), throwsA(isA<FileSystemException>()));
  });

  test('describes the result for the user', ()
  {
    expect(describeScanResult((added: 0, updated: 0, removed: 0)), 'The library is up to date');
    expect(describeScanResult((added: 12, updated: 0, removed: 3)), 'Library updated: 12 added, 3 removed');
    expect(describeScanResult((added: 0, updated: 2, removed: 0)), 'Library updated: 2 changed');
    expect(scanChangedLibrary((added: 0, updated: 0, removed: 0)), isFalse);
    expect(scanChangedLibrary((added: 0, updated: 0, removed: 1)), isTrue);
  });
}
