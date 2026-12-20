import 'package:flutter/services.dart';

// The version line of pubspec.yaml, e.g. "1.2.0+3", or null if there is none.
String? parseAppVersion(final String pubspec)
{
  return RegExp(r"^version:\s*(\S+)", multiLine: true).firstMatch(pubspec)?.group(1);
}

// pubspec.yaml is bundled as an asset, so the version is readable everywhere, including flutter-pi,
// where plugins like package_info_plus don't find the app's files.
Future<String> loadAppVersion() async
{
  try
  {
    return parseAppVersion(await rootBundle.loadString("pubspec.yaml")) ?? "unknown";
  }
  catch (_)
  {
    return "unknown";
  }
}
