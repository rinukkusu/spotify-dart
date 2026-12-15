# Tooling

## Spotify API sync

`spotify-openapi.yaml` is a snapshot of the [Spotify Web API OpenAPI spec](https://developer.spotify.com/reference/web-api/open-api-schema.yaml), exactly as Spotify publishes it.

The [Spotify API sync workflow](../.github/workflows/spotify-api-sync.yml) runs every Monday (or manually via "Run workflow") and compares the published spec against this snapshot. If it changed, the workflow opens a PR on the `chore/spotify-api-sync` branch with the updated snapshot and a report of what changed - so the PR doubles as a to-do list of what to adapt in the library. An already open sync PR gets updated instead of opening a new one. With "dry run" checked, the report only ends up in the job summary and the run's artifacts.

The report is built by [`api_report.dart`](api_report.dart) and focuses on what matters for the library:

- **Models** - fields our models parse that were removed from the spec, and new fields we don't parse yet. This compares the spec schemas directly (mapping in `modelSchemas`), since oasdiff reports every restructured schema as hundreds of removed properties.
- **Changed fields** - fields our models parse that are still there, but have a different type, different enum values, or are nullable or deprecated now.
- **Endpoints the test suite calls** - changed parameters, scopes, status codes etc. With `SPOTIFY_API_CALLS` set to a directory, the `MockClient` in `test/spotify_mock.dart` records every request there.
- **Endpoints without a test** - collapsed, mostly interesting for new or removed endpoints. New endpoints in the library need a test to move up from here.

The raw oasdiff changelog is attached to the workflow run as an artifact.

## Coverage

[`COVERAGE.md`](COVERAGE.md) lists every endpoint of the spec and whether the test suite calls it, plus the field coverage of each model. The sync workflow regenerates it, to do that locally:

```sh
mkdir -p /tmp/calls
SPOTIFY_API_CALLS=/tmp/calls dart run test
dart run tool/api_report.dart --spec tool/spotify-openapi.yaml --calls /tmp/calls --coverage-out tool/COVERAGE.md
```

The workflow needs "Allow GitHub Actions to create and approve pull requests" to be enabled under Settings → Actions → General → Workflow permissions.

Note that CI doesn't run automatically on PRs created by the workflow.
