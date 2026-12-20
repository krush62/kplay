import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/main.dart';
import 'package:kplay/playlist_page.dart';
import 'package:kplay/utils/database.dart';

MutableTrack _track(final int id, {final bool isFavorite = false})
{
  return MutableTrack.fromTableTrack(TableTrack(id: id, baseFolderId: 1, path: '/music/$id.mp3', title: 'Title $id', album: 'Album', artist: 'Artist', albumArtist: 'Album Artist', pubYear: 2000, duration: 20, isFavorite: isFavorite, fileModified: 0, fileSize: 0));
}

void main()
{
  final MutableTrack first = _track(1);
  final MutableTrack favorite = _track(2, isFavorite: true);

  Future<void> pumpPage(final WidgetTester tester, {required final PlaylistType type, required final MutableTrack? current, required final void Function({required MutableTrack track}) selectTrack}) async
  {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlaylistPage(
            allPlaylistTracks: ValueNotifier<List<MutableTrack>>(<MutableTrack>[first, favorite]),
            favoritePlaylistTracks: ValueNotifier<List<MutableTrack>>(<MutableTrack>[favorite]),
            playlistType: ValueNotifier<PlaylistType>(type),
            currentTrack: ValueNotifier<MutableTrack?>(current),
            selectTrack: selectTrack,
          ),
        ),
      ),
    );
  }

  bool isSelected(final WidgetTester tester, final String title)
  {
    return tester.widget<ListTile>(find.ancestor(of: find.text(title), matching: find.byType(ListTile))).selected;
  }

  testWidgets('tapping a favorite selects that favorite', (final WidgetTester tester) async
  {
    MutableTrack? selected;
    await pumpPage(tester, type: PlaylistType.favorite, current: null, selectTrack: ({required final MutableTrack track}) {selected = track;});
    await tester.tap(find.text('Title 2'));
    expect(selected, same(favorite));
  });

  for (final PlaylistType type in PlaylistType.values)
  {
    testWidgets('highlights the current track by id (${type.name} view)', (final WidgetTester tester) async
    {
      // A separate object with the same id, as after the track list was reloaded.
      await pumpPage(tester, type: type, current: _track(2, isFavorite: true), selectTrack: ({required final MutableTrack track}) {});
      expect(isSelected(tester, 'Title 2'), isTrue);
    });
  }
}
