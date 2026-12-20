import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:kplay/kplay_theme.dart';
import 'package:kplay/player_page.dart';
import 'package:kplay/playlist_page.dart';
import 'package:kplay/settings_page.dart';
import 'package:kplay/system_page.dart';
import 'package:kplay/utils/audio_player_state.dart';
import 'package:kplay/utils/database.dart';
import 'package:kplay/utils/file_helper.dart';

late AppDatabase appdb;

void main() async
{
  appdb = AppDatabase();
  runApp(const MyApp());
}

typedef LibraryTracks = ({List<MutableTrack> all, List<MutableTrack> favorites});

// Reads all tracks and the favorites. Returns null if the database can't be opened or read,
// e.g. when the file is damaged or upgrading it to the current schema fails.
Future<LibraryTracks?> loadLibrary(final AppDatabase db) async
{
  try
  {
    if (!await db.databaseCheck())
    {
      return null;
    }
    final List<TableTrack> tracks = await db.getAllTracks();
    return (
      all: tracks.map((final TableTrack track) => MutableTrack.fromTableTrack(track)).toList(),
      favorites: tracks.where((final TableTrack track) => track.isFavorite).map((final TableTrack track) => MutableTrack.fromTableTrack(track)).toList(),
    );
  }
  catch (e)
  {
    stdout.writeln("Could not read the library: $e");
    return null;
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(final BuildContext context)
  {
    final TextTheme textTheme = createTextTheme(context, "Homenaje", "Homenaje");
    final MaterialTheme theme = MaterialTheme(textTheme);
    return MaterialApp(
      title: 'KPlay',
      theme: theme.dark(),
      home: const KPlay(),
    );
  }
}

enum NavigationState
{
  player,
  browser,
  settings,
  system
}


class KPlay extends StatefulWidget
{
  const KPlay({super.key});

  @override
  State<KPlay> createState() => _KPlayState();
}

enum PlaylistType
{
  all,
  favorite
}

class _KPlayState extends State<KPlay>
{
  final ValueNotifier<NavigationState> _selectedNavigation = ValueNotifier<NavigationState>(NavigationState.player);
  final List<Widget> _navigationDestinations = <Widget>[];
  final Map<int, NavigationState> _navigationStateMap =
  <int, NavigationState>{
    0: NavigationState.player,
    1: NavigationState.browser,
    2: NavigationState.settings,
    3: NavigationState.system,
  };

  final Map<NavigationState, int> _navigationStateMapReverse =
  <NavigationState, int>{
    NavigationState.player: 0,
    NavigationState.browser: 1,
    NavigationState.settings: 2,
    NavigationState.system: 3,
  };

  final Map<NavigationState, IconData> _navigationIconMap =
  <NavigationState, IconData>{
    NavigationState.player: Icons.music_note,
    NavigationState.browser: Icons.queue_music_sharp,
    NavigationState.settings: Icons.settings_sharp,
    NavigationState.system: Icons.power_settings_new,
  };

  final Map<NavigationState, String> _navigationTitleMap =
  <NavigationState, String>{
    NavigationState.player: "Player",
    NavigationState.browser: "Browser",
    NavigationState.settings: "Settings",
    NavigationState.system: "System",
  };

  final ValueNotifier<List<MutableTrack>> allPlaylistTracks = ValueNotifier<List<MutableTrack>>(<MutableTrack>[]);
  final ValueNotifier<List<MutableTrack>> favoritePlaylistTracks = ValueNotifier<List<MutableTrack>>(<MutableTrack>[]);
  final ValueNotifier<Uint8List?> imageData = ValueNotifier<Uint8List?>(null);
  final ValueNotifier<PlaylistType> playlistType = ValueNotifier<PlaylistType>(PlaylistType.all);
  final ValueNotifier<MutableTrack?> currentTrack = ValueNotifier<MutableTrack?>(null);
  final ValueNotifier<List<TableBaseFolder>> _baseFolderNotifier = ValueNotifier<List<TableBaseFolder>>(<TableBaseFolder>[]);

  late OverlayEntry _playlistLoadOverlay;
  late StreamSubscription<AudioBackendEvent> _audioBackendEvents;
  static const Duration _waitTimeForAudioPlayer = Duration(minutes: 3);

  @override
  void initState()
  {
    super.initState();
    AudioPlayerState.init();
    _playlistLoadOverlay = OverlayEntry(
      builder: (final BuildContext context) {
        return Stack(
          children:<Widget>[
            ModalBarrier(
              dismissible: false,
              color: Colors.black.withAlpha(100),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Material(
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Row(
                        children: <Widget>[
                          CircularProgressIndicator(),
                          SizedBox(width: 20,),
                          Text("Initializing..."),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );

    for (final NavigationState state in _navigationStateMap.values)
    {
      final NavigationDestination destination = NavigationDestination(
        icon: Icon(_navigationIconMap[state]),
        label: _navigationTitleMap[state] ?? "",
        tooltip: _navigationTitleMap[state] ?? "",
      );
      _navigationDestinations.add(destination);
    }
    _setupListeners();
    _loadLibrary();
  }

  void _setupListeners()
  {
    allPlaylistTracks.addListener(()
    {
      if (playlistType.value == PlaylistType.all)
      {
        //Overlay.of(context).insert(_playlistLoadOverlay);
        _loadPlaylist(tracks: allPlaylistTracks.value);
      }
    });

    favoritePlaylistTracks.addListener(()
    {
      if (playlistType.value == PlaylistType.favorite)
      {
        //Overlay.of(context).insert(_playlistLoadOverlay);
        _loadPlaylist(tracks: favoritePlaylistTracks.value);
      }
    });

    playlistType.addListener(() {
      if (playlistType.value == PlaylistType.all)
      {
        //Overlay.of(context).insert(_playlistLoadOverlay);
        _loadPlaylist(tracks: allPlaylistTracks.value);
      }
      else if (playlistType.value == PlaylistType.favorite)
      {
        //Overlay.of(context).insert(_playlistLoadOverlay);
        _loadPlaylist(tracks: favoritePlaylistTracks.value);
      }
    },);

    _audioBackendEvents = AudioPlayerState.events.listen(_onAudioBackendEvent);

    AudioPlayerState.audioBackendState.addListener(() {
      final MutableTrack? playingTrack = AudioPlayerState.audioBackendState.value.currentTrack?.dbTrack;
      if (playingTrack != null && currentTrack.value != playingTrack)
      {
        // Also a new object for the same track (e.g. after the track list was reloaded); its cover is already shown.
        final bool trackChanged = currentTrack.value?.id != playingTrack.id;
        currentTrack.value = playingTrack;
        if (trackChanged)
        {
          _loadCover(playingTrack);
        }
      }
    },);
  }

  Future<void> _loadCover(final MutableTrack track) async
  {
    final Uint8List? data = await getImageForTrack(path: track.path);
    // When skipping quickly, an older track's cover can arrive after the current one's: only show the current track's cover.
    if (currentTrack.value?.id == track.id)
    {
      imageData.value = data;
    }
  }

  @override
  void dispose()
  {
    _audioBackendEvents.cancel();
    super.dispose();
  }

  void _onAudioBackendEvent(final AudioBackendEvent event)
  {
    switch (event)
    {
      case AudioBackendEvent.restarted:
        showSnackbarMessage(message: "The audio player (VLC) stopped and was restarted", seconds: 3);
        _reloadAfterRestart();
      case AudioBackendEvent.restartFailed:
        showSnackbarMessage(message: "The audio player (VLC) stopped and could not be restarted!", seconds: 5);
    }
  }

  // A restarted VLC has an empty playlist: load it again and continue where playback stopped.
  Future<void> _reloadAfterRestart() async
  {
    final AudioBackendState? stateToRestore = AudioPlayerState.stateToRestore;
    final List<MutableTrack> tracks = (playlistType.value == PlaylistType.all) ? allPlaylistTracks.value : favoritePlaylistTracks.value;
    await _loadPlaylist(tracks: tracks);
    if (stateToRestore != null)
    {
      await AudioPlayerState.restoreState(stateToRestore);
    }
  }

  // Only a failure is reported: without a message, an unreadable database would look like an empty library.
  Future<void> _loadLibrary() async
  {
    final LibraryTracks? library = await loadLibrary(appdb);
    if (!mounted)
    {
      return;
    }
    if (library == null)
    {
      showSnackbarMessage(message: "Error: Could not open the library database!", seconds: 10);
      return;
    }
    allPlaylistTracks.value = library.all;
    favoritePlaylistTracks.value = library.favorites;
  }

  // Always closes the loading overlay, also when loading the playlist into VLC fails.
  Future<void> _loadPlaylist({required final List<MutableTrack> tracks}) async
  {
    try
    {
      await _populatePlayerPlaylist(tracks: tracks);
    }
    catch (e)
    {
      showSnackbarMessage(message: "Could not load the playlist into the audio player!", seconds: 3);
    }
    finally
    {
      _playlistCreationFinished();
    }
  }

  void _playlistCreationFinished()
  {
    if (_playlistLoadOverlay.mounted)
    {
      _playlistLoadOverlay.remove();
    }
  }

  Future<void> toggleFavorite() async
  {
    if (currentTrack.value != null)
    {
      final TableTrack? updatedTrack = await appdb.toggleFavorite(currentTrack.value!.id, currentTrack.value!.isFavorite);
      if (updatedTrack != null)
      {
        currentTrack.value = MutableTrack.fromTableTrack(updatedTrack);

        if (AudioPlayerState.audioBackendState.value.currentTrack != null)
        {
          AudioPlayerState.audioBackendState.value.currentTrack!.dbTrack.isFavorite = updatedTrack.isFavorite;
        }

        final List<TableTrack> favoriteTracks = await appdb.getFavoriteTracks();
        final List<MutableTrack> favoriteTracksMutable = <MutableTrack>[];
        for (final TableTrack track in favoriteTracks)
        {
          favoriteTracksMutable.add(MutableTrack.fromTableTrack(track));
        }
        favoritePlaylistTracks.value = favoriteTracksMutable;
      }
    }
  }

  Future<void> _populatePlayerPlaylist({required final List<MutableTrack> tracks}) async
  {
    //CHECK IF THE PLAYLIST IS ALREADY IN THE PLAYER
    bool isSame = true;
    if (AudioPlayerState.playlist.value.length == tracks.length)
    {
      for (int i = 0; i < tracks.length; i++)
      {
        if (AudioPlayerState.playlist.value[i].dbTrack.id != tracks[i].id)
        {
          isSame = false;
          break;
        }
      }
    }
    else
    {
      isSame = false;
    }

    if (!isSame)
    {
      if (!_playlistLoadOverlay.mounted)
      {
        Overlay.of(context).insert(_playlistLoadOverlay);
      }
      final DateTime targetTime = DateTime.now().add(_waitTimeForAudioPlayer);
      // Wait for a slow VLC start-up, but not when VLC could not be started at all.
      while (DateTime.now().isBefore(targetTime) && !AudioPlayerState.startFailed && (!AudioPlayerState.initialized || AudioPlayerState.playbackState.value == PlaybackState.disconnected))
      {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }

      if (AudioPlayerState.initialized && AudioPlayerState.playbackState.value != PlaybackState.disconnected)
      {
        if (await AudioPlayerState.setPlaylist(playlistFromDB: tracks))
        {
          await AudioPlayerState.shuffle(true);
          await AudioPlayerState.next();
          await AudioPlayerState.pause();
        }
        else
        {
          showSnackbarMessage(message: "Could not load the playlist into the audio player!", seconds: 3);
        }
      }
      else if (AudioPlayerState.startFailed)
      {
        showSnackbarMessage(message: "Audio player backend (VLC) could not be started!", seconds: 5);
      }
      else
      {
        showSnackbarMessage(message: "Audio player backend not initialized! Timeout reached!");
      }

    }
  }


  void selectTrack({required final MutableTrack track})
  {
    AudioPlayerState.selectTrack(track);
  }


  void showSnackbarMessage({required final String message, final int seconds = 1})
  {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message), duration: Duration(seconds: seconds),));
  }

  @override
  Widget build(final BuildContext context)
  {
    return Scaffold(
      bottomNavigationBar: ValueListenableBuilder<NavigationState>(
        valueListenable: _selectedNavigation,
        builder: (final BuildContext context, final NavigationState selectedNav, final Widget? child) {
          return NavigationBar(
            onDestinationSelected: (final int index) {
              _selectedNavigation.value = _navigationStateMap[index] ?? NavigationState.player;
            },
            selectedIndex: _navigationStateMapReverse[selectedNav] ?? 0,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
            height: 40,
            destinations: _navigationDestinations,
          );
        },
      ),
      body: Center(
        child: ValueListenableBuilder<NavigationState>(
          valueListenable: _selectedNavigation,
          builder: (final BuildContext context, final NavigationState selectedNav, final Widget? child)
          {
            switch(selectedNav)
            {
              case NavigationState.player:
                return PlayerPage(imageData: imageData, currentTrack: currentTrack, toggleFavorite: toggleFavorite, playlistType: playlistType, allPlaylistTracks: allPlaylistTracks, favoritePlaylistTracks: favoritePlaylistTracks,);
              case NavigationState.browser:
                return PlaylistPage(allPlaylistTracks: allPlaylistTracks, favoritePlaylistTracks: favoritePlaylistTracks, playlistType: playlistType, currentTrack: currentTrack, selectTrack: selectTrack,);
              case NavigationState.settings:
                return SettingsPage(errorCallback: showSnackbarMessage, allPlaylistTracks: allPlaylistTracks, favoritePlaylistTracks: favoritePlaylistTracks, baseFolderNotifier: _baseFolderNotifier,);
              case NavigationState.system:
                return SystemPage(allPlaylistTracks: allPlaylistTracks);
            }
          },
        ),
      ),
    );
  }
}
