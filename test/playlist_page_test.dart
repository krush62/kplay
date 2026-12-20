import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/main.dart';
import 'package:kplay/playlist_page.dart';
import 'package:kplay/utils/database.dart';

MutableTrack _track(final int id, {final String album = 'Album', final bool isFavorite = false})
{
  return MutableTrack.fromTableTrack(TableTrack(id: id, baseFolderId: 1, path: '/music/$id.mp3', title: 'Title $id', album: album, artist: 'Artist', albumArtist: 'Album Artist', pubYear: 2000, duration: 20, isFavorite: isFavorite, fileModified: 0, fileSize: 0));
}

// 25 albums (A to Z, without Q) of 5 tracks each: far longer than the screen.
List<MutableTrack> _library()
{
  final List<MutableTrack> tracks = <MutableTrack>[];
  int id = 1;
  for (final String letter in 'ABCDEFGHIJKLMNOPRSTUVWXYZ'.split(''))
  {
    for (int i = 0; i < 5; i++)
    {
      tracks.add(_track(id++, album: '$letter album', isFavorite: i == 0));
    }
  }
  return tracks;
}

class _Page
{
  final ValueNotifier<List<MutableTrack>> all;
  final ValueNotifier<List<MutableTrack>> favorites;
  final ValueNotifier<List<MutableTrack>> album = ValueNotifier<List<MutableTrack>>(<MutableTrack>[]);
  final ValueNotifier<PlaylistType> type;
  final ValueNotifier<MutableTrack?> current;
  final Map<PlaylistType, double> scrollOffsets = <PlaylistType, double>{};
  MutableTrack? selected;
  String? playedAlbum;

  _Page({required final List<MutableTrack> tracks, final PlaylistType type = PlaylistType.all, final MutableTrack? current}) :
    all = ValueNotifier<List<MutableTrack>>(tracks),
    favorites = ValueNotifier<List<MutableTrack>>(tracks.where((final MutableTrack t) => t.isFavorite).toList()),
    type = ValueNotifier<PlaylistType>(type),
    current = ValueNotifier<MutableTrack?>(current);

  Future<void> pump(final WidgetTester tester) async
  {
    // Remove a previous page first, so this one starts fresh like after switching pages in the app.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlaylistPage(
            allPlaylistTracks: all,
            favoritePlaylistTracks: favorites,
            albumPlaylistTracks: album,
            playlistType: type,
            currentTrack: current,
            selectTrack: ({required final MutableTrack track}) {selected = track;},
            playAlbum: ({required final String album}) {playedAlbum = album;},
            scrollOffsets: scrollOffsets,
          ),
        ),
      ),
    );
  }
}

void main()
{
  bool isSelected(final WidgetTester tester, final String title)
  {
    return tester.widget<BrowserTrackRow>(find.ancestor(of: find.text(title), matching: find.byType(BrowserTrackRow))).selected;
  }

  double scrollOffset(final WidgetTester tester)
  {
    return tester.state<ScrollableState>(find.byType(Scrollable).last).position.pixels;
  }

  testWidgets('tapping a favorite selects that favorite', (final WidgetTester tester) async
  {
    final MutableTrack first = _track(1);
    final MutableTrack favorite = _track(2, isFavorite: true);
    final _Page page = _Page(tracks: <MutableTrack>[first, favorite], type: PlaylistType.favorite);
    await page.pump(tester);
    await tester.tap(find.text('Title 2'));
    expect(page.selected, same(favorite));
  });

  for (final PlaylistType type in PlaylistType.values)
  {
    testWidgets('highlights the current track by id (${type.name} view)', (final WidgetTester tester) async
    {
      final List<MutableTrack> tracks = <MutableTrack>[_track(1), _track(2, isFavorite: true)];
      // A separate object with the same id, as after the track list was reloaded.
      final _Page page = _Page(tracks: tracks, type: type, current: _track(2, isFavorite: true));
      page.album.value = tracks;
      await page.pump(tester);
      expect(isSelected(tester, 'Title 2'), isTrue);
      if (type != PlaylistType.favorite)
      {
        expect(isSelected(tester, 'Title 1'), isFalse);
      }
    });
  }

  testWidgets('the favorites list has album headers like the full list', (final WidgetTester tester) async
  {
    final _Page page = _Page(tracks: <MutableTrack>[_track(1, album: 'One', isFavorite: true), _track(2, album: 'Two', isFavorite: true)], type: PlaylistType.favorite);
    await page.pump(tester);
    expect(find.byType(BrowserAlbumHeader), findsNWidgets(2));
    expect(find.text('One (2000)'), findsOneWidget);
    expect(find.text('Two (2000)'), findsOneWidget);
  });

  testWidgets('tapping an album header plays that album', (final WidgetTester tester) async
  {
    final _Page page = _Page(tracks: <MutableTrack>[_track(1, album: 'One'), _track(2, album: 'Two')]);
    await page.pump(tester);
    await tester.tap(find.text('Two (2000)'));
    expect(page.playedAlbum, 'Two');
    expect(page.selected, isNull);
  });

  testWidgets('the album segment is only available while an album is loaded', (final WidgetTester tester) async
  {
    final _Page page = _Page(tracks: <MutableTrack>[_track(1)]);
    await page.pump(tester);
    bool albumEnabled() => tester.widget<SegmentedButton<PlaylistType>>(find.byType(SegmentedButton<PlaylistType>)).segments.last.enabled;
    expect(albumEnabled(), isFalse);
    page.album.value = <MutableTrack>[_track(1)];
    await tester.pump();
    expect(albumEnabled(), isTrue);
  });

  testWidgets('the letter strip jumps to the first album with that letter', (final WidgetTester tester) async
  {
    final _Page page = _Page(tracks: _library());
    await page.pump(tester);
    expect(find.text('M album (2000)'), findsNothing);
    await tester.tap(find.text('M'));
    await tester.pump();
    expect(find.text('M album (2000)'), findsOneWidget);
    // Q has no album: the next letter's album is shown.
    await tester.tap(find.text('Q'));
    await tester.pump();
    expect(find.text('R album (2000)'), findsOneWidget);
  });

  testWidgets('opens at the playing track and later where it was left', (final WidgetTester tester) async
  {
    final List<MutableTrack> tracks = _library();
    final MutableTrack playing = tracks[100];
    final _Page page = _Page(tracks: tracks, current: playing);
    await page.pump(tester);
    expect(find.text(playing.title), findsOneWidget);
    expect(isSelected(tester, playing.title), isTrue);

    await tester.tap(find.text('C'));
    await tester.pump();
    final double browsedOffset = scrollOffset(tester);
    expect(find.text('C album (2000)'), findsOneWidget);

    // Like switching to another page and back: the list opens where it was left, not at the playing track.
    await page.pump(tester);
    expect(scrollOffset(tester), browsedOffset);
    expect(find.text(playing.title), findsNothing);

    await tester.tap(find.byTooltip('Show the playing track'));
    await tester.pump();
    expect(find.text(playing.title), findsOneWidget);
  });

  group('BrowserRows', ()
  {
    test('puts a header before each album and finds rows by letter and track', ()
    {
      final BrowserRows rows = BrowserRows.build(<MutableTrack>[_track(1, album: 'Abba'), _track(2, album: 'Abba'), _track(3, album: 'Ärzte'), _track(4, album: '10cc')]);
      expect(rows.rows.map((final BrowserRow row) => row.isHeader), <bool>[true, false, false, true, false, true, false]);
      expect(rows.trackRows, <int, int>{1: 1, 2: 2, 3: 4, 4: 6});
      // Ärzte is filed under A, after Abba.
      expect(rows.letterRows, <String, int>{'A': 0, '#': 5});
      expect(rows.rowForLetter('B'), 0);
      expect(rows.offsetOfRow(3), 3 * BrowserRows.rowHeight);
    });

    test('a letter without albums falls back to the next one, at the end to the previous one', ()
    {
      final BrowserRows rows = BrowserRows.build(<MutableTrack>[_track(1, album: 'Beta'), _track(2, album: 'Delta')]);
      expect(rows.rowForLetter('A'), 0);
      expect(rows.rowForLetter('C'), 2);
      expect(rows.rowForLetter('Z'), 2);
    });

    test('jump letters ignore case and accents', ()
    {
      expect(jumpLetterFor('abba'), 'A');
      expect(jumpLetterFor('Éclair'), 'E');
      expect(jumpLetterFor('Über'), 'U');
      expect(jumpLetterFor('2 Unlimited'), '#');
      expect(jumpLetterFor(''), '#');
    });
  });
}
