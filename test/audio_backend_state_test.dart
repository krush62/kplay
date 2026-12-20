import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/utils/audio_player_state.dart';
import 'package:kplay/utils/database.dart';

MutableTrack _track(final int id)
{
  return MutableTrack.fromTableTrack(TableTrack(id: id, baseFolderId: 1, path: '/music/$id.mp3', title: 'Title $id', album: 'Album', artist: 'Artist', albumArtist: 'Album Artist', pubYear: 2000, duration: 20, isFavorite: false, fileModified: 0, fileSize: 0));
}

void main()
{
  final List<PlaylistEntry> playlist = <PlaylistEntry>[
    PlaylistEntry(dbTrack: _track(1), playlistId: '4'),
    PlaylistEntry(dbTrack: _track(2), playlistId: '5'),
  ];

  test('parses a VLC status and maps the current playlist id to its track', ()
  {
    const String json = '{"state":"playing","length":20,"time":5,"volume":256,"currentplid":5,"position":0.25,"random":true}';
    final AudioBackendState state = AudioBackendState.fromJson(json, playlist);
    expect(state.playbackState, PlaybackState.playing);
    expect(state.duration, 20);
    expect(state.position, 5);
    expect(state.volume, 256);
    expect(state.positionFactor, 0.25);
    expect(state.currentTrack?.dbTrack.id, 2);
  });

  test('accepts an integer position and no current item', ()
  {
    const String json = '{"state":"stopped","length":0,"time":0,"volume":0,"currentplid":-1,"position":0}';
    final AudioBackendState state = AudioBackendState.fromJson(json, playlist);
    expect(state.playbackState, PlaybackState.stopped);
    expect(state.positionFactor, 0.0);
    expect(state.currentTrack, isNull);
  });

  test('returns a disconnected state for invalid input', ()
  {
    for (final String input in <String>['', 'not json', '<html>401</html>', '[]', '{"state":"playing"}', '{"state":"unknown","length":0,"time":0,"volume":0,"currentplid":-1,"position":0}'])
    {
      expect(AudioBackendState.fromJson(input, playlist).playbackState, PlaybackState.disconnected, reason: input);
    }
  });
}
