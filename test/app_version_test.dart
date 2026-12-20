import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/utils/app_version.dart';

void main()
{
  test('reads the version line', ()
  {
    expect(parseAppVersion('name: kplay\ndescription: "x"\nversion: 1.2.0+3\n\nenvironment:\n'), '1.2.0+3');
    expect(parseAppVersion('name: kplay\n'), isNull);
    // Only a top-level version, not one of a dependency.
    expect(parseAppVersion('dependencies:\n  version: 2.0.0\n'), isNull);
  });

  test("pubspec.yaml has a version and is bundled for the System page", ()
  {
    final String pubspec = File('pubspec.yaml').readAsStringSync();
    expect(parseAppVersion(pubspec), isNotNull);
    expect(pubspec, contains('    - pubspec.yaml'));
  });

  test('loads the version from the bundled pubspec.yaml', () async
  {
    TestWidgetsFlutterBinding.ensureInitialized();
    expect(await loadAppVersion(), parseAppVersion(File('pubspec.yaml').readAsStringSync()));
  });
}
