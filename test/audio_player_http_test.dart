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

  Future<void> start() async
  {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((final HttpRequest request)
    {
      requests.add(request);
      request.response.statusCode = statusCode;
      request.response.write(jsonEncode(<String, Object>{"state": "paused", "random": random}));
      request.response.close();
    });
  }

  List<String?> get commands => requests.map((final HttpRequest r) => r.uri.queryParameters['command']).toList();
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
}
