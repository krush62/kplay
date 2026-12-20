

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

// The answer to a request to VLC's HTTP interface. ok is false if VLC could not be reached,
// did not answer in time, or answered with an HTTP error (e.g. 401 for a wrong password).
class _VlcResponse
{
  final bool ok;
  final String body;

  const _VlcResponse({required this.ok, required this.body});
  const _VlcResponse.failed() : ok = false, body = "";
}

// Sent on AudioPlayerState.events when VLC stopped answering and was restarted, or could not be.
enum AudioBackendEvent
{
  restarted,
  restartFailed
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
  // While paused or stopped nothing moves, so VLC is asked less often. Commands still update the UI at once (see _pollSoon).
  static const Duration idleQueryInterval = Duration(seconds: 2);
  static const Duration connectTimeout = Duration(milliseconds: 300);
  static final ValueNotifier<String> password = ValueNotifier<String>(generatePassword(length: 12));
  static final ValueNotifier<List<PlaylistEntry>> playlist = ValueNotifier<List<PlaylistEntry>>(<PlaylistEntry>[]);
  static final String _vlcCommand = Platform.isWindows ? "C:\\Program Files\\VideoLAN\\VLC\\vlc.exe" : "vlc";
  static const Duration pollMaxTime = Duration(seconds: 2);
  static const Duration commandMaxTime = Duration(seconds: 30);
  // Port of VLC's HTTP interface. Only changed by tests.
  @visibleForTesting
  static int httpPort = 8080;
  // One client for all requests, so polling reuses its connection instead of starting a process twice a second.
  static final HttpClient _httpClient = HttpClient()..connectionTimeout = connectTimeout;
  static const int failedPollsUntilDisconnected = 3;
  static bool initialized = false;
  static bool startFailed = false;
  static Process? vlcProcess;
  static bool _pollInProgress = false;
  static bool _polling = false;
  // Set when a command finished during a poll: that poll's answer may be from before the command.
  static bool _pollAgain = false;
  static Timer? _pollTimer;
  static int _failedPolls = 0;

  // VLC is restarted when it stays unreachable for restartDelay after having answered before.
  static const Duration restartDelay = Duration(seconds: 5);
  static const Duration startupTimeout = Duration(seconds: 30);
  static const int startAttempts = 3;
  // More restarts than this within restartWindow means VLC keeps crashing, so give up.
  static const int maxRestartsPerWindow = 3;
  static const Duration restartWindow = Duration(minutes: 10);
  static final StreamController<AudioBackendEvent> _events = StreamController<AudioBackendEvent>.broadcast();
  static Stream<AudioBackendEvent> get events => _events.stream;
  // The state before VLC stopped, to continue the same track after a restart. null if there is nothing to continue.
  static AudioBackendState? stateToRestore;
  static AudioBackendState _lastConnectedState = AudioBackendState.empty();
  static final List<DateTime> _restartTimes = <DateTime>[];
  static bool _initStarted = false;
  static bool _connectedSinceStart = false;
  static bool _restartInProgress = false;
  static bool _stopping = false;
  static DateTime? _disconnectedSince;

  AudioPlayerState._();

  static void init()
  {
    // Start VLC only once, even if the widget calling this is rebuilt.
    if (_initStarted)
    {
      return;
    }
    _initStarted = true;
    _startVLC().then((final bool result) {
      startFailed = !result;
      initialized = true;
      if (result)
      {
        startPolling();
      }
    },);
  }

  // How long to wait before asking VLC for its state again. Playing needs a moving position, and while
  // disconnected a crash must be noticed quickly; paused or stopped, nothing changes on its own.
  static Duration pollInterval(final PlaybackState state)
  {
    return (state == PlaybackState.playing || state == PlaybackState.disconnected) ? queryInterval : idleQueryInterval;
  }

  // Started by init(); tests start it against a fake VLC.
  @visibleForTesting
  static void startPolling()
  {
    _polling = true;
    _schedulePoll(Duration.zero);
  }

  @visibleForTesting
  static void stopPolling()
  {
    _polling = false;
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  static void _schedulePoll(final Duration delay)
  {
    _pollTimer?.cancel();
    _pollTimer = Timer(delay, _poll);
  }

  // Each poll schedules the next one only after it finished, so slow answers cannot pile up requests.
  static Future<void> _poll() async
  {
    if (_pollInProgress || !_polling)
    {
      return;
    }
    _pollInProgress = true;
    _pollAgain = false;
    try
    {
      await _getVlcState();
    }
    finally
    {
      _pollInProgress = false;
    }
    if (_polling)
    {
      _schedulePoll(_pollAgain ? Duration.zero : pollInterval(playbackState.value));
    }
  }

  // After a command, show its effect (e.g. playing after pause) without waiting for the idle interval.
  static void _pollSoon()
  {
    if (!_polling)
    {
      return;
    }
    if (_pollInProgress)
    {
      _pollAgain = true;
    }
    else
    {
      _schedulePoll(Duration.zero);
    }
  }

  // Sends a request to VLC's HTTP interface. [request] is the part after /requests/, already URL-encoded.
  static Future<_VlcResponse> _vlcRequest({required final String request, final Duration maxTime = commandMaxTime}) async
  {
    final DateTime deadline = DateTime.now().add(maxTime);
    HttpClientRequest? httpRequest;
    try
    {
      httpRequest = await _httpClient.getUrl(Uri.parse("http://localhost:$httpPort/requests/$request")).timeout(maxTime);
      httpRequest.headers.set(HttpHeaders.authorizationHeader, "Basic ${base64.encode(utf8.encode(":${password.value}"))}");
      final HttpClientResponse response = await httpRequest.close().timeout(deadline.difference(DateTime.now()));
      final String body = await response.transform(const Utf8Decoder(allowMalformed: true)).join().timeout(deadline.difference(DateTime.now()));
      return _VlcResponse(ok: response.statusCode >= 200 && response.statusCode < 300, body: body);
    }
    on TimeoutException
    {
      httpRequest?.abort();
      return const _VlcResponse.failed();
    }
    on IOException
    {
      // Connection refused or reset, e.g. while VLC is starting or after it crashed.
      return const _VlcResponse.failed();
    }
  }

  static Future<bool> _sendCommand({required final String command}) async
  {
    final _VlcResponse response = await _vlcRequest(request: "status.json?command=$command");
    _pollSoon();
    return response.ok;
  }

  static Future<void> _getVlcState() async
  {
    final _VlcResponse response = await _vlcRequest(request: "status.json", maxTime: pollMaxTime);
    if (response.ok)
    {
      if (_failedPolls >= failedPollsUntilDisconnected)
      {
        stdout.writeln("VLC is reachable again");
      }
      _failedPolls = 0;
      _connectedSinceStart = true;
      _disconnectedSince = null;
      audioBackendState.value = AudioBackendState.fromJson(response.body, playlist.value);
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
        stdout.writeln("Could not retrieve VLC state, marking as disconnected");
        _lastConnectedState = audioBackendState.value;
        _disconnectedSince = DateTime.now();
        audioBackendState.value = AudioBackendState.empty();
        playbackState.value = PlaybackState.disconnected;
        audioPositionFactor.value = 0.0;
        duration.value = 0;
      }

      // Only restart a VLC that was running: during the first start-up VLC simply isn't up yet.
      final DateTime? disconnectedSince = _disconnectedSince;
      if (_connectedSinceStart && !_restartInProgress && !_stopping && disconnectedSince != null && DateTime.now().difference(disconnectedSince) >= restartDelay)
      {
        unawaited(_restartVlc());
      }
    }
  }

  static Future<void> _restartVlc() async
  {
    _restartInProgress = true;
    try
    {
      final DateTime now = DateTime.now();
      _restartTimes.removeWhere((final DateTime time) => now.difference(time) > restartWindow);
      if (_restartTimes.length >= maxRestartsPerWindow)
      {
        _giveUpRestarting("VLC stopped ${_restartTimes.length + 1} times within ${restartWindow.inMinutes} minutes");
        return;
      }
      // Continue the previous track only after the first crash in a while: if that track is what
      // crashes VLC, continuing it again would crash VLC again.
      stateToRestore = (_restartTimes.isEmpty && _lastConnectedState.currentTrack != null) ? _lastConnectedState : null;
      _restartTimes.add(now);
      // VLC's playlist is gone with it, so the id mapping no longer applies.
      playlist.value = <PlaylistEntry>[];
      _connectedSinceStart = false;

      for (int attempt = 1; attempt <= startAttempts && !_stopping; attempt++)
      {
        stdout.writeln("VLC stopped answering, restarting it (attempt $attempt of $startAttempts)");
        _killVlcProcess();
        // Give the old process time to release the HTTP port.
        await Future<void>.delayed(const Duration(seconds: 1));
        if (await _startVLC() && await _waitUntilConnected(startupTimeout))
        {
          stdout.writeln("VLC restarted");
          _events.add(AudioBackendEvent.restarted);
          return;
        }
      }
      if (!_stopping)
      {
        _giveUpRestarting("VLC could not be restarted");
      }
    }
    finally
    {
      _restartInProgress = false;
    }
  }

  static void _giveUpRestarting(final String reason)
  {
    stdout.writeln("$reason, giving up");
    stateToRestore = null;
    _connectedSinceStart = false;
    startFailed = true;
    _events.add(AudioBackendEvent.restartFailed);
  }

  // The poll timer keeps running during a restart and sets _connectedSinceStart once VLC answers.
  static Future<bool> _waitUntilConnected(final Duration timeout) async
  {
    final DateTime deadline = DateTime.now().add(timeout);
    while (!_connectedSinceStart && !_stopping && DateTime.now().isBefore(deadline))
    {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return _connectedSinceStart;
  }

  static void _killVlcProcess()
  {
    final Process? process = vlcProcess;
    if (process != null)
    {
      // SIGKILL, because a VLC that stopped answering may also ignore SIGTERM.
      Process.killPid(process.pid, ProcessSignal.sigkill);
      vlcProcess = null;
    }
  }


  static Future<bool> _startVLC() async
  {
    try
    {
      // The password is shown on the System page; it isn't written to the log.
      vlcProcess = await Process.start(_vlcCommand, <String>["-I", "http", "--http-port=$httpPort", "--http-password=${password.value}"], mode: ProcessStartMode.detached);
      return true;
    }
    catch(_)
    {
      return false;
    }
  }

  // Returns false if VLC did not take the playlist or its ids could not be mapped to the tracks.
  // The mapping is then left empty, so no track can be selected by a stale id.
  static Future<bool> setPlaylist({required final List<MutableTrack> playlistFromDB}) async
  {
    playlist.value = <PlaylistEntry>[];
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
    if (!await _sendCommand(command: "in_enqueue&input=$m3uInput"))
    {
      stdout.writeln("VLC did not accept the playlist file");
      return false;
    }
    const int waitTimeSeconds = 3;
    stdout.writeln("Waiting for VLC for $waitTimeSeconds seconds");
    await Future<void>.delayed(const Duration(seconds: waitTimeSeconds));
    await next();
    await pause();

    for (int i = 0; i < 10; i++)
    {
      final _VlcResponse playlistResponse = await _vlcRequest(request: "playlist.json");
      Map<String, dynamic>? data;
      if (playlistResponse.ok)
      {
        try
        {
          final dynamic decoded = json.decode(playlistResponse.body);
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
          stdout.writeln("Setting playlist finished!");
          return true;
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
    stdout.writeln("Could not map VLC's playlist ids to the tracks");
    return false;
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

  // Toggles: pauses while playing, and plays while paused or stopped.
  static Future<bool> pause() async
  {
    return _sendCommand(command: "pl_pause");
  }

  // Pauses, and does nothing if already paused.
  static Future<bool> forcePause() async
  {
    return _sendCommand(command: "pl_forcepause");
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
    final _VlcResponse statusResponse = await _vlcRequest(request: "status.json");
    if (!statusResponse.ok)
    {
      return false;
    }

    final bool isRandom;
    try
    {
      final dynamic decoded = json.decode(statusResponse.body);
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

  // Plays [track] from the loaded playlist, starting at [position] seconds. With play false it ends up paused there.
  static Future<bool> startTrack(final MutableTrack track, {final int position = 0, final bool play = true}) async
  {
    if (!await selectTrack(track))
    {
      return false;
    }

    // pl_play opens the file in the background; a seek sent before VLC reports the track is lost.
    final DateTime deadline = DateTime.now().add(const Duration(seconds: 5));
    while (audioBackendState.value.currentTrack?.dbTrack.id != track.id && DateTime.now().isBefore(deadline))
    {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (position > 0)
    {
      await _sendCommand(command: "seek&val=$position");
    }
    if (!play)
    {
      await forcePause();
    }
    return true;
  }

  static Future<void> killVlc() async
  {
    // Exiting or shutting down: VLC must not be restarted.
    _stopping = true;
    stopPolling();
    if (vlcProcess != null)
    {
      bool _ = vlcProcess!.kill();
    }
  }

}
