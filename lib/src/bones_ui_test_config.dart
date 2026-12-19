import 'dart:convert';

/// The settings of a `bones_ui test` run that the browser side (the test
/// tools) needs: the "test-config channel".
///
/// The CLI injects them in the generated HTML template of the test suite
/// (`window.bonesUITestConfig = {...}`, see [toJavaScript]), and the test
/// tools read them ([fromJson]). Without the CLI (e.g. `dart test`), there's
/// no injected object and the [BonesUITestConfig.defaults] apply.
///
/// Pure Dart: shared by the CLI (VM) and the test tools (browser).
class BonesUITestConfig {
  /// The name of the JavaScript global (`window.<name>`) with the config.
  static const String jsGlobalName = 'bonesUITestConfig';

  /// The index of this shard (`0`-based), with [totalShards].
  final int shardIndex;

  /// The number of shards. `1`: not sharded.
  final int totalShards;

  /// The scale of the fixed sleeps (`testUISleep`): `0.5` halves them.
  /// It doesn't scale the timeouts of `testUISleepUntil*`.
  final double sleepScale;

  /// Whether the test tools wait for the API requests and renders after each
  /// action (click, input, selection, navigation). See `testUI(autoWait:)`.
  final bool autoWait;

  /// Whether, after the first failed test, the remaining `testUI` files of a
  /// `testMultipleUI` are skipped.
  final bool failFast;

  /// Whether the test tools emit the timing records ([timingMarker] lines)
  /// for the CLI report.
  final bool report;

  /// The measured duration (ms) of each `testMultipleUI` entry (its path),
  /// from a previous report (`--timing-file`): used to balance the shards.
  final Map<String, int> durationsMs;

  /// The test files (project-relative, `/`-separated) this shard runs whole
  /// ([shardTestFiles]): files without `testMultipleUI`, given to a single
  /// shard. In them nothing is sharded at runtime ([runsWholeFile]).
  final List<String> wholeFiles;

  const BonesUITestConfig({
    this.shardIndex = 0,
    this.totalShards = 1,
    this.sleepScale = 1,
    this.autoWait = false,
    this.failFast = false,
    this.report = false,
    this.durationsMs = const {},
    this.wholeFiles = const [],
  });

  /// The settings when there's no config (not run by the CLI).
  static const BonesUITestConfig defaults = BonesUITestConfig();

  /// Whether this run is one of many shards.
  bool get isSharded => totalShards > 1;

  /// A `[s1/3]`-like label of this shard (`1`-based), or an empty [String]
  /// if not sharded.
  String get shardLabel => isSharded ? '[s${shardIndex + 1}/$totalShards]' : '';

  /// Whether the test file [testFile] (as the browser knows it: the
  /// `{{testName}}` of the HTML template, a path relative to the served root
  /// that may have a prefix) is one of the [wholeFiles] of this shard.
  ///
  /// Compared on a path boundary: `test/a_test.dart` matches
  /// `x/test/a_test.dart`, not `test/ba_test.dart`.
  bool runsWholeFile(String? testFile) {
    if (testFile == null || testFile.isEmpty) return false;
    var file = _normalizePath(testFile);
    return wholeFiles
        .map(_normalizePath)
        .any((p) => file == p || file.endsWith('/$p'));
  }

  /// [path] with `/` separators and without a leading `./`.
  static String _normalizePath(String path) {
    var p = path.replaceAll(r'\', '/');
    while (p.startsWith('./')) {
      p = p.substring(2);
    }
    return p;
  }

  /// Parses the config from a JSON [Map]. Missing or invalid entries take
  /// the [defaults].
  factory BonesUITestConfig.fromJson(Map<Object?, Object?> json) {
    int parseInt(Object? o, int def) =>
        o is num ? o.toInt() : int.tryParse('${o ?? ''}') ?? def;

    double parseDouble(Object? o, double def) =>
        o is num ? o.toDouble() : double.tryParse('${o ?? ''}') ?? def;

    bool parseBool(Object? o) => o == true || o == 'true';

    var totalShards = parseInt(json['totalShards'], 1);
    if (totalShards < 1) totalShards = 1;

    var shardIndex = parseInt(json['shardIndex'], 0);
    if (shardIndex < 0 || shardIndex >= totalShards) shardIndex = 0;

    var sleepScale = parseDouble(json['sleepScale'], 1);
    if (sleepScale.isNaN || sleepScale < 0) sleepScale = 1;

    var durations = json['durationsMs'];
    var wholeFiles = json['wholeFiles'];

    return BonesUITestConfig(
      shardIndex: shardIndex,
      totalShards: totalShards,
      sleepScale: sleepScale,
      autoWait: parseBool(json['autoWait']),
      failFast: parseBool(json['failFast']),
      report: parseBool(json['report']),
      durationsMs: durations is Map
          ? {
              for (var e in durations.entries)
                if (e.value is num) '${e.key}': (e.value as num).toInt(),
            }
          : const {},
      wholeFiles: wholeFiles is List
          ? wholeFiles.whereType<String>().toList()
          : const [],
    );
  }

  Map<String, Object?> toJson() => {
    'shardIndex': shardIndex,
    'totalShards': totalShards,
    'sleepScale': sleepScale,
    'autoWait': autoWait,
    'failFast': failFast,
    'report': report,
    if (durationsMs.isNotEmpty) 'durationsMs': durationsMs,
    if (wholeFiles.isNotEmpty) 'wholeFiles': wholeFiles,
  };

  /// The `<script>` code that sets `window.bonesUITestConfig`.
  ///
  /// The JSON is escaped for an HTML `<script>`: a `</script>` (or `<!--`)
  /// inside a string (e.g. a test path) can't close the element.
  String toJavaScript() {
    var json = jsonEncode(toJson()).replaceAll('<', r'\u003c');
    return 'window.$jsGlobalName = $json;';
  }

  BonesUITestConfig copyWith({
    int? shardIndex,
    int? totalShards,
    double? sleepScale,
    bool? autoWait,
    bool? failFast,
    bool? report,
    Map<String, int>? durationsMs,
    List<String>? wholeFiles,
  }) => BonesUITestConfig(
    shardIndex: shardIndex ?? this.shardIndex,
    totalShards: totalShards ?? this.totalShards,
    sleepScale: sleepScale ?? this.sleepScale,
    autoWait: autoWait ?? this.autoWait,
    failFast: failFast ?? this.failFast,
    report: report ?? this.report,
    durationsMs: durationsMs ?? this.durationsMs,
    wholeFiles: wholeFiles ?? this.wholeFiles,
  );

  @override
  String toString() => 'BonesUITestConfig${toJson()}';

  /// The prefix of the timing records printed by the test tools (one JSON
  /// object per line), collected by the CLI for its report.
  static const String timingMarker = '[BONES_UI_TIMING] ';

  /// The separator of the candidate frames of a sleep call site recorded by
  /// the test tools (the CLI resolves them: the first outside `bones_ui`).
  static const String callSiteSeparator = ' <- ';

  /// The prefix of the line printed by the test tools when [failFast] is
  /// triggered: a parent CLI running shards stops the other shards.
  static const String failFastMarker = '[Bones_UI] FAIL-FAST> ';

  /// The `name` of the `<meta>` of the HTML template with the test file of
  /// the page (`{{testName}}`): see [runsWholeFile].
  static const String testFileMetaName = 'bones-ui-test-file';
}

/// The test files of a shard: [run] (passed to `package:test`) and, among
/// them, [whole] (run without runtime sharding). See [shardTestFiles].
typedef ShardTestFiles = ({List<String> run, List<String> whole});

/// Splits the test [files] of a sharded run ([totalShards] > 1) for the
/// shard [shardIndex]:
///
/// - A file that uses `testMultipleUI` ([usesTestMultipleUI]) runs in every
///   shard: its entries are split at runtime ([shardPaths]), and a `testUI`
///   declared in it outside `testMultipleUI` runs only in the shard 0. (A
///   plain `test` declared there, outside any `testUI`, can't be skipped:
///   it runs in every shard.)
/// - Any other file runs whole in a single shard: they are split
///   ([shardAssignment], by order) among the shards, so their tests run
///   once.
///
/// Deterministic: every shard computes the same split.
ShardTestFiles shardTestFiles(
  List<String> files, {
  required bool Function(String file) usesTestMultipleUI,
  required int shardIndex,
  required int totalShards,
}) {
  if (totalShards <= 1) return (run: files.toList(), whole: files.toList());

  var wholeFiles = files.where((f) => !usesTestMultipleUI(f)).toList();
  var assignment = shardAssignment(wholeFiles, totalShards: totalShards);

  var mine = <String>{
    for (var i = 0; i < wholeFiles.length; ++i)
      if (assignment[i] == shardIndex) wholeFiles[i],
  };

  return (
    run: [
      for (var f in files)
        if (usesTestMultipleUI(f) || mine.contains(f)) f,
    ],
    whole: [
      for (var f in files)
        if (mine.contains(f)) f,
    ],
  );
}

/// Splits [paths] (the `testMultipleUI` entries, in declaration order) in
/// [totalShards] shards, returning the ones of [shardIndex], in their
/// original order.
///
/// Deterministic: every shard computes the same split.
/// - With [durationsMs] (measured durations by path), balanced by duration:
///   greedy, the longest first, each to the shard with the least total
///   (ties: the lowest shard index). A path without a measure takes the
///   average of the measured ones (`1` if none).
/// - Otherwise, by order: [totalShards] contiguous slices of (almost) the
///   same size.
///
/// A shard can be empty (more shards than paths).
List<String> shardPaths(
  List<String> paths, {
  required int shardIndex,
  required int totalShards,
  Map<String, int>? durationsMs,
}) {
  if (totalShards <= 1) return paths.toList();
  if (shardIndex < 0 || shardIndex >= totalShards) {
    throw RangeError.range(shardIndex, 0, totalShards - 1, 'shardIndex');
  }

  var assignment = shardAssignment(
    paths,
    totalShards: totalShards,
    durationsMs: durationsMs,
  );

  return [
    for (var i = 0; i < paths.length; ++i)
      if (assignment[i] == shardIndex) paths[i],
  ];
}

/// The shard index of each of [paths] (same order). See [shardPaths].
List<int> shardAssignment(
  List<String> paths, {
  required int totalShards,
  Map<String, int>? durationsMs,
}) {
  var n = paths.length;
  if (totalShards <= 1) return List.filled(n, 0);

  var measured = durationsMs == null
      ? const <int>[]
      : [
          for (var p in paths)
            if (durationsMs[p] case var ms? when ms >= 0) ms,
        ];

  if (measured.isEmpty) {
    // By order: contiguous slices, the first `n % totalShards` ones with one
    // more path.
    var base = n ~/ totalShards;
    var extra = n % totalShards;
    var assignment = <int>[];
    for (var shard = 0; shard < totalShards; ++shard) {
      var size = base + (shard < extra ? 1 : 0);
      assignment.addAll(List.filled(size, shard));
    }
    return assignment;
  }

  var average = measured.reduce((a, b) => a + b) ~/ measured.length;
  if (average < 1) average = 1;

  int weightOf(int i) => durationsMs![paths[i]] ?? average;

  // The longest first (ties: the declaration order), for a stable result.
  var order = List.generate(n, (i) => i)
    ..sort((a, b) {
      var cmp = weightOf(b).compareTo(weightOf(a));
      return cmp != 0 ? cmp : a.compareTo(b);
    });

  var totals = List.filled(totalShards, 0);
  var assignment = List.filled(n, 0);

  for (var i in order) {
    var shard = 0;
    for (var s = 1; s < totalShards; ++s) {
      if (totals[s] < totals[shard]) shard = s;
    }
    assignment[i] = shard;
    totals[shard] += weightOf(i);
  }

  return assignment;
}
