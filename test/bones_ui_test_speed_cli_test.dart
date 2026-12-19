@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bones_ui/src/bones_ui_test_cli.dart' hide main;
import 'package:path/path.dart' as pack_path;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

/// A temporary directory, deleted after the test.
Directory _tempDir() {
  var dir = Directory.systemTemp.createTempSync('bones_ui_speed_test_');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

/// A compile directory (`compile/` in a [_tempDir]) as a previous build of
/// the current project left it: owned (its marker), with the build inputs
/// hash of the project stored and the build output (`out/`): the next build
/// skips `build_runner`.
Directory _compileDirWithStoredHash() {
  var compileDir = Directory(pack_path.join(_tempDir().path, 'compile'))
    ..createSync();
  File(pack_path.join(compileDir.path, BonesUICompiler.ownerMarkerFileName))
      .writeAsStringSync('test');
  Directory(pack_path.join(compileDir.path, BonesUICompiler.outputDirName))
      .createSync();
  BonesUIBuildInputs.storeHash(
    compileDir,
    BonesUIBuildInputs(
      Directory.current,
      mode: 'test-only',
      excludedDirs: [compileDir],
    ).computeHash(),
  );
  return compileDir;
}

/// A [DartRunner] that runs no command: [onBuild] simulates the
/// `build_runner` build of [BonesUICompiler.compile] (exit 0).
class _FakeBuildRunner extends DartRunner {
  final void Function() onBuild;

  _FakeBuildRunner(this.onBuild);

  @override
  Future<int> runDartCommand(
    List<String> args, {
    String? workingDirectory,
    bool inheritStdio = false,
  }) async {
    onBuild();
    return 0;
  }
}

void main() {
  group('BonesUITestOptions', () {
    test('defaults', () {
      var o = BonesUITestOptions.parse(['test/a_test.dart']);
      expect(o.fullBuild, isFalse);
      expect(o.compileDir, isNull);
      expect(o.dart2jsOpt, isNull);
      expect(o.totalShards, equals(1));
      expect(o.shardIndex, equals(0));
      expect(o.parallelShards, equals(1));
      expect(o.forceBuild, isFalse);
      expect(o.shardFileReporters, isNull);
      expect(o.autoWait, isFalse);
      expect(o.sleepScale, equals(1));
      expect(o.failFast, isFalse);
      expect(o.errors, isEmpty);
      expect(o.remainingArgs, equals(['test/a_test.dart']));
      expect(o.keptCompileDir, isNull);
    });

    test('all options, both forms', () {
      var o = BonesUITestOptions.parse([
        '--full-build',
        '--force-build',
        '--compile-dir',
        '/tmp/c',
        '--dart2js-opt=2',
        '--total-shards',
        '3',
        '--shard-index=1',
        '-j',
        '4',
        '--auto-wait',
        '--sleep-scale',
        '0.5',
        '--fail-fast',
        '--timing-file',
        't.json',
        '--report-dir=r',
        '-n',
        'x',
        'test/a_test.dart',
      ]);
      expect(o.errors, isEmpty);
      expect(o.fullBuild, isTrue);
      expect(o.forceBuild, isTrue);
      expect(o.compileDir, equals('/tmp/c'));
      expect(o.dart2jsOpt, equals('O2'));
      expect(o.dart2jsExtraArgs, equals(['-O2']));
      expect(o.totalShards, equals(3));
      expect(o.shardIndex, equals(1));
      // `-j` is the `dart test` concurrency, not shards:
      expect(o.parallelShards, equals(1));
      expect(o.autoWait, isTrue);
      expect(o.sleepScale, equals(0.5));
      expect(o.failFast, isTrue);
      // The path options are absolute (resolved at the parse):
      expect(o.timingFile, equals(File('t.json').absolute.path));
      expect(o.reportDir, equals(File('r').absolute.path));
      expect(o.keptCompileDir, equals('/tmp/c'));
      // The `dart test` ones are kept:
      expect(
        o.remainingArgs,
        equals(['-j', '4', '-n', 'x', 'test/a_test.dart']),
      );

      expect(
        BonesUITestOptions.parse(['--parallel-shards=4', 'test/a_test.dart'])
            .parallelShards,
        equals(4),
      );

      var config = o.toTestConfig();
      expect(config.shardIndex, equals(1));
      expect(config.totalShards, equals(3));
      expect(config.sleepScale, equals(0.5));
      expect(config.autoWait, isTrue);
      expect(config.failFast, isTrue);
      expect(config.report, isTrue);
    });

    test('invalid values', () {
      expect(
        BonesUITestOptions.parse(['--dart2js-opt', 'O9']).errors,
        isNotEmpty,
      );
      expect(
        BonesUITestOptions.parse(['--total-shards', '2', '--shard-index', '2'])
            .errors,
        isNotEmpty,
      );
      expect(
        BonesUITestOptions.parse(['--sleep-scale', '-1']).errors,
        isNotEmpty,
      );
      expect(
        BonesUITestOptions.parse(['--parallel-shards', '0']).errors,
        isNotEmpty,
      );
      expect(BonesUITestOptions.parse(['--compile-dir']).errors, isNotEmpty);
      expect(
        BonesUITestOptions.parse([
          '--precompile-only',
          'a',
          '--precompiled',
          'b',
        ]).errors,
        isNotEmpty,
      );
      // `--precompile-only` never runs the tests:
      expect(
        BonesUITestOptions.parse([
          '--precompile-only',
          'a',
          '--parallel-shards',
          '2',
        ]).errors,
        isNotEmpty,
      );
      expect(
        BonesUITestOptions.parse([
          '--parallel-shards',
          '2',
          '--total-shards',
          '2',
        ]).errors,
        isNotEmpty,
      );
      expect(
        BonesUITestOptions.parse(['--bones-ui-file-reporters', '[x']).errors,
        isNotEmpty,
      );
    });

    test('an empty path option is refused', () {
      for (var name in [
        '--report-dir',
        '--compile-dir',
        '--precompile-only',
        '--precompiled',
        '--timing-file',
        '--bones-ui-shard-report',
      ]) {
        for (var args in [
          ['$name=', 'test/a_test.dart'],
          [name, ' ', 'test/a_test.dart'],
        ]) {
          var o = BonesUITestOptions.parse(args);
          expect(
            o.errors,
            equals(['Empty path for `$name`.']),
            reason: '$args',
          );
          // Unset, not the current directory:
          expect(o.keptCompileDir, isNull, reason: '$args');
          expect(o.reportDir, isNull, reason: '$args');
          expect(o.timingFile, isNull, reason: '$args');
          expect(o.shardReportFile, isNull, reason: '$args');
          expect(o.remainingArgs, equals(['test/a_test.dart']));
        }
      }
    });

    test('-j/--concurrency pass through to `package:test`', () {
      for (var args in [
        ['-j', '4'],
        ['-j4'],
        ['--concurrency', '4'],
        ['--concurrency=4'],
      ]) {
        var o = BonesUITestOptions.parse([...args, 'test/a_test.dart']);
        expect(o.errors, isEmpty, reason: '$args');
        expect(o.parallelShards, equals(1), reason: '$args');
        expect(o.remainingArgs, equals([...args, 'test/a_test.dart']));
      }
    });

    test('--compiler', () {
      expect(
        BonesUITestOptions.parse(['--compiler', 'ddc']).isUnsupportedCompiler,
        isTrue,
      );
      expect(
        BonesUITestOptions.parse(['--compiler=dart2js']).isUnsupportedCompiler,
        isFalse,
      );
    });

    test('childArgs', () {
      var o = BonesUITestOptions.parse([
        '--parallel-shards',
        '3',
        '--sleep-scale',
        '0.5',
        '--fail-fast',
        '--auto-wait',
        'test/a_test.dart',
      ]);
      var args = o.childArgs(
        // The user's file reporter is replaced by the shard's own:
        baseArgs: [
          '--file-reporter',
          'json:out.json',
          '--file-reporter=expanded:x.txt',
          '-j',
          '2',
          'test/a_test.dart',
        ],
        index: 2,
        precompiledDir: '/p',
        shardReportFile: '/r.json',
        fileReporters: {'json': '/s/shard_2.json'},
        logDir: '/l/shard_3',
      );
      expect(
        args,
        equals([
          '-j',
          '2',
          'test/a_test.dart',
          '--precompiled',
          '/p',
          '--total-shards',
          '3',
          '--shard-index',
          '2',
          '--bones-ui-shard-report',
          '/r.json',
          '--bones-ui-file-reporters',
          '{"json":"/s/shard_2.json"}',
          '--auto-wait',
          '--sleep-scale',
          '0.5',
          '--fail-fast',
          '--log-dir',
          '/l/shard_3',
        ]),
      );

      // A child parses its own options back:
      var child = BonesUITestOptions.parse(args);
      expect(child.errors, isEmpty);
      expect(child.precompiled, equals('/p'));
      expect(child.totalShards, equals(3));
      expect(child.shardIndex, equals(2));
      expect(child.parallelShards, equals(1));
      expect(child.shardReportFile, equals('/r.json'));
      expect(child.shardFileReporters, equals({'json': '/s/shard_2.json'}));
      // (`--log-dir` is read by the runner.)
      expect(
        child.remainingArgs,
        equals(['-j', '2', 'test/a_test.dart', '--log-dir', '/l/shard_3']),
      );

      // The user's `--coverage` is replaced by the shard's own directory:
      for (var coverageArgs in [
        ['--coverage', 'cov'],
        ['--coverage=cov'],
      ]) {
        var coverageChildArgs = o.childArgs(
          baseArgs: [...coverageArgs, 'test/a_test.dart'],
          index: 0,
          precompiledDir: '/p',
          shardReportFile: '/r.json',
          fileReporters: const {},
          coverageDir: '/cov/shard_1',
        );
        expect(
          coverageChildArgs.where((a) => a.startsWith('--coverage')),
          equals(['--coverage']),
          reason: '$coverageArgs',
        );
        expect(
          coverageChildArgs,
          containsAllInOrder(['--coverage', '/cov/shard_1']),
        );
        expect(coverageChildArgs, isNot(contains('cov')));
      }
    });
  });

  group('shardTestFiles', () {
    var files = [
      'test/multi_test.dart',
      'test/a_test.dart',
      'test/b_test.dart',
      'test/c_test.dart',
    ];
    bool usesMulti(String f) => f.contains('multi');

    test('not sharded: all files, whole', () {
      var s = shardTestFiles(
        files,
        usesTestMultipleUI: usesMulti,
        shardIndex: 0,
        totalShards: 1,
      );
      expect(s.run, equals(files));
    });

    test('a testMultipleUI file in every shard; the others in one', () {
      var shards = [
        for (var i = 0; i < 2; ++i)
          shardTestFiles(
            files,
            usesTestMultipleUI: usesMulti,
            shardIndex: i,
            totalShards: 2,
          ),
      ];
      for (var s in shards) {
        expect(s.run, contains('test/multi_test.dart'));
        expect(s.whole, isNot(contains('test/multi_test.dart')));
        // Whole files are run files:
        expect(s.run, containsAll(s.whole));
      }
      // Each other file runs in exactly one shard:
      var whole = shards.expand((s) => s.whole).toList()..sort();
      expect(
        whole,
        equals(['test/a_test.dart', 'test/b_test.dart', 'test/c_test.dart']),
      );
    });

    test('more shards than files: an empty shard', () {
      var s = shardTestFiles(
        ['test/a_test.dart'],
        usesTestMultipleUI: (_) => false,
        shardIndex: 1,
        totalShards: 2,
      );
      expect(s.run, isEmpty);
    });

    test('runsWholeFile: on a path boundary', () {
      var config = BonesUITestConfig(
        shardIndex: 1,
        totalShards: 2,
        wholeFiles: ['test/a_test.dart'],
      );
      expect(config.runsWholeFile('test/a_test.dart'), isTrue);
      expect(config.runsWholeFile('x/test/a_test.dart'), isTrue);
      expect(config.runsWholeFile(r'.\test\a_test.dart'), isTrue);
      expect(config.runsWholeFile('test/ba_test.dart'), isFalse);
      expect(config.runsWholeFile(null), isFalse);

      var back = BonesUITestConfig.fromJson(
        jsonDecode(jsonEncode(config.toJson())) as Map,
      );
      expect(back.wholeFiles, equals(['test/a_test.dart']));
    });

    test('the runner shards the files by their source', () {
      // This package's own test files (the runner reads them from the
      // current directory, the project): one using `testMultipleUI` and two
      // without it. Not a temporary project with `Directory.current` set to
      // it: the current directory is global to the process, and the other
      // VM test files, run concurrently, resolve paths against it.
      const multi = 'test/bones_ui_test_speed_test.dart';
      const a = 'test/bones_ui_button_test.dart';
      const b = 'test/bones_ui_dialog_test.dart';
      expect(File(multi).readAsStringSync(), contains('testMultipleUI'));
      for (var plain in [a, b]) {
        expect(File(plain).readAsStringSync(), isNot(contains('testMultiple')));
      }

      List<String> runArgsOf(int shard) {
        var runner = BonesUITestRunner(
          args: ['--total-shards', '2', '--shard-index', '$shard', multi, a, b],
          compileDir: _tempDir(),
        );
        return runner
            .resolveTestArgs()
            .where((a) => a.endsWith('.dart'))
            .toList();
      }

      expect(runArgsOf(0), equals([multi, a]));
      expect(runArgsOf(1), equals([multi, b]));

      var runner1 = BonesUITestRunner(
        args: ['--total-shards', '2', '--shard-index', '1', multi, a, b],
        compileDir: _tempDir(),
      );
      expect(runner1.testConfig.wholeFiles, equals([b]));
      expect(
        runner1.buildTestTemplateFile(),
        contains('<meta name="bones-ui-test-file" content="{{testName}}">'),
      );
    });
  });

  group('BonesUITestConfig', () {
    test('defaults and JSON', () {
      var config = BonesUITestConfig.fromJson({});
      expect(config.toJson(), equals(BonesUITestConfig.defaults.toJson()));
      expect(config.isSharded, isFalse);
      expect(config.shardLabel, isEmpty);

      var config2 = BonesUITestConfig(
        shardIndex: 1,
        totalShards: 3,
        sleepScale: 0.25,
        autoWait: true,
        failFast: true,
        report: true,
        durationsMs: {'a': 10},
      );
      var back = BonesUITestConfig.fromJson(
        jsonDecode(jsonEncode(config2.toJson())) as Map,
      );
      expect(back.toJson(), equals(config2.toJson()));
      expect(back.shardLabel, equals('[s2/3]'));
    });

    test('invalid entries take the defaults', () {
      var config = BonesUITestConfig.fromJson({
        'shardIndex': 5,
        'totalShards': 2,
        'sleepScale': -3,
        'autoWait': 'no',
      });
      expect(config.shardIndex, equals(0));
      expect(config.totalShards, equals(2));
      expect(config.sleepScale, equals(1));
      expect(config.autoWait, isFalse);
    });

    test('toJavaScript escapes `</script>`', () {
      var js = BonesUITestConfig(
        durationsMs: {'</script><script>alert(1)</script>': 1},
      ).toJavaScript();
      expect(js, startsWith('window.bonesUITestConfig = {'));
      expect(js, isNot(contains('</script>')));
      expect(js, contains(r'\u003c/script>'));
    });
  });

  group('shardPaths', () {
    var paths = ['a', 'b', 'c', 'd', 'e', 'f', 'g'];

    List<List<String>> allShards(
      List<String> paths,
      int total, [
      Map<String, int>? durations,
    ]) => [
      for (var i = 0; i < total; ++i)
        shardPaths(
          paths,
          shardIndex: i,
          totalShards: total,
          durationsMs: durations,
        ),
    ];

    test('not sharded', () {
      expect(shardPaths(paths, shardIndex: 0, totalShards: 1), equals(paths));
    });

    test('by order: contiguous slices', () {
      expect(
        allShards(paths, 3),
        equals([
          ['a', 'b', 'c'],
          ['d', 'e'],
          ['f', 'g'],
        ]),
      );
    });

    test('each path in exactly one shard', () {
      for (var total = 1; total <= 9; ++total) {
        var shards = allShards(paths, total);
        expect(shards.expand((s) => s).toList()..sort(), equals(paths));
      }
    });

    test('more shards than paths: empty shards', () {
      var shards = allShards(['a', 'b'], 4);
      expect(shards.where((s) => s.isEmpty).length, equals(2));
      expect(shards.expand((s) => s).toList(), equals(['a', 'b']));
    });

    test('balanced by duration (greedy), original order kept', () {
      var durations = {
        'a': 100,
        'b': 10,
        'c': 10,
        'd': 50,
        'e': 50,
        'f': 10,
        'g': 10,
      };
      var shards = allShards(paths, 2, durations);
      // a (100) | d+e (100) then the 10s: alternating by the least total.
      int total(List<String> s) => s.fold(0, (t, p) => t + durations[p]!);
      expect(shards[0], contains('a'));
      expect(shards[1], containsAll(['d', 'e']));
      expect(
        (total(shards[0]) - total(shards[1])).abs(),
        lessThanOrEqualTo(10),
      );
      for (var s in shards) {
        // Declaration order:
        expect(s, equals(paths.where(s.contains).toList()));
      }
    });

    test('unmeasured paths take the average', () {
      var shards = allShards(['a', 'b', 'c'], 2, {'a': 100, 'b': 100});
      expect(shards.expand((s) => s).toList()..sort(), equals(['a', 'b', 'c']));
      expect(shards[0].length + shards[1].length, equals(3));
    });

    test('deterministic', () {
      var d = {'a': 5, 'b': 5, 'c': 5, 'd': 5};
      expect(
        allShards(['a', 'b', 'c', 'd'], 3, d),
        equals(allShards(['a', 'b', 'c', 'd'], 3, d)),
      );
    });
  });

  group('BonesUITestTimingReport', () {
    TestUITiming timing(String path, int ms, String shard) => TestUITiming(
      path: path,
      name: 'name of $path',
      ms: ms,
      shard: shard,
      tests: [TestTiming('t1', ms ~/ 2, 'success')],
      sleeps: [
        SleepSiteTiming('site1', 2, 300),
        SleepSiteTiming('site2', 1, 1000),
      ],
      autoWaitCount: 3,
      autoWaitMs: 90,
    );

    test('record line', () {
      var t = timing('a_testui.dart', 1000, '[s1/2]');
      var line = '${BonesUITestConfig.timingMarker}${jsonEncode(t.toJson())}';
      var parsed = TestUITiming.parseRecordLine(line)!;
      expect(parsed.toJson(), equals(t.toJson()));
      expect(parsed.sleepMs, equals(1300));
      expect(parsed.failed, isFalse);

      expect(TestUITiming.parseRecordLine('** Test UI Sleep: 300 ms'), isNull);
      expect(
        TestUITiming.parseRecordLine(
          '${BonesUITestConfig.timingMarker}{invalid',
        ),
        isNull,
      );
    });

    test('merge, sleep sites, durations, JSON and Markdown', () {
      var r1 = BonesUITestTimingReport(
        phasesMs: {'tests': 100},
        files: [timing('a', 1000, '[s1/2]')],
      );
      var r2 = BonesUITestTimingReport(
        phasesMs: {'tests': 300},
        files: [timing('b', 3000, '[s2/2]')],
      );

      var merged = BonesUITestTimingReport.merge(
        [r1, r2],
        phasesMs: {'build': 50},
      );

      expect(merged.files.map((f) => f.path), equals(['a', 'b']));
      // The longest of the shards (parallel):
      expect(merged.phasesMs, equals({'tests': 300, 'build': 50}));
      expect(merged.totalSleepMs, equals(2600));
      expect(merged.totalSleepCount, equals(6));
      expect(
        merged.sleepSites.map((s) => s.toJson()),
        equals([
          {'site': 'site2', 'count': 2, 'ms': 2000},
          {'site': 'site1', 'count': 4, 'ms': 600},
        ]),
      );
      expect(merged.durationsByPath(), equals({'a': 1000, 'b': 3000}));

      var back = BonesUITestTimingReport.fromJson(
        jsonDecode(merged.toJsonEncoded()) as Map,
      );
      expect(back.toJson(), equals(merged.toJson()));

      var md = merged.toMarkdown();
      expect(md, contains('## Slowest files'));
      expect(md, contains('| b | [s2/2] | 3.0 s |'));
      expect(md, contains('## Top fixed sleep sites'));
      expect(md, contains('| site2 | 2 | 2.0 s |'));

      expect(merged.summaryLines(), contains('» build: 50 ms'));
    });
  });

  group('BonesUITestBuildConfig', () {
    test('no build.yaml', () {
      var config = BonesUITestBuildConfig.buildConfig(null);
      expect(
        config,
        equals({
          'targets': {
            r'$default': {
              'builders': {
                'build_web_compilers:entrypoint': {'enabled': false},
              },
            },
          },
        }),
      );
    });

    test('merges the project build.yaml', () {
      var config = BonesUITestBuildConfig.buildConfig('''
targets:
  \$default:
    builders:
      my:builder:
        options:
          output: web/version.txt
      build_web_compilers:entrypoint:
        options:
          dart2js_args: [-O1]
builders:
  builder:
    import: "package:x/b.dart"
    builder_factories: ["b"]
''');
      var target = (config['targets'] as Map)[r'$default'] as Map;
      var builders = target['builders'] as Map;
      expect(
        builders['my:builder'],
        equals({
          'options': {'output': 'web/version.txt'},
        }),
      );
      expect(
        builders['build_web_compilers:entrypoint'],
        equals({
          'options': {
            'dart2js_args': ['-O1'],
          },
          'enabled': false,
        }),
      );
      // The builders' definitions are kept (read from this file only):
      expect((config['builders'] as Map).keys, equals(['builder']));
    });

    test('write / delete', () {
      var dir = _tempDir();
      File(pack_path.join(dir.path, 'build.yaml'))
          .writeAsStringSync('targets:\n  \$default:\n    sources: [lib/**]\n');
      var buildConfig = BonesUITestBuildConfig(dir);
      var file = buildConfig.write();
      expect(pack_path.basename(file.path), equals('build.bones_ui_test.yaml'));

      var content = file.readAsStringSync();
      var json = jsonDecode(
        content.split('\n').where((l) => !l.startsWith('#')).join('\n'),
      ) as Map;
      expect(
        (json['targets'] as Map)[r'$default'],
        equals({
          'sources': ['lib/**'],
          'builders': {
            'build_web_compilers:entrypoint': {'enabled': false},
          },
        }),
      );

      buildConfig.delete();
      expect(file.existsSync(), isFalse);
    });
  });

  group('BonesUIBuildInputs', () {
    test('hash changes with the inputs', () async {
      var dir = _tempDir();
      Directory(pack_path.join(dir.path, 'lib')).createSync();
      Directory(pack_path.join(dir.path, 'test')).createSync();
      File(pack_path.join(dir.path, 'pubspec.yaml')).writeAsStringSync('a');
      var libFile = File(pack_path.join(dir.path, 'lib', 'a.dart'))
        ..writeAsStringSync('x');

      String hash([String mode = 'test-only']) =>
          BonesUIBuildInputs(dir, mode: mode).computeHash();

      var h1 = hash();
      expect(h1, matches(RegExp(r'^[0-9a-f]{16}$')));
      expect(hash(), equals(h1));

      // The mode:
      expect(hash('full'), isNot(equals(h1)));

      // A new file:
      File(pack_path.join(dir.path, 'test', 'a_test.dart'))
          .writeAsStringSync('t');
      var h2 = hash();
      expect(h2, isNot(equals(h1)));

      // A changed file (size):
      libFile.writeAsStringSync('xyz');
      expect(hash(), isNot(equals(h2)));

      // Store / read:
      var compileDir = Directory(pack_path.join(dir.path, 'c'))..createSync();
      expect(BonesUIBuildInputs.readStoredHash(compileDir), isNull);
      BonesUIBuildInputs.storeHash(compileDir, h2);
      expect(BonesUIBuildInputs.readStoredHash(compileDir), equals(h2));
    });

    test('sourceRoots', () {
      var defaults = BonesUIBuildInputs.sourceRoots(null);
      expect(defaults.wholePackage, isFalse);
      expect(defaults.topLevelFiles, isTrue); // `README*`, ...
      expect(defaults.paths, containsAll(['bin', 'lib', 'test', 'web']));

      var custom = BonesUIBuildInputs.sourceRoots('''
targets:
  \$default:
    sources:
      include: [lib/**, assets/img/**, sass/main.scss, \$package\$]
      exclude: [lib/x/**]
''');
      expect(
        custom.paths,
        equals(['\$package\$', 'assets/img', 'lib', 'sass/main.scss']),
      );
      expect(custom.topLevelFiles, isFalse);

      var list = BonesUIBuildInputs.sourceRoots(
        'targets:\n  \$default:\n    sources: [web/**]\n  other:\n    x: 1\n',
      );
      // `other` has no `sources:`: the defaults.
      expect(list.paths, containsAll(['web', 'bin', 'lib']));

      expect(
        BonesUIBuildInputs.sourceRoots(
          'targets:\n  \$default:\n    sources: ["**/*.scss"]\n',
        ).wholePackage,
        isTrue,
      );
      expect(BonesUIBuildInputs.sourceRoots('[: bad').wholePackage, isTrue);
    });

    test('bin/ and build.yaml sources are inputs', () {
      var dir = _tempDir();
      File(pack_path.join(dir.path, 'pubspec.yaml')).writeAsStringSync('a');
      var binFile = File(pack_path.join(dir.path, 'bin', 'gen.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('x');

      String hash() => BonesUIBuildInputs(dir, mode: 'm').computeHash();

      var h1 = hash();
      binFile.writeAsStringSync('xyz');
      expect(hash(), isNot(equals(h1)));

      // A `sources:` directory outside the defaults:
      File(pack_path.join(dir.path, 'build.yaml')).writeAsStringSync(
        'targets:\n  \$default:\n    sources: [lib/**, sass/**]\n',
      );
      var sassFile = File(pack_path.join(dir.path, 'sass', 'a.scss'))
        ..createSync(recursive: true)
        ..writeAsStringSync('a');
      var h2 = hash();
      sassFile.writeAsStringSync('abc');
      expect(hash(), isNot(equals(h2)));
    });

    test('whole package: excluded dirs and the compile dir', () {
      var dir = _tempDir();
      File(pack_path.join(dir.path, 'build.yaml'))
          .writeAsStringSync('targets:\n  \$default:\n    sources: ["**"]\n');
      var compileDir = Directory(pack_path.join(dir.path, 'tmp_compile'))
        ..createSync();

      String hash() => BonesUIBuildInputs(
        dir,
        mode: 'm',
        excludedDirs: [compileDir],
      ).computeHash();

      var h1 = hash();
      for (var ignored in ['build', '.dart_tool', '.git', '.idea']) {
        File(pack_path.join(dir.path, ignored, 'x'))
          ..createSync(recursive: true)
          ..writeAsStringSync('x');
      }
      File(pack_path.join(compileDir.path, 'out.js')).writeAsStringSync('x');
      expect(hash(), equals(h1));

      File(pack_path.join(dir.path, 'other', 'y.txt'))
        ..createSync(recursive: true)
        ..writeAsStringSync('y');
      expect(hash(), isNot(equals(h1)));
    });

    test('symbolic links are followed, cycles visited once', () {
      var dir = _tempDir();
      var shared = _tempDir();
      File(pack_path.join(dir.path, 'pubspec.yaml')).writeAsStringSync('a');
      Directory(pack_path.join(dir.path, 'web')).createSync();
      var sharedFile = File(pack_path.join(shared.path, 'style.css'))
        ..writeAsStringSync('a');

      // `web/shared` -> a directory outside the project:
      Link(pack_path.join(dir.path, 'web', 'shared')).createSync(shared.path);
      // A cycle: `web/loop` -> `web`.
      Link(pack_path.join(dir.path, 'web', 'loop'))
          .createSync(pack_path.join(dir.path, 'web'));
      // A linked file:
      Link(pack_path.join(dir.path, 'web', 'linked.css'))
          .createSync(sharedFile.path);

      String hash() => BonesUIBuildInputs(dir, mode: 'm').computeHash();

      var h1 = hash();
      sharedFile.writeAsStringSync('abc');
      expect(hash(), isNot(equals(h1)));

      // A broken link doesn't fail the hash:
      Link(pack_path.join(dir.path, 'web', 'broken'))
          .createSync(pack_path.join(dir.path, 'nothing'));
      expect(hash(), matches(RegExp(r'^[0-9a-f]{16}$')));
    });

    test('pub workspace member: the root package config', () {
      // A pub workspace: only the root has `.dart_tool/package_config.json`,
      // resolving the members (`member`, and its path sibling `other`).
      var root = _tempDir();
      var member = Directory(pack_path.join(root.path, 'pkgs', 'member'))
        ..createSync(recursive: true);
      File(pack_path.join(member.path, 'pubspec.yaml')).writeAsStringSync('a');
      var otherLibFile = File(
        pack_path.join(root.path, 'pkgs', 'other', 'lib', 'o.dart'),
      )..createSync(recursive: true);

      var packageConfig = File(
        pack_path.join(root.path, '.dart_tool', 'package_config.json'),
      )..createSync(recursive: true);
      void writePackageConfig(String memberLanguageVersion) =>
          packageConfig.writeAsStringSync(
            jsonEncode({
              'configVersion': 2,
              'packages': [
                {
                  'name': 'member',
                  'rootUri': '../pkgs/member',
                  'packageUri': 'lib/',
                  'languageVersion': memberLanguageVersion,
                },
                {
                  'name': 'other',
                  'rootUri': '../pkgs/other',
                  'packageUri': 'lib/',
                  'languageVersion': '3.0',
                },
              ],
            }),
          );
      writePackageConfig('3.8');

      expect(
        BonesUIBuildInputs.findPackageConfigFile(member).path,
        equals(packageConfig.absolute.path),
      );
      // From the workspace root itself (its own one):
      expect(
        BonesUIBuildInputs.findPackageConfigFile(root).path,
        equals(packageConfig.absolute.path),
      );

      var precompiler = BonesUIPrecompiler(
        outputDir: _tempDir(),
        projectDir: member,
      );
      expect(
        precompiler.packageConfigFile.path,
        equals(packageConfig.absolute.path),
      );

      String hash() => BonesUIBuildInputs(member, mode: 'm').computeHash();

      var h1 = hash();
      // The root package config is an input:
      writePackageConfig('3.10');
      var h2 = hash();
      expect(h2, isNot(equals(h1)));
      // And the `lib/` of the path packages it resolves:
      otherLibFile.writeAsStringSync('changed');
      expect(hash(), isNot(equals(h2)));
    });
  });

  group('mapperOfFrameUrl', () {
    var mappers = {
      'test/a_test.dart.browser_test.dart.js': 'A',
      'test/sub/a_test.dart.browser_test.dart.js': 'SUB_A',
      'test/b_test.dart.browser_test.dart.js': 'B',
    };

    test('by the JS file of the frame', () {
      String? of(String url) =>
          BonesUITestRunner.mapperOfFrameUrl(mappers, url);

      expect(
        of('http://localhost:1/s3cr3t/test/b_test.dart.browser_test.dart.js'),
        equals('B'),
      );
      expect(
        of('http://localhost:1/x/test/a_test.dart.browser_test.dart.js'),
        equals('A'),
      );
      expect(
        of('http://localhost:1/x/test/sub/a_test.dart.browser_test.dart.js'),
        equals('SUB_A'),
      );
      // Not a precompiled file of this run: not mapped (no guess).
      expect(
        of('http://localhost:1/x/test/ba_test.dart.browser_test.dart.js'),
        isNull,
      );
      expect(of('http://localhost:1/packages/test/dart.js'), isNull);
    });
  });

  group('BonesUITestRunner (speed options)', () {
    test('template has the test config', () {
      var runner = BonesUITestRunner(
        args: ['--sleep-scale', '0.5', '--auto-wait', 'test/a_test.dart'],
        compileDir: _tempDir(),
      );
      var template = runner.buildTestTemplateFile();
      expect(template, contains('<script>window.bonesUITestConfig = {'));
      expect(template, contains('"sleepScale":0.5'));
      expect(template, contains('"autoWait":true'));
      expect(template, contains('{{testScript}}'));
    });

    test('a shard has its own template and config files', () {
      var runner = BonesUITestRunner(
        args: ['--total-shards', '3', '--shard-index', '1', 'test/a_test.dart'],
        compileDir: _tempDir(),
      );
      expect(
        pack_path.basename(runner.bonesUITestTemplateFile.path),
        equals('bones_ui_test.s2.html.tpl'),
      );
      expect(
        pack_path.basename(runner.bonesUiTestConfigFile.path),
        equals('bones_ui_test_config.s2.yaml'),
      );
      expect(runner.testConfig.shardLabel, equals('[s2/3]'));
    });

    test('resolveTestArgs: events file, precompiled and -O', () {
      var dir = _tempDir();
      var runner = BonesUITestRunner(
        args: [
          '--precompiled',
          dir.path,
          '--dart2js-opt',
          'O3',
          '-j',
          '3',
          'test/a_test.dart',
        ],
      );
      var args = runner.resolveTestArgs();
      // The file reporters are in the generated configuration:
      expect(args, isNot(contains('--file-reporter')));
      // The build output of the precompiled compile directory:
      expect(
        args,
        containsAllInOrder([
          '--precompiled',
          pack_path.join(dir.absolute.path, BonesUICompiler.outputDirName),
        ]),
      );
      expect(args.join(' '), contains('-O3'));
      // `-j` is passed through to `package:test`:
      expect(args.join(' '), contains('--concurrency 3'));
      expect(runner.bonesUICompiler.keepCompileDir, isTrue);
      expect(runner.bonesUICompileDir.path, equals(dir.absolute.path));

      runner.resolveTestConfigurationPath(runner.parsedArgs);
      expect(
        runner.bonesUiTestConfigFile.readAsStringSync(),
        contains(
          'file_reporters:\n  json: ${jsonEncode(runner.eventsFilePath)}\n',
        ),
      );
    });

    test('the user file reporter is kept (with the events file)', () {
      var dir = _tempDir();
      var out = pack_path.join(dir.path, 'out.txt');
      var runner = BonesUITestRunner(
        args: ['--file-reporter', 'expanded:$out', 'test/a_test.dart'],
        compileDir: _tempDir(),
      );
      expect(runner.resolveTestArgs(), isNot(contains('--file-reporter')));
      runner.resolveTestConfigurationPath(runner.parsedArgs);
      var config = runner.bonesUiTestConfigFile.readAsStringSync();
      expect(config, contains('  expanded: ${jsonEncode(out)}\n'));
      expect(config, contains('  json: ${jsonEncode(runner.eventsFilePath)}'));

      // A JSON one is the events file:
      var json = pack_path.join(dir.path, 'events.json');
      var runner2 = BonesUITestRunner(
        args: ['--file-reporter', 'json:$json', 'test/a_test.dart'],
        compileDir: _tempDir(),
      );
      expect(runner2.eventsFilePath, equals(json));

      // With a `--configuration` of the user: also in the generated
      // configuration (that includes the user's one), with the events file
      // and the configuration's own file reporters.
      var custom = File(pack_path.join(dir.path, 'custom.yaml'))
        ..writeAsStringSync('file_reporters:\n  github: gh.txt\n');
      var runner3 = BonesUITestRunner(
        args: [
          '--configuration',
          custom.path,
          '--file-reporter',
          'expanded:$out',
          'test/a_test.dart',
        ],
        compileDir: _tempDir(),
      );
      expect(runner3.resolveTestArgs(), isNot(contains('--file-reporter')));
      runner3.resolveTestConfigurationPath(runner3.parsedArgs);
      var config3 = runner3.bonesUiTestConfigFile.readAsStringSync();
      expect(
        config3,
        contains(
          'include: ${jsonEncode(Uri.file(custom.absolute.path).toString())}',
        ),
      );
      expect(config3, contains('  expanded: ${jsonEncode(out)}\n'));
      expect(
        config3,
        contains('  github: ${jsonEncode(File('gh.txt').absolute.path)}\n'),
      );
      expect(
        config3,
        contains('  json: ${jsonEncode(runner3.eventsFilePath)}'),
      );
    });

    test('a custom --configuration gets the test config template', () {
      var custom = File(pack_path.join(_tempDir().path, 'custom.yaml'))
        ..writeAsStringSync('timeout: 10s\n');
      var runner = BonesUITestRunner(
        args: [
          '--configuration',
          custom.path,
          '--total-shards',
          '2',
          '--shard-index',
          '1',
          '--auto-wait',
          '--fail-fast',
          'test/a_test.dart',
        ],
        compileDir: _tempDir(),
      );
      expect(
        runner.resolveTestConfigurationPath(runner.parsedArgs),
        equals(runner.bonesUiTestConfigFile.path),
      );
      var config = runner.bonesUiTestConfigFile.readAsStringSync();
      expect(
        config,
        contains(
          'custom_html_template_path: '
          '${jsonEncode(runner.bonesUITestTemplateFile.path)}',
        ),
      );
      var template = runner.bonesUITestTemplateFile.readAsStringSync();
      expect(template, contains('bonesUITestConfig'));
      expect(template, contains(runner.testConfig.toJavaScript()));
      expect(runner.testConfig.autoWait, isTrue);
      expect(runner.testConfig.failFast, isTrue);
      expect(runner.testConfig.shardIndex, equals(1));
    });

    test('config paths with ` #` and `: ` are valid YAML', () {
      // A ` #` starts a YAML comment and a `: ` a mapping: as bare scalars
      // these paths would be truncated or not parse at all.
      var weirdDir = Directory(pack_path.join(_tempDir().path, 'dir #1: x'))
        ..createSync();
      var custom = File(pack_path.join(weirdDir.path, 'my #conf: a.yaml'))
        ..writeAsStringSync('timeout: 10s\n');
      var compileDir = Directory(pack_path.join(weirdDir.path, 'compile #c'))
        ..createSync();

      var runner = BonesUITestRunner(
        args: ['--configuration', custom.path, 'test/a_test.dart'],
        compileDir: compileDir,
      );
      runner.resolveTestConfigurationPath(runner.parsedArgs);

      var yaml =
          loadYaml(runner.bonesUiTestConfigFile.readAsStringSync()) as Map;
      expect(pack_path.fromUri(yaml['include']), equals(custom.absolute.path));
      expect(
        yaml['custom_html_template_path'],
        equals(runner.bonesUITestTemplateFile.path),
      );
    });

    test('config paths with ` #`, `?` and `%20` read back as '
        '`package:test` does', () {
      // `include:` is a URI reference for `package:test` (`p.fromUri`,
      // joined to the directory of the including file): as a bare path,
      // `#` would start a fragment, `?` a query, and `%20` decode to ` `.
      // The template and the file reporters are plain paths (`File(path)`).
      var weirdDir = Directory(pack_path.join(_tempDir().path, 'dir #1?q'))
        ..createSync();
      var custom = File(pack_path.join(weirdDir.path, 'my%20conf #2?.yaml'))
        ..writeAsStringSync('timeout: 10s\n');
      var compileDir = Directory(pack_path.join(weirdDir.path, 'c%41 #?'))
        ..createSync();
      var out = pack_path.join(weirdDir.path, 'out%20 #?.txt');

      var runner = BonesUITestRunner(
        args: [
          '--configuration',
          custom.path,
          '--file-reporter',
          'expanded:$out',
          'test/a_test.dart',
        ],
        compileDir: compileDir,
      );
      runner.resolveTestConfigurationPath(runner.parsedArgs);

      var configFile = runner.bonesUiTestConfigFile;
      var yaml = loadYaml(configFile.readAsStringSync()) as Map;

      // As `package:test`'s configuration loader resolves `include:`:
      var includePath = pack_path.join(
        pack_path.dirname(configFile.absolute.path),
        pack_path.fromUri(yaml['include'] as String),
      );
      expect(includePath, equals(custom.absolute.path));
      expect(File(includePath).existsSync(), isTrue);

      expect(
        File(yaml['custom_html_template_path'] as String).existsSync(),
        isTrue,
      );
      expect(
        (yaml['file_reporters'] as Map)['expanded'],
        equals(pack_path.absolute(out)),
      );

      // The same `include:` in a user's configuration is followed as a URI
      // too (the `custom_html_template_path` check of `--configuration`):
      var base = File(pack_path.join(weirdDir.path, 'base #b.yaml'))
        ..writeAsStringSync('custom_html_template_path: my.html.tpl\n');
      var including = File(pack_path.join(weirdDir.path, 'including.yaml'))
        ..writeAsStringSync(
          'include: ${jsonEncode(pack_path.toUri(pack_path.basename(base.path)).toString())}\n',
        );
      expect(
        BonesUITestRunner.findCustomHtmlTemplatePath(including),
        equals('my.html.tpl'),
      );
    });

    test('a missing --configuration is refused', () async {
      var runner = BonesUITestRunner(
        args: [
          '--configuration',
          pack_path.join(_tempDir().path, 'missing.yaml'),
          'test/a_test.dart',
        ],
        compileDir: _tempDir(),
      );
      var prevExitCode = exitCode;
      try {
        expect(await runner.execute(), isFalse);
        expect(exitCode, equals(64));
      } finally {
        exitCode = prevExitCode;
      }
    });

    test('relative path options are absolute', () {
      var options = BonesUITestOptions.parse([
        '--precompiled',
        'build/ui',
        '--report-dir',
        './reports/../reports',
        '--timing-file',
        't.json',
        'test/a_test.dart',
      ]);
      expect(options.precompiled, equals(File('build/ui').absolute.path));
      expect(options.reportDir, equals(File('reports').absolute.path));
      expect(options.timingFile, equals(File('t.json').absolute.path));
      expect(options.keptCompileDir, equals(options.precompiled));

      var compileOptions = BonesUITestOptions.parse(['--compile-dir', 'c']);
      expect(compileOptions.compileDir, equals(File('c').absolute.path));
      var precompileOnly = BonesUITestOptions.parse(['--precompile-only', 'p']);
      expect(precompileOnly.precompileOnly, equals(File('p').absolute.path));

      // Passed absolute to `package:test` (that resolves it while the current
      // directory is the compile directory). A relative path to a temporary
      // directory: the runner creates its compile directory.
      var precompiledDir = _tempDir().path;
      var runner = BonesUITestRunner(
        args: [
          '--precompiled',
          pack_path.relative(precompiledDir),
          'test/a_test.dart',
        ],
      );
      expect(
        runner.resolveTestArgs(),
        containsAllInOrder([
          '--precompiled',
          pack_path.join(precompiledDir, BonesUICompiler.outputDirName),
        ]),
      );
      expect(runner.bonesUICompileDir.path, equals(precompiledDir));

      var logRunner = BonesUITestRunner(
        args: ['--log-dir', 'logs', 'test/a_test.dart'],
        compileDir: _tempDir(),
      );
      expect(logRunner.logDirectory!.path, equals(File('logs').absolute.path));
    });

    test('test paths are project-relative and normalized', () {
      var project = Directory.current.path;
      var normalized = BonesUITestRunner.normalizeTestsPaths([
        'test/a_test.dart',
        './test/b_test.dart',
        pack_path.join(project, 'test', 'c_test.dart'),
        'test/x/../a_test.dart',
        '../other/test/d_test.dart',
        '/elsewhere/e_test.dart',
      ], projectDir: project);
      expect(
        normalized.inside,
        equals(['test/a_test.dart', 'test/b_test.dart', 'test/c_test.dart']),
      );
      expect(
        normalized.outside,
        equals(['../other/test/d_test.dart', '/elsewhere/e_test.dart']),
      );

      var runner = BonesUITestRunner(
        args: [
          pack_path.join(project, 'test', 'a_test.dart'),
          './test/b_test.dart',
        ],
        compileDir: _tempDir(),
      );
      expect(
        runner.testsPaths,
        equals(['test/a_test.dart', 'test/b_test.dart']),
      );
      // Passed normalized to `package:test`:
      expect(
        runner.resolveTestArgs(),
        containsAllInOrder(['test/a_test.dart', 'test/b_test.dart']),
      );
    });

    test('test files outside the project are refused', () async {
      var runner = BonesUITestRunner(
        args: ['../other/test/d_test.dart'],
        compileDir: _tempDir(),
      );
      var prevExitCode = exitCode;
      try {
        expect(await runner.execute(), isFalse);
        expect(exitCode, equals(64));
      } finally {
        exitCode = prevExitCode;
      }
    });

    test('the generated configuration is always regenerated', () {
      var runner = BonesUITestRunner(
        args: ['test/a_test.dart'],
        compileDir: _tempDir(),
      );
      runner.resolveTestConfigurationPath(runner.parsedArgs);
      runner.bonesUiTestConfigFile.writeAsStringSync('# stale');
      runner.resolveTestConfigurationPath(runner.parsedArgs);
      expect(
        runner.bonesUiTestConfigFile.readAsStringSync(),
        contains(bonesUiTestCliTitle),
      );
    });

    test('--timing-file durations reach the test config', () {
      var dir = _tempDir();
      var timingFile = File(pack_path.join(dir.path, 't.json'))
        ..writeAsStringSync(
          BonesUITestTimingReport(
            files: [TestUITiming(path: 'a_testui.dart', name: 'a', ms: 1234)],
          ).toJsonEncoded(),
        );
      var runner = BonesUITestRunner(
        args: ['--timing-file', timingFile.path, 'test/a_test.dart'],
        compileDir: _tempDir(),
      );
      expect(runner.testConfig.durationsMs, equals({'a_testui.dart': 1234}));
    });

    test('execute: invalid options', () async {
      var runner = BonesUITestRunner(
        args: ['--compiler', 'ddc', 'test/a_test.dart'],
        compileDir: _tempDir(),
      );
      var prevExitCode = exitCode;
      expect(await runner.execute(), isFalse);
      expect(exitCode, equals(64));
      exitCode = prevExitCode;

      // `--parallel-shards` and `--total-shards` need test files:
      for (var args in [
        ['--parallel-shards', '2'],
        ['--total-shards', '2', '--shard-index', '1'],
      ]) {
        var runner2 = BonesUITestRunner(args: args, compileDir: _tempDir());
        expect(await runner2.execute(), isFalse, reason: '$args');
        expect(exitCode, equals(64));
        exitCode = prevExitCode;
      }

      // `--precompile-only` with `--parallel-shards`: refused, nothing runs.
      var runner3 = BonesUITestRunner(
        args: [
          '--precompile-only',
          _tempDir().path,
          '--parallel-shards',
          '2',
          'test/a_test.dart',
        ],
      );
      expect(await runner3.execute(), isFalse);
      expect(exitCode, equals(64));
      exitCode = prevExitCode;

      // An empty path option (exit 64, before the run):
      var runner4 = BonesUITestRunner(
        args: ['--report-dir=', 'test/a_test.dart'],
      );
      expect(await runner4.execute(), isFalse);
      expect(exitCode, equals(64));
      exitCode = prevExitCode;
    });

    test('execute: invalid options create no temporary directory', () async {
      var prevExitCode = exitCode;
      try {
        for (var args in [
          ['--compiler', 'ddc', 'test/a_test.dart'],
          ['--parallel-shards', '2'],
          ['--report-dir=', 'test/a_test.dart'],
        ]) {
          var runner = BonesUITestRunner(args: args);
          expect(await runner.execute(), isFalse, reason: '$args');
          expect(exitCode, equals(64), reason: '$args');
          // Created at the first use only: the options were refused before.
          expect(
            runner.bonesUICompiler.isCompileDirResolved,
            isFalse,
            reason: '$args',
          );
        }
      } finally {
        exitCode = prevExitCode;
      }
    });

    test('execute: a failed precompile (--parallel-shards) is an error, '
        'and the compile directory is deleted', () async {
      // A compile directory given to the runner (not kept: deleted by
      // `close`, as a temporary one), with the build inputs hash of the
      // project stored (`build_runner` skipped) and a test file that
      // `dart2js` can't compile.
      var compileDir = _compileDirWithStoredHash();
      File(pack_path.join(compileDir.path, 'out', 'test', 'broken_test.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('void main() { not valid Dart }\n');

      var runner = BonesUITestRunner(
        args: ['--parallel-shards', '2', 'test/broken_test.dart'],
        compileDir: compileDir,
      );

      var prevExitCode = exitCode;
      try {
        // No exception out of `execute`: a clean error and a non-zero exit.
        expect(await runner.execute(), isFalse);
        expect(exitCode, equals(1));
      } finally {
        exitCode = prevExitCode;
      }
      expect(compileDir.existsSync(), isFalse);
    }, timeout: Timeout(Duration(minutes: 3)));

    test('execute: a shard without test files exits 79 in a '
        '`--parallel-shards` child only', () async {
      // The compile directories have the build inputs hash of the project
      // stored ([_compileDirWithStoredHash]): `build_runner` skipped.

      // 1 file (run whole: no `testMultipleUI`), 2 shards: shard index 1 has
      // no file, and runs no test (no `tests` phase).
      const shardArgs = [
        '--total-shards',
        '2',
        '--shard-index',
        '1',
        'test/bones_ui_version_test.dart',
      ];

      var prevExitCode = exitCode;
      try {
        exitCode = 0;
        var child = BonesUITestRunner(
          args: [
            ...shardArgs,
            '--bones-ui-shard-report',
            pack_path.join(_tempDir().path, 'shard_1.json'),
          ],
          compileDir: _compileDirWithStoredHash(),
        );
        expect(child.shardFiles.run, isEmpty);
        expect(await child.execute(), isTrue);
        expect(child.phasesMs, isNot(contains('tests')));
        expect(exitCode, equals(BonesUITestRunner.noTestsRanExitCode));
        // With the other shard (no matching test, or tests run), the parent:
        expect(
          BonesUITestRunner.parallelShardsExitCode([
            BonesUITestRunner.noTestsRanExitCode,
            exitCode,
          ]),
          equals(BonesUITestRunner.noTestsRanExitCode),
        );
        expect(
          BonesUITestRunner.parallelShardsExitCode([0, exitCode]),
          equals(0),
        );

        exitCode = 0;
        var userShard = BonesUITestRunner(
          args: shardArgs,
          compileDir: _compileDirWithStoredHash(),
        );
        expect(await userShard.execute(), isTrue);
        expect(userShard.phasesMs, isNot(contains('tests')));
        expect(exitCode, equals(0));
      } finally {
        exitCode = prevExitCode;
      }
    });

    test('--fail-fast is passed to `package:test`', () {
      // Each test file is its own suite: `package:test`'s `--fail-fast`
      // stops the remaining files.
      expect(
        BonesUITestRunner(
          args: ['--fail-fast', 'test/a_test.dart'],
          compileDir: _tempDir(),
        ).resolveTestArgs(),
        contains('--fail-fast'),
      );
      expect(
        BonesUITestRunner(
          args: ['test/a_test.dart'],
          compileDir: _tempDir(),
        ).resolveTestArgs(),
        isNot(contains('--fail-fast')),
      );
    });

    /// A failed `build_runner` ([BonesUICompiler.compile] of a project
    /// without a `pubspec.yaml`).
    Matcher throwsBuildError() => throwsA(
      isA<StateError>().having(
        (e) => e.message,
        'message',
        contains('Dart build error'),
      ),
    );

    /// The files under [dir] (relative paths), sorted.
    List<String> filesOf(Directory dir) =>
        dir
            .listSync(recursive: true)
            .whereType<File>()
            .map((f) => pack_path.relative(f.path, from: dir.path))
            .toList()
          ..sort();

    test('compile: an unrelated non-empty directory is refused, '
        'untouched', () async {
      var dir = _tempDir();
      File(pack_path.join(dir.path, 'important.txt')).writeAsStringSync('!');
      File(pack_path.join(dir.path, 'out', 'mine.txt'))
        ..createSync(recursive: true)
        ..writeAsStringSync('mine');
      var compiler = BonesUICompiler(
        projectDir: _tempDir(),
        compileDir: dir,
        keepCompileDir: true,
      );
      await expectLater(
        compiler.compile(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Not a `bones_ui test` compile directory'),
          ),
        ),
      );
      // Untouched: no marker written, nothing deleted (not even `out/`).
      expect(filesOf(dir), equals(['important.txt', 'out/mine.txt']));

      compiler.close();
      expect(filesOf(dir), equals(['important.txt', 'out/mine.txt']));

      // The project directory (or one containing it) is refused even if
      // marked.
      var project = _tempDir();
      File(pack_path.join(project.path, BonesUICompiler.ownerMarkerFileName))
          .writeAsStringSync('x');
      File(pack_path.join(project.path, 'lib', 'a.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('// a');
      await expectLater(
        BonesUICompiler(
          projectDir: project,
          compileDir: project,
          keepCompileDir: true,
        ).compile(),
        throwsStateError,
      );
      expect(
        File(pack_path.join(project.path, 'lib', 'a.dart')).existsSync(),
        isTrue,
      );
    });

    test('compile: an interrupted build (marker, partial out/) is cleared '
        'by the next run, and only out/', () async {
      var dir = Directory(pack_path.join(_tempDir().path, 'compile'));
      // An empty project: `build_runner` fails (no `pubspec.yaml`).
      var projectDir = _tempDir();

      var compiler = BonesUICompiler(
        projectDir: projectDir,
        compileDir: dir,
        keepCompileDir: true,
      );
      await expectLater(compiler.compile(), throwsBuildError());
      // Claimed before the build, inside the directory: left by the failure.
      expect(compiler.ownerMarkerFile.existsSync(), isTrue);
      expect(compiler.ownerMarkerFile.parent.path, equals(dir.absolute.path));

      // As an interrupted build leaves it: a partial `out/` (and a stale
      // hash of an older build, that must not be trusted with it). Plus a
      // file of the user next to `out/`.
      var partialFile = File(pack_path.join(dir.path, 'out', 'partial.js'))
        ..createSync(recursive: true)
        ..writeAsStringSync('// partial');
      BonesUIBuildInputs.storeHash(dir, 'stale');
      var userFile = File(pack_path.join(dir.path, 'notes.txt'))
        ..writeAsStringSync('user');

      // The next run clears `out/` (not refused), and builds (fails again).
      var compiler2 = BonesUICompiler(
        projectDir: projectDir,
        compileDir: dir,
        keepCompileDir: true,
      );
      await expectLater(compiler2.compile(), throwsBuildError());
      expect(partialFile.existsSync(), isFalse);
      expect(BonesUIBuildInputs.readStoredHash(dir), isNull);
      expect(userFile.readAsStringSync(), equals('user'));
      expect(compiler2.ownerMarkerFile.existsSync(), isTrue);

      // A kept directory is kept by `close`.
      compiler2.close();
      expect(dir.existsSync(), isTrue);
    }, timeout: Timeout(Duration(minutes: 2)));

    test('compile: a reused directory (deleted by hand, user files) is '
        'refused, files intact', () async {
      var dir = Directory(pack_path.join(_tempDir().path, 'compile'));
      var projectDir = _tempDir();

      var compiler = BonesUICompiler(
        projectDir: projectDir,
        compileDir: dir,
        keepCompileDir: true,
      );
      await expectLater(compiler.compile(), throwsBuildError());
      expect(compiler.ownerMarkerFile.existsSync(), isTrue);

      // Deleted by the user, and reused for their own files (no marker):
      dir.deleteSync(recursive: true);
      File(pack_path.join(dir.path, 'out', 'report.pdf'))
        ..createSync(recursive: true)
        ..writeAsStringSync('pdf');
      File(pack_path.join(dir.path, 'data.json')).writeAsStringSync('{}');

      var compiler2 = BonesUICompiler(
        projectDir: projectDir,
        compileDir: dir,
        keepCompileDir: true,
      );
      await expectLater(compiler2.compile(), throwsStateError);
      expect(filesOf(dir), equals(['data.json', 'out/report.pdf']));
      expect(compiler2.ownerMarkerFile.existsSync(), isFalse);
    }, timeout: Timeout(Duration(minutes: 2)));

    test('compile: a second run without changes skips the build, even with '
        'the outputs of the first run inside the project', () async {
      // A project whose `build_runner` would fail (no dependencies): a
      // compile that returns proves the build was skipped.
      var projectDir = _tempDir();
      File(pack_path.join(projectDir.path, 'pubspec.yaml'))
          .writeAsStringSync('name: p\n');
      File(pack_path.join(projectDir.path, 'test', 'a_test.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('void main() {}\n');

      // The compile directory and the run's outputs inside the build
      // sources (`test/`) and the project:
      var compileDir = Directory(pack_path.join(projectDir.path, 'ui_build'));
      var logDir = Directory(pack_path.join(projectDir.path, 'test', 'logs'));
      var reportDir = Directory(pack_path.join(projectDir.path, 'reports'));
      var coverageDir = Directory(
        pack_path.join(projectDir.path, 'test', 'coverage'),
      );
      var runOutputDirs = [logDir, reportDir, coverageDir];

      // The state of a completed first build (its outputs not written yet):
      var compiler = BonesUICompiler(
        projectDir: projectDir,
        compileDir: compileDir,
        keepCompileDir: true,
      );
      compileDir.createSync();
      compiler.ownerMarkerFile.writeAsStringSync('marker');
      compiler.outputDir.createSync();
      BonesUIBuildInputs.storeHash(
        compileDir,
        BonesUIBuildInputs(
          projectDir,
          mode: 'test-only',
          excludedDirs: [compileDir, ...runOutputDirs],
        ).computeHash(),
      );

      // The first run writes its outputs:
      for (var dir in runOutputDirs) {
        File(pack_path.join(dir.path, 'shard_1', 'out.json'))
          ..createSync(recursive: true)
          ..writeAsStringSync('{}');
      }
      File(pack_path.join(compileDir.path, 'bones_ui_test_config.yaml'))
          .writeAsStringSync('# generated');

      // The second run: a cache hit (no build, no throw).
      expect(await compiler.compile(excludedInputDirs: runOutputDirs), isTrue);

      // Without excluding them, the log dir under `test/` is an input: the
      // build runs (and fails here).
      await expectLater(compiler.compile(), throwsBuildError());
    }, timeout: Timeout(Duration(minutes: 2)));

    test('compile: the hash stored is the post-build one (a builder with '
        '`build_to: source`), and the next run skips the build', () async {
      var projectDir = _tempDir();
      File(pack_path.join(projectDir.path, 'pubspec.yaml'))
          .writeAsStringSync('name: p\n');
      File(pack_path.join(projectDir.path, 'lib', 'a.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('const a = 1;\n');

      // A fake `build_runner`: writes a generated file into the sources (as
      // a `build_to: source` builder) and the build output.
      var builds = 0;
      var generated = File(pack_path.join(projectDir.path, 'lib', 'a.g.dart'));
      var compileDir = Directory(pack_path.join(_tempDir().path, 'compile'));
      var compiler = BonesUICompiler(
        projectDir: projectDir,
        compileDir: compileDir,
        keepCompileDir: true,
        dartRunner: _FakeBuildRunner(() {
          ++builds;
          // Only written when its content changes, as `build_runner` does.
          var content =
              '// generated: ${File(pack_path.join(projectDir.path, 'lib', 'a.dart')).readAsStringSync().length}\n';
          if (!generated.existsSync() ||
              generated.readAsStringSync() != content) {
            generated.writeAsStringSync(content);
          }
          Directory(
            pack_path.join(compileDir.path, BonesUICompiler.outputDirName),
          ).createSync(recursive: true);
        }),
      );

      String hashNow() => BonesUIBuildInputs(
        projectDir,
        mode: 'test-only',
        excludedDirs: [compileDir],
      ).computeHash();

      var hashBefore = hashNow();
      expect(await compiler.compile(), isTrue);
      expect(builds, equals(1));
      expect(generated.existsSync(), isTrue);

      // The post-build hash (with the generated file), not the pre-build one:
      expect(BonesUIBuildInputs.readStoredHash(compileDir), equals(hashNow()));
      expect(hashNow(), isNot(equals(hashBefore)));

      // The next run: skipped.
      expect(await compiler.compile(), isTrue);
      expect(builds, equals(1));

      // A source edited: rebuilt once, then skipped again.
      await Future<void>.delayed(Duration(milliseconds: 20));
      File(pack_path.join(projectDir.path, 'lib', 'a.dart'))
          .writeAsStringSync('const a = 12;\n');
      expect(await compiler.compile(), isTrue);
      expect(builds, equals(2));
      expect(await compiler.compile(), isTrue);
      expect(builds, equals(2));
    });

    test('--show-ui with --parallel-shards is refused', () async {
      var runner = BonesUITestRunner(
        args: ['--show-ui', '--parallel-shards', '2', 'test/a_test.dart'],
      );
      var prevExitCode = exitCode;
      try {
        expect(await runner.execute(), isFalse);
        expect(exitCode, equals(64));
        expect(runner.bonesUICompiler.isCompileDirResolved, isFalse);
      } finally {
        exitCode = prevExitCode;
      }
    });

    for (var flag in ['--pause-after-load', '--debug']) {
      test('$flag with --parallel-shards is refused', () async {
        var runner = BonesUITestRunner(
          args: [flag, '--parallel-shards', '2', 'test/a_test.dart'],
        );
        var prevExitCode = exitCode;
        try {
          expect(await runner.execute(), isFalse);
          expect(exitCode, equals(64));
          expect(runner.bonesUICompiler.isCompileDirResolved, isFalse);
        } finally {
          exitCode = prevExitCode;
        }
      });
    }

    test(
      'a --configuration with custom_html_template_path is refused',
      () async {
        var dir = _tempDir();
        var base = File(pack_path.join(dir.path, 'base.yaml'))
          ..writeAsStringSync('custom_html_template_path: my.html.tpl\n');
        var direct = File(pack_path.join(dir.path, 'direct.yaml'))
          ..writeAsStringSync(
            'timeout: 10s\ncustom_html_template_path: t.html.tpl\n',
          );
        var sub = Directory(pack_path.join(dir.path, 'sub'))..createSync();
        var included = File(pack_path.join(sub.path, 'included.yaml'))
          ..writeAsStringSync('include: ../base.yaml\n');
        var plain = File(pack_path.join(dir.path, 'plain.yaml'))
          ..writeAsStringSync('timeout: 10s\n');
        // An include cycle ends:
        var cycleA = File(pack_path.join(dir.path, 'a.yaml'))
          ..writeAsStringSync('include: b.yaml\n');
        File(pack_path.join(dir.path, 'b.yaml'))
            .writeAsStringSync('include: a.yaml\n');

        String? find(File f) => BonesUITestRunner.findCustomHtmlTemplatePath(f);
        expect(find(direct), equals('t.html.tpl'));
        expect(find(included), equals('my.html.tpl'));
        expect(find(plain), isNull);
        expect(find(cycleA), isNull);
        expect(find(File(pack_path.join(dir.path, 'missing.yaml'))), isNull);

        var prevExitCode = exitCode;
        try {
          for (var config in [direct, included]) {
            var runner = BonesUITestRunner(
              args: ['--configuration', config.path, 'test/a_test.dart'],
            );
            expect(await runner.execute(), isFalse, reason: config.path);
            expect(exitCode, equals(64));
            exitCode = prevExitCode;
          }
        } finally {
          exitCode = prevExitCode;
        }
        expect(base.existsSync(), isTrue);
      },
    );

    test('forwardShardOutputLines: malformed UTF-8 is replaced', () async {
      var lines = <String>[];
      await BonesUITestRunner.forwardShardOutputLines(
        Stream.fromIterable([
          [...utf8.encode('ok é\nbad '), 0xff, 0xfe],
          [...utf8.encode(' end\n'), 0xc3],
          // A multi-byte char split across chunks: still decoded.
          [0xa9, 0x0a],
        ]),
        lines.add,
      );
      expect(lines, equals(['ok é', 'bad \uFFFD\uFFFD end', 'é']));
    });

    test(
      'stopInterruptedShards: stops the shards, cleans up, 130/143',
      () async {
        // A shard that ignores SIGINT (killed by SIGKILL after the timeout)
        // and one that doesn't.
        Future<Process> startShard({bool ignoreSigint = false}) {
          var trap = ignoreSigint ? "trap '' INT; " : '';
          return Process.start('sh', [
            '-c',
            '${trap}while true; do sleep 0.1; done',
          ]);
        }

        var processes = [
          await startShard(),
          await startShard(ignoreSigint: true),
        ];

        var compileDir = _tempDir();
        var shardsDir = _tempDir();
        var runner = BonesUITestRunner(
          args: ['--parallel-shards', '2', 'test/a_test.dart'],
          // Not kept: deleted by `close`, as a temporary one.
          compileDir: compileDir,
        );

        var controller = StreamController<ProcessSignal>();
        var subscription = controller.stream.listen((_) {});

        var code = await runner.stopInterruptedShards(
          ProcessSignal.sigint,
          processes,
          shardsDir,
          signalSubscriptions: [subscription],
          timeout: Duration(seconds: 2),
        );
        expect(code, equals(130));

        // Both exited (the second by SIGKILL):
        var exitCodes = await Future.wait(processes.map((p) => p.exitCode))
            .timeout(Duration(seconds: 5));
        expect(exitCodes, hasLength(2));
        expect(compileDir.existsSync(), isFalse);
        expect(shardsDir.existsSync(), isFalse);
        // The subscription was canceled (the stream no longer has a listener):
        expect(controller.hasListener, isFalse);

        expect(
          await BonesUITestRunner(
            args: ['test/a_test.dart'],
            compileDir: _tempDir(),
          ).stopInterruptedShards(ProcessSignal.sigterm, [], _tempDir()),
          equals(143),
        );
      },
      testOn: '!windows',
    );
  });

  group('parallel shards exit codes', () {
    const noTests = BonesUITestRunner.noTestsRanExitCode;

    test('no matching test (79) is not a failure', () {
      expect(noTests, equals(79));
      expect(BonesUITestRunner.isShardFailureExitCode(0), isFalse);
      expect(BonesUITestRunner.isShardFailureExitCode(noTests), isFalse);
      expect(BonesUITestRunner.isShardFailureExitCode(1), isTrue);
      expect(BonesUITestRunner.isShardFailureExitCode(65), isTrue);
      // Killed (`--fail-fast`, a signal):
      expect(BonesUITestRunner.isShardFailureExitCode(-15), isTrue);
    });

    test('aggregation', () {
      int agg(List<int> codes) =>
          BonesUITestRunner.parallelShardsExitCode(codes);

      expect(agg([0, 0, 0]), equals(0));
      // Some shards without a matching test: the others ran.
      expect(agg([0, noTests, noTests]), equals(0));
      expect(agg([noTests, 0]), equals(0));
      // No test ran in any shard:
      expect(agg([noTests, noTests, noTests]), equals(noTests));
      // A failure wins:
      expect(agg([noTests, 1, noTests]), equals(1));
      expect(agg([0, 1, 0]), equals(1));
      expect(agg([noTests, -15]), equals(1));
    });

    test('`--fail-fast` is not triggered by 79', () {
      // The children's exit codes, in the order they exit: the shards are
      // stopped by the first one that is a failure, as
      // `_executeShardsInParallel` does.
      int? firstTrigger(List<int> codes) => codes.indexed
          .where((e) => BonesUITestRunner.isShardFailureExitCode(e.$2))
          .map((e) => e.$1)
          .firstOrNull;

      expect(firstTrigger([noTests, noTests, 0]), isNull);
      expect(firstTrigger([noTests, 1, 0]), equals(1));
    });
  });

  group('linkWebDirToTestDir', () {
    /// The build output (`compiled/out/` in [parent]) of a compile directory
    /// (`compiled/`), with `web/` (a file and a directory) and `test/`.
    Directory compileDirWithWeb(Directory parent) {
      var dir = Directory(
        pack_path.join(parent.path, 'compiled', BonesUICompiler.outputDirName),
      );
      File(pack_path.join(dir.path, 'web', 'app.js'))
        ..createSync(recursive: true)
        ..writeAsStringSync('// app');
      File(pack_path.join(dir.path, 'web', 'assets', 'a.txt'))
          .createSync(recursive: true);
      Directory(pack_path.join(dir.path, 'test')).createSync();
      return dir;
    }

    /// [BonesUICompiler.linkWebDirToTestDir] of the compile directory of the
    /// build output [outputDir].
    bool linkWeb(Directory outputDir) =>
        BonesUICompiler(compileDir: outputDir.parent).linkWebDirToTestDir();

    /// Moves the compile directory of the build output [outputDir] to
    /// `moved/` in [parent]: returns the moved build output.
    Directory moveCompileDir(Directory outputDir, Directory parent) {
      var moved = outputDir.parent.renameSync(
        pack_path.join(parent.path, 'moved'),
      );
      return Directory(
        pack_path.join(moved.path, BonesUICompiler.outputDirName),
      );
    }

    void expectLinksResolve(Directory dir) {
      for (var name in ['app.js', 'assets']) {
        var path = pack_path.join(dir.path, 'test', name);
        var link = Link(path);
        expect(link.existsSync(), isTrue, reason: path);
        expect(
          link.targetSync(),
          equals(pack_path.join('..', 'web', name)),
          reason: path,
        );
        expect(
          FileSystemEntity.typeSync(path),
          isNot(FileSystemEntityType.notFound),
          reason: '$path is broken',
        );
      }
      expect(
        File(pack_path.join(dir.path, 'test', 'app.js')).readAsStringSync(),
        equals('// app'),
      );
    }

    test('relative links survive a move', () {
      var parent = _tempDir();
      var dir = compileDirWithWeb(parent);
      expect(linkWeb(dir), isTrue);
      expectLinksResolve(dir);

      var moved = moveCompileDir(dir, parent);
      expectLinksResolve(moved);
    });

    test('repairs broken absolute links of a moved directory', () {
      var parent = _tempDir();
      var dir = compileDirWithWeb(parent);
      // Absolute links, as linked before (into the original location):
      for (var name in ['app.js', 'assets']) {
        Link(pack_path.join(dir.path, 'test', name))
            .createSync(pack_path.join(dir.absolute.path, 'web', name));
      }

      var moved = moveCompileDir(dir, parent);
      expect(
        FileSystemEntity.typeSync(pack_path.join(moved.path, 'test', 'app.js')),
        equals(FileSystemEntityType.notFound),
      );

      // As a `--precompiled` run does at its start:
      expect(linkWeb(moved), isTrue);
      expectLinksResolve(moved);

      // Again: nothing to repair, kept.
      expect(linkWeb(moved), isTrue);
      expectLinksResolve(moved);
    });

    test('valid absolute links (a copy of the original) become relative', () {
      var dir = compileDirWithWeb(_tempDir());
      for (var name in ['app.js', 'assets']) {
        Link(pack_path.join(dir.path, 'test', name))
            .createSync(pack_path.join(dir.absolute.path, 'web', name));
      }
      linkWeb(dir);
      expectLinksResolve(dir);
    });

    test('another valid absolute link is kept', () {
      var dir = compileDirWithWeb(_tempDir());
      var other = File(pack_path.join(_tempDir().path, 'app.js'))
        ..writeAsStringSync('// other');
      var link = Link(pack_path.join(dir.path, 'test', 'app.js'))
        ..createSync(other.path);
      linkWeb(dir);
      expect(link.targetSync(), equals(other.path));
    });

    test('a file of the build in `test/` is kept', () {
      var dir = compileDirWithWeb(_tempDir());
      var own = File(pack_path.join(dir.path, 'test', 'app.js'))
        ..writeAsStringSync('// test own');
      linkWeb(dir);
      expect(
        FileSystemEntity.typeSync(own.path, followLinks: false),
        equals(FileSystemEntityType.file),
      );
      expect(own.readAsStringSync(), equals('// test own'));
    });
  });
}
