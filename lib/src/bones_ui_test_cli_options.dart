import 'dart:convert';

import 'package:path/path.dart' as pack_path;

import 'bones_ui_test_config.dart';

/// The `bones_ui test` options that are not `dart test` options: extracted
/// from the arguments ([parse]) before the rest goes to `package:test`.
class BonesUITestOptions {
  /// `--full-build`: the full `build_runner` build (with the DDC
  /// entrypoints), instead of the test-only build.
  final bool fullBuild;

  /// `--force-build`: builds even if the build inputs of a kept compile
  /// directory are unchanged (an input the hash doesn't see).
  final bool forceBuild;

  /// `--compile-dir <dir>`: a compile directory kept between runs (rebuilt
  /// only when the build inputs change).
  final String? compileDir;

  /// `--dart2js-opt O0..O4`: the `dart2js` optimization level (`-O<n>`).
  final String? dart2jsOpt;

  /// `--compiler <name>`: only `dart2js` is supported (`package:test` has no
  /// DDC compiler for browser tests).
  final String? compiler;

  /// `--precompile-only <dir>`: builds and compiles the suites to `<dir>`,
  /// without running them.
  final String? precompileOnly;

  /// `--precompiled <dir>`: runs the suites precompiled in `<dir>`
  /// (`--precompile-only`), without building or compiling.
  final String? precompiled;

  /// `--total-shards N` and `--shard-index i`: runs the shard `i` (see
  /// `shardTestFiles` and `testMultipleUI`).
  final int totalShards;
  final int shardIndex;

  /// `--parallel-shards N`: runs `N` shards in parallel (child runs of the
  /// same precompiled suites, each with its own browser).
  ///
  /// Not `-j`/`--concurrency`: those stay the `dart test` option (test
  /// files in parallel), passed through to `package:test`.
  final int parallelShards;

  /// `--auto-wait`: see `testUI(autoWait:)`.
  final bool autoWait;

  /// `--sleep-scale <x>`: scales the fixed sleeps (`testUISleep`).
  final double sleepScale;

  /// `--fail-fast`: after the first failed test, the run stops: the
  /// remaining `testUI`s of the test file are skipped, `package:test`'s own
  /// `--fail-fast` (passed through) stops the remaining test files, and,
  /// with `--parallel-shards`, the other shards are stopped.
  final bool failFast;

  /// `--timing-file <json>`: a previous timing report, to balance the shards
  /// by duration.
  final String? timingFile;

  /// `--report-dir <dir>`: where to write the timing report
  /// (`bones_ui_timing_report.json` and `.md`).
  final String? reportDir;

  /// Internal (`--bones-ui-shard-report <file>`): a shard child run writes
  /// its timing report there, for the parent to merge.
  final String? shardReportFile;

  /// Internal (`--bones-ui-file-reporters <json>`): the file reporters of a
  /// shard child run (`{reporter: path}`), replacing the user's ones: the
  /// parent gives each shard its own files (the shards would otherwise all
  /// write the same file) and merges them after the run.
  final Map<String, String>? shardFileReporters;

  /// The other arguments: for `package:test`.
  final List<String> remainingArgs;

  /// The errors of the arguments (invalid values).
  final List<String> errors;

  BonesUITestOptions._({
    required this.fullBuild,
    required this.forceBuild,
    required this.compileDir,
    required this.dart2jsOpt,
    required this.compiler,
    required this.precompileOnly,
    required this.precompiled,
    required this.totalShards,
    required this.shardIndex,
    required this.parallelShards,
    required this.autoWait,
    required this.sleepScale,
    required this.failFast,
    required this.timingFile,
    required this.reportDir,
    required this.shardReportFile,
    required this.shardFileReporters,
    required this.remainingArgs,
    required this.errors,
  });

  /// Extracts the options from [args] (`--opt value` or `--opt=value`).
  factory BonesUITestOptions.parse(List<String> args) {
    var rest = args.toList();
    var errors = <String>[];

    bool flag(String name) {
      var found = false;
      while (rest.remove(name)) {
        found = true;
      }
      return found;
    }

    String? option(List<String> names) {
      String? value;
      for (var i = 0; i < rest.length; ++i) {
        var arg = rest[i];
        for (var name in names) {
          if (arg == name) {
            if (i + 1 >= rest.length) {
              errors.add('Missing value for `$name`.');
              rest.removeAt(i);
            } else {
              value = rest[i + 1];
              rest.removeRange(i, i + 2);
            }
            --i;
            break;
          } else if (arg.startsWith('$name=')) {
            value = arg.substring(name.length + 1);
            rest.removeAt(i);
            --i;
            break;
          }
        }
      }
      return value;
    }

    int intOption(List<String> names, int def, {int min = 0}) {
      var s = option(names);
      if (s == null) return def;
      var n = int.tryParse(s.trim());
      if (n == null || n < min) {
        errors.add('Invalid `${names.first}`: $s');
        return def;
      }
      return n;
    }

    /// A path option, absolute (and normalized): resolved now, against the
    /// current directory of the parse (the project). `package:test` resolves
    /// some paths later, while a suite loads with the current directory
    /// switched to the compile directory (`BonesUIPlatform.load`): a
    /// relative `--precompiled build/ui` was then resolved inside the
    /// compile directory, and a relative `--report-dir` could land in a
    /// temporary directory. An empty value (`--report-dir=`) is an error, and
    /// the option is then unset: `absolute('')` would be the current
    /// directory, and an empty path used as is crashes late (e.g.
    /// `Directory('').createSync` after the whole run).
    String? pathOption(List<String> names) {
      var value = option(names)?.trim();
      if (value == null) return null;
      if (value.isEmpty) {
        errors.add('Empty path for `${names.first}`.');
        return null;
      }
      return pack_path.normalize(pack_path.absolute(value));
    }

    var fullBuild = flag('--full-build');
    var forceBuild = flag('--force-build');
    var compileDir = pathOption(['--compile-dir']);

    var dart2jsOpt = option(['--dart2js-opt']);
    if (dart2jsOpt != null) {
      dart2jsOpt = dart2jsOpt.trim().toUpperCase();
      if (!dart2jsOpt.startsWith('O')) dart2jsOpt = 'O$dart2jsOpt';
      if (!RegExp(r'^O[0-4]$').hasMatch(dart2jsOpt)) {
        errors.add('Invalid `--dart2js-opt` (O0..O4): $dart2jsOpt');
        dart2jsOpt = null;
      }
    }

    var compiler = option(['--compiler']);
    var precompileOnly = pathOption(['--precompile-only']);
    var precompiled = pathOption(['--precompiled']);
    var totalShards = intOption(['--total-shards'], 1, min: 1);
    var shardIndex = intOption(['--shard-index'], 0);
    if (shardIndex >= totalShards) {
      errors.add('`--shard-index` must be less than `--total-shards`.');
      shardIndex = 0;
    }

    var parallelShards = intOption(['--parallel-shards'], 1, min: 1);
    var autoWait = flag('--auto-wait');

    var sleepScale = 1.0;
    var sleepScaleStr = option(['--sleep-scale']);
    if (sleepScaleStr != null) {
      var scale = double.tryParse(sleepScaleStr.trim());
      if (scale == null || scale < 0) {
        errors.add('Invalid `--sleep-scale`: $sleepScaleStr');
      } else {
        sleepScale = scale;
      }
    }

    var failFast = flag('--fail-fast');
    var timingFile = pathOption(['--timing-file']);
    var reportDir = pathOption(['--report-dir']);
    var shardReportFile = pathOption(['--bones-ui-shard-report']);

    Map<String, String>? shardFileReporters;
    var shardFileReportersJson = option(['--bones-ui-file-reporters']);
    if (shardFileReportersJson != null) {
      try {
        shardFileReporters = (jsonDecode(shardFileReportersJson) as Map).map(
          (k, v) => MapEntry('$k', '$v'),
        );
      } catch (_) {
        errors.add(
          'Invalid `--bones-ui-file-reporters`: $shardFileReportersJson',
        );
      }
    }

    if (precompileOnly != null && precompiled != null) {
      errors.add('Use `--precompile-only` or `--precompiled`, not both.');
    }

    // `--precompile-only` doesn't run the tests: running shards with it would
    // contradict it.
    if (precompileOnly != null && parallelShards > 1) {
      errors.add('Use `--precompile-only` or `--parallel-shards`, not both.');
    }

    if (parallelShards > 1 && totalShards > 1) {
      errors.add(
        'Use `--parallel-shards` or `--total-shards`/`--shard-index`, not '
        'both.',
      );
    }

    return BonesUITestOptions._(
      fullBuild: fullBuild,
      forceBuild: forceBuild,
      compileDir: compileDir,
      dart2jsOpt: dart2jsOpt,
      compiler: compiler?.trim().toLowerCase(),
      precompileOnly: precompileOnly,
      precompiled: precompiled,
      totalShards: totalShards,
      shardIndex: shardIndex,
      parallelShards: parallelShards,
      autoWait: autoWait,
      sleepScale: sleepScale,
      failFast: failFast,
      timingFile: timingFile,
      reportDir: reportDir,
      shardReportFile: shardReportFile,
      shardFileReporters: shardFileReporters,
      remainingArgs: rest,
      errors: errors,
    );
  }

  /// Whether a `--compiler` other than `dart2js` was asked.
  bool get isUnsupportedCompiler => compiler != null && compiler != 'dart2js';

  /// The extra `dart2js` arguments of these options (`-O<n>`).
  List<String> get dart2jsExtraArgs => [if (dart2jsOpt != null) '-$dart2jsOpt'];

  /// The compile directory kept between runs (not deleted at the end): the
  /// `--precompiled`, `--precompile-only` or `--compile-dir` one.
  String? get keptCompileDir => precompiled ?? precompileOnly ?? compileDir;

  /// The [BonesUITestConfig] for the browser (without the durations of the
  /// [timingFile], read by the runner).
  BonesUITestConfig toTestConfig() => BonesUITestConfig(
    shardIndex: shardIndex,
    totalShards: totalShards,
    sleepScale: sleepScale,
    autoWait: autoWait,
    failFast: failFast,
    report: true,
  );

  /// The arguments of the shard child run [index] of [parallelShards]: the
  /// [baseArgs] (the `dart test` ones, without their `--file-reporter`:
  /// replaced by the shard's own [fileReporters], and without their
  /// `--coverage`: replaced by the shard's own [coverageDir]), the browser
  /// options, and the [precompiledDir].
  List<String> childArgs({
    required List<String> baseArgs,
    required int index,
    required String precompiledDir,
    required String shardReportFile,
    required Map<String, String> fileReporters,
    String? logDir,
    String? coverageDir,
  }) => [
    ...withoutCoverageArgs(withoutFileReporterArgs(baseArgs)),
    // Its own directory: the shards would overwrite each other's coverage
    // files (named by the test file, and a `testMultipleUI` file runs in
    // every shard).
    if (coverageDir != null) ...['--coverage', coverageDir],
    '--precompiled',
    precompiledDir,
    '--total-shards',
    '$parallelShards',
    '--shard-index',
    '$index',
    '--bones-ui-shard-report',
    shardReportFile,
    // Always passed (even empty): the child then ignores the file reporters
    // of the configuration files, which name the parent's (shared) files.
    '--bones-ui-file-reporters',
    jsonEncode(fileReporters),
    if (autoWait) '--auto-wait',
    if (sleepScale != 1) ...['--sleep-scale', '$sleepScale'],
    if (failFast) '--fail-fast',
    if (timingFile != null) ...['--timing-file', timingFile!],
    if (logDir != null) ...['--log-dir', logDir],
  ];

  /// [args] without the `--file-reporter <r:path>` (or `--file-reporter=`)
  /// arguments: a shard child run gets its own file reporters
  /// ([childArgs]).
  static List<String> withoutFileReporterArgs(List<String> args) =>
      _withoutOptionArgs(args, '--file-reporter');

  /// [args] without the `--coverage <dir>` (or `--coverage=`) arguments: a
  /// shard child run gets its own coverage directory ([childArgs]).
  static List<String> withoutCoverageArgs(List<String> args) =>
      _withoutOptionArgs(args, '--coverage');

  /// [args] without the option [name] and its value (`<name> <value>` or
  /// `<name>=<value>`). Used by [withoutFileReporterArgs] and
  /// [withoutCoverageArgs].
  static List<String> _withoutOptionArgs(List<String> args, String name) {
    var out = <String>[];
    for (var i = 0; i < args.length; ++i) {
      var arg = args[i];
      if (arg == name) {
        ++i; // Its value.
        continue;
      }
      if (arg.startsWith('$name=')) continue;
      out.add(arg);
    }
    return out;
  }

  /// The file of the reporter [reporter] of the shard [index] in
  /// [shardsDir]: written by that shard, then appended by the parent to the
  /// user's file of that reporter (the shards in order).
  static String shardFileReporterPath(
    String shardsDir,
    String reporter,
    int index,
  ) => pack_path.join(shardsDir, 'shard_$index.reporter_$reporter.out');
}
