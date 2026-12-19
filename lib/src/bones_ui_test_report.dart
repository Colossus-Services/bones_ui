import 'dart:convert';

import 'bones_ui_test_config.dart';

/// The timing of a test of a `testUI` ([TestUITiming]).
class TestTiming {
  final String name;

  /// The duration in ms (`setUp` to `tearDown`).
  final int ms;

  /// `success`, `failure`, `error` or `skipped`.
  final String result;

  const TestTiming(this.name, this.ms, this.result);

  factory TestTiming.fromJson(Map<Object?, Object?> json) => TestTiming(
    '${json['name'] ?? ''}',
    _asInt(json['ms']),
    '${json['result'] ?? ''}',
  );

  Map<String, Object?> toJson() => {'name': name, 'ms': ms, 'result': result};
}

/// The total of the fixed sleeps (`testUISleep`) of a call site.
class SleepSiteTiming {
  /// The call site: the first stack frame outside the test tools.
  final String site;

  final int count;

  /// The total slept, in ms (after the sleep scale).
  final int ms;

  const SleepSiteTiming(this.site, this.count, this.ms);

  factory SleepSiteTiming.fromJson(Map<Object?, Object?> json) =>
      SleepSiteTiming(
        '${json['site'] ?? ''}',
        _asInt(json['count']),
        _asInt(json['ms']),
      );

  Map<String, Object?> toJson() => {'site': site, 'count': count, 'ms': ms};
}

/// The timing of a `testUI` (usually a `testMultipleUI` entry, a file),
/// recorded by the test tools in the browser (one [toJson] line printed
/// after [BonesUITestConfig.timingMarker]).
class TestUITiming {
  /// The `testMultipleUI` path, or the `testUI` name (a `testUI` not in a
  /// `testMultipleUI`).
  final String path;

  /// The `testUI` name.
  final String name;

  /// The duration in ms (`setUpAll` to `tearDownAll`).
  final int ms;

  /// The shard label (`[s1/3]`), or empty.
  final String shard;

  final List<TestTiming> tests;

  final List<SleepSiteTiming> sleeps;

  /// The auto-waits: their count, total ms and how many timed out.
  final int autoWaitCount;
  final int autoWaitMs;
  final int autoWaitTimeouts;

  const TestUITiming({
    required this.path,
    required this.name,
    required this.ms,
    this.shard = '',
    this.tests = const [],
    this.sleeps = const [],
    this.autoWaitCount = 0,
    this.autoWaitMs = 0,
    this.autoWaitTimeouts = 0,
  });

  /// The total of the fixed sleeps.
  int get sleepMs => sleeps.fold(0, (s, e) => s + e.ms);

  bool get failed =>
      tests.any((t) => t.result == 'failure' || t.result == 'error');

  factory TestUITiming.fromJson(Map<Object?, Object?> json) {
    var tests = json['tests'];
    var sleeps = json['sleeps'];
    var autoWait = json['autoWait'];
    var autoWaitMap = autoWait is Map ? autoWait : const {};

    return TestUITiming(
      path: '${json['path'] ?? ''}',
      name: '${json['name'] ?? ''}',
      ms: _asInt(json['ms']),
      shard: '${json['shard'] ?? ''}',
      tests: tests is List
          ? tests.whereType<Map>().map(TestTiming.fromJson).toList()
          : const [],
      sleeps: sleeps is List
          ? sleeps.whereType<Map>().map(SleepSiteTiming.fromJson).toList()
          : const [],
      autoWaitCount: _asInt(autoWaitMap['count']),
      autoWaitMs: _asInt(autoWaitMap['ms']),
      autoWaitTimeouts: _asInt(autoWaitMap['timeouts']),
    );
  }

  Map<String, Object?> toJson() => {
    'type': 'testui',
    'path': path,
    'name': name,
    'ms': ms,
    if (shard.isNotEmpty) 'shard': shard,
    'tests': tests.map((e) => e.toJson()).toList(),
    'sleeps': sleeps.map((e) => e.toJson()).toList(),
    'autoWait': {
      'count': autoWaitCount,
      'ms': autoWaitMs,
      'timeouts': autoWaitTimeouts,
    },
  };

  /// Parses a printed record line ([BonesUITestConfig.timingMarker] + JSON).
  /// Returns `null` if [line] is not a record.
  static TestUITiming? parseRecordLine(String line) {
    var idx = line.indexOf(BonesUITestConfig.timingMarker);
    if (idx < 0) return null;

    var json = line.substring(idx + BonesUITestConfig.timingMarker.length);
    try {
      var map = jsonDecode(json.trim());
      if (map is Map && map['type'] == 'testui') {
        return TestUITiming.fromJson(map);
      }
    } catch (_) {}
    return null;
  }
}

/// The report of a `bones_ui test` run: the compile phases and the
/// [TestUITiming]s (merged across shards). Written as
/// `bones_ui_timing_report.json` ([toJson]) and `.md` ([toMarkdown]), and
/// read by `--timing-file` ([durationsByPath]).
class BonesUITestTimingReport {
  /// The duration of each phase (`build`, `precompile`, `tests`, `total`),
  /// in ms.
  final Map<String, int> phasesMs;

  final List<TestUITiming> files;

  BonesUITestTimingReport({
    Map<String, int>? phasesMs,
    List<TestUITiming>? files,
  }) : phasesMs = phasesMs ?? {},
       files = files ?? [];

  factory BonesUITestTimingReport.fromJson(Map<Object?, Object?> json) {
    var phases = json['phasesMs'];
    var files = json['files'];
    return BonesUITestTimingReport(
      phasesMs: phases is Map
          ? {for (var e in phases.entries) '${e.key}': _asInt(e.value)}
          : {},
      files: files is List
          ? files.whereType<Map>().map(TestUITiming.fromJson).toList()
          : [],
    );
  }

  /// Merges the reports of shards: their files, and each phase's longest
  /// duration (the shards run in parallel).
  factory BonesUITestTimingReport.merge(
    Iterable<BonesUITestTimingReport> reports, {
    Map<String, int>? phasesMs,
  }) {
    var merged = BonesUITestTimingReport();
    for (var r in reports) {
      merged.files.addAll(r.files);
      for (var e in r.phasesMs.entries) {
        var prev = merged.phasesMs[e.key];
        if (prev == null || e.value > prev) merged.phasesMs[e.key] = e.value;
      }
    }
    if (phasesMs != null) merged.phasesMs.addAll(phasesMs);
    return merged;
  }

  /// The fixed sleeps by call site, all files merged, the longest first.
  List<SleepSiteTiming> get sleepSites {
    var counts = <String, int>{};
    var totals = <String, int>{};
    for (var f in files) {
      for (var s in f.sleeps) {
        counts[s.site] = (counts[s.site] ?? 0) + s.count;
        totals[s.site] = (totals[s.site] ?? 0) + s.ms;
      }
    }
    return [
      for (var site in totals.keys)
        SleepSiteTiming(site, counts[site]!, totals[site]!),
    ]..sort((a, b) => b.ms.compareTo(a.ms));
  }

  int get totalSleepMs => files.fold(0, (s, f) => s + f.sleepMs);

  int get totalSleepCount =>
      files.fold(0, (s, f) => s + f.sleeps.fold(0, (s2, e) => s2 + e.count));

  /// The duration of each file ([TestUITiming.path]): the input of the shard
  /// balancing (`--timing-file`).
  Map<String, int> durationsByPath() {
    var durations = <String, int>{};
    for (var f in files) {
      durations[f.path] = (durations[f.path] ?? 0) + f.ms;
    }
    return durations;
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'phasesMs': phasesMs,
    'totalSleepMs': totalSleepMs,
    'totalSleepCount': totalSleepCount,
    'files': files.map((e) => e.toJson()).toList(),
    'sleepSites': sleepSites.map((e) => e.toJson()).toList(),
  };

  String toJsonEncoded() =>
      const JsonEncoder.withIndent('  ').convert(toJson());

  /// A Markdown summary: the phases, the slowest files and tests, and the
  /// top fixed sleep call sites.
  String toMarkdown({int top = 20}) {
    var out = StringBuffer('# Bones_UI test timing report\n\n');

    if (phasesMs.isNotEmpty) {
      out.writeln('## Phases\n');
      out.writeln('| Phase | Time |');
      out.writeln('|---|---:|');
      for (var e in phasesMs.entries) {
        out.writeln('| ${e.key} | ${_formatMs(e.value)} |');
      }
      out.writeln();
    }

    var slowestFiles = files.toList()..sort((a, b) => b.ms.compareTo(a.ms));
    out.writeln('## Slowest files\n');
    out.writeln('| File | Shard | Time | Sleeps | Tests | Failed |');
    out.writeln('|---|---|---:|---:|---:|---|');
    for (var f in slowestFiles.take(top)) {
      out.writeln(
        '| ${_md(f.path)} | ${f.shard} | ${_formatMs(f.ms)} | '
        '${_formatMs(f.sleepMs)} | ${f.tests.length} | '
        '${f.failed ? 'yes' : ''} |',
      );
    }
    out.writeln();

    var tests = [
      for (var f in files)
        for (var t in f.tests) (f, t),
    ]..sort((a, b) => b.$2.ms.compareTo(a.$2.ms));

    out.writeln('## Slowest tests\n');
    out.writeln('| Test | File | Time | Result |');
    out.writeln('|---|---|---:|---|');
    for (var (f, t) in tests.take(top)) {
      out.writeln(
        '| ${_md(t.name)} | ${_md(f.path)} | ${_formatMs(t.ms)} | '
        '${t.result} |',
      );
    }
    out.writeln();

    out.writeln(
      '## Top fixed sleep sites\n\n'
      'Total: ${_formatMs(totalSleepMs)} in $totalSleepCount sleeps.\n',
    );
    out.writeln('| Call site | Count | Total |');
    out.writeln('|---|---:|---:|');
    for (var s in sleepSites.take(top)) {
      out.writeln('| ${_md(s.site)} | ${s.count} | ${_formatMs(s.ms)} |');
    }

    return out.toString();
  }

  /// A short console summary (the slowest files and sleep sites).
  List<String> summaryLines({int top = 5}) {
    var slowestFiles = files.toList()..sort((a, b) => b.ms.compareTo(a.ms));
    return [
      for (var e in phasesMs.entries) '» ${e.key}: ${_formatMs(e.value)}',
      '» Fixed sleeps: ${_formatMs(totalSleepMs)} ($totalSleepCount calls)',
      if (slowestFiles.isNotEmpty) 'Slowest files:',
      for (var f in slowestFiles.take(top))
        '  ${_formatMs(f.ms).padLeft(8)}  ${f.path} ${f.shard}',
      if (sleepSites.isNotEmpty) 'Top sleep sites:',
      for (var s in sleepSites.take(top))
        '  ${_formatMs(s.ms).padLeft(8)}  ${s.count}x ${s.site}',
    ];
  }

  static String _md(String s) => s.replaceAll('|', r'\|');

  static String _formatMs(int ms) =>
      ms >= 1000 ? '${(ms / 1000).toStringAsFixed(1)} s' : '$ms ms';
}

int _asInt(Object? o) => o is num ? o.toInt() : int.tryParse('$o') ?? 0;
