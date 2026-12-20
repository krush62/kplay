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
import 'package:kplay/utils/library_scan.dart';
import 'package:kplay/utils/progress_overlay.dart';
import 'package:kplay/utils/resume_state.dart';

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
  favorite,
  // One album in Browser order, without shuffle. Started by tapping an album header in the Browser.
  album
}

// Where VLC should continue after a playlist is loaded: a track, a position in seconds, and whether it plays or waits paused.
typedef StartPoint = ({int trackId, int position, bool play});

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
  // The tracks of the album played in album mode. They follow the library, e.g. after a scan.
  final ValueNotifier<List<MutableTrack>> albumPlaylistTracks = ValueNotifier<List<MutableTrack>>(<MutableTrack>[]);
  String? _albumName;
  final ValueNotifier<Uint8List?> imageData = ValueNotifier<Uint8List?>(null);
  final ValueNotifier<PlaylistType> playlistType = ValueNotifier<PlaylistType>(PlaylistType.all);
  final ValueNotifier<MutableTrack?> currentTrack = ValueNotifier<MutableTrack?>(null);
  final ValueNotifier<List<TableBaseFolder>> _baseFolderNotifier = ValueNotifier<List<TableBaseFolder>>(<TableBaseFolder>[]);
  // The Browser's scroll position for each list, kept while another page is shown.
  final Map<PlaylistType, double> _browserScrollOffsets = <PlaylistType, double>{};

  late OverlayEntry _playlistLoadOverlay;
  late StreamSubscription<AudioBackendEvent> _audioBackendEvents;
  static const Duration _waitTimeForAudioPlayer = Duration(minutes: 3);

  // Only one playlist load runs at a time; a change during a load is loaded right after it.
  Future<void>? _playlistLoad;
  bool _playlistReloadRequested = false;
  // Set by the start-up resume, a VLC restart or playing an album; the next playlist load starts there.
  StartPoint? _pendingStart;
  // Until the start-up has filled the lists, changing them loads nothing into VLC.
  bool _startUpDone = false;

  // The playback position is saved when the track or the play state changes, and every 30 seconds while playing.
  static const Duration _resumeSaveInterval = Duration(seconds: 30);
  Timer? _resumeTimer;
  ResumeState? _lastSavedResume;
  PlaybackState _lastPlaybackState = PlaybackState.disconnected;

  @override
  void initState()
  {
    super.initState();
    AudioPlayerState.init();
    _playlistLoadOverlay = createProgressOverlay(label: ValueNotifier<String?>("Initializing..."));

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
    _startUp();
  }

  void _setupListeners()
  {
    allPlaylistTracks.addListener(()
    {
      final String? album = _albumName;
      if (album != null)
      {
        albumPlaylistTracks.value = _albumTracks(album);
      }
      if (playlistType.value == PlaylistType.all)
      {
        _requestPlaylistLoad();
      }
    });

    favoritePlaylistTracks.addListener(()
    {
      if (playlistType.value == PlaylistType.favorite)
      {
        _requestPlaylistLoad();
      }
    });

    albumPlaylistTracks.addListener(()
    {
      if (playlistType.value == PlaylistType.album)
      {
        // All of the album's tracks were deleted: go back to the whole library.
        if (albumPlaylistTracks.value.isEmpty)
        {
          playlistType.value = PlaylistType.all;
        }
        else
        {
          _requestPlaylistLoad();
        }
      }
    });

    playlistType.addListener(_requestPlaylistLoad);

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

  // Loads the library, continues where playback was before the last exit, then looks for new and changed files.
  Future<void> _startUp() async
  {
    final LibraryTracks? library = await loadLibrary(appdb);
    if (!mounted)
    {
      return;
    }
    // Only a failure is reported: without a message, an unreadable database would look like an empty library.
    if (library == null)
    {
      showSnackbarMessage(message: "Error: Could not open the library database!", seconds: 10);
      return;
    }
    final ResumeState? resume = await loadResumeState(appdb);
    if (!mounted)
    {
      return;
    }
    allPlaylistTracks.value = library.all;
    favoritePlaylistTracks.value = library.favorites;
    if (resume != null)
    {
      _restorePlaylistType(resume);
      // Start paused at the saved position; a jukebox shouldn't start playing by itself.
      _pendingStart = (trackId: resume.trackId, position: resume.position, play: false);
    }
    _startUpDone = true;
    await _loadPlaylist();
    _startSavingResumeState();
    await _scanAtStartUp();
  }

  void _restorePlaylistType(final ResumeState resume)
  {
    final PlaylistType type = PlaylistType.values.where((final PlaylistType t) => t.name == resume.playlist).firstOrNull ?? PlaylistType.all;
    if (type == PlaylistType.album)
    {
      final String? album = resume.album;
      final List<MutableTrack> tracks = (album == null) ? <MutableTrack>[] : _albumTracks(album);
      if (tracks.isEmpty)
      {
        // The album is gone; the whole library plays instead.
        return;
      }
      _albumName = album;
      albumPlaylistTracks.value = tracks;
    }
    playlistType.value = type;
  }

  // New, changed and deleted files are picked up at every start. Unchanged files are skipped, so this is quick.
  Future<void> _scanAtStartUp() async
  {
    try
    {
      if ((await appdb.select(appdb.tableBaseFolders).get()).isEmpty)
      {
        return;
      }
      final ScanResult result = await scanLibrary(db: appdb);
      if (!mounted || !scanChangedLibrary(result))
      {
        return;
      }
      final LibraryTracks? library = await loadLibrary(appdb);
      if (!mounted || library == null)
      {
        return;
      }
      // Reloads VLC's playlist, which continues the playing track if it is still there.
      allPlaylistTracks.value = library.all;
      favoritePlaylistTracks.value = library.favorites;
      showSnackbarMessage(message: describeScanResult(result), seconds: 3);
    }
    on FileSystemException catch (e)
    {
      if (mounted)
      {
        showSnackbarMessage(message: "Error: Could not read folder ${e.path ?? ""}", seconds: 5);
      }
    }
    catch (e)
    {
      stdout.writeln("Library scan at start-up failed: $e");
      if (mounted)
      {
        showSnackbarMessage(message: "Error: Could not update the library", seconds: 5);
      }
    }
  }

  List<MutableTrack> _albumTracks(final String album)
  {
    return allPlaylistTracks.value.where((final MutableTrack track) => track.album == album).toList();
  }

  // Plays all of the album's tracks in Browser order, starting with the first.
  void playAlbum({required final String album})
  {
    final List<MutableTrack> tracks = _albumTracks(album);
    if (tracks.isEmpty)
    {
      return;
    }
    _albumName = album;
    _browserScrollOffsets.remove(PlaylistType.album);
    _pendingStart = (trackId: tracks.first.id, position: 0, play: true);
    // In album mode, the album list's listener loads it; otherwise switching the playlist type does.
    albumPlaylistTracks.value = tracks;
    playlistType.value = PlaylistType.album;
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
    _resumeTimer?.cancel();
    AudioPlayerState.audioBackendState.removeListener(_onPlaybackChangedForResume);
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
    final PlaylistEntry? entry = stateToRestore?.currentTrack;
    if (stateToRestore != null && entry != null)
    {
      _pendingStart = (trackId: entry.dbTrack.id, position: stateToRestore.position, play: stateToRestore.playbackState == PlaybackState.playing);
    }
    await _loadPlaylist();
  }

  void _requestPlaylistLoad()
  {
    if (_startUpDone)
    {
      unawaited(_loadPlaylist());
    }
  }

  // Returns when VLC has the current list, including changes made while a load was running.
  Future<void> _loadPlaylist()
  {
    final Future<void>? running = _playlistLoad;
    if (running != null)
    {
      _playlistReloadRequested = true;
      return running;
    }
    final Future<void> load = _runPlaylistLoads();
    _playlistLoad = load;
    return load;
  }

  // Always closes the loading overlay, also when loading the playlist into VLC fails.
  Future<void> _runPlaylistLoads() async
  {
    try
    {
      do
      {
        _playlistReloadRequested = false;
        try
        {
          await _populatePlayerPlaylist();
        }
        catch (e)
        {
          stdout.writeln("Loading the playlist failed: $e");
          showSnackbarMessage(message: "Could not load the playlist into the audio player!", seconds: 3);
        }
      }
      while (_playlistReloadRequested && mounted);
    }
    finally
    {
      _playlistLoad = null;
      if (_playlistLoadOverlay.mounted)
      {
        _playlistLoadOverlay.remove();
      }
    }
  }

  List<MutableTrack> _tracksFor(final PlaylistType type)
  {
    switch (type)
    {
      case PlaylistType.all:
        return allPlaylistTracks.value;
      case PlaylistType.favorite:
        return favoritePlaylistTracks.value;
      case PlaylistType.album:
        return albumPlaylistTracks.value;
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

        favoritePlaylistTracks.value = (await appdb.getFavoriteTracks()).map((final TableTrack track) => MutableTrack.fromTableTrack(track)).toList();
      }
    }
  }

  // After the Player page deleted a track: VLC's playlist no longer has it, so the lists can drop it without a reload.
  void _removeTrackFromLists(final int trackId)
  {
    allPlaylistTracks.value = allPlaylistTracks.value.where((final MutableTrack track) => track.id != trackId).toList();
    favoritePlaylistTracks.value = favoritePlaylistTracks.value.where((final MutableTrack track) => track.id != trackId).toList();
  }

  // True if VLC already has exactly these tracks, in this order.
  bool _isLoadedInPlayer(final List<MutableTrack> tracks)
  {
    final List<PlaylistEntry> loaded = AudioPlayerState.playlist.value;
    if (loaded.length != tracks.length)
    {
      return false;
    }
    for (int i = 0; i < tracks.length; i++)
    {
      if (loaded[i].dbTrack.id != tracks[i].id)
      {
        return false;
      }
    }
    return true;
  }

  // The playing track and position, to continue it after the playlist is replaced (e.g. after a scan).
  StartPoint? _currentPlayback()
  {
    final AudioBackendState state = AudioPlayerState.audioBackendState.value;
    final PlaylistEntry? entry = state.currentTrack;
    if (entry == null)
    {
      return null;
    }
    return (trackId: entry.dbTrack.id, position: state.position, play: state.playbackState == PlaybackState.playing);
  }

  Future<bool> _startAt(final List<MutableTrack> tracks, final StartPoint start) async
  {
    final MutableTrack? track = tracks.where((final MutableTrack t) => t.id == start.trackId).firstOrNull;
    if (track == null)
    {
      return false;
    }
    return AudioPlayerState.startTrack(track, position: start.position, play: start.play);
  }

  Future<void> _populatePlayerPlaylist() async
  {
    final List<MutableTrack> tracks = _tracksFor(playlistType.value);
    // An album plays in order; the library and the favorites are shuffled.
    final bool shuffle = playlistType.value != PlaylistType.album;
    final StartPoint? requestedStart = _pendingStart;
    _pendingStart = null;

    if (_isLoadedInPlayer(tracks))
    {
      if (tracks.isNotEmpty)
      {
        await AudioPlayerState.shuffle(shuffle);
      }
      if (requestedStart != null)
      {
        await _startAt(tracks, requestedStart);
      }
      return;
    }

    // Read before the playlist is replaced, which stops playback.
    final StartPoint? start = requestedStart ?? _currentPlayback();
    if (mounted && !_playlistLoadOverlay.mounted)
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
        await AudioPlayerState.shuffle(shuffle);
        // Continue the requested or the previously playing track; without one, wait paused on a random track.
        if (start == null || !await _startAt(tracks, start))
        {
          await AudioPlayerState.next();
          await AudioPlayerState.forcePause();
        }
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

  void _startSavingResumeState()
  {
    AudioPlayerState.audioBackendState.addListener(_onPlaybackChangedForResume);
    _resumeTimer = Timer.periodic(_resumeSaveInterval, (final Timer _) {
      if (AudioPlayerState.playbackState.value == PlaybackState.playing)
      {
        _saveResumeState();
      }
    });
  }

  void _onPlaybackChangedForResume()
  {
    final PlaybackState state = AudioPlayerState.playbackState.value;
    final ResumeState? now = _currentResumeState();
    final ResumeState? last = _lastSavedResume;
    if (now == null)
    {
      return;
    }
    // A new track, another playlist, or playback paused or started: save at once. The position alone waits for the timer.
    if (last == null || now.trackId != last.trackId || now.playlist != last.playlist || now.album != last.album || state != _lastPlaybackState)
    {
      _lastPlaybackState = state;
      _saveResumeState();
    }
  }

  ResumeState? _currentResumeState()
  {
    final AudioBackendState state = AudioPlayerState.audioBackendState.value;
    final PlaylistEntry? entry = state.currentTrack;
    if (entry == null)
    {
      return null;
    }
    return ResumeState(trackId: entry.dbTrack.id, position: state.position, playlist: playlistType.value.name, album: (playlistType.value == PlaylistType.album) ? _albumName : null);
  }

  Future<void> _saveResumeState() async
  {
    // While a playlist loads, VLC briefly plays another track; that isn't where playback should continue.
    if (_playlistLoad != null)
    {
      return;
    }
    final ResumeState? state = _currentResumeState();
    if (state == null || state == _lastSavedResume)
    {
      return;
    }
    _lastSavedResume = state;
    try
    {
      await saveResumeState(appdb, state);
    }
    catch (e)
    {
      stdout.writeln("Could not save the playback position: $e");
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
                return PlayerPage(imageData: imageData, currentTrack: currentTrack, toggleFavorite: toggleFavorite, playlistType: playlistType, removeTrack: _removeTrackFromLists,);
              case NavigationState.browser:
                return PlaylistPage(allPlaylistTracks: allPlaylistTracks, favoritePlaylistTracks: favoritePlaylistTracks, albumPlaylistTracks: albumPlaylistTracks, playlistType: playlistType, currentTrack: currentTrack, selectTrack: selectTrack, playAlbum: playAlbum, scrollOffsets: _browserScrollOffsets,);
              case NavigationState.settings:
                return SettingsPage(errorCallback: showSnackbarMessage, allPlaylistTracks: allPlaylistTracks, favoritePlaylistTracks: favoritePlaylistTracks, baseFolderNotifier: _baseFolderNotifier,);
              case NavigationState.system:
                return SystemPage(allPlaylistTracks: allPlaylistTracks, beforeExit: _saveResumeState,);
            }
          },
        ),
      ),
    );
  }
}
