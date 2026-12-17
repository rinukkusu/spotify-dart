import 'dart:async';

import 'spotify_mock.dart';
import 'package:test/test.dart';
import 'package:spotify/spotify.dart';

Future main() async {
  final spotify = SpotifyApiMock.create();

  tearDown(() {
    spotify.interceptor = null;
  });

  group('Player', () {
    test('player', () async {
      final result = await spotify.player.playbackState();
      expect(result.isShuffling, true);
      expect(result.isPlaying, true);
      expect(result.currentlyPlayingType, CurrentlyPlayingType.track);
      expect(result.repeatState, RepeatState.off);
      expect(result.actions?.resuming, false);
      expect(result.actions?.pausing, true);
    });

    test('startWithContext', () async {
      spotify.interceptor = (method, url, headers, [body]) {
        // checking sincce startWithContext makes a PUT and a GET request
        // to retrieve the current playbackstate
        if (method == 'PUT') {
          expect(method, 'PUT');
          expect(body, isNotNull);
          expect(
            body,
            '{"context_uri":"contextUri","offset":{"uri":"urioffset"}}',
          );
        }
      };
      await spotify.player.startWithContext('contextUri', offset: UriOffset('urioffset'));
    });

    test('startWithUris', () async {
      spotify.interceptor = (method, url, headers, [body]) {
        // checking sincce startWithTracks makes a PUT and a GET request
        // to retrieve the current playbackstate
        if (method == 'PUT') {
          expect(method, 'PUT');
          expect(body, isNotNull);
          expect(body, '{"uris":["spotify:track:track1"],"position_ms":10}');
        }
      };
      await spotify.player.startWithTracks([TrackUri('track1')], positionMs: 10);
    });

    group('commands', () {
      late List<String> calls;

      setUp(() {
        calls = [];
        spotify.interceptor = (method, url, headers, [body]) {
          calls.add('$method ${url.replaceFirst('https://api.spotify.com/v1/me/player', '')}');
        };
      });

      test('pause', () async {
        await spotify.player.pause(deviceId: 'device-1', retrievePlaybackState: false);
        expect(calls, ['PUT /pause?device_id=device-1']);
      });

      test('next', () async {
        await spotify.player.next(deviceId: 'device-1', retrievePlaybackState: false);
        expect(calls, ['POST /next?device_id=device-1']);
      });

      test('previous', () async {
        await spotify.player.previous(deviceId: 'device-1', retrievePlaybackState: false);
        expect(calls, ['POST /previous?device_id=device-1']);
      });

      test('seek', () async {
        await spotify.player.seek(1000, deviceId: 'device-1', retrievePlaybackState: false);
        expect(calls, ['PUT /seek?position_ms=1000&device_id=device-1']);
      });

      test('repeat', () async {
        await spotify.player.repeat(RepeatState.track, deviceId: 'device-1', retrievePlaybackState: false);
        expect(calls, ['PUT /repeat?state=track&device_id=device-1']);
      });

      test('volume', () async {
        await spotify.player.volume(50, deviceId: 'device-1', retrievePlaybackState: false);
        expect(calls, ['PUT /volume?volume_percent=50&device_id=device-1']);
      });

      test('shuffle', () async {
        await spotify.player.shuffle(true, deviceId: 'device-1', retrievePlaybackState: false);
        expect(calls, ['PUT /shuffle?state=true&device_id=device-1']);
      });

      test('addToQueue', () async {
        await spotify.player.addToQueue('spotify:track:track-1');
        expect(calls, ['POST /queue?uri=spotify:track:track-1']);
      });

      test('transfer', () async {
        String? transferBody;
        spotify.interceptor = (method, url, headers, [body]) {
          calls.add('$method $url');
          transferBody = body;
        };
        await spotify.player.transfer('device-1', false, false);
        expect(calls, ['PUT https://api.spotify.com/v1/me/player']);
        expect(transferBody, '{"device_ids":["device-1"],"play":false}');
      });

      test('retrieves the playback state afterwards by default', () async {
        final state = await spotify.player.pause();
        expect(state?.isPlaying, true);
        expect(calls.map((call) => call.split('?').first), ['PUT /pause', 'GET ']);
      });
    });
  });
}
