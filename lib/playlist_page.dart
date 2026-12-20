import 'dart:math';

import 'package:flutter/material.dart';
import 'package:kplay/main.dart';
import 'package:kplay/utils/database.dart';
import 'package:kplay/utils/helpers.dart';

// The letters of the Browser's jump strip; "#" stands for albums that don't start with A-Z.
const String jumpLetters = "#ABCDEFGHIJKLMNOPQRSTUVWXYZ";

const Map<String, String> _accentFolding = <String, String>{
  "À": "A", "Á": "A", "Â": "A", "Ã": "A", "Ä": "A", "Å": "A", "Æ": "A", "Ç": "C", "È": "E", "É": "E", "Ê": "E", "Ë": "E",
  "Ì": "I", "Í": "I", "Î": "I", "Ï": "I", "Ñ": "N", "Ò": "O", "Ó": "O", "Ô": "O", "Õ": "O", "Ö": "O", "Ø": "O",
  "Ù": "U", "Ú": "U", "Û": "U", "Ü": "U", "Ý": "Y",
};

// The jump strip letter an album is filed under: its first letter without accents, or "#".
String jumpLetterFor(final String album)
{
  if (album.isEmpty)
  {
    return "#";
  }
  final String upper = String.fromCharCode(album.runes.first).toUpperCase().substring(0, 1);
  final String letter = _accentFolding[upper] ?? upper;
  return (letter.compareTo("A") >= 0 && letter.compareTo("Z") <= 0) ? letter : "#";
}

// One row of the Browser: an album header or a track. A header's track is the album's first track.
class BrowserRow
{
  final MutableTrack track;
  final bool isHeader;

  const BrowserRow.header(this.track) : isHeader = true;
  const BrowserRow.track(this.track) : isHeader = false;
}

// A track list split into album headers and tracks. Built once per list, not on every build.
// All rows have the same height, so the list never lays out rows that aren't shown, and any row's
// position is a multiplication: jumping to a letter or to the playing track is instant even for large libraries.
class BrowserRows
{
  static const double rowHeight = 48;

  final List<BrowserRow> rows;
  // The row of the first album header for each jump letter that has albums.
  final Map<String, int> letterRows;
  // The row of each track, by track id.
  final Map<int, int> trackRows;

  BrowserRows._(this.rows, this.letterRows, this.trackRows);

  factory BrowserRows.build(final List<MutableTrack> tracks)
  {
    final List<BrowserRow> rows = <BrowserRow>[];
    final Map<String, int> letterRows = <String, int>{};
    final Map<int, int> trackRows = <int, int>{};
    for (int i = 0; i < tracks.length; i++)
    {
      final MutableTrack track = tracks[i];
      if (i == 0 || track.album != tracks[i - 1].album)
      {
        letterRows.putIfAbsent(jumpLetterFor(track.album), () => rows.length);
        rows.add(BrowserRow.header(track));
      }
      trackRows[track.id] = rows.length;
      rows.add(BrowserRow.track(track));
    }
    return BrowserRows._(rows, letterRows, trackRows);
  }

  double offsetOfRow(final int row) => row * rowHeight;

  // The row to show for [letter]: its first album, or else the nearest letter after it (before it at the end).
  int? rowForLetter(final String letter)
  {
    final int start = jumpLetters.indexOf(letter);
    for (int i = start; i < jumpLetters.length; i++)
    {
      final int? row = letterRows[jumpLetters[i]];
      if (row != null)
      {
        return row;
      }
    }
    for (int i = start - 1; i >= 0; i--)
    {
      final int? row = letterRows[jumpLetters[i]];
      if (row != null)
      {
        return row;
      }
    }
    return null;
  }
}

class PlaylistPage extends StatefulWidget
{
  final ValueNotifier<List<MutableTrack>> allPlaylistTracks;
  final ValueNotifier<List<MutableTrack>> favoritePlaylistTracks;
  final ValueNotifier<List<MutableTrack>> albumPlaylistTracks;
  final ValueNotifier<PlaylistType> playlistType;
  final ValueNotifier<MutableTrack?> currentTrack;
  final void Function ({required MutableTrack track}) selectTrack;
  final void Function ({required String album}) playAlbum;
  // Each list's scroll position, owned by the caller so it survives while another page is shown.
  final Map<PlaylistType, double> scrollOffsets;

  const PlaylistPage({super.key, required this.allPlaylistTracks, required this.favoritePlaylistTracks, required this.albumPlaylistTracks, required this.playlistType, required this.currentTrack, required this.selectTrack, required this.playAlbum, required this.scrollOffsets});

  @override
  State<PlaylistPage> createState() => _PlaylistPageState();
}

class _PlaylistPageState extends State<PlaylistPage>
{
  ValueNotifier<List<MutableTrack>> _tracksOf(final PlaylistType type)
  {
    switch (type)
    {
      case PlaylistType.all:
        return widget.allPlaylistTracks;
      case PlaylistType.favorite:
        return widget.favoritePlaylistTracks;
      case PlaylistType.album:
        return widget.albumPlaylistTracks;
    }
  }

  @override
  Widget build(final BuildContext context)
  {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ValueListenableBuilder<List<MutableTrack>>(
          valueListenable: widget.albumPlaylistTracks,
          builder: (final BuildContext context, final List<MutableTrack> albumTracks, final Widget? child)
          {
            return ValueListenableBuilder<PlaylistType>(
              valueListenable: widget.playlistType,
              builder: (final BuildContext context, final PlaylistType type, final Widget? child)
              {
                return SegmentedButton<PlaylistType>(
                  onSelectionChanged: (final Set<PlaylistType> p0) {
                    widget.playlistType.value = p0.first;
                  },
                  style: ButtonStyle(
                    padding: WidgetStateProperty.all<EdgeInsetsGeometry>(const EdgeInsets.all(4)),
                  ),
                  expandedInsets: EdgeInsets.zero,
                  showSelectedIcon: false,
                  segments: <ButtonSegment<PlaylistType>>[
                    ButtonSegment<PlaylistType>(
                      icon: const Icon(Icons.reorder, size: 20,),
                      value: PlaylistType.all,
                      label: Text("All", style: Theme.of(context).textTheme.titleLarge),
                    ),
                    ButtonSegment<PlaylistType>(
                      icon: const Icon(Icons.favorite, size: 18),
                      value: PlaylistType.favorite,
                      label: Text("Favorite", style: Theme.of(context).textTheme.titleLarge),
                    ),
                    ButtonSegment<PlaylistType>(
                      icon: const Icon(Icons.album, size: 18),
                      value: PlaylistType.album,
                      label: Text("Album", style: Theme.of(context).textTheme.titleLarge),
                      // Available once an album was started from its header.
                      enabled: albumTracks.isNotEmpty,
                    ),
                  ],
                  selected: <PlaylistType>{type},
                );
              },
            );
          },
        ),
        Expanded(
          child: ValueListenableBuilder<PlaylistType>(
            valueListenable: widget.playlistType,
            builder: (final BuildContext context, final PlaylistType type, final Widget? child)
            {
              return _TrackList(
                key: ValueKey<PlaylistType>(type),
                type: type,
                tracks: _tracksOf(type),
                currentTrack: widget.currentTrack,
                selectTrack: widget.selectTrack,
                playAlbum: widget.playAlbum,
                scrollOffsets: widget.scrollOffsets,
              );
            },
          ),
        ),
      ],
    );
  }
}

// One list with its jump strip. A new one is created when the playlist type changes, starting where that list was left.
class _TrackList extends StatefulWidget
{
  final PlaylistType type;
  final ValueNotifier<List<MutableTrack>> tracks;
  final ValueNotifier<MutableTrack?> currentTrack;
  final void Function ({required MutableTrack track}) selectTrack;
  final void Function ({required String album}) playAlbum;
  final Map<PlaylistType, double> scrollOffsets;

  const _TrackList({super.key, required this.type, required this.tracks, required this.currentTrack, required this.selectTrack, required this.playAlbum, required this.scrollOffsets});

  @override
  State<_TrackList> createState() => _TrackListState();
}

class _TrackListState extends State<_TrackList>
{
  late final ScrollController _controller;
  List<MutableTrack>? _rowsSource;
  BrowserRows? _rows;

  @override
  void initState()
  {
    super.initState();
    // Back where this list was left; the first time, at the playing track.
    final double initialOffset = widget.scrollOffsets[widget.type] ?? _playingTrackOffset() ?? 0;
    _controller = ScrollController(initialScrollOffset: initialOffset);
    _controller.addListener(() {
      widget.scrollOffsets[widget.type] = _controller.offset;
    });
  }

  @override
  void dispose()
  {
    _controller.dispose();
    super.dispose();
  }

  BrowserRows _currentRows()
  {
    final List<MutableTrack> tracks = widget.tracks.value;
    final BrowserRows? rows = _rows;
    if (rows != null && identical(_rowsSource, tracks))
    {
      return rows;
    }
    final BrowserRows newRows = BrowserRows.build(tracks);
    _rowsSource = tracks;
    _rows = newRows;
    return newRows;
  }

  // A few rows above the playing track, so its album header is usually visible too. null if it isn't in this list.
  double? _playingTrackOffset()
  {
    final MutableTrack? current = widget.currentTrack.value;
    final int? row = (current == null) ? null : _currentRows().trackRows[current.id];
    if (row == null)
    {
      return null;
    }
    return max(0, _currentRows().offsetOfRow(row - 2));
  }

  void _jumpTo(final double offset)
  {
    if (_controller.hasClients)
    {
      _controller.jumpTo(min(offset, _controller.position.maxScrollExtent));
    }
  }

  void _jumpToLetter(final String letter)
  {
    final int? row = _currentRows().rowForLetter(letter);
    if (row != null)
    {
      _jumpTo(_currentRows().offsetOfRow(row));
    }
  }

  @override
  Widget build(final BuildContext context)
  {
    final ThemeData theme = Theme.of(context);
    final BrowserRowStyles styles = BrowserRowStyles.of(theme);
    return ValueListenableBuilder<List<MutableTrack>>(
      valueListenable: widget.tracks,
      builder: (final BuildContext context, final List<MutableTrack> tracks, final Widget? child)
      {
        final BrowserRows rows = _currentRows();
        if (rows.rows.isEmpty)
        {
          return Center(
            child: Text(
              (widget.type == PlaylistType.favorite) ? "No favorites yet" : "No tracks. Add a folder on the Settings page.",
              style: styles.subtitle,
            ),
          );
        }
        return ValueListenableBuilder<MutableTrack?>(
          valueListenable: widget.currentTrack,
          builder: (final BuildContext context, final MutableTrack? current, final Widget? child)
          {
            final bool playingTrackInList = current != null && rows.trackRows.containsKey(current.id);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: ListView.builder(
                    controller: _controller,
                    itemExtent: BrowserRows.rowHeight,
                    itemCount: rows.rows.length,
                    itemBuilder: (final BuildContext context, final int index)
                    {
                      final BrowserRow row = rows.rows[index];
                      if (row.isHeader)
                      {
                        return BrowserAlbumHeader(
                          track: row.track,
                          styles: styles,
                          onTap: () {widget.playAlbum(album: row.track.album);},
                        );
                      }
                      return BrowserTrackRow(
                        track: row.track,
                        selected: row.track.id == current?.id,
                        styles: styles,
                        onTap: () {widget.selectTrack(track: row.track);},
                      );
                    },
                  ),
                ),
                _JumpStrip(
                  availableLetters: rows.letterRows.keys.toSet(),
                  onLetter: _jumpToLetter,
                  onJumpToPlaying: playingTrackInList ? () {
                    final double? offset = _playingTrackOffset();
                    if (offset != null)
                    {
                      _jumpTo(offset);
                    }
                  } : null,
                ),
              ],
            );
          },
        );
      },
    );
  }
}

// Text styles and colors of the Browser rows, looked up once per build instead of once per row.
class BrowserRowStyles
{
  final TextStyle? title;
  final TextStyle? subtitle;
  final TextStyle? duration;
  final TextStyle? header;
  final Color headerBackground;
  final Color selectedBackground;
  final Color selectedForeground;

  const BrowserRowStyles({required this.title, required this.subtitle, required this.duration, required this.header, required this.headerBackground, required this.selectedBackground, required this.selectedForeground});

  factory BrowserRowStyles.of(final ThemeData theme)
  {
    return BrowserRowStyles(
      title: theme.textTheme.titleMedium,
      subtitle: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSecondaryContainer),
      duration: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSecondaryContainer),
      header: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onPrimaryContainer),
      headerBackground: theme.colorScheme.primaryContainer,
      selectedBackground: theme.colorScheme.secondaryContainer,
      selectedForeground: theme.colorScheme.primary,
    );
  }
}

// An album's title and year. Tapping it plays the whole album in order.
class BrowserAlbumHeader extends StatelessWidget
{
  final MutableTrack track;
  final BrowserRowStyles styles;
  final VoidCallback onTap;

  const BrowserAlbumHeader({super.key, required this.track, required this.styles, required this.onTap});

  @override
  Widget build(final BuildContext context)
  {
    return Material(
      color: styles.headerBackground,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text("${track.album} (${track.pubYear})", maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: styles.header),
              ),
              Icon(Icons.play_circle_outline, size: 28, color: styles.header?.color),
            ],
          ),
        ),
      ),
    );
  }
}

class BrowserTrackRow extends StatelessWidget
{
  final MutableTrack track;
  final bool selected;
  final BrowserRowStyles styles;
  final VoidCallback onTap;

  const BrowserTrackRow({super.key, required this.track, required this.selected, required this.styles, required this.onTap});

  @override
  Widget build(final BuildContext context)
  {
    final TextStyle? titleStyle = selected ? styles.title?.copyWith(color: styles.selectedForeground) : styles.title;
    return Material(
      color: selected ? styles.selectedBackground : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: <Widget>[
              Icon(selected ? Icons.play_arrow : Icons.music_note, size: 32, color: selected ? styles.selectedForeground : null),
              const SizedBox(width: 16,),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: titleStyle),
                    Text(track.albumArtist, maxLines: 1, overflow: TextOverflow.ellipsis, style: styles.subtitle),
                  ],
                ),
              ),
              const SizedBox(width: 8,),
              Text(formatDuration(seconds: track.duration), style: styles.duration),
            ],
          ),
        ),
      ),
    );
  }
}

// A strip of letters next to the list: tapping or sliding over a letter jumps to the first album with it.
// The button above it jumps to the playing track. There's no on-screen keyboard on the Pi, so this replaces a search.
class _JumpStrip extends StatelessWidget
{
  static const double width = 36;
  final Set<String> availableLetters;
  final void Function(String letter) onLetter;
  final VoidCallback? onJumpToPlaying;

  const _JumpStrip({required this.availableLetters, required this.onLetter, required this.onJumpToPlaying});

  @override
  Widget build(final BuildContext context)
  {
    final ThemeData theme = Theme.of(context);
    return SizedBox(
      width: width,
      child: Column(
        children: <Widget>[
          SizedBox(
            width: width,
            height: width,
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: "Show the playing track",
              onPressed: onJumpToPlaying,
              icon: const Icon(Icons.my_location, size: 24),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (final BuildContext context, final BoxConstraints constraints)
              {
                final double letterHeight = constraints.maxHeight / jumpLetters.length;
                void pick(final double y)
                {
                  final int index = (y / letterHeight).floor().clamp(0, jumpLetters.length - 1);
                  onLetter(jumpLetters[index]);
                }
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (final TapDownDetails details) {pick(details.localPosition.dy);},
                  onVerticalDragStart: (final DragStartDetails details) {pick(details.localPosition.dy);},
                  onVerticalDragUpdate: (final DragUpdateDetails details) {pick(details.localPosition.dy);},
                  child: Column(
                    children: <Widget>[
                      for (final String letter in jumpLetters.split(""))
                        SizedBox(
                          height: letterHeight,
                          child: Center(
                            child: FittedBox(
                              child: Text(
                                letter,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: availableLetters.contains(letter) ? theme.colorScheme.primary : theme.disabledColor,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
