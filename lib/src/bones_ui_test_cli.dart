import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bones_ui/src/bones_ui.dart';
import 'package:collection/collection.dart';
import 'package:path/path.dart' as pack_path;
import 'package:stack_trace/stack_trace.dart';
import 'package:test/src/runner/browser/platform.dart'; // ignore: implementation_imports
import 'package:test/src/runner/executable_settings.dart'; // ignore: implementation_imports
import 'package:test/test.dart';
import 'package:test_api/src/backend/runtime.dart'; // ignore: implementation_imports
import 'package:test_api/src/backend/suite_platform.dart'; // ignore: implementation_imports
// ignore: implementation_imports
import 'package:test_core/src/executable.dart' as test_executable;
import 'package:test_core/src/runner/configuration.dart'; // ignore: implementation_imports
import 'package:test_core/src/runner/hack_register_platform.dart'; // ignore: implementation_imports
import 'package:test_core/src/runner/platform.dart'; // ignore: implementation_imports
import 'package:test_core/src/runner/plugin/customizable_platform.dart'; // ignore: implementation_imports
import 'package:test_core/src/runner/runner_suite.dart'; // ignore: implementation_imports
import 'package:test_core/src/runner/suite.dart'; // ignore: implementation_imports
import 'package:test_core/src/util/stack_trace_mapper.dart'; // ignore: implementation_imports
import 'package:yaml/src/yaml_node.dart'; // ignore: implementation_imports
import 'package:yaml/yaml.dart' show loadYaml;

import 'bones_ui_test_cli_build.dart';
import 'bones_ui_test_cli_options.dart';
import 'bones_ui_test_config.dart';
import 'bones_ui_test_report.dart';

export 'bones_ui_test_cli_build.dart';
export 'bones_ui_test_cli_options.dart';
export 'bones_ui_test_config.dart';
export 'bones_ui_test_report.dart';

const bonesUiTestCliTitle = 'Bones_UI/${BonesUI.version} - Test Tool';

/// Prints the Bones_UI Test CLI title.
void printTestCliTitle({
  bool showDartVersion = true,
  bool showOSVersion = true,
  String? testPlatform,
}) {
  var dartVersion = Platform.version;
  var os = Platform.operatingSystem;
  var osVer = Platform.operatingSystemVersion;

  var lines = [
    bonesUiTestCliTitle,
    if (showDartVersion) '» Dart: $dartVersion',
    if (showOSVersion) '» OS: $os/$osVer',
    if (testPlatform != null && testPlatform.isNotEmpty)
      '» Platform: $testPlatform',
  ];

  printBox(lines);
}

void printBox(List lines) {
  print(
    '╔═══════════════════════════════════════════════════════════════════════════════\n'
    '${lines.map((l) => '║ $l\n').join()}'
    '╚═══════════════════════════════════════════════════════════════════════════════',
  );
}

bool isJustHelpArgs(List<String> args) =>
    args.length == 1 && (args[0] == '-h' || args[0] == '--help');

Future<void> main([List<String> args = const <String>[]]) async {
  if (isJustHelpArgs(args)) {
    printTestCliTitle();
    BonesUITestRunner().showHelp();
    return;
  }

  BonesUITestRunner bonesUITestRunner;

  try {
    bonesUITestRunner = BonesUITestRunner(args: args);
  } catch (e) {
    print('** ERROR Parsing Bones_UI Test Tool ARGS: $args');
    print('-- See `bones_ui test -h` OR `dart test -h` for test parameters.');
    print(e);
    exit(1);
  }

  printTestCliTitle(testPlatform: bonesUITestRunner.platform);

  await bonesUITestRunner.execute();
}

/// A Bones_UI test runner.
class BonesUITestRunner {
  final BonesUICompiler bonesUICompiler;

  /// The Bones_UI test config file. Default: `bones_ui_test_config.yaml`
  ///
  /// Lazy: resolving it in the constructor would create the temporary
  /// compile directory ([BonesUICompiler.compileDir]) before the options are
  /// checked, and an invalid run would leak it.
  late final File bonesUiTestConfigFile = File(
    pack_path.join(
      bonesUICompileDir.path,
      _withShardSuffix(_bonesUITestConfigFileName, options),
    ),
  );

  /// The file name of [bonesUiTestConfigFile] (without the shard suffix).
  final String _bonesUITestConfigFileName;

  /// The Bones_UI test template HTML file. Default: `bones_ui_test.html.tpl`
  final String bonesUITestTemplateFileName;

  /// The original arguments.
  final List<String> args;

  /// [fileName] with the shard (`a.html.tpl` -> `a.s1.html.tpl`) when
  /// [options] is a shard, for the per-shard files of a shared compile
  /// directory.
  static String _withShardSuffix(String fileName, BonesUITestOptions options) {
    if (options.totalShards <= 1) return fileName;
    var idx = fileName.indexOf('.');
    var suffix = '.s${options.shardIndex + 1}';
    return idx < 0
        ? '$fileName$suffix'
        : '${fileName.substring(0, idx)}$suffix${fileName.substring(idx)}';
  }

  /// The parsed test arguments.
  late final Configuration parsedArgs;

  /// Returns `true` if `--show-ui` was passed.
  late final bool showUI;

  /// If defined, enables/disables deferred libraries.
  /// - If `false` (disabled), it passes the argument `--disable-program-split` to the `dart2js` compiler.
  /// - If `true` (enabled), it forces the removal of the argument `--disable-program-split` from `--dart2js-args`.
  /// - If `null`, it uses the default behavior of the test compiler (deferred libraries enabled).
  late final bool? enableDeferredLibraries;

  /// The [Directory] to save the test logs and reports.
  late final Directory? logDirectory;

  Directory get bonesUICompileDir => bonesUICompiler.compileDir;

  /// The build output in the compile directory
  /// ([BonesUICompiler.outputDir]): the served root and precompiled layout.
  Directory get bonesUIOutputDir => bonesUICompiler.outputDir;

  File get bonesUITestTemplateFile =>
      File(pack_path.join(bonesUICompileDir.path, bonesUITestTemplateFileName));

  /// The `bones_ui test` options (not `dart test` ones).
  final BonesUITestOptions options;

  /// The `dart test` arguments: [args] without the [options] and the
  /// `bones_ui test` flags (`--show-ui`, `--log-dir`, ...).
  late final List<String> packageTestArgs;

  BonesUITestRunner({
    List<String>? args,
    Directory? compileDir,
    String bonesUITestConfigFileName = 'bones_ui_test_config.yaml',
    String bonesUITestTemplateFileName = 'bones_ui_test.html.tpl',
  }) : this._(
         args ?? <String>[],
         BonesUITestOptions.parse(args ?? <String>[]),
         compileDir,
         bonesUITestConfigFileName,
         bonesUITestTemplateFileName,
       );

  BonesUITestRunner._(
    this.args,
    this.options,
    Directory? compileDir,
    this._bonesUITestConfigFileName,
    String bonesUITestTemplateFileName,
  ) : bonesUICompiler = BonesUICompiler(
        compileDir:
            compileDir ??
            (options.keptCompileDir != null
                ? Directory(options.keptCompileDir!)
                : null),
        // Only a directory of the arguments is kept: a `compileDir`
        // parameter is deleted by `close`, as before.
        keepCompileDir: compileDir == null && options.keptCompileDir != null,
      ),
      // A shard has its own template and config (its own test config): the
      // shards share the (precompiled) compile directory.
      bonesUITestTemplateFileName = _withShardSuffix(
        bonesUITestTemplateFileName,
        options,
      ) {
    var args = options.remainingArgs.toList();

    var argHeadless = args.remove('--headless');
    var argShowUI = args.remove('--show-ui');

    var argEnableDeferredLibraries =
        args.remove('--enable-deferred-libraries') ||
        args.remove('--enable-deferred-library');
    var argDisableDeferredLibraries =
        args.remove('--disable-deferred-libraries') ||
        args.remove('--disable-deferred-library');

    String? logDir;
    {
      var idx = args.indexOf('--log-dir');
      if (idx < 0) {
        idx = args.indexOf('--log-directory');
      }

      if (idx >= 0) {
        args.removeAt(idx);
        var dir = args.removeAt(idx).trim();
        // Check before normalizing: `normalize('')` is `.` (the current
        // directory), which used to be taken as the log directory.
        // Absolute: the current directory is the compile directory while a
        // suite loads (see `BonesUIPlatform.load`).
        if (dir.isNotEmpty) {
          logDir = pack_path.normalize(pack_path.absolute(dir));
        }
      }
    }

    showUI = argShowUI && !argHeadless;

    if (argDisableDeferredLibraries) {
      enableDeferredLibraries = false;
    } else if (argEnableDeferredLibraries) {
      enableDeferredLibraries = true;
    } else {
      //enableDeferredLibraries = null;

      // Disabled by default due issue:
      // https://github.com/dart-lang/test/issues/2088
      enableDeferredLibraries = false;
    }

    logDirectory = logDir != null ? Directory(logDir) : null;

    packageTestArgs = args;

    var configuration = args.isNotEmpty
        ? Configuration.parse(args)
        : Configuration.empty;

    try {
      if (File(configuration.configurationPath).existsSync()) {
        var fileConfiguration = Configuration.load(
          configuration.configurationPath,
        );

        configuration = fileConfiguration.merge(configuration);
      }
    } catch (_) {}

    parsedArgs = configuration;

    // Absolute now (against the project, the current directory): they are
    // read after the run ([_readTestEvents]) and merged
    // ([_mergeShardFileReporters]), and must not depend on the current
    // directory then (see `BonesUIPlatform.load`).
    fileReporters = (options.shardFileReporters ?? configuration.fileReporters)
        .map(
          (reporter, path) =>
              MapEntry(reporter, pack_path.normalize(pack_path.absolute(path))),
        );
  }

  /// Returns `true` if running the browser in headless mode.
  /// - Options `--show-ui` and `--pause-after-load` will deativate `headless` mode.
  /// - See [showUI].
  bool get headless => !showUI && !pauseAfterLoad;

  /// Returns `true` if in debug mode.
  bool get debug => parsedArgs.debug;

  /// Returns `trur` if `--pause-after-load` was passed.
  bool get pauseAfterLoad => parsedArgs.pauseAfterLoad;

  /// The parsed `--platform` parameter.
  String? get parsedArgsPlatform =>
      parsedArgs.suiteDefaults.runtimes.firstOrNull;

  /// The selected platform to run the tests.
  String get platform {
    var parsedPlatform = parsedArgsPlatform;
    return _isValidPlatform(parsedPlatform) ? parsedPlatform! : 'chrome';
  }

  bool _isValidPlatform(String? parsedPlatform) =>
      parsedPlatform != null &&
      parsedPlatform != 'vm' &&
      parsedPlatform != 'node' &&
      !parsedPlatform.contains('wasm');

  /// Returns all the known platforms for the `test` package.
  List<String> get allKnownPlatforms => <String>{
    ...Runtime.builtIn.map((e) => e.identifier),
    ...parsedArgs.overrideRuntimes.values.map((e) => e.identifier),
    ...parsedArgs.defineRuntimes.values.map((e) => e.identifier),
  }.toList();

  String? get jsonReportFilePath => logDirectory != null
      ? '${logDirectory!.path}/bones_ui_test_report.json'
      : null;

  /// Shows the usage help in the console.
  Future<bool> showHelp() async {
    print('\nUsage: bones_ui test [options] [files or directories...]\n');

    print('Options:');
    print('-h, --help                            Show this usage information.');
    print(
      '    --show-ui                         Run the tests showing the UI in the browser (not with\n'
      '                                      `--parallel-shards`).',
    );

    print('');
    print('    --enable-deferred-libraries       Enables deferred libraries.');
    print(
      '    --disable-deferred-libraries      Disables deferred libraries. (default due issue test#2088)',
    );

    print('\nBuild and compilation:');
    print(
      '    --full-build                      The full `build_runner` build (with the DDC entrypoints of `web/`).\n'
      '                                      Default: a test-only build (no DDC JS modules: the tests are\n'
      '                                      compiled by `dart2js`).',
    );
    print(
      '    --compile-dir <dir>               A compile directory kept between runs: rebuilt only when the build\n'
      '                                      inputs change (pubspec.lock, build.yaml, the build sources: lib/,\n'
      '                                      bin/, web/, test/, ... or the `sources:` of build.yaml). The build\n'
      '                                      goes to <dir>/out/ (the only part deleted by a rebuild); a non-empty\n'
      '                                      <dir> not marked by `bones_ui test` (.bones_ui_compile_dir) is refused.',
    );
    print(
      '    --force-build                     Builds even if the build inputs are unchanged.',
    );
    print(
      '    --dart2js-opt <O0..O4>            The `dart2js` optimization level (`-O<n>`).',
    );
    print(
      '    --compiler dart2js                The only supported compiler: `package:test` has no DDC compiler\n'
      '                                      for browser tests.',
    );
    print(
      '    --precompile-only <dir>           Builds and compiles the test files to <dir>, without running them.',
    );
    print(
      '    --precompiled <dir>               Runs the test files precompiled in <dir> (no build, no compilation).',
    );

    print('\nShards and parallel runs:');
    print(
      '    --total-shards <N>                With `--shard-index`: runs one shard (needs the test files in the\n'
      '                                      arguments). A file with `testMultipleUI` runs in every shard with\n'
      '                                      its entries split (its `testUI`s outside `testMultipleUI` only in\n'
      '                                      the shard 0); any other file runs whole in a single shard.',
    );
    print('    --shard-index <i>                 The shard to run (0-based).');
    print(
      '    --timing-file <json>              A timing report (`bones_ui_timing_report.json`): balances the\n'
      '                                      shards by the measured durations.',
    );
    print(
      '    --parallel-shards <N>             Runs N shards in parallel, each with its own browser (compiles once).\n'
      '                                      `-j`/`--concurrency` stay the `dart test` option (files in parallel).\n'
      '                                      Per shard: `--log-dir` and `--coverage` (<dir>/shard_<n>/). Not with\n'
      '                                      `--show-ui`, `--pause-after-load` or `--debug`. Ctrl-C/SIGTERM stops\n'
      '                                      the shards (exit 130/143).',
    );

    print('\nTest run:');
    print(
      '    --auto-wait                       After each test action, waits for the API requests (mercury_client)\n'
      '                                      and the renders to settle (see `testUI(autoWait:)`).',
    );
    print(
      '    --sleep-scale <x>                 Scales the fixed sleeps (`testUISleep`), e.g. 0.5.',
    );
    print(
      '    --fail-fast                       After the first failed test, stops the run: skips the remaining\n'
      '                                      `testUI`s and test files (with `--parallel-shards`, stops the\n'
      '                                      other shards).',
    );
    print(
      '    --report-dir <dir>                Writes the timing report: `bones_ui_timing_report.json` and `.md`\n'
      '                                      (slowest files and tests, top sleep call sites). Default: the\n'
      '                                      `--log-dir`, if any.',
    );
    print(
      '    --log-dir <dir>                   Saves the test logs, document logs and reports.',
    );

    print('\nOptions from `dart test`:');
    print('-t, --tags                            Select a tag: -t basic');
    print('-x, --exclude-tags                    Exclude a tag: -x slow');
    print(
      '-n, --name                            A substring of the name of the test to run.',
    );
    print(
      '    --pause-after-load                Pauses the browser for debugging before running the tests.',
    );
    print(
      '    --debug                           Run the Chrome tests in debug mode.',
    );

    print(
      '    --timeout                         The default test timeout. For example: 15s, 2x, none, 60s (default)',
    );
    print(
      '    --ignore-timeouts                 Ignore all timeouts (useful if debugging)',
    );
    print(
      '    --run-skipped                     Run skipped tests instead of skipping them.',
    );
    print(
      "    --no-retry                        Don't rerun tests that have retry set.",
    );

    print(
      '    --coverage=<directory>            Gather coverage and output it to the specified directory.',
    );
    print(
      '-c, --configuration <file>            The test configuration (default: dart_test.yaml), included by the\n'
      '                                      generated one. It must not set `custom_html_template_path`: the\n'
      '                                      Bones_UI template is required (refused).',
    );
    print(
      '    --reporter=<option>               Set how to print test results.',
    );
    print(
      '    --file-reporter                   Enable an additional reporter writing test results to a file.\n'
      '                                      Kept along with the JSON events file of the timing report (a\n'
      '                                      `json:<path>` one is used as that file); with `--parallel-shards`\n'
      '                                      each shard writes its own file, then appended in order to <path>.',
    );
    print(
      '-j, --concurrency <N>                 The `dart test` concurrency (test files in parallel).',
    );

    print(
      '    --js-trace                        Emit raw JavaScript stack traces for browser tests.',
    );
    print(
      '    --dart2js-args                    Pass arguments to `dart2js` compiler.',
    );

    print(
      '\n** See `dart test --help` or https://dart.dev/tools/dart-test for more details.',
    );

    print('');

    return true;
  }

  Future<void> prepare() async {
    bonesUICompiler.prepare();

    final platform = this.platform;
    final allKnownPlatforms = this.allKnownPlatforms;

    if (!allKnownPlatforms.contains(platform)) {
      print('** Unknown platform: `$platform`');
      print('-- Known platforms: $allKnownPlatforms');

      // `exit` skips the `finally` of [execute]: closes the compiler first
      // (deletes a temporary compile directory).
      bonesUICompiler.close();
      exit(1);
    }

    final parsedPlatform = parsedArgsPlatform ?? '';

    if (!_isValidPlatform(parsedPlatform) && args.contains(parsedPlatform)) {
      print(
        '** Ignoring `platform` parameter `$parsedPlatform`. Selected platform: `$platform`',
      );
    }
  }

  /// The duration of each phase of this run (`build`, `precompile`,
  /// `tests`, `total`), in ms: the phases of the timing report.
  final Map<String, int> phasesMs = {};

  /// Runs [phase], recording its duration in [phasesMs].
  Future<T> _timePhase<T>(String phase, Future<T> Function() run) async {
    var stopwatch = Stopwatch()..start();
    try {
      return await run();
    } finally {
      phasesMs[phase] = (phasesMs[phase] ?? 0) + stopwatch.elapsedMilliseconds;
    }
  }

  /// The [BonesUITestConfig] passed to the browser: [testConfig].
  BonesUITestConfig? _testConfigResolved;

  /// The [BonesUITestConfig] passed to the browser (the test-config
  /// channel): the [options], the durations of the `--timing-file`, and the
  /// files this shard runs whole ([shardFiles]).
  BonesUITestConfig get testConfig =>
      _testConfigResolved ??= options.toTestConfig().copyWith(
        durationsMs: _readTimingFileDurations(),
        wholeFiles: options.totalShards > 1 ? shardFiles.whole : const [],
      );

  /// The test files of this run: [shardFiles].
  ShardTestFiles? _shardFilesResolved;

  /// The [testsPaths] of this run: all of them, or, in a shard
  /// (`--total-shards`), the ones of this shard ([shardTestFiles]): a file
  /// whose source has `testMultipleUI` in every shard, any other in a single
  /// one.
  ShardTestFiles get shardFiles => _shardFilesResolved ??= shardTestFiles(
    testsPaths,
    usesTestMultipleUI: _usesTestMultipleUI,
    shardIndex: options.shardIndex,
    totalShards: options.totalShards,
  );

  /// Whether the source of the test file [testPath] mentions
  /// `testMultipleUI` (a text check: it's not compiled here). An unreadable
  /// file counts as using it: it then runs in every shard, which may repeat
  /// tests but never loses them.
  bool _usesTestMultipleUI(String testPath) {
    try {
      var file = File(
        pack_path.join(bonesUICompiler.projectDir.path, testPath),
      );
      return file.readAsStringSync().contains('testMultipleUI');
    } catch (_) {
      return true;
    }
  }

  /// The durations by path of the `--timing-file` report. Empty without it
  /// (or if unreadable: the shards are then split by order).
  Map<String, int> _readTimingFileDurations() {
    var timingFile = options.timingFile;
    if (timingFile == null) return const {};

    try {
      var json = jsonDecode(File(timingFile).readAsStringSync()) as Map;
      var durations = BonesUITestTimingReport.fromJson(json).durationsByPath();
      print('** Timing file: $timingFile (${durations.length} entries)');
      return durations;
    } catch (e) {
      print('** Ignoring the timing file `$timingFile`: $e');
      return const {};
    }
  }

  /// The test files of the arguments (`*.dart`) inside the project
  /// ([normalizeTestsPaths]): memoizes [testsPaths].
  List<String>? _testsPaths;

  /// The test files of the arguments (`*.dart`), as project-relative,
  /// normalized, `/`-separated paths ([normalizeTestsPaths]): the same form
  /// everywhere (the precompiled JS location, `_checkPrecompiled`, the
  /// shards' whole files, the timing report). The ones outside the project
  /// are left out, and refused by [_checkOptions].
  List<String> get testsPaths => _testsPaths ??= normalizeTestsPaths(
    _argsTestsPaths,
    projectDir: bonesUICompiler.projectDir.path,
  ).inside;

  /// The test files (`*.dart`) of the arguments, as typed.
  Iterable<String> get _argsTestsPaths =>
      parsedArgs.testSelections.keys.where((p) => p.endsWith('.dart'));

  /// Normalizes the test [paths] (as typed: relative to [projectDir], or
  /// absolute) to project-relative, normalized, `/`-separated paths, without
  /// duplicates (`inside`); the ones outside [projectDir] go to `outside`.
  ///
  /// As typed, an absolute or non-normalized path (`./test/a_test.dart`,
  /// `/abs/project/test/a_test.dart`) broke the precompiled JS location (a
  /// `join` with an absolute path drops the compile directory: files were
  /// written next to the test sources), `_checkPrecompiled`, and
  /// [BonesUITestConfig.runsWholeFile] (it matches a suffix of the page's
  /// project-relative test path: its whole-file tests were skipped).
  static ({List<String> inside, List<String> outside}) normalizeTestsPaths(
    Iterable<String> paths, {
    required String projectDir,
  }) {
    var inside = <String>[];
    var outside = <String>[];

    for (var path in paths) {
      var absolutePath = pack_path.normalize(
        pack_path.isAbsolute(path) ? path : pack_path.join(projectDir, path),
      );
      var relativePath = pack_path.relative(absolutePath, from: projectDir);

      if (relativePath == '..' ||
          relativePath.startsWith('..${pack_path.separator}') ||
          pack_path.isAbsolute(relativePath)) {
        outside.add(path);
        continue;
      }

      // `/`-separated: the form of the browser's test path and of the
      // timing report, on any OS.
      var posixPath = pack_path.posix.joinAll(pack_path.split(relativePath));
      if (!inside.contains(posixPath)) inside.add(posixPath);
    }

    return (inside: inside, outside: outside);
  }

  /// Checks the [options]: prints the errors and returns `false` if invalid.
  bool _checkOptions() {
    var errors = options.errors.toList();

    if (options.isUnsupportedCompiler) {
      errors.add(
        'Unsupported `--compiler ${options.compiler}`: only `dart2js`. '
        '`package:test` has no DDC compiler for browser tests (only '
        '`dart2js` and `dart2wasm`, and `bones_ui test` runs JS).',
      );
    }

    var outsideTestsPaths = normalizeTestsPaths(
      _argsTestsPaths,
      projectDir: bonesUICompiler.projectDir.path,
    ).outside;
    if (outsideTestsPaths.isNotEmpty) {
      errors.add(
        'Test files outside the project (${bonesUICompiler.projectDir.path}): '
        '$outsideTestsPaths',
      );
    }

    // The user's configuration is included in the generated one (see
    // [resolveTestConfigurationPath]): a missing one would be ignored.
    var configurationPath = parsedArgs.configurationPath;
    if (configurationPath != 'dart_test.yaml' &&
        !File(configurationPath).existsSync()) {
      errors.add('Configuration file not found: $configurationPath');
    }

    // A shard splits the test files: it needs them (with only directories,
    // every shard would run all the files outside `testMultipleUI`).
    var needsTestFiles =
        options.precompileOnly != null ||
        options.precompiled != null ||
        options.parallelShards > 1 ||
        options.totalShards > 1;

    // Each shard child runs its own headless browser, and the parent runs
    // none: `--show-ui` would be silently ignored.
    if (options.parallelShards > 1 &&
        options.remainingArgs.contains('--show-ui')) {
      errors.add(
        'Use `--show-ui` or `--parallel-shards`, not both (the shards run '
        'headless browsers). To watch a shard, run it alone: '
        '`--total-shards N --shard-index i --show-ui`.',
      );
    }

    // Also the interactive `dart test` options: with `--pause-after-load`
    // each shard child waits for a key press on a stdin it doesn't have (the
    // run hangs), and `--debug` opens one visible browser per shard.
    if (options.parallelShards > 1) {
      for (var (flag, isSet) in [
        ('--pause-after-load', parsedArgs.pauseAfterLoad),
        ('--debug', parsedArgs.debug),
      ]) {
        if (!isSet) continue;
        errors.add(
          'Use `$flag` or `--parallel-shards`, not both (the shards run '
          'without a terminal, each with its own browser). To debug a '
          'shard, run it alone: `--total-shards N --shard-index i $flag`.',
        );
      }
    }

    // The generated configuration sets the HTML template: a user's one
    // would be replaced (see [findCustomHtmlTemplatePath]).
    if (configurationPath != 'dart_test.yaml') {
      var userTemplate = findCustomHtmlTemplatePath(File(configurationPath));
      if (userTemplate != null) {
        errors.add(
          'The configuration `$configurationPath` sets '
          '`custom_html_template_path` ($userTemplate): `bones_ui test` '
          'generates its own HTML template, required by its test features '
          '(the test config: shards, `--auto-wait`, `--sleep-scale`, '
          '`--fail-fast`, timing records). Remove it from the configuration '
          'given to `bones_ui test`.',
        );
      }
    }

    if (needsTestFiles && testsPaths.isEmpty) {
      errors.add(
        '`--precompile-only`, `--precompiled`, `--parallel-shards` and '
        '`--total-shards` need the test files (`*_test.dart`) in the '
        'arguments.',
      );
    }

    if (errors.isEmpty) return true;

    for (var e in errors) {
      print('** ERROR: $e');
    }
    return false;
  }

  /// The `custom_html_template_path` set by the test configuration
  /// [configFile] (top level), or by a configuration it `include:`s (the
  /// chain followed, each path relative to the including file), or `null`.
  ///
  /// Used by [_checkOptions] to refuse such a `--configuration`: the
  /// generated configuration ([buildBonesUITestConfig]) always sets the
  /// Bones_UI template, which carries the test config to the browser, and
  /// would silently replace the user's one. An unreadable or invalid file is
  /// `null` here (`package:test` reports it when loading it).
  static String? findCustomHtmlTemplatePath(File configFile) {
    var visited = <String>{};
    File? file = configFile.absolute;

    while (file != null && visited.add(pack_path.canonicalize(file.path))) {
      Object? yaml;
      try {
        yaml = loadYaml(file.readAsStringSync());
      } catch (_) {
        return null;
      }
      if (yaml is! Map) return null;

      var template = yaml['custom_html_template_path'];
      if (template != null) return '$template';

      // A URI reference, as `package:test` parses it (`p.fromUri`): e.g.
      // `a%20b.yaml` is `a b.yaml`. An invalid one: `null` (reported by
      // `package:test`).
      var include = yaml['include'];
      String? includePath;
      if (include is String && include.trim().isNotEmpty) {
        try {
          includePath = pack_path.fromUri(include);
        } on FormatException {
          return null;
        }
      }
      file = includePath != null
          ? File(pack_path.join(file.parent.path, includePath)).absolute
          : null;
    }

    return null;
  }

  /// Executes the tests.
  ///
  /// Always closes the [bonesUICompiler] (deletes a temporary compile
  /// directory), whatever the outcome: invalid options, a failed build, a
  /// thrown error.
  Future<bool> execute() async {
    try {
      return await _execute();
    } finally {
      bonesUICompiler.close();
    }
  }

  /// [execute], without closing the [bonesUICompiler].
  Future<bool> _execute() async {
    if (parsedArgs.help) {
      return showHelp();
    }

    if (!_checkOptions()) {
      exitCode = 64;
      return false;
    }

    await prepare();

    var totalStopwatch = Stopwatch()..start();

    // `--precompile-only` with `--parallel-shards` is refused by the options
    // ([_checkOptions]): it never runs the tests.
    if (options.parallelShards > 1) {
      var ok = await _executeShardsInParallel();
      phasesMs['total'] = totalStopwatch.elapsedMilliseconds;
      // No report if the shards didn't run (a failed build or precompile).
      var mergedShardsReport = _mergedShardsReport;
      if (mergedShardsReport != null) _writeTimingReport(mergedShardsReport);
      return ok;
    }

    if (options.precompiled != null) {
      if (!_checkPrecompiled(testsPaths)) {
        exitCode = 1;
        return false;
      }
    } else {
      if (!await _runBuildPhase(
        'build',
        () => bonesUICompiler.compile(
          fullBuild: options.fullBuild,
          forceBuild: options.forceBuild,
          excludedInputDirs: runOutputDirs,
        ),
      )) {
        return false;
      }

      if (options.precompileOnly != null) {
        if (!await _runBuildPhase(
          'precompile',
          () => _precompile(testsPaths),
        )) {
          return false;
        }
        phasesMs['total'] = totalStopwatch.elapsedMilliseconds;
        printBox([
          'Precompiled: ${bonesUICompileDir.path}',
          for (var p in testsPaths) '» $p',
          'Run: bones_ui test --precompiled ${bonesUICompileDir.path} ...',
        ]);
        return true;
      }
    }

    if (options.totalShards > 1 && shardFiles.run.isEmpty) {
      // No file for this shard (more shards than files): `package:test`
      // without paths would run the whole `test/` directory.
      print(
        '\n** Shard ${testConfig.shardLabel}: no test file in this shard '
        '(of ${testsPaths.length}).\n',
      );
      phasesMs['total'] = totalStopwatch.elapsedMilliseconds;
      _processTimingReport(const []);
      // A `--parallel-shards` child (it has a `shardReportFile`) reports that
      // no test ran: with 0 here, `parallelShardsExitCode` would turn a run
      // where no shard ran a test (e.g. `[79, 79, 0, 0]`: 2 files, 4 shards,
      // a filter matching nothing) into a pass. 79 is never a shard failure,
      // so a run whose other shards ran tests still passes. A `--total-shards`
      // run by the user passes (exit 0, unchanged), as a shard with files but
      // no matching test does (below).
      if (options.shardReportFile != null) exitCode = noTestsRanExitCode;
      return true;
    }

    var testArgs = resolveTestArgs();

    var configurationPath = resolveTestConfigurationPath(parsedArgs);

    // An events file of a previous run (a kept compile directory) must not
    // be read if this run doesn't write it (e.g. it crashes before).
    var eventsFilePath = this.eventsFilePath;
    if (eventsFilePath == _internalEventsFilePath) {
      try {
        File(eventsFilePath).deleteSync();
      } catch (_) {}
    }

    registerPlatformPlugin([
      Runtime.chrome,
      Runtime.firefox,
      Runtime.safari,
    ], () => BonesUIPlatform.create(bonesUICompiler, showUI: showUI));

    print(
      '\n════════════════════════════════════════════════════════════════════════════════',
    );
    print(
      '\n** Show UI: $showUI ${headless ? '(headless)' : '(showing browser)'}',
    );

    final enableDeferredLibraries = this.enableDeferredLibraries;
    if (enableDeferredLibraries != null) {
      print(
        '** Deferred libraries: ${enableDeferredLibraries ? 'enabled' : 'disabled'}',
      );
    }

    print('\n** Test ARGS: ${testArgs.join(' ')}');
    print('\n** Executing tests...\n');

    testArgs.insertAll(0, ['--configuration', configurationPath]);

    // `main` runs the tests and then releases the signal and stdin
    // listeners, and returns (it doesn't `exit`). `test_core` 0.6.21 removed
    // the `runTests` + `completeShutdown` pair it used to be split into.
    await _timePhase('tests', () => test_executable.main(testArgs));
    phasesMs['total'] = totalStopwatch.elapsedMilliseconds;

    // A `--total-shards` shard without a test matching `-n`/`-t`/`-x` (the
    // tests are split across the shards, so a filter may match tests of
    // other shards only) has nothing to run: it passes, as a shard without
    // files does (above). Not a `--parallel-shards` child (it has a
    // `shardReportFile`): its parent needs the 79 to fail the run if no test
    // ran in any shard ([parallelShardsExitCode]).
    if (options.totalShards > 1 &&
        options.shardReportFile == null &&
        exitCode == noTestsRanExitCode) {
      print(
        '\n** Shard ${testConfig.shardLabel}: no matching test in this shard '
        '(exit $noTestsRanExitCode ignored).\n',
      );
      exitCode = 0;
    }

    var events = _readTestEvents();

    _processJsonReportFile(events);
    _processTimingReport(events);

    return true;
  }

  /// The output directories of this run: the `--log-dir`, the `--report-dir`
  /// and the `--coverage` directory. Never hashed as build inputs
  /// ([BonesUICompiler.compile]): inside the build sources (e.g. under
  /// `test/`), the files a run writes there would change the hash, and the
  /// next run would always rebuild.
  List<Directory> get runOutputDirs => [
    ?logDirectory,
    if (options.reportDir case var reportDir?) Directory(reportDir),
    if (parsedArgs.coverage case var coverage? when coverage.isNotEmpty)
      Directory(pack_path.normalize(pack_path.absolute(coverage))),
  ];

  /// Runs the build [phase] (`build` or `precompile`, timed by
  /// [_timePhase]) and returns whether it succeeded. A failed `build_runner`
  /// or `dart2js` (a [StateError] naming the failed step, see
  /// [BonesUICompiler.compile] and `BonesUIPrecompiler.precompile`) is a
  /// failure of the tested project, not of the tool: printed as an error,
  /// without a stack trace, with a non-zero [exitCode]. Used by [_execute]
  /// and [_executeShardsInParallel].
  Future<bool> _runBuildPhase(String phase, Future<void> Function() run) async {
    try {
      await _timePhase(phase, run);
      return true;
    } on StateError catch (e) {
      print('\n** ERROR: the `$phase` failed: ${e.message}');
      exitCode = 1;
      return false;
    }
  }

  /// Checks that the [testsPaths] are precompiled in the `--precompiled`
  /// directory, and repairs its `test/ -> web/` links
  /// ([BonesUICompiler.linkWebDirToTestDir]): a precompiled directory moved
  /// or copied (a CI artifact) may have broken ones, and a `--precompiled`
  /// run never builds (where they are linked otherwise).
  bool _checkPrecompiled(List<String> testsPaths) {
    var precompiler = BonesUIPrecompiler(
      outputDir: bonesUIOutputDir,
      projectDir: bonesUICompiler.projectDir,
    );

    var missing = testsPaths
        .where((p) => !File(precompiler.jsPathOf(p)).existsSync())
        .toList();

    if (missing.isEmpty) {
      bonesUICompiler.linkWebDirToTestDir();
      return true;
    }

    print(
      '** ERROR: not precompiled in `${bonesUICompileDir.path}`: $missing\n'
      '-- Precompiled: '
      '${BonesUIPrecompiler.readManifestTests(bonesUIOutputDir)}\n'
      '-- Run `bones_ui test --precompile-only <dir> <test files>` first.',
    );
    return false;
  }

  /// The `dart2js` arguments: the `--dart2js-args`, `-O<n>`
  /// (`--dart2js-opt`) and the deferred libraries setting.
  List<String> get dart2jsArgs {
    var args = parsedArgs.suiteDefaults.dart2jsArgs.toList();

    final enableDeferredLibraries = this.enableDeferredLibraries;
    if (enableDeferredLibraries != null) {
      if (enableDeferredLibraries) {
        args.removeWhere((e) => e == '--disable-program-split');
      } else if (!args.contains('--disable-program-split')) {
        args.add('--disable-program-split');
      }
    }

    for (var a in options.dart2jsExtraArgs) {
      // A `-O<n>` replaces any other.
      if (a.startsWith('-O')) args.removeWhere((e) => e.startsWith('-O'));
      args.add(a);
    }

    return args;
  }

  /// Compiles [testsPaths] to the build output ([bonesUIOutputDir]), in the precompiled
  /// layout ([BonesUIPrecompiler]).
  Future<void> _precompile(List<String> testsPaths) async {
    print('\n** Precompiling (dart2js) to: ${bonesUIOutputDir.path}');

    var precompiler = BonesUIPrecompiler(
      outputDir: bonesUIOutputDir,
      projectDir: bonesUICompiler.projectDir,
      // `--disable-program-split` is always passed by the precompiler.
      dart2jsArgs: dart2jsArgs
          .where((e) => e != '--disable-program-split')
          .toList(),
    );

    await precompiler.precompile(testsPaths);
  }

  /// The merged report of the shards of [_executeShardsInParallel].
  BonesUITestTimingReport? _mergedShardsReport;

  /// Runs the [testsPaths] in `--parallel-shards N` shards: compiles them
  /// once (unless `--precompiled`), then runs `N` child `bones_ui test`
  /// processes (`--precompiled <dir> --total-shards N --shard-index i`), each
  /// with its own browser. Their output lines are prefixed with the shard
  /// (`[s1/3]`), their reports merged. Fails if any shard fails.
  ///
  /// Each shard writes its own files: the `--log-dir` (`shard_<n>/`), and
  /// the file reporters ([fileReporters]), appended after the run, in shard
  /// order, to the user's files ([_mergeShardFileReporters]).
  Future<bool> _executeShardsInParallel() async {
    final parallelShards = options.parallelShards;

    if (options.precompiled != null) {
      if (!_checkPrecompiled(testsPaths)) {
        exitCode = 1;
        return false;
      }
    } else {
      var built =
          await _runBuildPhase(
            'build',
            () => bonesUICompiler.compile(
              fullBuild: options.fullBuild,
              forceBuild: options.forceBuild,
              excludedInputDirs: runOutputDirs,
            ),
          ) &&
          await _runBuildPhase('precompile', () => _precompile(testsPaths));
      if (!built) return false;
    }

    var precompiledDir = bonesUICompileDir.absolute.path;
    var shardsDir = Directory.systemTemp.createTempSync('bones_ui_shards_');

    print(
      '\n** Running $parallelShards shards in parallel '
      '(precompiled: $precompiledDir)\n',
    );

    var stopwatch = Stopwatch()..start();
    var processes = <Process>[];
    var exitCodes = <Future<int>>[];
    var failFastStopped = false;
    var userFileReporters = fileReporters;
    var coverageDir = parsedArgs.coverage;

    /// `--fail-fast`: kills the shards other than [failing] (once). The
    /// [failing] one stops by itself (its `package:test` `--fail-fast`).
    void stopOtherShards(Process failing, String label) {
      if (!options.failFast || failFastStopped) return;
      failFastStopped = true;
      print('** $label failed: `--fail-fast` stops the other shards.');
      for (var other in processes) {
        if (!identical(other, failing)) other.kill();
      }
    }

    // An interrupt (Ctrl-C) or a termination of this run while the shards
    // run: by default the process would just die, leaving the shard
    // processes (and their browsers) running, and the temporary compile
    // directory and [shardsDir] behind. The signals are handled here
    // instead ([stopInterruptedShards]), then this run exits (130/143).
    // `package:test` isn't running in this process meanwhile (only in the
    // children): no other handler of these signals.
    Future<Never>? interruption;
    var signalSubscriptions = <StreamSubscription<ProcessSignal>>[];

    void onSignal(ProcessSignal signal) {
      interruption ??= stopInterruptedShards(
        signal,
        processes,
        shardsDir,
        signalSubscriptions: signalSubscriptions,
      ).then((code) => exit(code));
    }

    for (var signal in [
      ProcessSignal.sigint,
      // Not watchable on Windows (`SignalException`).
      if (!Platform.isWindows) ProcessSignal.sigterm,
    ]) {
      try {
        signalSubscriptions.add(signal.watch().listen(onSignal));
      } on SignalException catch (_) {}
    }

    List<int> codes;
    try {
      for (var i = 0; i < parallelShards; ++i) {
        // A shard already failed (`--fail-fast`) while the others were
        // starting, or the run was interrupted: the remaining ones aren't
        // started.
        if (failFastStopped || interruption != null) break;

        var label = '[s${i + 1}/$parallelShards]';
        var logDir = logDirectory;

        var childArgs = options.childArgs(
          baseArgs: packageTestArgs,
          index: i,
          precompiledDir: precompiledDir,
          shardReportFile: pack_path.join(shardsDir.path, 'shard_$i.json'),
          fileReporters: {
            for (var reporter in userFileReporters.keys)
              reporter: BonesUITestOptions.shardFileReporterPath(
                shardsDir.path,
                reporter,
                i,
              ),
          },
          logDir: logDir != null
              ? pack_path.join(logDir.path, 'shard_${i + 1}')
              : null,
          // Absolute: resolved against the project, as the parent's.
          coverageDir: coverageDir != null && coverageDir.isNotEmpty
              ? pack_path.join(
                  pack_path.normalize(pack_path.absolute(coverageDir)),
                  'shard_${i + 1}',
                )
              : null,
        );

        var process = await Process.start(Platform.resolvedExecutable, [
          'run',
          'bones_ui:bones_ui_test',
          ...childArgs,
        ], workingDirectory: bonesUICompiler.projectDir.path);

        processes.add(process);

        // A shard failed (`--fail-fast`), or the run was interrupted, while
        // this one was starting (the `await` above): it wasn't in
        // [processes] then, to be stopped.
        if (interruption != null) {
          process.kill(ProcessSignal.sigint);
        } else if (failFastStopped) {
          process.kill();
        }

        void onLine(String line, IOSink sink) {
          sink.writeln('$label $line');

          // The marker is printed at the first failure of a `testUI`: the
          // other shards are stopped right away, not when this one exits.
          if (line.contains(BonesUITestConfig.failFastMarker)) {
            stopOtherShards(process, label);
          }
        }

        var stdoutDone = forwardShardOutputLines(
          process.stdout,
          (l) => onLine(l, stdout),
        );
        var stderrDone = forwardShardOutputLines(
          process.stderr,
          (l) => onLine(l, stderr),
        );

        exitCodes.add(
          Future.wait([stdoutDone, stderrDone])
              .then((_) => process.exitCode)
              .then((code) {
                // A failure without the marker (a plain `test`, a load
                // error): the shard exits non-zero, and stops the others.
                // Not a shard without a test matching `-n`/`-t`/`-x`
                // (exit 79): see [isShardFailureExitCode].
                if (isShardFailureExitCode(code)) {
                  stopOtherShards(process, label);
                }
                return code;
              }),
        );
      }

      codes = await Future.wait(exitCodes);

      // Interrupted: the shards exited because they were stopped. The
      // interruption cleans up and exits ([stopInterruptedShards]): never
      // reaches the reports below (nor deletes what it's still using).
      var pendingInterruption = interruption;
      if (pendingInterruption != null) await pendingInterruption;
    } catch (_) {
      // A shard failed to start (or its output failed): the started ones
      // would keep running (with their browsers) after this run.
      for (var process in processes) {
        process.kill();
      }
      _deleteDirectory(shardsDir);
      rethrow;
    } finally {
      // Not interrupted (an interruption cancels them itself, then exits):
      // the default handling of the signals is restored for the rest of the
      // run.
      if (interruption == null) {
        for (var subscription in signalSubscriptions) {
          unawaited(subscription.cancel());
        }
      }
    }

    phasesMs['tests'] = stopwatch.elapsedMilliseconds;

    var reports = <BonesUITestTimingReport>[];
    for (var i = 0; i < parallelShards; ++i) {
      var file = File(pack_path.join(shardsDir.path, 'shard_$i.json'));
      if (!file.existsSync()) continue;
      try {
        reports.add(
          BonesUITestTimingReport.fromJson(
            jsonDecode(file.readAsStringSync()) as Map,
          ),
        );
      } catch (_) {}
    }

    _mergedShardsReport = BonesUITestTimingReport.merge(reports);

    _mergeShardFileReporters(userFileReporters, shardsDir.path, parallelShards);

    _deleteDirectory(shardsDir);

    var failed = [
      for (var i = 0; i < codes.length; ++i)
        if (isShardFailureExitCode(codes[i]))
          's${i + 1}/$parallelShards (exit ${codes[i]})',
    ];

    var noTestsShards = [
      for (var i = 0; i < codes.length; ++i)
        if (codes[i] == noTestsRanExitCode) 's${i + 1}/$parallelShards',
    ];

    var runExitCode = parallelShardsExitCode(codes);

    printBox([
      'Shards: $parallelShards',
      if (runExitCode == noTestsRanExitCode)
        '» No test ran in any shard (exit $noTestsRanExitCode)'
      else if (failed.isEmpty)
        '» All shards passed'
      else
        '» Failed: $failed',
      if (noTestsShards.isNotEmpty && runExitCode != noTestsRanExitCode)
        '» No matching test: $noTestsShards',
      // Only with `--fail-fast` (see the start loop above).
      if (codes.length < parallelShards)
        '» Not started (`--fail-fast`): ${parallelShards - codes.length}',
      '» Time: ${stopwatch.elapsed.inSeconds} sec',
    ]);

    if (runExitCode != 0) exitCode = runExitCode;
    return runExitCode == 0;
  }

  /// `package:test`'s exit code when no test ran (a `NoTestsFoundException`:
  /// no test matches the `-n`/`-t`/`-x` filters, or no test was declared).
  static const int noTestsRanExitCode = 79;

  /// Whether the exit [code] of a `--parallel-shards` child is a failure.
  ///
  /// Not [noTestsRanExitCode]: the tests are split across the shards, so a
  /// `-n`/`-t`/`-x` filter matching tests of some shards only leaves the
  /// others without any (the placeholder test of an empty `testMultipleUI`
  /// shard can be filtered out too). That shard has nothing to run: not a
  /// failure, and never a `--fail-fast` trigger.
  static bool isShardFailureExitCode(int code) =>
      code != 0 && code != noTestsRanExitCode;

  /// The exit code of a `--parallel-shards` run from the exit [codes] of its
  /// shards: `1` if any shard failed ([isShardFailureExitCode]),
  /// [noTestsRanExitCode] if no test ran in any shard (all of them exited
  /// with it: as a single `dart test` run whose filter matches nothing),
  /// otherwise `0`.
  static int parallelShardsExitCode(List<int> codes) {
    if (codes.any(isShardFailureExitCode)) return 1;
    if (codes.isNotEmpty && codes.every((c) => c == noTestsRanExitCode)) {
      return noTestsRanExitCode;
    }
    return 0;
  }

  /// Appends the files of the [reporters] written by each of the
  /// [totalShards] shards (in [shardsDir], see
  /// [BonesUITestOptions.shardFileReporterPath]) to the user's file of each
  /// reporter, in shard order (a JSON reporter's file then has the events of
  /// each shard run, one after the other). Used by
  /// [_executeShardsInParallel].
  static void _mergeShardFileReporters(
    Map<String, String> reporters,
    String shardsDir,
    int totalShards,
  ) {
    for (var MapEntry(key: reporter, value: path) in reporters.entries) {
      try {
        var out = File(path)..parent.createSync(recursive: true);
        var sink = out.openSync(mode: FileMode.writeOnly);
        try {
          for (var i = 0; i < totalShards; ++i) {
            var shardFile = File(
              BonesUITestOptions.shardFileReporterPath(shardsDir, reporter, i),
            );
            if (shardFile.existsSync()) {
              sink.writeFromSync(shardFile.readAsBytesSync());
            }
          }
        } finally {
          sink.closeSync();
        }
      } catch (e) {
        print(
          '** Error merging the `$reporter` file reporter of the shards: $e',
        );
      }
    }
  }

  /// Forwards the [output] (stdout or stderr) of a shard child process to
  /// [onLine], line by line. Used by [_executeShardsInParallel].
  ///
  /// Decoded as UTF-8 with malformed bytes replaced (U+FFFD), then split in
  /// lines: a strict decoder throws on them (e.g. a test printing binary
  /// data), and that error aborted the whole run.
  static Future<void> forwardShardOutputLines(
    Stream<List<int>> output,
    void Function(String line) onLine,
  ) => output
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .forEach(onLine);

  /// Stops an interrupted `--parallel-shards` run: on an interrupt or a
  /// termination [signal] of this run while its shard [processes] run (see
  /// [_executeShardsInParallel]).
  ///
  /// Stops the shards ([killShardProcesses]), closes the [bonesUICompiler]
  /// (deletes a temporary compile directory), deletes the [shardsDir], and
  /// cancels the [signalSubscriptions] (a new signal then has its default
  /// effect). Returns the exit code of the run (128 + the signal number:
  /// 130 for SIGINT, 143 for SIGTERM): the caller exits with it (not here:
  /// testable).
  Future<int> stopInterruptedShards(
    ProcessSignal signal,
    List<Process> processes,
    Directory shardsDir, {
    List<StreamSubscription<ProcessSignal>> signalSubscriptions = const [],
    Duration timeout = const Duration(seconds: 10),
  }) async {
    print('\n** Interrupted ($signal): stopping the shards...');

    try {
      await killShardProcesses(processes, timeout: timeout);
    } finally {
      bonesUICompiler.close();
      _deleteDirectory(shardsDir);
      for (var subscription in signalSubscriptions) {
        await subscription.cancel();
      }
    }

    return signal == ProcessSignal.sigterm ? 143 : 130;
  }

  /// Stops the shard [processes] and waits for them, up to [timeout]: first
  /// with SIGINT (a child `bones_ui test` / `package:test` run then closes
  /// its browser), then, for the ones still running, with SIGKILL (waited
  /// up to [timeout] again). Used by [stopInterruptedShards].
  static Future<void> killShardProcesses(
    List<Process> processes, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    var running = processes.toList();
    if (running.isEmpty) return;

    Future<void> waitAll() => Future.wait(running.map((p) => p.exitCode));

    for (var process in running) {
      process.kill(ProcessSignal.sigint);
    }

    try {
      await waitAll().timeout(timeout);
      return;
    } on TimeoutException {
      print('** Shards still running after $timeout: killing them.');
    }

    for (var process in running) {
      process.kill(ProcessSignal.sigkill);
    }

    try {
      await waitAll().timeout(timeout);
    } on TimeoutException {
      print('** Shards still running after SIGKILL: not waiting.');
    }
  }

  /// Deletes [dir] (recursively), ignoring errors.
  static void _deleteDirectory(Directory dir) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  }

  /// The file reporters (`{reporter: path}`, absolute paths) of the user:
  /// the `--file-reporter` and the configuration file's `file_reporters`
  /// (or, in a shard child run, the shard's own ones). They are always kept:
  /// written to the generated configuration ([bonesUiTestConfigFile]), along
  /// with the [eventsFilePath] (`package:test` takes a single
  /// `--file-reporter`; a configuration file takes many).
  late final Map<String, String> fileReporters;

  /// The internal events file (in the compile directory): [eventsFilePath]
  /// when the user has no JSON file reporter nor `--log-dir`.
  String get _internalEventsFilePath => pack_path.join(
    bonesUICompileDir.path,
    _withShardSuffix('.bones_ui_test_events.json', options),
  );

  /// The JSON file reporter's events file of this run: the user's
  /// `json:<path>` file reporter ([fileReporters]), the `--log-dir` one, or
  /// an internal one (in the compile directory). Read after the run for the
  /// document logs and the timing report.
  String get eventsFilePath =>
      fileReporters['json'] ?? jsonReportFilePath ?? _internalEventsFilePath;

  /// The events of the JSON file reporter ([eventsFilePath]), one per line.
  List<Map<String, dynamic>> _readTestEvents() {
    var file = File(eventsFilePath);
    if (!file.existsSync()) return [];

    var events = <Map<String, dynamic>>[];
    for (var line in const LineSplitter().convert(file.readAsStringSync())) {
      if (line.trim().isEmpty) continue;
      try {
        events.add(jsonDecode(line) as Map<String, dynamic>);
      } catch (_) {}
    }
    return events;
  }

  /// Builds the timing report from the [events] (the records printed by the
  /// test tools) and writes it ([_writeTimingReport]); a shard child run
  /// writes it for its parent (`--bones-ui-shard-report`).
  void _processTimingReport(List<Map<String, dynamic>> events) {
    var timings = events
        .where((e) => e['messageType'] == 'print')
        .map((e) => e['message'])
        .whereType<String>()
        .map(TestUITiming.parseRecordLine)
        .nonNulls
        .toList();

    timings = _mapSleepSites(timings);

    var report = BonesUITestTimingReport(phasesMs: phasesMs, files: timings);

    var shardReportFile = options.shardReportFile;
    if (shardReportFile != null) {
      File(shardReportFile).writeAsStringSync(report.toJsonEncoded());
      return;
    }

    _writeTimingReport(report);
  }

  /// Writes the timing [report] to the `--report-dir` (or `--log-dir`), and
  /// prints its summary.
  void _writeTimingReport(BonesUITestTimingReport report) {
    report.phasesMs.addAll(phasesMs);

    var lines = ['Timing report', ...report.summaryLines()];

    var reportDirPath = options.reportDir ?? logDirectory?.path;
    if (reportDirPath != null) {
      var reportDir = Directory(reportDirPath)..createSync(recursive: true);
      var jsonFile = File(
        pack_path.join(reportDir.path, 'bones_ui_timing_report.json'),
      );
      var mdFile = File(
        pack_path.join(reportDir.path, 'bones_ui_timing_report.md'),
      );
      jsonFile.writeAsStringSync(report.toJsonEncoded());
      mdFile.writeAsStringSync(report.toMarkdown());
      lines.addAll(['» JSON: ${jsonFile.path}', '» Markdown: ${mdFile.path}']);
    }

    printBox(lines);
  }

  /// Maps the sleep call sites of [timings] (JavaScript frames) to the Dart
  /// sources, with the source map of a precompiled suite (in the compile
  /// directory). Without one (a suite compiled by `package:test`, whose
  /// source map is deleted with its temporary directory) a site is its first
  /// recorded frame (a JavaScript function name and location).
  List<TestUITiming> _mapSleepSites(List<TestUITiming> timings) {
    // By the JS path (`test/a_test.dart.browser_test.dart.js`): a frame is
    // mapped only by the source map of its own JS file. `spanFor` ignores
    // the frame URL: any source map maps any line:column (wrongly).
    var mappers = <String, JSStackTraceMapper>{
      for (var testPath in testsPaths)
        if (File(
              pack_path.join(
                bonesUIOutputDir.path,
                '$testPath.browser_test.dart.js.map',
              ),
            )
            case var mapFile when mapFile.existsSync())
          '${pack_path.posix.joinAll(pack_path.split(pack_path.normalize(testPath)))}'
              '.browser_test.dart.js': JSStackTraceMapper(
            mapFile.readAsStringSync(),
            mapUrl: mapFile.absolute.uri,
          ),
    };

    var outputDirPrefix = '${bonesUIOutputDir.path}${Platform.pathSeparator}';

    /// Maps a JavaScript frame (`member (url line:col)`) to the Dart source
    /// (`member (path line:col)`, relative to the build output), or
    /// `null` (no source map of its JS file, or not mapped).
    String? mapFrame(String frame) {
      var match = RegExp(r'^(.*) \((\S+) (\d+):(\d+)\)$').firstMatch(frame);
      if (match == null) return null;

      var mapper = mapperOfFrameUrl(mappers, match[2]!);
      if (mapper == null) return null;

      var jsFrame = '    at ${match[1]} (${match[2]}:${match[3]}:${match[4]})';
      try {
        var mapped = Trace.from(mapper.mapStackTrace(Trace.parse(jsFrame)))
            .frames
            .firstOrNull;
        if (mapped != null && !mapped.uri.path.endsWith('.js')) {
          var location = mapped.location;
          if (location.startsWith(outputDirPrefix)) {
            location = location.substring(outputDirPrefix.length);
          }
          return '${mapped.member} ($location)';
        }
      } catch (_) {}
      return null;
    }

    bool isBonesUIFrame(String frame) =>
        frame.contains('bones_ui_test_tools.dart') ||
        frame.contains('package:bones_ui/');

    /// The site: the first candidate frame (see
    /// [BonesUITestConfig.callSiteSeparator]) mapped outside `bones_ui`, or
    /// the first candidate as recorded (without a source map).
    String mapSite(String site) {
      var candidates = site.split(BonesUITestConfig.callSiteSeparator);
      for (var candidate in candidates) {
        var mapped = mapFrame(candidate);
        if (mapped != null && !isBonesUIFrame(mapped)) return mapped;
      }
      return candidates.first;
    }

    return [
      for (var t in timings)
        TestUITiming(
          path: t.path,
          name: t.name,
          ms: t.ms,
          shard: t.shard,
          tests: t.tests,
          sleeps: [
            for (var s in t.sleeps)
              SleepSiteTiming(mapSite(s.site), s.count, s.ms),
          ],
          autoWaitCount: t.autoWaitCount,
          autoWaitMs: t.autoWaitMs,
          autoWaitTimeouts: t.autoWaitTimeouts,
        ),
    ];
  }

  /// The value of [byJsPath] (keyed by the project-relative, `/`-separated
  /// path of a precompiled JS file) for the JS file of [frameUrl] (the URL
  /// of a stack frame, e.g. `http://localhost:1234/secret/test/a_test.dart.browser_test.dart.js`),
  /// or `null`.
  ///
  /// The URL path must end with the whole key on a `/` boundary: the
  /// longest matching key wins (`test/a/x_test...` over `x_test...`), so a
  /// test file is never mapped by another one's source map. Used by
  /// [_mapSleepSites].
  static T? mapperOfFrameUrl<T>(Map<String, T> byJsPath, String frameUrl) {
    var uri = Uri.tryParse(frameUrl);
    var path = Uri.decodeFull(uri?.path ?? frameUrl).replaceAll(r'\', '/');

    String? best;
    for (var key in byJsPath.keys) {
      if (path == key || path.endsWith('/$key')) {
        if (best == null || key.length > best.length) best = key;
      }
    }
    return best != null ? byJsPath[best] : null;
  }

  /// Writes the document logs of the [jsons] events to the `--log-dir`.
  /// The events are those of [eventsFilePath]: the `--log-dir` JSON report,
  /// or the user's `json:<path>` file reporter (kept, see [fileReporters]).
  bool _processJsonReportFile(List<Map<String, dynamic>> jsons) {
    var logDir = logDirectory;
    if (logDir == null) return false;

    var jsonReportFile = File(eventsFilePath);
    if (!jsonReportFile.existsSync()) return false;

    var suites = jsons.splitBefore((e) {
      var suite = e['suite'] as Map?;
      var p = suite?['path'];
      return p is String && p.endsWith("_test.dart");
    });

    var documentLogs = suites.expand((suiteLines) {
      var suite = suiteLines.firstWhereOrNull((e) {
        var suite = e['suite'] as Map?;
        var p = suite?['path'];
        return p is String && p.endsWith(".dart");
      });

      if (suite == null) return <_DocumentLog>[];

      var suite2 = suite['suite'] as Map?;
      var suitePath = suite2?['path'];

      const testMultiplePathMark = '[Bones_UI] testMultipleUI> path: ';

      var testMultiple = suiteLines.splitBefore((e) {
        if (e['messageType'] == 'print') {
          var m = e['message'];
          return m is String && m.startsWith(testMultiplePathMark);
        } else {
          return false;
        }
      });

      return testMultiple.expand((testLine) {
        var testMultipleUIPath = testLine
            .whereType<Map>()
            .where((e) => e['messageType'] == 'print')
            .where((e) {
              var m = e['message'];
              return m is String && m.startsWith(testMultiplePathMark);
            })
            .map((e) {
              var m = e['message'] as String;
              var idx = m.indexOf(testMultiplePathMark);
              return m.substring(idx + testMultiplePathMark.length).trim();
            })
            .firstOrNull;

        return testLine
            .whereType<Map>()
            .where((e) => e['messageType'] == 'print')
            .where((e) => _DocumentLog.matches(e['message']))
            .map(
              (e) => _DocumentLog.parse(
                e['message'],
                testPath: suitePath,
                testMultipleUIPath: testMultipleUIPath,
              ),
            );
      }).toList();
    }).toList();

    if (documentLogs.isNotEmpty) {
      printBox([
        'LOG DIRECTORY: ${logDir.path}',
        '» JSON report: ${jsonReportFile.path}',
        '» Document logs: ${documentLogs.length}',
      ]);

      var logBuildDir = Directory(pack_path.join(logDir.path, 'build'));
      logBuildDir.createSync();

      // The build output (with `web/`: the documents' `<base>`).
      _copyPathSync(
        bonesUIOutputDir.path,
        logBuildDir.path,
        clearIfExists: true,
      );

      for (var e in documentLogs) {
        var id = e.id.trim().replaceAll(RegExp(r'\W+'), '_');

        var testPath = e.testMultipleUIPath;
        if (testPath == null || testPath.trim().isEmpty) {
          testPath = e.testPath;
        }

        String documentsLogDirPath;
        String basePath;
        if (testPath != null) {
          var basename = pack_path.basename(testPath);
          basename = pack_path.withoutExtension(basename);
          basename = basename.replaceAll(RegExp(r'\W+'), '_');
          documentsLogDirPath = pack_path.join(logDir.path, 'test', basename);
          basePath = '../../build/web/';
        } else {
          documentsLogDirPath = pack_path.join(logDir.path, 'test');
          basePath = '../build/web/';
        }

        var documentsLogDir = Directory(documentsLogDirPath)
          ..createSync(recursive: true);

        var fPath = pack_path.join(
          documentsLogDir.path,
          'document_log--$id--${e.time.millisecondsSinceEpoch}.html',
        );

        var content = e.contentResolved(basePath: basePath, title: e.id);

        var f = File(fPath);
        f.writeAsStringSync(content);

        print('  -- $e\n     >> $fPath');
      }

      printTestInfo(jsons);
    }

    return true;
  }

  void printTestInfo(Iterable<dynamic> jsons) {
    try {
      var eventDone = jsons.whereType<Map>().lastWhere(
        (e) => e['type'] == 'done',
      );
      var testsDone = jsons
          .whereType<Map>()
          .where((e) => e['type'] == 'testDone')
          .toList();

      var testsSkipped = testsDone
          .whereType<Map>()
          .where((e) => e['skipped'] == true)
          .toList();

      var testsNotSkipped = testsDone
          .where((e) => e['skipped'] != true)
          .toList();

      var testsSuccess = testsNotSkipped
          .where((e) => e['result'] == 'success')
          .toList();

      var testsFail = testsNotSkipped
          .where((e) => e['result'] == 'failure')
          .toList();

      var sucess = eventDone['success'] as bool;
      var timeMs = eventDone['time'] as int;
      var time = Duration(milliseconds: timeMs);

      var testsInfo = [
        if (testsSuccess.isNotEmpty) '+${testsSuccess.length}',
        if (testsSkipped.isNotEmpty) '~${testsSkipped.length}',
        if (testsFail.isNotEmpty) '-${testsFail.length}',
      ];

      var testsInfoLine = testsInfo.isNotEmpty ? ' ${testsInfo.join(' ')}' : '';

      printBox([
        'Tests:$testsInfoLine',
        '» Sucess: $sucess',
        '» Time: ${time.inSeconds} sec',
      ]);
    } catch (e) {
      print('** Error processing test events: $e');
    }
  }

  /// Copies a directory respecting relative links.
  void _copyPathSync(String from, String to, {bool clearIfExists = false}) {
    if (pack_path.canonicalize(from) == pack_path.canonicalize(to)) {
      return;
    }

    if (pack_path.isWithin(from, to)) {
      throw ArgumentError('Cannot copy from $from to $to');
    }

    var toDir = Directory(to);

    if (clearIfExists && toDir.existsSync()) {
      print('-- CLEARING DIRECTORY: $to');
      toDir.deleteSync(recursive: true);
    }

    print('-- COPYING: $from -> $to');
    toDir.createSync(recursive: true);

    var dirList = Directory(from).listSync(recursive: true, followLinks: false);

    for (final file in dirList) {
      var filePath = pack_path.relative(file.path, from: from);

      final copyTo = pack_path.join(to, filePath);

      if (file is Directory) {
        Directory(copyTo).createSync(recursive: true);
      } else if (file is File) {
        File(file.path).copySync(copyTo);
      } else if (file is Link) {
        var target = file.targetSync();

        if (pack_path.isWithin(from, target)) {
          var targetRelative = pack_path.relative(target, from: from);
          var targetTo = pack_path.join(to, targetRelative);
          var copyToDir = pack_path.dirname(copyTo);
          var targetToRelative = pack_path.relative(targetTo, from: copyToDir);
          target = targetToRelative;
        }

        Link(copyTo).createSync(target, recursive: true);
      }
    }
  }

  /// Resolves the test args to pass to the `test` package.
  List<String> resolveTestArgs() {
    var testPlatform = platform;
    var testPauseAfterLoad = parsedArgs.pauseAfterLoad;
    var testDebug = parsedArgs.debug;
    var includeTags = parsedArgs.includeTags.variables.toList();
    var excludeTags = parsedArgs.excludeTags.variables.toList();
    var testsNames = parsedArgs.globalPatterns;
    var testCoverage = parsedArgs.coverage;
    var testReporter = parsedArgs.reporter;
    var testNoRetry = parsedArgs.noRetry;

    // `-j`/`--concurrency` (the `dart test` one): passed through only if
    // given (its default depends on the machine).
    var testConcurrency =
        packageTestArgs.any(
          (a) =>
              a == '-j' ||
              a == '--concurrency' ||
              a.startsWith('--concurrency=') ||
              RegExp(r'^-j\d+$').hasMatch(a),
        )
        ? parsedArgs.concurrency
        : null;

    final suiteDefaults = parsedArgs.suiteDefaults;

    var testTimeout = !headless ? Timeout.none : suiteDefaults.metadata.timeout;

    var testIgnoreTimeouts = suiteDefaults.ignoreTimeouts;
    var testRunSkipped = suiteDefaults.runSkipped;
    var testDart2jsArgs2 = dart2jsArgs;
    var testJsTrace = suiteDefaults.jsTrace;

    // A shard runs only its files (see [shardFiles]).
    var testsPaths = options.totalShards > 1 ? shardFiles.run : this.testsPaths;

    // No `--file-reporter` here: the file reporters (the user's ones and the
    // JSON events file of the timing records and document logs) are in the
    // generated configuration ([buildBonesUITestConfig]), always used:
    // `package:test` takes a single `--file-reporter` (the last one wins),
    // and would drop the user's one.

    var logDirectory = this.logDirectory;
    if (logDirectory != null) {
      logDirectory.createSync(recursive: true);
    }

    // `package:test` reads the precompiled suites from the build output of
    // the `--precompiled` compile directory (`<dir>/out`).
    var precompiled = options.precompiled != null
        ? bonesUIOutputDir.path
        : null;

    var testArgs = <String>[
      '--platform',
      testPlatform,
      if (testPauseAfterLoad) '--pause-after-load',
      if (testDebug || showUI) '--debug',
      if (testTimeout !=
          Configuration.empty.suiteDefaults.metadata.timeout) ...[
        '--timeout',
        testTimeout.toString(),
      ],
      if (testIgnoreTimeouts) '--ignore-timeouts',
      if (testRunSkipped) '--run-skipped',
      if (testNoRetry) '--no-retry',
      // Each test file is its own suite (its own Dart program in the
      // browser): the `testUI` skipping of `--fail-fast` only sees its own
      // file. `package:test`'s `--fail-fast` closes its engine at the first
      // failed test (of any file), so the remaining files don't run either.
      if (options.failFast) '--fail-fast',
      if (testReporter.isNotEmpty) ...['--reporter', testReporter],
      if (testConcurrency != null) ...['--concurrency', '$testConcurrency'],
      if (precompiled != null) ...['--precompiled', precompiled],
      if (includeTags.isNotEmpty) ...includeTags.expand((t) => ['-t', t]),
      if (excludeTags.isNotEmpty) ...excludeTags.expand((t) => ['-x', t]),
      if (testsNames.isNotEmpty)
        ...testsNames.expand(
          (p) => ['-n', p is RegExp ? p.pattern : p.toString()],
        ),
      if (testCoverage != null && testCoverage.isNotEmpty) ...[
        '--coverage',
        testCoverage,
      ],
      if (testJsTrace) '--js-trace',
      if (testDart2jsArgs2.isNotEmpty) ...[
        '--dart2js-args',
        testDart2jsArgs2.join(' '),
      ],
      ...testsPaths,
    ];

    return testArgs;
  }

  /// Resolves the test configuration path: always the generated
  /// [bonesUiTestConfigFile], that `include:`s the user's configuration
  /// (the `dart_test.yaml`, or the `--configuration` one).
  ///
  /// Also with a `--configuration` of the user: the generated configuration
  /// sets the HTML template (`custom_html_template_path`), that passes the
  /// test config (`window.bonesUITestConfig`: shards, `--auto-wait`,
  /// `--sleep-scale`, `--fail-fast`, timing records) to the browser, and the
  /// file reporters (the events file of the timing report). Passing the
  /// user's configuration directly left these options without effect in the
  /// browser, while the CLI still split the files in shards.
  String resolveTestConfigurationPath(Configuration testConfiguration) {
    // Always generated (with the template): a compile directory can be
    // kept between runs, and both depend on this run (its test config,
    // file reporters, and whether the user's configuration exists).
    generateBonesUITestConfigFile(
      userConfigFile: File(testConfiguration.configurationPath),
    );

    return bonesUiTestConfigFile.path;
  }

  /// Generates the [bonesUiTestConfigFile] and the template
  /// ([generateTestTemplateFile]). The [userConfigFile] (default:
  /// `dart_test.yaml`) is included if it exists.
  void generateBonesUITestConfigFile({File? userConfigFile}) {
    // Always generated: it has the test config of this run.
    generateTestTemplateFile();

    // Absolute: `include:` is resolved relative to the generated file (in
    // the compile directory).
    var dartTestConfigFile =
        (userConfigFile ?? File('dart_test.yaml')).absolute;
    var includeDartTestConfig = dartTestConfigFile.existsSync();

    var config = buildBonesUITestConfig(
      includeDartTestConfig,
      dartTestConfigFile,
    );

    bonesUiTestConfigFile.writeAsStringSync(config);
  }

  /// Builds the [bonesUiTestConfigFile] content.
  /// - If [includeDartTestConfig] is `true` should include the [dartTestConfigFile].
  /// - A detected date test configuration file.
  String buildBonesUITestConfig(
    bool includeDartTestConfig,
    File dartTestConfigFile,
  ) {
    String config =
        '''
##
## AUTO GENERATED:
##   $bonesUiTestCliTitle
##   ${DateTime.now()}
##

timeout: 60s
''';

    // The paths are JSON strings (double-quoted YAML scalars): a bare path
    // with ` #` (a comment) or `: ` (a mapping) wouldn't parse as written.
    //
    // `include:` is a URI reference (`package:test` reads it with
    // `p.fromUri`): written as a `file:` URI, so a path with `#`, `?` or
    // `%` (a fragment, a query, an escape in a URI) is read back as is.
    // `custom_html_template_path:` and `file_reporters:` are plain paths
    // (`package:test` opens them with `File(path)`).
    if (includeDartTestConfig) {
      config +=
          '\ninclude: '
          '${jsonEncode(Uri.file(dartTestConfigFile.path).toString())}\n';
    } else {
      config += '\nplatforms: [chrome]\n';
    }

    config +=
        '\ncustom_html_template_path: '
        '${jsonEncode(bonesUITestTemplateFile.path)}\n';

    // The file reporters: the user's ones and the JSON events file (see
    // [fileReporters]). A configuration file takes many (the command line a
    // single one). They override the included `dart_test.yaml` ones of the
    // same reporter. The paths are JSON strings: valid YAML scalars.
    var reporters = {...fileReporters, 'json': eventsFilePath};
    if (reporters.isNotEmpty) {
      config += '\nfile_reporters:\n';
      for (var MapEntry(key: reporter, value: path) in reporters.entries) {
        config += '  $reporter: ${jsonEncode(path)}\n';
      }
    }

    return config;
  }

  void generateTestTemplateFile() {
    var template = buildTestTemplateFile();
    bonesUITestTemplateFile.writeAsStringSync(template);
  }

  /// The HTML template of the test suites. It sets the test-config channel
  /// (`window.bonesUITestConfig`, [testConfig]) before the test script, and
  /// the test file of the page (a `<meta>`, see
  /// [BonesUITestConfig.runsWholeFile]: `{{testName}}` is HTML-escaped, as
  /// an attribute value expects).
  String buildTestTemplateFile() {
    var template =
        '''
<!DOCTYPE html>
<html>
<head>
  <title>{{testName}} - Bones_UI Test</title>
  <meta charset="utf-8">
  <meta name="${BonesUITestConfig.testFileMetaName}" content="{{testName}}">
  <link rel="stylesheet" href="../web/styles.css">
  <script>${testConfig.toJavaScript()}</script>
  {{testScript}}
  <script src="packages/test/dart.js"></script>
</head>
</html>
''';
    return template;
  }
}

/// A Bones_UI project compiler.
/// To run the UI tests the project must be compiled first.
class BonesUICompiler {
  /// The project directory. Default: [Directory.current]
  final Directory projectDir;

  /// Whether the [compileDir] is kept by [close] (a directory given to be
  /// reused: `--compile-dir`, `--precompiled`, `--precompile-only`).
  final bool keepCompileDir;

  /// - [dartRunner]: runs `build_runner` (default: a [DartRunner]). A test
  ///   passes a fake one, to simulate a build without running `build_runner`.
  BonesUICompiler({
    Directory? projectDir,
    Directory? compileDir,
    this.keepCompileDir = false,
    DartRunner? dartRunner,
  }) : projectDir = (projectDir ?? Directory.current).absolute,
       _compileDirResolved = compileDir?.absolute,
       _dartRunner = dartRunner ?? DartRunner();

  /// The [compileDir]: the given one (resolved in the constructor), or the
  /// temporary one, created at the first use of [compileDir]. `null` until
  /// then: [close] has nothing to delete.
  Directory? _compileDirResolved;

  /// The compilation directory. Defaults to a random temporary directory
  /// (`dart_test_bones_ui_*`), created at the first use: a run refused
  /// before (invalid options, `--help`, unparsable arguments) creates none,
  /// and so leaks none.
  Directory get compileDir =>
      _compileDirResolved ??= _createTempBonesUICompilerDir().absolute;

  /// Whether the [compileDir] is resolved: given, or the temporary one
  /// already created (by a use of [compileDir]).
  bool get isCompileDirResolved => _compileDirResolved != null;

  /// The name of the [outputDir] in the [compileDir].
  static const String outputDirName = 'out';

  /// The build output: `<compileDir>/out/`. The `build_runner -o` directory,
  /// the root served to the browser, and the precompiled layout
  /// (`--precompile-only`, `--precompiled`, see [BonesUIPrecompiler]).
  ///
  /// A subdirectory, so the [compileDir] itself can hold the files of this
  /// tool that must survive a rebuild ([ownerMarkerFile], the build inputs
  /// hash, the generated test configuration): `build_runner -o` needs an
  /// empty directory, and clearing one only ever deletes this one.
  Directory get outputDir =>
      Directory(pack_path.join(compileDir.path, outputDirName));

  /// Prepares the compiler.
  Future<void> prepare() async {
    compileDir.createSync(recursive: true);
  }

  /// Runs `build_runner` in [compile] (see the constructor's `dartRunner`).
  final DartRunner _dartRunner;

  /// Compiles the project to the [outputDir], with `build_runner`.
  ///
  /// - By default a test-only build ([BonesUITestBuildConfig]): no DDC
  ///   modules. With [fullBuild], the full build (the app's `build.yaml`).
  /// - Skipped if the [compileDir] has a build of the same inputs
  ///   ([BonesUIBuildInputs]): a directory kept between runs. Unless
  ///   [forceBuild] (`--force-build`: an input the hash doesn't see).
  /// - [excludedInputDirs]: directories never hashed as build inputs, in
  ///   addition to the [compileDir]: the outputs of the run (`--log-dir`,
  ///   `--report-dir`, `--coverage`), which would otherwise change the hash
  ///   of the next run when they are inside the build sources.
  /// - Throws a [StateError] if the [compileDir] is not owned by this tool
  ///   (see [_claimCompileDir]), before anything is written in it.
  Future<bool> compile({
    bool fullBuild = false,
    bool forceBuild = false,
    List<Directory> excludedInputDirs = const [],
  }) async {
    _claimCompileDir();

    var compileDirPath = compileDir.path;
    var outputDirPath = outputDir.path;

    var projectPath = projectDir.path;
    print('\n** Compiling Bone_UI project: $projectPath');

    print('-- BonesUI compile directory: $compileDirPath');

    var mode = fullBuild ? 'full' : 'test-only';
    String computeInputsHash() => BonesUIBuildInputs(
      projectDir,
      mode: mode,
      excludedDirs: [compileDir, ...excludedInputDirs],
    ).computeHash();

    var inputsHash = computeInputsHash();

    if (forceBuild) {
      print('-- `--force-build`: building.');
    } else if (BonesUIBuildInputs.readStoredHash(compileDir) == inputsHash &&
        // Also the output itself: an `out/` deleted by hand is rebuilt.
        outputDir.existsSync()) {
      print(
        '-- Build inputs unchanged (hash: $inputsHash): '
        'skipping `build_runner`.\n',
      );
      linkWebDirToTestDir();
      return true;
    }

    _clearPreviousBuild();

    print('-- Build mode: $mode\n');

    var buildArgs = ['run', 'build_runner', 'build', '-o', outputDirPath];

    BonesUITestBuildConfig? testBuildConfig;
    if (!fullBuild) {
      testBuildConfig = BonesUITestBuildConfig(projectDir);
      testBuildConfig.write();
      buildArgs.addAll(['-c', BonesUITestBuildConfig.configName]);
    }

    int exitCode;
    try {
      // dart run build_runner build -o /tmp/compileDir/out [-c bones_ui_test]
      exitCode = await _dartRunner.runDartCommand(
        buildArgs,
        workingDirectory: projectPath,
      );
    } finally {
      testBuildConfig?.delete();
    }

    if (exitCode != 0) {
      throw StateError("Dart build error. Exit code: $exitCode");
    }

    linkWebDirToTestDir();

    // Only after a completed build: a failed or interrupted one has no hash,
    // and is never taken as a valid build (see [_clearPreviousBuild]).
    //
    // Recomputed after the build, not the pre-build [inputsHash]: a builder
    // with `build_to: source` (`*.g.dart`, a version file) writes into the
    // sources, which are hashed by modification time; the pre-build hash
    // would never match the next run, rebuilding every time. A source output
    // the build left unchanged keeps its modification time (`build_runner`
    // skips writing a file whose content is identical), so the next run
    // matches this hash. The trade-off: a source edited while the build runs
    // is taken as built (`--force-build` rebuilds it).
    BonesUIBuildInputs.storeHash(compileDir, computeInputsHash());

    return true;
  }

  /// The file that marks a directory as a `bones_ui test` compile directory
  /// ([ownerMarkerFile]).
  static const String ownerMarkerFileName = '.bones_ui_compile_dir';

  /// The marker of a [compileDir] owned by this tool: written inside it by
  /// [_claimCompileDir], before anything else is written there. Never
  /// deleted by a rebuild (it's outside the [outputDir]): a build that
  /// fails or is interrupted leaves it, so the next run may clear its
  /// partial output.
  File get ownerMarkerFile =>
      File(pack_path.join(compileDir.path, ownerMarkerFileName));

  /// Claims the [compileDir] for this tool, before anything is written in
  /// it (called at the start of [compile]):
  ///
  /// - Absent or empty: created, and the [ownerMarkerFile] written.
  /// - With the [ownerMarkerFile]: owned already (a previous run).
  /// - Otherwise (not empty, no marker: a mistaken `--compile-dir`, or a
  ///   compile directory deleted and recreated by the user): refused, and
  ///   left untouched. Also the project directory, or a directory containing
  ///   it, even if marked.
  ///
  /// Throws a [StateError] when refused, or when the directory can't be
  /// created or marked (e.g. not writable): a clean build error (see
  /// `BonesUITestRunner._runBuildPhase`), not an uncaught
  /// [FileSystemException].
  void _claimCompileDir() {
    var compilePath = pack_path.canonicalize(compileDir.path);
    var projectPath = pack_path.canonicalize(projectDir.path);

    if (compilePath == projectPath ||
        pack_path.isWithin(compilePath, projectPath)) {
      throw StateError(
        "The compile directory can't be the project directory or contain "
        "it: $compilePath",
      );
    }

    try {
      compileDir.createSync(recursive: true);
      if (ownerMarkerFile.existsSync()) return;

      if (compileDir.listSync().isNotEmpty) {
        throw StateError(
          "Not a `bones_ui test` compile directory (not empty, no "
          "`$ownerMarkerFileName`): $compilePath",
        );
      }

      ownerMarkerFile.writeAsStringSync(
        'Compile directory of `bones_ui test`: its `$outputDirName/` '
        'directory is deleted and rebuilt when the build inputs change.\n',
      );
    } on FileSystemException catch (e) {
      throw StateError("Can't use the compile directory $compilePath: $e");
    }
  }

  /// Clears the previous build of the (claimed, see [_claimCompileDir])
  /// [compileDir], before building again: only the [outputDir] and the
  /// stored build inputs hash (first: a build interrupted after this has
  /// no hash, and is rebuilt by the next run). Nothing else in the
  /// [compileDir] is deleted.
  void _clearPreviousBuild() {
    var hashFile = File(
      pack_path.join(compileDir.path, BonesUIBuildInputs.hashFileName),
    );
    if (hashFile.existsSync()) hashFile.deleteSync();

    // `build_runner -o` needs an empty (or absent) directory.
    if (outputDir.existsSync()) {
      print('-- Clearing the previous build: ${outputDir.path}');
      outputDir.deleteSync(recursive: true);
    }
  }

  /// Links the content of the `web/` directory to the `test/` directory (of
  /// the [outputDir]).
  /// This is need to allow proper loading of resources,
  /// since the browser runs the tests at the `test/` directory.
  ///
  /// The links are relative (`test/x -> ../web/x`): a compile directory
  /// moved or copied (e.g. a precompiled one, as a CI artifact) keeps them
  /// valid. A broken or absolute link (of a previous version, or moved) is
  /// re-linked: also called at the start of a `--precompiled` run.
  bool linkWebDirToTestDir() {
    var webDir = Directory(pack_path.join(outputDir.path, 'web'));
    if (!webDir.existsSync()) return false;

    var testDir = Directory(pack_path.join(outputDir.path, 'test'));
    if (!testDir.existsSync()) return false;

    _linkDirectoryFiles(testDir, webDir);

    return true;
  }

  /// Links each entry of [targetDir] into [linkDst] (same name), with a
  /// relative link. Used by [linkWebDirToTestDir].
  ///
  /// - Missing: created.
  /// - A link that is broken, or absolute to a `web/` entry
  ///   ([_isAbsoluteWebLink]): re-linked (relative).
  /// - Anything else (a valid relative link, a file or directory of the
  ///   build itself): kept.
  void _linkDirectoryFiles(Directory linkDst, Directory targetDir) {
    var list = targetDir.listSync();

    print('** Linking directory content:');
    print('  >> ${targetDir.path} -> ${linkDst.path}');

    for (var e in list) {
      var name = pack_path.basename(e.path);
      if (name.isEmpty || name.startsWith('.')) {
        continue;
      }

      var linkPath = pack_path.join(linkDst.path, name);
      var relativeTarget = pack_path.relative(e.path, from: linkDst.path);

      // `followLinks: false`: a broken link is a `link`, not `notFound` (a
      // `File.existsSync` follows it, and then `createSync` fails on it).
      var type = FileSystemEntity.typeSync(linkPath, followLinks: false);

      if (type == FileSystemEntityType.notFound) {
        _createOrRepairLink(Link(linkPath), relativeTarget);
      } else if (type == FileSystemEntityType.link) {
        var link = Link(linkPath);
        var broken =
            FileSystemEntity.typeSync(linkPath) ==
            FileSystemEntityType.notFound;
        if (broken || _isAbsoluteWebLink(link.targetSync(), name)) {
          _createOrRepairLink(link, relativeTarget);
        }
      }
    }
  }

  /// Whether [target] is an absolute `.../web/<name>` link target: the form
  /// [_linkDirectoryFiles] used to create. Still valid, it may point to the
  /// original directory of a copied one (and break when that one is
  /// deleted): re-linked relative. Any other valid link is kept.
  static bool _isAbsoluteWebLink(String target, String name) =>
      pack_path.isAbsolute(target) &&
      pack_path.basename(target) == name &&
      pack_path.basename(pack_path.dirname(target)) == 'web';

  /// Creates [link] to [target], or updates it if it exists. Used by
  /// [_linkDirectoryFiles].
  ///
  /// The `--parallel-shards` children of a `--precompiled` run share the
  /// compile directory: one may (re)create a link between the check of
  /// another and its write. A failure is then ignored if the link is
  /// already right.
  static void _createOrRepairLink(Link link, String target) {
    try {
      if (link.existsSync()) {
        link.updateSync(target);
      } else {
        link.createSync(target);
      }
    } on FileSystemException {
      if (!link.existsSync() || link.targetSync() != target) rethrow;
    }
  }

  /// Deletes the [compileDir], unless [keepCompileDir] (a temporary one, or
  /// one given to the constructor, as before).
  void close() {
    // Not [compileDir]: it would create the temporary directory, to delete
    // it.
    var compileDir = _compileDirResolved;
    if (keepCompileDir || compileDir == null) return;
    if (compileDir.existsSync()) {
      compileDir.deleteSync(recursive: true);
    }
  }
}

class DartRunner {
  String? _dartExecutable;

  FutureOr<String> get dartExecutable async =>
      _dartExecutable ??= await _executablePath('dart');

  Future<int> runDartCommand(
    List<String> args, {
    String? workingDirectory,
    bool inheritStdio = false,
  }) async {
    var dartExecutable = await this.dartExecutable;

    workingDirectory ??= Directory.current.path;

    var processMode = inheritStdio
        ? ProcessStartMode.inheritStdio
        : ProcessStartMode.normal;

    var process = await Process.start(
      dartExecutable,
      args,
      workingDirectory: workingDirectory,
      mode: processMode,
    );

    if (processMode == ProcessStartMode.normal) {
      var outputDecoder = systemEncoding.decoder;

      process.stdout.transform(outputDecoder).forEach((o) => stdout.write(o));
      process.stderr.transform(outputDecoder).forEach((o) => stderr.write(o));
    }

    var exitCode = await process.exitCode;
    return exitCode;
  }

  static final Map<String, String> _whichExecutables = <String, String>{};

  Future<String> _executablePath(
    String executableName, {
    bool refresh = false,
  }) async {
    executableName = executableName.trim();

    String? binPath;

    if (!refresh) {
      binPath = _whichExecutables[executableName];
      if (binPath != null && binPath.isNotEmpty) {
        return binPath;
      }
    }

    binPath = await _whichExecutable(executableName);
    binPath ??= '';

    _whichExecutables[executableName] = binPath;

    return binPath.isNotEmpty ? binPath : executableName;
  }

  Future<String?> _whichExecutable(String executableName) async {
    var locator = Platform.isWindows ? 'where' : 'which';
    var result = await Process.run(locator, [executableName]);

    if (result.exitCode == 0) {
      var binPath = '${result.stdout}'.trim();
      return binPath;
    } else {
      return null;
    }
  }
}

/// The Bones_UI plugin:
/// a [PlatformPlugin] based on a wrapped [BrowserPlatform] instance and a [BonesUICompiler].
class BonesUIPlatform extends PlatformPlugin
    implements CustomizablePlatform<ExecutableSettings> {
  /// Instantiates a [BonesUIPlatform].
  static Future<BonesUIPlatform> create(
    BonesUICompiler bonesUICompiler, {
    bool showUI = false,
  }) async {
    final compileDirPath = bonesUICompiler.compileDir.path;

    if (compileDirPath.length < 5) {
      throw StateError("Invalid compile directory: $compileDirPath");
    }

    // The build output (`<compile dir>/out`) is the served root.
    final outputDirPath = bonesUICompiler.outputDir.path;

    var browserPlatform = await BrowserPlatform.start(root: outputDirPath);
    return BonesUIPlatform(browserPlatform, bonesUICompiler, showUI: showUI);
  }

  /// The wrapped [BrowserPlatform] instance.
  final BrowserPlatform browserPlatform;

  /// The Bones_UI project compiler.
  final BonesUICompiler bonesUICompiler;

  /// If `true` runs the tests showing the UI in the browser.
  final bool showUI;

  BonesUIPlatform(
    this.browserPlatform,
    this.bonesUICompiler, {
    this.showUI = false,
  });

  bool get headless => !showUI;

  /// The number of [load]s in progress (of any instance: the current
  /// directory is of the process): the current directory is the compile
  /// directory while it's above 0.
  static int _activeLoads = 0;

  /// The current directory before the first of the overlapping [load]s,
  /// restored by the last one to finish.
  static Directory? _workingDirBeforeLoads;

  @override
  Future<RunnerSuite?> load(
    String path,
    SuitePlatform platform,
    SuiteConfiguration suiteConfig,
    Map<String, Object?> message,
  ) async {
    print('** Compiling test...');

    // The suite is loaded from the build output (`<compile dir>/out`, the
    // root of the `browserPlatform`): the current directory is switched to
    // it while loading. The loads overlap (`-j`/`--concurrency`): each one
    // saving and restoring the directory around its `await` could leave the
    // process in the compile directory (a load saving it while another one
    // had switched it), and the later relative paths would resolve inside it.
    // So the first load switches it and the last one restores it (also on
    // errors).
    if (_activeLoads++ == 0) {
      _workingDirBeforeLoads = Directory.current;
      Directory.current = bonesUICompiler.outputDir;
    }

    try {
      return await browserPlatform.load(path, platform, suiteConfig, message);
    } finally {
      if (--_activeLoads == 0) {
        Directory.current = _workingDirBeforeLoads!;
        _workingDirBeforeLoads = null;
      }
    }
  }

  @override
  void customizePlatform(Runtime runtime, ExecutableSettings settings) =>
      browserPlatform.customizePlatform(runtime, settings);

  @override
  ExecutableSettings mergePlatformSettings(
    ExecutableSettings settings1,
    ExecutableSettings settings2,
  ) => browserPlatform.mergePlatformSettings(settings1, settings2);

  @override
  ExecutableSettings parsePlatformSettings(YamlMap settings) {
    var map = Map.from(settings);
    map['headless'] = headless;

    var settings2 = YamlMap.wrap(map);

    return browserPlatform.parsePlatformSettings(settings2);
  }

  /// Closes this instance, the [bonesUICompiler] and the wrapped [browserPlatform].
  @override
  Future close() async {
    await browserPlatform.close();

    return super.close();
  }
}

Directory _createTempBonesUICompilerDir() {
  var tempDir = Directory(Directory.systemTemp.path)
      .createTempSync('dart_test_bones_ui_');
  return Directory(tempDir.resolveSymbolicLinksSync());
}

class _DocumentLog {
  static bool matches(Object? o) {
    if (o == null) return false;
    var s = o.toString();
    return RegExp(r'>>>>>>\d+$').hasMatch(s) &&
        RegExp(r'^\[DOCUMENT\]\s*\[.*?\]<<<<<<.*').hasMatch(s);
  }

  final String id;

  final String content;

  final DateTime time;

  final bool decompressed;

  final String? testPath;

  final String? testMultipleUIPath;

  _DocumentLog(
    this.id,
    this.content,
    this.time, {
    this.decompressed = false,
    this.testPath,
    this.testMultipleUIPath,
  });

  factory _DocumentLog.parse(
    String msg, {
    String? testPath,
    String? testMultipleUIPath,
  }) {
    var match = RegExp(
      r'^\[DOCUMENT\]\s*\[(.*?)\]<<<<<<(\(GZIP:.*?\))?\n?(.*?)\n?>>>>>>(\d+)$',
      dotAll: true,
    ).firstMatch(msg.trim());

    var id = match!.group(1)!;
    var gzip = match.group(2);
    var content = match.group(3)!;
    var time = int.parse(match.group(4)!);

    var decompressed = false;
    if (gzip != null && gzip.isNotEmpty) {
      decompressed = true;
      content = content.trim();
      var compressed = base64.decode(content);
      // `throwOnError`: since `archive` 4.6.0 damaged data no longer throws
      // by default (it decodes partially).
      var bytes = GZipDecoder().decodeBytes(compressed, throwOnError: true);
      content = utf8.decode(bytes);
    }

    return _DocumentLog(
      id,
      content,
      DateTime.fromMillisecondsSinceEpoch(time),
      decompressed: decompressed,
      testPath: testPath,
      testMultipleUIPath: testMultipleUIPath,
    );
  }

  String contentResolved({String? basePath, String? title}) {
    var content = this.content;

    if (basePath != null && basePath.isNotEmpty) {
      content = _setContentBasePath(content, basePath);
    }

    if (title != null && title.trim().isNotEmpty) {
      content = _setContentTitle(content, title);
    }

    return content;
  }

  String _setContentBasePath(String content, String basePath) {
    var m = RegExp(
      r'<base\s+href="(.*?)"(.*?)>',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(content);

    if (m != null) {
      var attrs = m.group(2) ?? '';

      content = content.replaceFirst(
        RegExp(r'<base\s.*?>'),
        '<base href="$basePath"$attrs>',
      );
    } else {
      content = content.replaceFirst(
        RegExp(r'<head>'),
        '<head><base href="$basePath">',
      );
    }
    return content;
  }

  String _setContentTitle(String content, String title) {
    title = title.trim();

    var m = RegExp(
      r'<title>(.*?)</title>',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(content);

    if (m != null) {
      var prevTitle = m.group(1) ?? '';

      content = content.replaceFirst(
        RegExp(r'<title>.*?</title>'),
        '<title>$prevTitle - $title</title>',
      );
    } else {
      // No `<title>` to replace: insert one (like `_setContentBasePath`).
      content = content.replaceFirst(
        RegExp(r'<head>', caseSensitive: false),
        '<head><title>$title</title>',
      );
    }
    return content;
  }

  @override
  String toString({bool withContent = false}) {
    var head =
        'DOCUMENT[$id][$time]${decompressed ? '[decompressed]' : ''}'
        '${testPath != null ? '@$testPath' : ''}'
        '${testMultipleUIPath != null ? '@$testMultipleUIPath' : ''}';

    return withContent
        ? '$head:\n\n$content'
        : '$head{content: ${content.length}}';
  }
}
