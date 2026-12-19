@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:bones_ui/src/bones_ui_test_cli.dart' hide main;
import 'package:path/path.dart' as pack_path;
import 'package:test/test.dart';

/// A temporary directory, deleted after the test.
Directory _tempDir() {
  var dir = Directory.systemTemp.createTempSync('bones_ui_speed_test_');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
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
      expect(o.concurrency, equals(1));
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
      expect(o.compileDir, equals('/tmp/c'));
      expect(o.dart2jsOpt, equals('O2'));
      expect(o.dart2jsExtraArgs, equals(['-O2']));
      expect(o.totalShards, equals(3));
      expect(o.shardIndex, equals(1));
      expect(o.concurrency, equals(4));
      expect(o.autoWait, isTrue);
      expect(o.sleepScale, equals(0.5));
      expect(o.failFast, isTrue);
      expect(o.timingFile, equals('t.json'));
      expect(o.reportDir, equals('r'));
      expect(o.keptCompileDir, equals('/tmp/c'));
      // The `dart test` ones are kept:
      expect(o.remainingArgs, equals(['-n', 'x', 'test/a_test.dart']));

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
        BonesUITestOptions.parse(['--concurrency', '0']).errors,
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
        '-j',
        '3',
        '--sleep-scale',
        '0.5',
        '--fail-fast',
        '--auto-wait',
        'test/a_test.dart',
      ]);
      var args = o.childArgs(
        baseArgs: ['test/a_test.dart'],
        index: 2,
        precompiledDir: '/p',
        shardReportFile: '/r.json',
        logDir: '/l/shard_3',
      );
      expect(
        args,
        equals([
          'test/a_test.dart',
          '--precompiled',
          '/p',
          '--total-shards',
          '3',
          '--shard-index',
          '2',
          '--bones-ui-shard-report',
          '/r.json',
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
      expect(child.concurrency, equals(1));
      expect(child.shardReportFile, equals('/r.json'));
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
          'test/a_test.dart',
        ],
      );
      var args = runner.resolveTestArgs();
      expect(
        args.join(' '),
        contains('--file-reporter json:${runner.eventsFilePath}'),
      );
      expect(args.join(' '), contains('--precompiled ${dir.path}'));
      expect(args.join(' '), contains('-O3'));
      expect(runner.bonesUICompiler.keepCompileDir, isTrue);
      expect(runner.bonesUICompileDir.path, equals(dir.absolute.path));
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

      // `--concurrency` needs test files:
      var runner2 = BonesUITestRunner(
        args: ['--concurrency', '2'],
        compileDir: _tempDir(),
      );
      expect(await runner2.execute(), isFalse);
      exitCode = prevExitCode;
    });

    test('compile: refuses to clear a non bones_ui directory', () async {
      var dir = _tempDir();
      File(pack_path.join(dir.path, 'important.txt')).writeAsStringSync('!');
      var compiler = BonesUICompiler(
        projectDir: _tempDir(),
        compileDir: dir,
        keepCompileDir: true,
      );
      await expectLater(compiler.compile(), throwsStateError);
      expect(
        File(pack_path.join(dir.path, 'important.txt')).existsSync(),
        isTrue,
      );

      compiler.close();
      expect(dir.existsSync(), isTrue);
    });
  });
}
