import 'dart:async';

import 'spotify_mock.dart';
import 'package:test/test.dart';

Future main() async {
  final spotify = SpotifyApiMock.create();

  group('Tracks', () {
    test('get', () async {
      final track = await spotify.tracks.get('track-1');
      expect(track.id, 'track-1');
      expect(track.name, 'Track 1');
      expect(track.trackNumber, 3);
      expect(track.album?.id, 'album-1');
      expect(track.artists?.single.id, 'artist-1');
    });
  });
}
