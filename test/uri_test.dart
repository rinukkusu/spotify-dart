import 'dart:convert';

import 'package:test/test.dart';
import 'package:spotify/spotify.dart';

void main() {
  group('Uri', () {
    test('validates, parses, and encodes every supported URI type', () {
      final uris = [
        ArtistUri('artist'),
        TrackUri('track'),
        AudiobookUri('book'),
        UserUri('user'),
        ShowUri('show'),
        PlaylistUri('playlist'),
        EpisodeUri('episode'),
        AlbumUri('album'),
      ];
      for (final uri in uris) {
        expect(isValidUri(uri), isTrue);
        final parsed = SpotifyUri.parse(uri.toString());
        expect(parsed, uri);
        expect(parsed.runtimeType, uri.runtimeType);
        expect(jsonDecode(jsonEncode(uri)), uri.toString());
      }
    });

    test('rejects malformed and unsupported strings without truncating them', () {
      for (final value in [
        '',
        'bad',
        'https:track:id',
        'spotify:track',
        'spotify:track:',
        'spotify:unknown:id',
        'spotify:track:id:extra',
        'spotify:track:two words',
        'spotify:track:id/path',
        'spotify:local:artist:album:track:123',
      ]) {
        expect(SpotifyUri.tryParse(value), isNull, reason: value);
        expect(() => SpotifyUri.parse(value), throwsFormatException, reason: value);
      }
    });

    test('tryParse returns null for non-string JSON values', () {
      for (final value in [null, 12, true, {}, []]) {
        expect(SpotifyUri.tryParse(value), isNull);
      }
    });

    test('model decoding retains other fields when the URI is invalid', () {
      for (final value in ['bad', 'spotify:unknown:id', 42, {}]) {
        final track = Track.fromJson({'uri': value, 'name': 'Still available'});
        expect(track.uri, isNull);
        expect(track.name, 'Still available');
        expect(track.toJson(), containsPair('uri', null));
      }
    });

    test('model encoding preserves a valid URI as a string through a JSON round trip', () {
      const value = 'spotify:track:id';
      final track = Track.fromJson({'uri': value});
      expect(track.uri, TrackUri('id'));
      expect(track.toJson(), containsPair('uri', value));
      final restored = Track.fromJson(jsonDecode(jsonEncode(track)) as Map<String, dynamic>);
      expect(restored.uri, TrackUri('id'));
    });

    test('model decoding accepts missing or null URIs', () {
      for (final track in [
        Track.fromJson({}),
        Track.fromJson({'uri': null}),
      ]) {
        expect(track.uri, isNull);
        expect(track.toJson(), containsPair('uri', null));
      }
    });
  });
}
