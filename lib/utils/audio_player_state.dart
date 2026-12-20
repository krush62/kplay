

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:kplay/utils/database.dart';
import 'package:kplay/utils/helpers.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum PlaybackState
{
  stopped,
  playing,
  paused,
  disconnected
}

class PlaylistEntry
{
  final MutableTrack dbTrack;
  final String playlistId;

  PlaylistEntry({required this.dbTrack, required this.playlistId});
}

const Map<String, PlaybackState> _vlcPlaybackStateMap = <String, PlaybackState>{
  "stopped": PlaybackState.stopped,
  "playing": PlaybackState.playing,
  "paused": PlaybackState.paused,
};

class AudioBackendState
{
  final PlaybackState playbackState;
  final int duration;
  final int position;
  final double positionFactor;
  final int volume;
  final PlaylistEntry? currentTrack;

  AudioBackendState({required this.playbackState, required this.duration, required this.position, required this.volume, required this.currentTrack, required this.positionFactor});

  factory AudioBackendState.empty()
  {
    return AudioBackendState(playbackState: PlaybackState.disconnected, duration: 0, position: 0, volume: 0, currentTrack: null, positionFactor: 0.0);
  }

  factory AudioBackendState.fromJson(final String jsonString, final List<PlaylistEntry> playlist)
  {
    const String stateField = "state";
    const String lengthField = "length";
    const String timeField = "time";
    const String volumeField = "volume";
    const String playlistIdField = "currentplid";
    const String positionField = "position";

    try
    {
      final dynamic decoded = json.decode(jsonString);
      if (decoded is Map<String, dynamic>)
      {
        if ((decoded.containsKey(stateField) && decoded[stateField] is String && _vlcPlaybackStateMap.containsKey(decoded[stateField])) &&
            (decoded.containsKey(lengthField) && decoded[lengthField] is int)  &&
            (decoded.containsKey(timeField) && decoded[timeField] is int) &&
            (decoded.containsKey(volumeField) && decoded[volumeField] is int) &&
            (decoded.containsKey(playlistIdField) && decoded[playlistIdField] is int) &&
            (decoded.containsKey(positionField) && (decoded[positionField] is double || decoded[positionField] is int))
        )
        {

          double positionFactor = 0.0;
          if (decoded[positionField] is int)
          {
            positionFactor = (decoded[positionField] as int).toDouble();
          }
          else if (decoded[positionField] is double)
          {
            positionFactor = decoded[positionField] as double;
          }

          PlaylistEntry? currentTrack;
          if (decoded[playlistIdField] != -1)
          {
            currentTrack = playlist.where((final PlaylistEntry entry) => entry.playlistId == decoded[playlistIdField].toString()).singleOrNull;
          }

          return AudioBackendState(
            playbackState: _vlcPlaybackStateMap[decoded[stateField]]!,
            duration: decoded[lengthField]! as int,
            position: decoded[timeField]! as int,
            volume: decoded[volumeField]! as int,
            currentTrack: currentTrack,
            positionFactor: positionFactor,);
        }
        else
        {
          return AudioBackendState.empty();
        }
      }
      else
      {
        return AudioBackendState.empty();
      }
    }
    catch(_)
    {
      return AudioBackendState.empty();
    }
  }
}


class AudioPlayerState
{
  static final ValueNotifier<AudioBackendState> audioBackendState = ValueNotifier<AudioBackendState>(AudioBackendState.empty());
  static final ValueNotifier<PlaybackState> playbackState = ValueNotifier<PlaybackState>(PlaybackState.disconnected);
  static final ValueNotifier<double> audioPositionFactor = ValueNotifier<double>(0.0);
  static final ValueNotifier<int> duration = ValueNotifier<int>(0);
  static const Duration queryInterval = Duration(milliseconds: 500);
  static const double curlTimeout = 0.3;
  static final ValueNotifier<String> password = ValueNotifier<String>(generatePassword(length: 12));
  static final ValueNotifier<List<PlaylistEntry>> playlist = ValueNotifier<List<PlaylistEntry>>(<PlaylistEntry>[]);
  static final String _curlCommand = Platform.isWindows ? "curl.exe" : "curl";
  static final String _vlcCommand = Platform.isWindows ? "C:\\Program Files\\VideoLAN\\VLC\\vlc.exe" : "vlc";
  static const double pollMaxTime = 2.0;
  static const double commandMaxTime = 30.0;
  static const int failedPollsUntilDisconnected = 3;
  static bool initialized = false;
  static bool startFailed = false;
  static Process? vlcProcess;
  static bool _pollInProgress = false;
  static int _failedPolls = 0;

  AudioPlayerState._();

  static void init()
  {
    _startVLC().then((final bool result) {
      startFailed = !result;
      initialized = true;
      if (result)
      {
        Timer.periodic(queryInterval, _queryTimeout);
      }
    },);
  }

  static void _queryTimeout(final Timer timer)
  {
    // Skip a tick while the previous request is still running, so slow answers can't pile up curl processes.
    if (!_pollInProgress)
    {
      _pollInProgress = true;
      _getVlcState().whenComplete(() => _pollInProgress = false);
    }
  }

  // Runs curl against VLC's HTTP interface. --fail makes HTTP errors (e.g. 401) return a non-zero exit code.
  static Future<ProcessResult> _vlcRequest({required final String request, final double connectTimeout = curlTimeout, final double maxTime = commandMaxTime})
  {
    return Process.run(_curlCommand, <String>["--fail", "--connect-timeout", "$connectTimeout", "--max-time", "$maxTime", "-u", ":${password.value}", "http://localhost:8080/requests/$request"]);
  }

  static Future<bool> _sendCommand({required final String command}) async
  {
    final ProcessResult result = await _vlcRequest(request: "status.json?command=$command");
    return (result.exitCode == 0);
  }

  static Future<void> _getVlcState() async
  {
    final ProcessResult curlResult = await _vlcRequest(request: "status.json", maxTime: pollMaxTime);
    if (curlResult.exitCode == 0)
    {
      if (_failedPolls >= failedPollsUntilDisconnected)
      {
        stdout.writeln("VLC is reachable again");
      }
      _failedPolls = 0;
      audioBackendState.value = AudioBackendState.fromJson(curlResult.stdout.toString(), playlist.value);
      playbackState.value = audioBackendState.value.playbackState;
      audioPositionFactor.value = audioBackendState.value.positionFactor;
      duration.value = audioBackendState.value.duration;
    }
    else
    {
      _failedPolls++;
      // A single slow answer is tolerated; after several failed polls in a row VLC is treated as gone.
      if (_failedPolls == failedPollsUntilDisconnected)
      {
        stdout.writeln("Could not retrieve VLC state (curl exit code ${curlResult.exitCode}), marking as disconnected");
        audioBackendState.value = AudioBackendState.empty();
        playbackState.value = PlaybackState.disconnected;
        audioPositionFactor.value = 0.0;
        duration.value = 0;
      }
    }
  }


  static Future<bool> _startVLC() async
  {
    try
    {
      stdout.writeln("PASSWORD: ${password.value}");
      vlcProcess = await Process.start(_vlcCommand, <String>["-I", "http", "--http-password=${password.value}"], mode: ProcessStartMode.detached);
      return true;
    }
    catch(_)
    {
      return false;
    }
  }

  static Future<void> setPlaylist({required final List<MutableTrack> playlistFromDB}) async
  {
    await clearPlaylist();

    final StringBuffer m3uBuffer = StringBuffer();
    m3uBuffer.writeln("#EXTM3U");
    for (final MutableTrack track in playlistFromDB)
    {
      // Uri.file also encodes '#' and '?', which Uri.encodeFull leaves as-is (VLC then cannot open the file).
      m3uBuffer.writeln(Uri.file(track.path).toString());
    }
    final String timestamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    final String m3u8Name = "playlist_$timestamp.m3u8";
    final Directory supportDir = await getApplicationCacheDirectory();
    if (!await supportDir.exists()) {
      await supportDir.create(recursive: true);
    }
    await _deleteOldPlaylistFiles(supportDir);

    final String fileName = p.join(supportDir.path, m3u8Name);

    final File file = File(fileName);
    await file.writeAsString(m3uBuffer.toString());
    // VLC URL-decodes query values once (without turning '+' into spaces), so encode the whole URI as a component.
    final String m3uInput = Uri.encodeComponent(Uri.file(fileName).toString());
    await _sendCommand(command: "in_enqueue&input=$m3uInput");
    const int waitTimeSeconds = 3;
    stdout.writeln("Waiting for VLC for $waitTimeSeconds seconds");
    await Future<void>.delayed(const Duration(seconds: waitTimeSeconds));
    await next();
    await pause();

    for (int i = 0; i < 10; i++)
    {
      final ProcessResult playlistResult = await _vlcRequest(request: "playlist.json");
      Map<String, dynamic>? data;
      if (playlistResult.exitCode == 0)
      {
        try
        {
          final dynamic decoded = json.decode(playlistResult.stdout.toString());
          if (decoded is Map<String, dynamic>)
          {
            data = decoded;
          }
        }
        on FormatException
        {
          data = null;
        }
      }

      if (data != null)
      {
        final List<String> leafIds = <String>[];
        _collectLeafIds(data, leafIds);
        if (leafIds.length == playlistFromDB.length)
        {
          final List<PlaylistEntry> entries = <PlaylistEntry>[];
          for (int i = 0; i < playlistFromDB.length; i++)
          {
            entries.add(PlaylistEntry(dbTrack: playlistFromDB[i], playlistId: leafIds[i]));
          }
          playlist.value = entries;
          break;
        }
        else
        {
          stdout.writeln("Different number of playlist ids! Expected: ${playlistFromDB.length}, got: ${leafIds.length}");
        }
      }
      else
      {
        stdout.writeln("Could not retrieve playlist!");
      }
      stdout.writeln("Retrying in 500ms...");
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    stdout.writeln("Setting playlist finished!");
  }

  // Each playlist load writes a new playlist_<timestamp>.m3u8; VLC's playlist was just cleared, so the old ones are no longer needed.
  static Future<void> _deleteOldPlaylistFiles(final Directory dir) async
  {
    await for (final FileSystemEntity entity in dir.list())
    {
      final String name = p.basename(entity.path);
      if (entity is File && name.startsWith("playlist_") && name.endsWith(".m3u8"))
      {
        try
        {
          await entity.delete();
        }
        on FileSystemException
        {
          stdout.writeln("Could not delete old playlist file ${entity.path}");
        }
      }
    }
  }

  static void _collectLeafIds(final Map<String, dynamic> node, final List<String> leafIds) {
    if (node['type'] == 'leaf') {
      leafIds.add(node['id'] as String);
    }

    if (node.containsKey('children')) {
      final List<dynamic>children = node['children'] as List<dynamic>;
      for (final dynamic child in children) {
        if (child is Map<String, dynamic>) {
          _collectLeafIds(child, leafIds);
        }
      }
    }
  }

  static Future<bool> play() async
  {
    return _sendCommand(command: "pl_play");
  }

  static Future<bool> pause() async
  {
    return _sendCommand(command: "pl_pause");
  }

  static Future<bool> next() async
  {
    return _sendCommand(command: "pl_next");
  }

  static Future<bool> previous() async
  {
    return _sendCommand(command: "pl_previous");
  }

  static Future<bool> seek(final double position) async
  {
    final double clampedPosition = position.clamp(0.0, 1.0);
    final int secondPosition = (clampedPosition * audioBackendState.value.duration.toDouble()).toInt();
    final bool success = await _sendCommand(command: "seek&val=$secondPosition");
    if (success)
    {
      // Show the new position right away instead of jumping back until the next poll.
      audioPositionFactor.value = clampedPosition;
    }
    return success;
  }

  static Future<bool> selectTrack(final MutableTrack track) async
  {
    final String? playlistId = playlist.value.where((final PlaylistEntry entry) => entry.dbTrack.id == track.id).singleOrNull?.playlistId;
    if (playlistId != null)
    {
      return _sendCommand(command: "pl_play&id=$playlistId");
    }
    return false;
  }

  static Future<bool> removeTrackFromPlaylist(final MutableTrack track) async
  {
    final String? playlistId = playlist.value.where((final PlaylistEntry entry) => entry.dbTrack.id == track.id).singleOrNull?.playlistId;
    if (playlistId != null)
    {
      final bool success = await _sendCommand(command: "pl_delete&id=$playlistId");
      if (success)
      {
        // Keep the id mapping in sync with VLC's playlist.
        playlist.value = playlist.value.where((final PlaylistEntry entry) => entry.playlistId != playlistId).toList();
      }
      return success;
    }
    return false;
  }

  static Future<bool> clearPlaylist() async
  {
    return _sendCommand(command: "pl_empty");
  }

  // pl_random toggles VLC's random mode, so only send it when the current state differs.
  static Future<bool> shuffle(final bool enabled) async
  {
    final ProcessResult statusResult = await _vlcRequest(request: "status.json");
    if (statusResult.exitCode != 0)
    {
      return false;
    }

    final bool isRandom;
    try
    {
      final dynamic decoded = json.decode(statusResult.stdout.toString());
      if (decoded is Map<String, dynamic> && decoded["random"] is bool)
      {
        isRandom = decoded["random"] as bool;
      }
      else
      {
        return false;
      }
    }
    on FormatException
    {
      return false;
    }

    if (isRandom == enabled)
    {
      return true;
    }

    return _sendCommand(command: "pl_random");
  }

  static Future<void> killVlc() async
  {
    if (vlcProcess != null)
    {
      bool _ = vlcProcess!.kill();
    }
  }

}
