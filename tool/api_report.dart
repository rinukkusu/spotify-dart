// Builds the API coverage overview (tool/COVERAGE.md) and the report for the
// Spotify API sync PR. See tool/README.md for how the inputs are created.
//
//   dart run tool/api_report.dart --spec <new spec> --calls <dir>
//     [--base-spec <old spec>] [--changelog <oasdiff json>]
//     [--coverage-out tool/COVERAGE.md] [--report-out <file>]
import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

const _modelsFile = 'lib/src/models/_models.g.dart';
const _httpMethods = ['get', 'put', 'post', 'delete', 'patch'];

/// Which spec schema each model class parses. Models that aren't listed here
/// don't show up in the field comparison.
const modelSchemas = {
  'Actions': 'DisallowsObject',
  'Album': 'AlbumObject',
  'AlbumSimple': 'SimplifiedAlbumObject',
  'Artist': 'ArtistObject',
  'ArtistSimple': 'SimplifiedArtistObject',
  'Audiobook': 'AudiobookObject',
  'AudiobookSimple': 'SimplifiedAudiobookObject',
  'Author': 'AuthorObject',
  'Chapter': 'ChapterObject',
  'ChapterSimple': 'SimplifiedChapterObject',
  'Copyright': 'CopyrightObject',
  'Cursor': 'CursorObject',
  'Device': 'DeviceObject',
  'Episode': 'SimplifiedEpisodeObject',
  'EpisodeFull': 'EpisodeObject',
  'ExternalIds': 'ExternalIdObject',
  'ExternalUrls': 'ExternalUrlObject',
  'Followers': 'FollowersObject',
  'Image': 'ImageObject',
  'Narrator': 'NarratorObject',
  'PlayHistory': 'PlayHistoryObject',
  'PlaybackState': 'CurrentlyPlayingContextObject',
  'PlayerContext': 'ContextObject',
  'Playlist': 'PlaylistObject',
  'PlaylistSimple': 'SimplifiedPlaylistObject',
  'PlaylistTrack': 'PlaylistTrackObject',
  'Queue': 'QueueObject',
  'Restrictions': 'TrackRestrictionObject',
  'ResumePoint': 'ResumePointObject',
  'Show': 'SimplifiedShowObject',
  'Track': 'TrackObject',
  'TrackSaved': 'SavedTrackObject',
  'TrackSimple': 'SimplifiedTrackObject',
  'TracksLink': 'PlaylistTracksRefObject',
  'User': 'PrivateUserObject',
  'UserPublic': 'PublicUserObject',
};

/// oasdiff rules about the properties of response bodies. Those are covered by the
/// model comparison, which isn't fooled by schemas being restructured.
const _responseSchemaRules = [
  'response-property-',
  'response-optional-property-',
  'response-required-property-',
  'response-write-only-',
  'response-body-',
];

void main(List<String> arguments) {
  final args = _parseArgs(arguments);
  final spec = Spec.load(args['spec']!);
  final baseSpecPath = args['base-spec'];
  final baseSpec = baseSpecPath == null ? null : Spec.load(baseSpecPath);
  final changelogPath = args['changelog'];
  final changes = changelogPath == null ? <Change>[] : Change.parseAll(File(changelogPath).readAsStringSync());
  final models = modelFields(File(_modelsFile).readAsStringSync());

  final usage = Usage.resolve(_readCalls(args['calls']!), [
    ...spec.operations.map((operation) => operation.endpoint),
    ...changes.map((change) => change.endpoint).nonNulls,
  ]);

  final coverageOut = args['coverage-out'];
  if (coverageOut != null) {
    File(coverageOut).writeAsStringSync(renderCoverage(spec, usage, models));
  }

  final reportOut = args['report-out'];
  if (reportOut != null) {
    if (baseSpec == null) {
      stderr.writeln('--report-out needs --base-spec');
      exit(64);
    }
    File(reportOut).writeAsStringSync(renderReport(changes, usage, baseSpec, spec, models));
  }
}

/// Reads the requests recorded by the test suite, from a single file or a directory of files.
Set<Call> _readCalls(String path) {
  final files = FileSystemEntity.isDirectorySync(path)
      ? Directory(path).listSync().whereType<File>().where((file) => file.path.endsWith('.txt'))
      : [File(path)];
  return files.expand((file) => file.readAsLinesSync()).where((line) => line.trim().isNotEmpty).map(Call.parse).toSet();
}

Map<String, String> _parseArgs(List<String> arguments) {
  final args = <String, String>{};
  for (var i = 0; i < arguments.length; i += 2) {
    if (!arguments[i].startsWith('--') || i + 1 >= arguments.length) {
      stderr.writeln(
        'Usage: dart run tool/api_report.dart --spec <file> --calls <file|dir> [--base-spec <file>] '
        '[--changelog <file>] [--coverage-out <file>] [--report-out <file>]',
      );
      exit(64);
    }
    args[arguments[i].substring(2)] = arguments[i + 1];
  }
  for (final required in ['spec', 'calls']) {
    if (!args.containsKey(required)) {
      stderr.writeln('Missing --$required');
      exit(64);
    }
  }
  return args;
}

/// An endpoint as the spec names it, e.g. `GET /albums/{id}`.
class Endpoint {
  final String method;
  final String path;
  final RegExp _pattern;

  Endpoint(String method, this.path)
      : method = method.toUpperCase(),
        _pattern = RegExp(
          '^${path.split('/').map((part) => part.startsWith('{') ? '[^/]+' : RegExp.escape(part)).join('/')}\$',
        );

  int get _parameterCount => '{'.allMatches(path).length;

  bool matches(Call call) => call.method == method && _pattern.hasMatch(call.path);

  @override
  String toString() => '$method $path';

  @override
  bool operator ==(Object other) => other is Endpoint && other.toString() == toString();

  @override
  int get hashCode => toString().hashCode;
}

/// A request the library made while running the test suite.
class Call {
  final String method;

  /// The path without the `/v1` prefix, like in the spec.
  final String path;

  Call(this.method, this.path);

  factory Call.parse(String line) {
    final parts = line.trim().split(' ');
    final path = Uri.parse(parts.last).path.replaceFirst(RegExp(r'^/v1(?=/)'), '');
    return Call(parts.first.toUpperCase(), path);
  }

  @override
  String toString() => '$method $path';

  @override
  bool operator ==(Object other) => other is Call && other.toString() == toString();

  @override
  int get hashCode => toString().hashCode;
}

/// Which endpoints the test suite calls.
class Usage {
  final Set<Endpoint> used;

  /// Calls that don't belong to any known endpoint, e.g. because Spotify removed it.
  final Set<Call> unknownCalls;

  Usage(this.used, this.unknownCalls);

  /// Assigns every call to the most specific matching endpoint, so `/me/tracks/contains`
  /// would win over a `/me/tracks/{id}`.
  factory Usage.resolve(Set<Call> calls, Iterable<Endpoint> endpoints) {
    final known = endpoints.toSet();
    final used = <Endpoint>{};
    final unknown = <Call>{};
    for (final call in calls) {
      final candidates = known.where((endpoint) => endpoint.matches(call)).toList()
        ..sort((a, b) => a._parameterCount.compareTo(b._parameterCount));
      if (candidates.isEmpty) {
        unknown.add(call);
      } else {
        used.add(candidates.first);
      }
    }
    return Usage(used, unknown);
  }

  bool uses(Endpoint endpoint) => used.contains(endpoint);
}

class Operation {
  final Endpoint endpoint;
  final String tag;
  final String summary;
  final bool deprecated;

  Operation(this.endpoint, {required this.tag, required this.summary, required this.deprecated});
}

class Spec {
  final List<Operation> operations;
  final Map<dynamic, dynamic> _schemas;

  Spec(this.operations, this._schemas);

  factory Spec.load(String path) {
    final spec = loadYaml(File(path).readAsStringSync()) as YamlMap;
    final operations = <Operation>[];
    final paths = spec['paths'] as YamlMap;
    for (final path in paths.keys) {
      final item = paths[path] as YamlMap;
      for (final method in _httpMethods) {
        final operation = item[method];
        if (operation is! YamlMap) continue;
        final tags = operation['tags'];
        operations.add(
          Operation(
            Endpoint(method, path as String),
            tag: tags is YamlList && tags.isNotEmpty ? tags.first as String : 'Other',
            summary: (operation['summary'] as String? ?? '').trim(),
            deprecated: operation['deprecated'] == true,
          ),
        );
      }
    }
    final components = spec['components'];
    final schemas = components is YamlMap && components['schemas'] is YamlMap ? components['schemas'] as YamlMap : {};
    return Spec(operations, schemas);
  }

  bool hasSchema(String name) => _schemas.containsKey(name);

  /// All properties an object of the schema [name] can have, following `$ref`, `allOf`, `oneOf` and `anyOf`.
  Set<String> properties(String name) => _propertyNodes(name).keys.toSet();

  /// What the spec says about the values of every property of the schema [name].
  Map<String, FieldTraits> traits(String name) {
    return _propertyNodes(name).map((property, nodes) {
      final traits = FieldTraits();
      for (final node in nodes) {
        _visit(node, {}, traits.add);
      }
      return MapEntry(property, traits);
    });
  }

  /// The definitions of every property, there can be several with `allOf`, `oneOf` and `anyOf`.
  Map<String, List<Object?>> _propertyNodes(String name) {
    final nodes = <String, List<Object?>>{};
    _visit(_schemas[name], {name}, (schema) {
      final properties = schema['properties'];
      if (properties is! Map) return;
      for (final key in properties.keys) {
        nodes.putIfAbsent(key.toString(), () => []).add(properties[key]);
      }
    });
    return nodes;
  }

  /// Calls [visitor] for [node] and every schema it's composed of.
  void _visit(Object? node, Set<String> seen, void Function(Map<dynamic, dynamic> schema) visitor) {
    if (node is! Map) return;
    visitor(node);
    final ref = node[r'$ref'];
    if (ref is String && ref.startsWith('#/components/schemas/')) {
      final target = ref.split('/').last;
      if (seen.add(target)) _visit(_schemas[target], seen, visitor);
    }
    for (final combinator in ['allOf', 'oneOf', 'anyOf']) {
      final list = node[combinator];
      if (list is! List) continue;
      for (final item in list) {
        _visit(item, seen, visitor);
      }
    }
  }
}

/// What the spec says about the values of a property.
class FieldTraits {
  final types = <String>{};
  final values = <String>{};
  bool nullable = false;
  bool deprecated = false;

  void add(Map<dynamic, dynamic> schema) {
    final type = schema['type'];
    if (type is String) types.add(type);
    final values = schema['enum'];
    if (values is List) this.values.addAll(values.nonNulls.map((value) => value.toString()));
    if (schema['nullable'] == true) nullable = true;
    if (schema['deprecated'] == true) deprecated = true;
  }

  /// Describes what changed compared to [before], empty if nothing did.
  List<String> changesSince(FieldTraits before) {
    String list(Iterable<String> items) => (items.toList()..sort()).map((item) => '`$item`').join(', ');
    final addedValues = values.difference(before.values);
    final removedValues = before.values.difference(values);
    final typeChanged = types.length != before.types.length || !types.containsAll(before.types);
    return [
      if (typeChanged) 'type changed from ${list(before.types)} to ${list(types)}',
      if (addedValues.isNotEmpty) 'new value ${list(addedValues)}',
      if (removedValues.isNotEmpty) 'removed value ${list(removedValues)}',
      if (nullable != before.nullable) nullable ? 'can be `null` now' : 'can\'t be `null` anymore',
      if (deprecated != before.deprecated) deprecated ? 'deprecated' : 'not deprecated anymore',
    ];
  }
}

/// A change from `oasdiff changelog --format json`.
class Change {
  final String id;
  final String text;

  /// 1 = info, 2 = warning, 3 = error (breaking).
  final int level;
  final Endpoint? endpoint;

  Change(this.id, this.text, this.level, this.endpoint);

  static List<Change> parseAll(String json) {
    final decoded = jsonDecode(json);
    if (decoded is! List) return [];
    return decoded.map((entry) {
      final change = entry as Map<String, dynamic>;
      final operation = change['operation'] as String?;
      final path = change['path'] as String?;
      return Change(
        change['id'] as String? ?? '',
        change['text'] as String? ?? change['id'] as String? ?? '',
        change['level'] as int? ?? 1,
        operation != null && path != null ? Endpoint(operation, path) : null,
      );
    }).toList();
  }

  bool get isResponseSchemaChange => _responseSchemaRules.any((prefix) => id.startsWith(prefix));

  String get icon => level >= 3 ? ':x:' : (level == 2 ? ':warning:' : ':information_source:');
}

/// Maps every model class to the JSON keys it parses and the fields they end up in,
/// e.g. `Artist` -> {`genres`: `genres`, `external_urls`: `externalUrls`, ...}.
Map<String, Map<String, String>> modelFields(String generatedSource) {
  final models = <String, Map<String, String>>{};
  final fromJson = RegExp(
    r'^(\w+) _\$\w+FromJson\(Map<String, dynamic> json\) =>(.*?);$',
    multiLine: true,
    dotAll: true,
  );
  final assignment = RegExp(r'(?:\.\.(\w+)\s*=|\b(\w+):\s)');
  final jsonKey = RegExp(r"json\['([^']+)'\]");

  for (final model in fromJson.allMatches(generatedSource)) {
    final body = model.group(2)!;
    final assignments = assignment.allMatches(body).toList();
    final fields = models.putIfAbsent(model.group(1)!, () => {});
    for (final key in jsonKey.allMatches(body)) {
      final targets = assignments.where((a) => a.start < key.start);
      if (targets.isEmpty) continue;
      fields[key.group(1)!] = targets.last.group(1) ?? targets.last.group(2)!;
    }
  }
  return models;
}

String _fieldList(Iterable<String> keys, [Map<String, String>? fields]) {
  if (keys.isEmpty) return '-';
  final sorted = keys.toList()..sort();
  return sorted.map((key) {
    final field = fields?[key];
    return field == null || field == key ? '`$key`' : '`$key` (`$field`)';
  }).join(', ');
}

String renderCoverage(Spec spec, Usage usage, Map<String, Map<String, String>> models) {
  final active = spec.operations.where((operation) => !operation.deprecated).toList();
  final usedCount = active.where((operation) => usage.uses(operation.endpoint)).length;
  final out = StringBuffer()
    ..writeln('# Spotify Web API coverage')
    ..writeln()
    ..writeln('_Generated by `tool/api_report.dart` from the spec snapshot and the test suite - don\'t edit by hand._')
    ..writeln()
    ..writeln('Endpoints are checked if the test suite calls them - an unchecked one can still be implemented.')
    ..writeln()
    ..writeln('**$usedCount of ${active.length}** endpoints are called by the test suite (without deprecated ones).')
    ..writeln();

  if (usage.unknownCalls.isNotEmpty) {
    out
      ..writeln('## Calls to endpoints that aren\'t in the spec')
      ..writeln();
    for (final call in usage.unknownCalls.map((call) => call.toString()).toList()..sort()) {
      out.writeln('- `$call`');
    }
    out.writeln();
  }

  out
    ..writeln('## Endpoints')
    ..writeln();
  final byTag = <String, List<Operation>>{};
  for (final operation in spec.operations) {
    byTag.putIfAbsent(operation.tag, () => []).add(operation);
  }
  for (final tag in byTag.keys) {
    final operations = byTag[tag]!;
    final tagActive = operations.where((operation) => !operation.deprecated);
    final tagUsed = tagActive.where((operation) => usage.uses(operation.endpoint)).length;
    out
      ..writeln('### $tag ($tagUsed/${tagActive.length})')
      ..writeln()
      ..writeln('| Tested | Endpoint | Summary |')
      ..writeln('|---|---|---|');
    for (final operation in operations) {
      final used = usage.uses(operation.endpoint);
      final status = used ? (operation.deprecated ? ':warning:' : ':white_check_mark:') : ':heavy_minus_sign:';
      final summary = operation.summary.replaceAll('|', r'\|').replaceAll('\n', ' ');
      final deprecated = operation.deprecated ? ' _(deprecated)_' : '';
      out.writeln('| $status | `${operation.endpoint}` | $summary$deprecated |');
    }
    out.writeln();
  }

  out
    ..writeln('## Models')
    ..writeln()
    ..writeln('Fields of the spec schemas compared to what the models parse. '
        'The mapping lives in `modelSchemas` in `tool/api_report.dart`.')
    ..writeln()
    ..writeln('| Model | Schema | Not parsed yet | Parsed, but not in the spec |')
    ..writeln('|---|---|---|---|');
  for (final model in modelSchemas.keys) {
    final schema = modelSchemas[model]!;
    final fields = models[model] ?? {};
    if (!spec.hasSchema(schema)) {
      out.writeln('| `$model` | `$schema` :x: not in the spec | | |');
      continue;
    }
    final properties = spec.properties(schema);
    final missing = properties.where((property) => !fields.containsKey(property));
    final extra = fields.keys.where((key) => !properties.contains(key));
    out.writeln('| `$model` | `$schema` | ${_fieldList(missing)} | ${_fieldList(extra, fields)} |');
  }
  out.writeln();
  return out.toString();
}

String renderReport(
  List<Change> changes,
  Usage usage,
  Spec base,
  Spec revision,
  Map<String, Map<String, String>> models,
) {
  final out = StringBuffer();

  // Fields the models parse that the spec dropped, and new fields we don't parse yet.
  final modelRows = <String>[];
  // Fields the models parse that are still there, but have different values now.
  final fieldRows = <String>[];
  var removedCount = 0;
  for (final model in modelSchemas.keys) {
    final schema = modelSchemas[model]!;
    final fields = models[model] ?? {};
    if (!revision.hasSchema(schema)) {
      if (base.hasSchema(schema)) modelRows.add('| :x: `$model` | `$schema` was removed | |');
      continue;
    }
    final traitsBefore = base.traits(schema);
    final traitsAfter = revision.traits(schema);
    for (final key in fields.keys.toList()..sort()) {
      final traits = traitsAfter[key];
      final previous = traitsBefore[key];
      if (traits == null || previous == null) continue;
      final fieldChanges = traits.changesSince(previous);
      if (fieldChanges.isEmpty) continue;
      fieldRows.add('| `$model` | ${_fieldList([key], fields)} | ${fieldChanges.join(', ')} |');
    }

    final before = traitsBefore.keys.toSet();
    final after = traitsAfter.keys.toSet();
    final removed = fields.keys.where((key) => before.contains(key) && !after.contains(key)).toList();
    final added = after.where((property) => !before.contains(property) && !fields.containsKey(property)).toList();
    if (removed.isEmpty && added.isEmpty) continue;
    removedCount += removed.length;
    final icon = removed.isEmpty ? ':information_source:' : ':warning:';
    modelRows.add('| $icon `$model` | ${_fieldList(removed, fields)} | ${_fieldList(added)} |');
  }

  final used = <Endpoint, List<Change>>{};
  final unused = <Endpoint, List<Change>>{};
  final global = <Change>[];
  var schemaChangeCount = 0;
  for (final change in changes) {
    if (change.isResponseSchemaChange) {
      schemaChangeCount++;
      continue;
    }
    final endpoint = change.endpoint;
    if (endpoint == null) {
      global.add(change);
    } else {
      (usage.uses(endpoint) ? used : unused).putIfAbsent(endpoint, () => []).add(change);
    }
  }

  out
    ..writeln('- **$removedCount fields** the models parse were removed from the spec')
    ..writeln('- **${fieldRows.length} fields** the models parse have changed')
    ..writeln('- **${used.length} endpoints** the test suite calls have changed')
    ..writeln('- ${unused.length} endpoints without a test have changed')
    ..writeln()
    ..writeln('An endpoint without a test can still be implemented - the full overview is in `tool/COVERAGE.md`.')
    ..writeln();

  if (usage.unknownCalls.isNotEmpty) {
    out
      ..writeln('### :rotating_light: Calls to endpoints that aren\'t in the spec anymore')
      ..writeln();
    for (final call in usage.unknownCalls.map((call) => call.toString()).toList()..sort()) {
      out.writeln('- `$call`');
    }
    out.writeln();
  }

  if (modelRows.isNotEmpty) {
    out
      ..writeln('### Models')
      ..writeln()
      ..writeln('| Model | Parsed fields removed from the spec | New fields we don\'t parse |')
      ..writeln('|---|---|---|');
    modelRows.forEach(out.writeln);
    out.writeln();
  }

  if (fieldRows.isNotEmpty) {
    out
      ..writeln('### Changed fields')
      ..writeln()
      ..writeln('| Model | Field | Change |')
      ..writeln('|---|---|---|');
    fieldRows.forEach(out.writeln);
    out.writeln();
  }

  void writeEndpoints(Map<Endpoint, List<Change>> endpoints) {
    final sorted = endpoints.keys.toList()..sort((a, b) => a.toString().compareTo(b.toString()));
    for (final endpoint in sorted) {
      out.writeln('- `$endpoint`');
      final list = endpoints[endpoint]!..sort((a, b) => b.level.compareTo(a.level));
      for (final change in list) {
        out.writeln('  - ${change.icon} ${change.text}');
      }
    }
    out.writeln();
  }

  if (used.isNotEmpty) {
    out
      ..writeln('### Endpoints the test suite calls')
      ..writeln();
    writeEndpoints(used);
  }

  if (unused.isNotEmpty) {
    out
      ..writeln('### Endpoints without a test')
      ..writeln()
      ..writeln('<details><summary>${unused.length} endpoints</summary>')
      ..writeln();
    writeEndpoints(unused);
    out
      ..writeln('</details>')
      ..writeln();
  }

  if (global.isNotEmpty) {
    out
      ..writeln('### Other changes')
      ..writeln();
    for (final change in global) {
      out.writeln('- ${change.icon} ${change.text}');
    }
    out.writeln();
  }

  if (schemaChangeCount > 0) {
    out
      ..writeln('_$schemaChangeCount changes to response properties are left out above, most of them are just '
          'restructured schemas. The tables cover the fields of the models in `modelSchemas`._')
      ..writeln();
  }

  return out.toString();
}
