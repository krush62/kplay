
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:kplay/utils/app_version.dart';
import 'package:kplay/utils/audio_player_state.dart';
import 'package:kplay/utils/confirm_dialog.dart';
import 'package:kplay/utils/database.dart';

class SystemPage extends StatefulWidget {
  const SystemPage({super.key, required this.allPlaylistTracks, this.beforeExit});

  final ValueNotifier<List<MutableTrack>> allPlaylistTracks;
  // Runs before exiting, shutting down or restarting, e.g. to save the playback position.
  final Future<void> Function()? beforeExit;

  @override
  State<SystemPage> createState() => _SystemPageState();
}

class _SystemPageState extends State<SystemPage>
{
  static const double _iconSize = 64.0;
  static const double _padding = 16.0;
  static final ValueNotifier<String> _ipAddress = ValueNotifier<String>("");
  static final ValueNotifier<String> _version = ValueNotifier<String>("");

  @override
  void initState()
  {
    super.initState();
    _updateIpAddress();
    loadAppVersion().then((final String version) {
      _version.value = version;
    });
  }

  // Asks first, then saves the playback position and stops VLC, so nothing restarts it while kplay ends.
  Future<bool> _prepareToStop(final String question) async
  {
    if (!await showConfirmDialog(context: context, question: question))
    {
      return false;
    }
    await widget.beforeExit?.call();
    await AudioPlayerState.killVlc();
    return true;
  }


  Future<void> _onExit() async
  {
    if (!await _prepareToStop("Do you want to exit kplay?"))
    {
      return;
    }
    if (Platform.isLinux)
    {
      await Process.start("killall", <String>["vlc"], mode: ProcessStartMode.detached);
    }
    exit(0);
  }

  Future<void> _onShutdown() async
  {
    if (!await _prepareToStop("Do you want to shut down?"))
    {
      return;
    }
    if (Platform.isLinux)
    {
      await Process.start("shutdown", <String>["-h", "now"], mode: ProcessStartMode.detached);
    }
    else
    {
      await Process.start("shutdown", <String>["/s"], mode: ProcessStartMode.detached);
    }
  }

  Future<void> _onReboot() async
  {
    if (!await _prepareToStop("Do you want to restart?"))
    {
      return;
    }
    if (Platform.isLinux)
    {
      await Process.start("shutdown", <String>["-r", "now"], mode: ProcessStartMode.detached);
    }
    else
    {
      await Process.start("shutdown", <String>["/r"], mode: ProcessStartMode.detached);
    }
  }

  Future<void> _updateIpAddress() async
  {
    if (Platform.isLinux)
    {
      final ProcessResult result = await Process.run("hostname", <String>["-I"]);
      if (result.exitCode == 0)
      {
        final String stdOut = result.stdout.toString();
        final List<String> ipList = stdOut.split(" ");
        if (ipList.isNotEmpty)
        {
          _ipAddress.value = ipList[0];
        }
        else
        {
          _ipAddress.value = stdOut;
        }
      }
    }
    else
    {
      final ProcessResult result = await Process.run(
        'powershell',
        <String>[
          '-Command',
          "(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { \$_.AddressState -eq 'Preferred' -and \$_.PrefixOrigin -eq 'Dhcp' } | Select-Object -ExpandProperty IPAddress)",
        ],
      );
      if (result.exitCode == 0)
      {
       _ipAddress.value = result.stdout.toString().replaceAll("\n", " ");
      }
    }
  }



  @override
  Widget build(final BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(_padding),
      child: Column(
        children: <Widget>[
          const Expanded(
            child: SizedBox.shrink(),
          ),
          ValueListenableBuilder<String>(
            valueListenable: _ipAddress,
            builder: (final BuildContext context, final String ip, final Widget? child) {
              return Text("IP Address: $ip", style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: Theme.of(context).colorScheme.tertiary),);
            },
          ),
          ValueListenableBuilder<String>(
            valueListenable: AudioPlayerState.password,
            builder: (final BuildContext context, final String password, final Widget? child) {
              return Text("VLC Password: $password", style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: Theme.of(context).colorScheme.primary),);
            },
          ),
          ValueListenableBuilder<PlaybackState>(
            valueListenable: AudioPlayerState.playbackState,
            builder: (final BuildContext context, final PlaybackState state, final Widget? child) {
              return Text("VLC State: ${state.name}", style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: Theme.of(context).colorScheme.tertiary),);
            },
          ),
          ValueListenableBuilder<List<MutableTrack>>(
            valueListenable: widget.allPlaylistTracks,
            builder: (final BuildContext context, final List<MutableTrack> tracks, final Widget? child) {
              return Text("Track Count: ${tracks.length}", style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: Theme.of(context).colorScheme.primary),);
            },
          ),
          ValueListenableBuilder<String>(
            valueListenable: _version,
            builder: (final BuildContext context, final String version, final Widget? child) {
              return Text("Version: $version", style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: Theme.of(context).colorScheme.tertiary),);
            },
          ),
          const Expanded(
            child: SizedBox.shrink(),
          ),
          Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: <Widget>[
                SizedBox(
                  width: _padding + _iconSize,
                  height: _padding + _iconSize,
                  child: IconButton.filled(
                      onPressed: _onExit,
                      icon: const Icon(Icons.logout, size: _iconSize),
                  ),
                ),
                SizedBox(
                  width: _padding + _iconSize,
                  height: _padding + _iconSize,
                  child: IconButton.filled(
                      onPressed: _onReboot,
                      icon: const Icon(Icons.restart_alt, size: _iconSize),
                  ),
                ),
                SizedBox(
                  width: _padding + _iconSize,
                  height: _padding + _iconSize,
                  child: IconButton.filled(
                      onPressed: _onShutdown,
                      icon: const Icon(Icons.power_settings_new, size: _iconSize),
                  ),
                ),
              ],
          ),
        ],
      ),
    );
  }
}
