import 'bones_ui_test_config.dart';

/// The `bones_ui test` options that are not `dart test` options: extracted
/// from the arguments ([parse]) before the rest goes to `package:test`.
class BonesUITestOptions {
  /// `--full-build`: the full `build_runner` build (with the DDC
  /// entrypoints), instead of the test-only build.
  final bool fullBuild;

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

  /// `--total-shards N` and `--shard-index i`: runs the shard `i` of the
  /// `testMultipleUI` entries.
  final int totalShards;
  final int shardIndex;

  /// `--concurrency N` (`-j N`): runs `N` shards in parallel (child runs of
  /// the same precompiled suites, each with its own browser).
  final int concurrency;

  /// `--auto-wait`: see `testUI(autoWait:)`.
  final bool autoWait;

  /// `--sleep-scale <x>`: scales the fixed sleeps (`testUISleep`).
  final double sleepScale;

  /// `--fail-fast`: after the first failed test, the remaining `testUI`s are
  /// skipped (and, with `--concurrency`, the other shards stopped).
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

  /// The other arguments: for `package:test`.
  final List<String> remainingArgs;

  /// The errors of the arguments (invalid values).
  final List<String> errors;

  BonesUITestOptions._({
    required this.fullBuild,
    required this.compileDir,
    required this.dart2jsOpt,
    required this.compiler,
    required this.precompileOnly,
    required this.precompiled,
    required this.totalShards,
    required this.shardIndex,
    required this.concurrency,
    required this.autoWait,
    required this.sleepScale,
    required this.failFast,
    required this.timingFile,
    required this.reportDir,
    required this.shardReportFile,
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

    var fullBuild = flag('--full-build');
    var compileDir = option(['--compile-dir']);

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
    var precompileOnly = option(['--precompile-only']);
    var precompiled = option(['--precompiled']);
    var totalShards = intOption(['--total-shards'], 1, min: 1);
    var shardIndex = intOption(['--shard-index'], 0);
    if (shardIndex >= totalShards) {
      errors.add('`--shard-index` must be less than `--total-shards`.');
      shardIndex = 0;
    }

    var concurrency = intOption(['--concurrency', '-j'], 1, min: 1);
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
    var timingFile = option(['--timing-file']);
    var reportDir = option(['--report-dir']);
    var shardReportFile = option(['--bones-ui-shard-report']);

    if (precompileOnly != null && precompiled != null) {
      errors.add('Use `--precompile-only` or `--precompiled`, not both.');
    }

    return BonesUITestOptions._(
      fullBuild: fullBuild,
      compileDir: compileDir,
      dart2jsOpt: dart2jsOpt,
      compiler: compiler?.trim().toLowerCase(),
      precompileOnly: precompileOnly,
      precompiled: precompiled,
      totalShards: totalShards,
      shardIndex: shardIndex,
      concurrency: concurrency,
      autoWait: autoWait,
      sleepScale: sleepScale,
      failFast: failFast,
      timingFile: timingFile,
      reportDir: reportDir,
      shardReportFile: shardReportFile,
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

  /// The arguments of the shard child run [index] of [concurrency]: the
  /// [baseArgs] (the `dart test` ones), the browser options, and the
  /// [precompiledDir].
  List<String> childArgs({
    required List<String> baseArgs,
    required int index,
    required String precompiledDir,
    required String shardReportFile,
    String? logDir,
  }) => [
    ...baseArgs,
    '--precompiled',
    precompiledDir,
    '--total-shards',
    '$concurrency',
    '--shard-index',
    '$index',
    '--bones-ui-shard-report',
    shardReportFile,
    if (autoWait) '--auto-wait',
    if (sleepScale != 1) ...['--sleep-scale', '$sleepScale'],
    if (failFast) '--fail-fast',
    if (timingFile != null) ...['--timing-file', timingFile!],
    if (logDir != null) ...['--log-dir', logDir],
  ];
}
