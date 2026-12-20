import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:kplay/utils/helpers.dart';
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';


//AFTER UPDATE, RUN "dart run build_runner build"
//A CHANGED TABLE ALSO NEEDS A NEW schemaVersion AND A STEP IN migration.onUpgrade

// A file's modification time (ms since epoch) and size, to skip unchanged files when scanning.
typedef FileStamp = ({int modified, int size});

class MutableTrack
{
  final int id;
  final int baseFolderId;
  final String path;
  final String title;
  final String album;
  final String artist;
  final String albumArtist;
  final int pubYear;
  final int duration;
  bool isFavorite = false;

  MutableTrack.fromTableTrack(final TableTrack track) : id = track.id, baseFolderId = track.baseFolderId, path = track.path, title = track.title, album = track.album, artist = track.artist, albumArtist = track.albumArtist, pubYear = track.pubYear, duration = track.duration, isFavorite = track.isFavorite;
  MutableTrack.fromTableTracksCompanion(final TableTracksCompanion track) : id = 0, baseFolderId = track.baseFolderId.value, path = track.path.value, title = track.title.value, album = track.album.value, artist = track.artist.value, albumArtist = track.albumArtist.value, pubYear = track.pubYear.value, duration = track.duration.value, isFavorite = track.isFavorite.value;

}


class TableBaseFolders extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text().unique()();
}

class TableTracks extends Table
{
  IntColumn get id => integer().autoIncrement()();
  IntColumn get baseFolderId => integer().references(TableBaseFolders, #id)();
  TextColumn get path => text().unique()();
  TextColumn get title => text()();
  TextColumn get album => text()();
  TextColumn get artist => text()();
  TextColumn get albumArtist => text()();
  IntColumn get pubYear => integer()();
  IntColumn get duration => integer()();
  BoolColumn get isFavorite => boolean()();
  // Added in schema version 2. 0 means unknown, so the next scan reads the file again.
  IntColumn get fileModified => integer().withDefault(const Constant<int>(0))();
  IntColumn get fileSize => integer().withDefault(const Constant<int>(0))();
}

class TablePlaylists extends Table
{
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text().unique()();
}

// Key-value app settings, e.g. the scan options. Added in schema version 2.
class TableSettings extends Table
{
  TextColumn get name => text()();
  TextColumn get value => text()();
  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{name};
}

class TablePlaylistTracks extends Table
{
  IntColumn get playlistId => integer().references(TablePlaylists, #id)();
  IntColumn get trackId => integer().references(TableTracks, #id)();
  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{playlistId, trackId};
}


@DriftDatabase(tables: <Type>[TableBaseFolders, TableTracks, TablePlaylists, TablePlaylistTracks, TableSettings])
class AppDatabase extends _$AppDatabase
{
  AppDatabase([final QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 2;


  static QueryExecutor _openConnection() {
    return driftDatabase(
      name: 'kplay_db4',
      native: const DriftNativeOptions(
        databaseDirectory: getApplicationSupportDirectory,
      ),

    );
  }

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
        onCreate: (final Migrator m) async {
          await m.createAll();
        },
        onUpgrade: (final Migrator m, final int from, final int to) async {
          if (from < 2)
          {
            await m.addColumn(tableTracks, tableTracks.fileModified);
            await m.addColumn(tableTracks, tableTracks.fileSize);
            await m.createTable(tableSettings);
          }
        },
        beforeOpen: (final OpeningDetails details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
    );
  }

  final String dbAllName = "all";

  Future<bool> databaseCheck() async
  {
    bool success = false;
    try
    {
      final List<TablePlaylist> playLists = await select(tablePlaylists).get();
      if (!playLists.any((final TablePlaylist playlist) => playlist.title == dbAllName))
      {
        await into(tablePlaylists).insert(TablePlaylistsCompanion.insert(title: dbAllName));
      }

      success = true;
    }
    catch (e)
    {
      stdout.writeln("Database check failed: $e");
    }
    return success;
  }

  Future<TablePlaylist?> getAllPlaylist() async
  {
    return (select(tablePlaylists)..where((final $TablePlaylistsTable table) => table.title.equals(dbAllName))).getSingleOrNull();
  }

  Future<bool> insertTracks({required final List<TableTracksCompanion> tracks}) async
  {
    bool success = true;

    final List<TableTrack> existingTracks = await select(tableTracks).get();
    final Set<String> existingTrackPaths = existingTracks.map((final TableTrack track) => track.path).toSet();
    final Set<String> newTrackPaths = tracks.map((final TableTracksCompanion track) => track.path.value).toSet();

    // Only remove tracks whose file is gone. A track the scan did not find can still exist
    // (extension or recursion unticked in the settings) and must keep its favorite status.
    final List<TableTrack> tracksToRemove = <TableTrack>[];
    for (final TableTrack existingTrack in existingTracks)
    {
      if (!newTrackPaths.contains(existingTrack.path) && !await File(existingTrack.path).exists())
      {
        tracksToRemove.add(existingTrack);
      }
    }

    try
    {
      // All changes in one transaction: if any step fails, the database stays as it was.
      await transaction(() async {
        for (final TableTrack trackToRemove in tracksToRemove)
        {
          await (delete(tablePlaylistTracks)..where((final $TablePlaylistTracksTable table) => table.trackId.equals(trackToRemove.id))).go();
          await (delete(tableTracks)..where((final $TableTracksTable tableTracks) => tableTracks.id.equals(trackToRemove.id))).go();
        }

        final List<TableTracksCompanion> tracksToUpdate = <TableTracksCompanion>[];
        final List<TableTracksCompanion> tracksToInsert = <TableTracksCompanion>[];

        for (final TableTracksCompanion track in tracks)
        {
          if (existingTrackPaths.contains(track.path.value))
          {
            tracksToUpdate.add(track);
          }
          else
          {
            tracksToInsert.add(track);
          }
        }

        // Insert new tracks in a batch
        await batch((final Batch batch) {
          batch.insertAll(tableTracks, tracksToInsert, mode: InsertMode.insert);
        });

        //SELECT ALL NEWLY INSERTED TRACKS
        final List<TableTrack> newTracks = await (select(tableTracks)..where((final $TableTracksTable tableTracks) => tableTracks.path.isIn(tracksToInsert.map((final TableTracksCompanion track) => track.path.value)))).get();

        //Insert new tracks into all playlist
        final TablePlaylist? allPlaylist = await getAllPlaylist();
        if (allPlaylist != null)
        {
          final List<TablePlaylistTracksCompanion> playlistTracks = <TablePlaylistTracksCompanion>[];
          for (final TableTrack track in newTracks)
          {
            playlistTracks.add(TablePlaylistTracksCompanion.insert(playlistId: allPlaylist.id, trackId: track.id));
          }
          await batch((final Batch batch) {
            batch.insertAll(tablePlaylistTracks, playlistTracks, mode: InsertMode.insert);
          });
        }

        // Update existing tracks in a batch, keeping their favorite status
        await batch((final Batch batch) {
          for (final TableTracksCompanion trackToUpdate in tracksToUpdate) {
            batch.update(tableTracks, trackToUpdate.copyWith(isFavorite: const Value<bool>.absent()), where: (final $TableTracksTable table) => table.path.equals(trackToUpdate.path.value));
          }
        });
      });
    }
    catch (_)
    {
      success = false;
    }

    return success;
  }

  Future<Map<String, FileStamp>> getFileStamps() async
  {
    final List<TableTrack> tracks = await select(tableTracks).get();
    return <String, FileStamp>{
      for (final TableTrack track in tracks) track.path: (modified: track.fileModified, size: track.fileSize),
    };
  }

  Future<String?> getSetting(final String name) async
  {
    final TableSetting? setting = await (select(tableSettings)..where((final $TableSettingsTable table) => table.name.equals(name))).getSingleOrNull();
    return setting?.value;
  }

  Future<void> setSetting(final String name, final String value) async
  {
    await into(tableSettings).insertOnConflictUpdate(TableSettingsCompanion.insert(name: name, value: value));
  }

  Future<TableTrack?> toggleFavorite(final int trackId, final bool currentFavoriteValue) async
  {
    final int affectedRows = await (update(tableTracks)..where((final $TableTracksTable table) => table.id.equals(trackId))).write(TableTracksCompanion(isFavorite: Value<bool>(!currentFavoriteValue)));
    if (affectedRows > 0)
    {
      return (select(tableTracks)..where((final $TableTracksTable table) => table.id.equals(trackId))).getSingleOrNull();
    }
    return null;
  }

  Future<List<TableTrack>> getAllTracks() async
  {
    final List<TableTrack> tracks = <TableTrack>[];
    final TablePlaylist? allPlaylist =  await getAllPlaylist();
    if (allPlaylist != null)
    {
      final JoinedSelectStatement<HasResultSet, dynamic> query = select(tablePlaylistTracks).join(<Join<HasResultSet, dynamic>>[leftOuterJoin(tableTracks, tableTracks.id.equalsExp(tablePlaylistTracks.trackId))]);
      query.where(tablePlaylistTracks.playlistId.equals(allPlaylist.id));
      query.orderBy(<OrderingTerm>[OrderingTerm.asc(tableTracks.album.collate(Collate.noCase)), OrderingTerm.asc(tableTracks.album), OrderingTerm.asc(tableTracks.title.collate(Collate.noCase))]);
      final List<TypedResult> playlistTracks = await query.get();
      for (final TypedResult typedResult in playlistTracks)
      {
        tracks.add(typedResult.readTable(tableTracks));
      }

    }
    return tracks;
  }

  Future<List<TableTrack>> getFavoriteTracks() async
  {
    final List<TableTrack> tracks = <TableTrack>[];
    final TablePlaylist? allPlaylist =  await getAllPlaylist();
    if (allPlaylist != null)
    {
      final JoinedSelectStatement<HasResultSet, dynamic> query = select(tablePlaylistTracks).join(<Join<HasResultSet, dynamic>>[leftOuterJoin(tableTracks, tableTracks.id.equalsExp(tablePlaylistTracks.trackId))]);
      query.where(tablePlaylistTracks.playlistId.equals(allPlaylist.id) & tableTracks.isFavorite.equals(true));
      query.orderBy(<OrderingTerm>[OrderingTerm.asc(tableTracks.album.collate(Collate.noCase)), OrderingTerm.asc(tableTracks.album), OrderingTerm.asc(tableTracks.title.collate(Collate.noCase))]);
      final List<TypedResult> playlistTracks = await query.get();
      for (final TypedResult typedResult in playlistTracks)
      {
        tracks.add(typedResult.readTable(tableTracks));
      }

    }
    return tracks;
  }


  // Returns a base folder that is the same as, inside of or around [path], or null if there is none.
  Future<TableBaseFolder?> findOverlappingBaseFolder(final String path) async
  {
    final List<TableBaseFolder> folders = await select(tableBaseFolders).get();
    return folders.where((final TableBaseFolder folder) => pathsOverlap(folder.title, path)).firstOrNull;
  }

  Future<bool> insertBaseFolder(final String path) async
  {
    bool success = false;

    try
    {
      // Overlapping folders would make the scan find the same files twice.
      if (await findOverlappingBaseFolder(path) != null)
      {
        return false;
      }
      final int insertedRows = await into(tableBaseFolders).insert(TableBaseFoldersCompanion.insert(title: path));
      success = insertedRows > 0;
    }
    catch (_)
    {}
    return success;

  }

  Future<bool> deleteBaseFolder(final TableBaseFolder folder) async
  {
    bool success = false;
    try
    {
      // One transaction: if a step fails, no tracks are lost without their folder being removed too.
      await transaction(() async {
        //get all tracks that use this base folder
        final List<TableTrack> tracksWithBaseFolder = await (select(tableTracks)..where((final $TableTracksTable tbl) => tbl.baseFolderId.equals(folder.id))).get();
        //delete all playlist entries that use these tracks
        await (delete(tablePlaylistTracks)..where((final $TablePlaylistTracksTable tbl) => tbl.trackId.isIn(tracksWithBaseFolder.map((final TableTrack track) => track.id)))).go();
        //delete all tracks that use this base folder
        await (delete(tableTracks)..where((final $TableTracksTable tbl) => tbl.baseFolderId.equals(folder.id))).go();
        //delete the base folder
        final int deletedFolderEntries = await (delete(tableBaseFolders)..where((final $TableBaseFoldersTable tableBaseFolders) => tableBaseFolders.id.equals(folder.id))).go();
        success = deletedFolderEntries > 0;
      });
    }
    catch (_)
    {
      success = false;
    }
    return success;
  }

  Future<bool> deleteTrack(final MutableTrack track) async
  {
    try
    {
      return await transaction(() async {
        await (delete(tablePlaylistTracks)..where((final $TablePlaylistTracksTable tbl) => tbl.trackId.equals(track.id))).go();
        final int trackCount = await (delete(tableTracks)..where((final $TableTracksTable tbl) => tbl.id.equals(track.id))).go();
        return trackCount > 0;
      });
    }
    catch (_)
    {
      return false;
    }
  }

}
