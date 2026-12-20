import 'dart:convert';
import 'dart:io';

import 'package:kplay/utils/database.dart';

// Where playback was, so kplay continues there after a restart or a power cut.
class ResumeState
{
  final int trackId;
  // Seconds into the track.
  final int position;
  // The name of the PlaylistType that was playing.
  final String playlist;
  // The album that was playing in album mode, otherwise null.
  final String? album;

  const ResumeState({required this.trackId, required this.position, required this.playlist, this.album});

  @override
  bool operator ==(final Object other)
  {
    return other is ResumeState && other.trackId == trackId && other.position == position && other.playlist == playlist && other.album == album;
  }

  @override
  int get hashCode => Object.hash(trackId, position, playlist, album);
}

// One setting, so a power cut can't leave a track from one save with a position from another.
const String _settingResume = "resume.state";

Future<void> saveResumeState(final AppDatabase db, final ResumeState state) async
{
  await db.setSetting(_settingResume, jsonEncode(<String, Object?>{
    "track": state.trackId,
    "position": state.position,
    "playlist": state.playlist,
    "album": state.album,
  }));
}

// Returns null if nothing was saved yet or the saved value can't be read.
Future<ResumeState?> loadResumeState(final AppDatabase db) async
{
  try
  {
    final String? value = await db.getSetting(_settingResume);
    if (value == null)
    {
      return null;
    }
    final dynamic decoded = jsonDecode(value);
    if (decoded is Map<String, dynamic> && decoded["track"] is int && decoded["position"] is int && decoded["playlist"] is String && (decoded["album"] == null || decoded["album"] is String))
    {
      return ResumeState(trackId: decoded["track"] as int, position: decoded["position"] as int, playlist: decoded["playlist"] as String, album: decoded["album"] as String?);
    }
  }
  catch (e)
  {
    stdout.writeln("Could not read the saved playback position: $e");
  }
  return null;
}
