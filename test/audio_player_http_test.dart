import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/utils/audio_player_state.dart';

// A stand-in for VLC's HTTP interface that records every request.
class _FakeVlc
{
  late HttpServer server;
  final List<HttpRequest> requests = <HttpRequest>[];
  int statusCode = HttpStatus.ok;
  bool random = false;
  String state = "paused";

  Future<void> start() async
  {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((final HttpRequest request)
    {
      requests.add(request);
      request.response.statusCode = statusCode;
      // A complete status, so the app reads a real playback state from it.
      request.response.write(jsonEncode(<String, Object>{"state": state, "random": random, "length": 200, "time": 10, "volume": 256, "currentplid": -1, "position": 0.05}));
      request.response.close();
    });
  }

  List<String?> get commands => requests.map((final HttpRequest r) => r.uri.queryParameters['command']).toList();

  // Status requests without a command: the app's polls.
  int get polls => commands.where((final String? command) => command == null).length;
}

void main()
{
  final _FakeVlc vlc = _FakeVlc();

  setUpAll(() async
  {
    await vlc.start();
    AudioPlayerState.httpPort = vlc.server.port;
    AudioPlayerState.password.value = 'secret';
  });

  tearDownAll(() async
  {
    await vlc.server.close(force: true);
  });

  setUp(()
  {
    vlc.requests.clear();
    vlc.statusCode = HttpStatus.ok;
    vlc.random = false;
    vlc.state = "paused";
  });

  test('sends commands with the password as basic auth', () async
  {
    expect(await AudioPlayerState.play(), isTrue);
    final HttpRequest request = vlc.requests.single;
    expect(request.uri.path, '/requests/status.json');
    expect(vlc.commands, <String>['pl_play']);
    expect(request.headers.value(HttpHeaders.authorizationHeader), 'Basic ${base64.encode(utf8.encode(':secret'))}');
  });

  test('treats an HTTP error as a failed command', () async
  {
    vlc.statusCode = HttpStatus.unauthorized;
    expect(await AudioPlayerState.pause(), isFalse);
    expect(vlc.commands, <String>['pl_pause']);
  });

  test('fails when VLC is not reachable', () async
  {
    final ServerSocket socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final int closedPort = socket.port;
    await socket.close();
    AudioPlayerState.httpPort = closedPort;
    try
    {
      expect(await AudioPlayerState.next(), isFalse);
    }
    finally
    {
      AudioPlayerState.httpPort = vlc.server.port;
    }
  });

  test('shuffle reads the status and only toggles when needed', () async
  {
    expect(await AudioPlayerState.shuffle(true), isTrue);
    expect(vlc.commands, <String?>[null, 'pl_random']);

    vlc.requests.clear();
    vlc.random = true;
    expect(await AudioPlayerState.shuffle(true), isTrue);
    expect(vlc.commands, <String?>[null]);
  });

  test('polls fast while playing or disconnected and slowly while paused or stopped', ()
  {
    expect(AudioPlayerState.pollInterval(PlaybackState.playing), AudioPlayerState.queryInterval);
    expect(AudioPlayerState.pollInterval(PlaybackState.disconnected), AudioPlayerState.queryInterval);
    expect(AudioPlayerState.pollInterval(PlaybackState.paused), AudioPlayerState.idleQueryInterval);
    expect(AudioPlayerState.pollInterval(PlaybackState.stopped), AudioPlayerState.idleQueryInterval);
    expect(AudioPlayerState.idleQueryInterval, greaterThan(AudioPlayerState.queryInterval));
  });

  test('while paused, polls rarely, but right after a command', () async
  {
    AudioPlayerState.startPolling();
    addTearDown(AudioPlayerState.stopPolling);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(AudioPlayerState.playbackState.value, PlaybackState.paused);
    expect(vlc.polls, 1);

    // Well within the idle interval: no second poll yet.
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    expect(vlc.polls, 1);

    // The command's effect shows at once instead of after the idle interval.
    vlc.state = "playing";
    expect(await AudioPlayerState.play(), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(vlc.polls, 2);
    expect(AudioPlayerState.playbackState.value, PlaybackState.playing);

    // Playing: polls every half second again.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(vlc.polls, greaterThanOrEqualTo(3));
  });
}
