import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/utils/helpers.dart';
import 'package:path/path.dart' as p;

void main()
{
  group('formatDuration', ()
  {
    test('formats minutes and seconds', ()
    {
      expect(formatDuration(seconds: 0), '00:00');
      expect(formatDuration(seconds: 65), '01:05');
    });

    test('adds hours when needed', ()
    {
      expect(formatDuration(seconds: 3600 + 2 * 60 + 3), '01:02:03');
    });
  });

  group('truncateFront', ()
  {
    test('keeps short text', ()
    {
      expect(truncateFront(text: 'short', maxChars: 10), 'short');
    });

    test('cuts the front and keeps maxChars characters', ()
    {
      final String result = truncateFront(text: '/very/long/path/to/song.mp3', maxChars: 12);
      expect(result, '.../song.mp3');
      expect(result.length, 12);
    });
  });

  group('generatePassword', ()
  {
    test('uses only letters and digits', ()
    {
      expect(generatePassword(length: 12), matches(RegExp(r'^[A-Za-z0-9]{12}$')));
    });

    test('clamps the length to 6..16', ()
    {
      expect(generatePassword(length: 2).length, 6);
      expect(generatePassword(length: 40).length, 16);
    });
  });

  group('pathsOverlap', ()
  {
    final String music = p.join(p.current, 'music');

    test('detects the same folder, also with a trailing separator', ()
    {
      expect(pathsOverlap(music, music), isTrue);
      expect(pathsOverlap(music, '$music${p.separator}'), isTrue);
    });

    test('detects folders inside each other in both directions', ()
    {
      expect(pathsOverlap(music, p.join(music, 'rock')), isTrue);
      expect(pathsOverlap(p.join(music, 'rock'), music), isTrue);
    });

    test('allows separate folders, also with a common name prefix', ()
    {
      expect(pathsOverlap(music, p.join(p.current, 'podcasts')), isFalse);
      expect(pathsOverlap(music, '${music}2'), isFalse);
      expect(pathsOverlap(p.join(music, 'rock'), p.join(music, 'pop')), isFalse);
    });
  });
}
