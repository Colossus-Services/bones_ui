import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as pack_path;
import 'package:yaml/yaml.dart';

import 'bones_ui.dart';

/// The inputs of a `bones_ui test` build ([BonesUICompiler.compile]) and
/// their hash: a compile directory kept between runs (`--compile-dir`) is
/// rebuilt only when it changes.
///
/// The hash covers the build mode, the Bones_UI and Dart versions,
/// `pubspec.yaml`, `pubspec.lock`, `build.yaml`,
/// `.dart_tool/package_config.json`, the `lib/`, `web/` and `test/`
/// directories, and the `lib/` of the path dependencies (packages outside the
/// pub cache). A file counts by its path, size and modification time (not
/// its content: reading every file would cost more than the check saves).
class BonesUIBuildInputs {
  /// The file, in the compile directory, with the hash of the inputs of its
  /// last successful build.
  static const String hashFileName = '.bones_ui_build_inputs';

  final Directory projectDir;

  /// The build mode (`test-only` or `full`): a different mode builds
  /// different outputs.
  final String mode;

  BonesUIBuildInputs(this.projectDir, {required this.mode});

  /// Computes the hash of the inputs (hex).
  String computeHash() {
    var hasher = _Fnv1a64();

    hasher.addString('mode:$mode');
    hasher.addString('bones_ui:${BonesUI.version}');
    hasher.addString('dart:${Platform.version}');

    for (var file in [
      'pubspec.yaml',
      'pubspec.lock',
      'build.yaml',
      pack_path.join('.dart_tool', 'package_config.json'),
    ]) {
      _addFile(hasher, File(pack_path.join(projectDir.path, file)), file);
    }

    for (var dir in ['lib', 'web', 'test']) {
      _addDirectory(hasher, Directory(pack_path.join(projectDir.path, dir)));
    }

    for (var pathPackageLib in _pathDependenciesLibDirs()) {
      _addDirectory(hasher, pathPackageLib);
    }

    return hasher.hex;
  }

  /// The hash of the last build in [compileDir], or `null`.
  static String? readStoredHash(Directory compileDir) {
    var file = File(pack_path.join(compileDir.path, hashFileName));
    if (!file.existsSync()) return null;
    var hash = file.readAsStringSync().trim();
    return hash.isNotEmpty ? hash : null;
  }

  /// Stores [hash] in [compileDir] (after a successful build).
  static void storeHash(Directory compileDir, String hash) {
    File(pack_path.join(compileDir.path, hashFileName)).writeAsStringSync(hash);
  }

  void _addFile(_Fnv1a64 hasher, File file, String relativePath) {
    hasher.addString(relativePath);
    if (!file.existsSync()) {
      hasher.addString('<absent>');
      return;
    }
    var stat = file.statSync();
    hasher.addString('${stat.size}:${stat.modified.millisecondsSinceEpoch}');
  }

  /// Adds the files of [dir] (recursively), sorted by path: the listing
  /// order of the file system is not guaranteed.
  void _addDirectory(_Fnv1a64 hasher, Directory dir) {
    hasher.addString('dir:${dir.path}');
    if (!dir.existsSync()) return;

    var files =
        dir
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((f) => !pack_path.basename(f.path).startsWith('.'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    for (var file in files) {
      _addFile(hasher, file, pack_path.relative(file.path, from: dir.path));
    }
  }

  /// The `lib/` of the packages resolved outside the pub cache (path
  /// dependencies), from `.dart_tool/package_config.json`. Not the root
  /// package (its `lib/` is already an input).
  List<Directory> _pathDependenciesLibDirs() {
    var configFile = File(
      pack_path.join(projectDir.path, '.dart_tool', 'package_config.json'),
    );
    if (!configFile.existsSync()) return [];

    try {
      var json = jsonDecode(configFile.readAsStringSync()) as Map;
      var packages = (json['packages'] as List).whereType<Map>();
      var configDirUri = configFile.absolute.parent.uri;
      var projectPath = pack_path.canonicalize(projectDir.path);

      return [
        for (var package in packages)
          if (package['rootUri'] case String rootUri)
            if (configDirUri.resolve(rootUri) case var root
                when root.scheme == 'file')
              if (pack_path.canonicalize(root.toFilePath()) case var rootPath
                  when rootPath != projectPath && !_isInPubCache(rootPath))
                Directory(pack_path.join(rootPath, 'lib')),
      ];
    } catch (_) {
      return [];
    }
  }

  static bool _isInPubCache(String path) {
    var pubCache = Platform.environment['PUB_CACHE'];
    if (pubCache != null &&
        pubCache.isNotEmpty &&
        pack_path.isWithin(pack_path.canonicalize(pubCache), path)) {
      return true;
    }
    var normalized = path.replaceAll(r'\', '/');
    return normalized.contains('/.pub-cache/') ||
        normalized.contains('/Pub/Cache/');
  }
}

/// A 64-bit FNV-1a hash: fast and dependency free; enough to detect a
/// change of the build inputs (not a cryptographic hash).
class _Fnv1a64 {
  // The 64-bit FNV offset basis and prime. Dart `int`s are 64-bit in the VM
  // (where the CLI runs): the multiplication wraps around, as FNV expects.
  static const int _offsetBasis = 0xcbf29ce484222325;
  static const int _prime = 0x100000001b3;

  int _hash = _offsetBasis;

  void addString(String s) {
    for (var byte in utf8.encode(s)) {
      _hash ^= byte;
      _hash *= _prime;
    }
    // A separator: `ab`+`c` and `a`+`bc` hash differently.
    _hash ^= 0xff;
    _hash *= _prime;
  }

  /// The hash in hex (16 digits). In two 32-bit halves: a 64-bit `int` with
  /// the high bit set is negative, and its `toRadixString` has a `-`.
  String get hex =>
      (_hash >>> 32).toRadixString(16).padLeft(8, '0') +
      (_hash & 0xffffffff).toRadixString(16).padLeft(8, '0');
}

/// The build config of the default `bones_ui test` build (test-only): the
/// project's `build.yaml` with the `build_web_compilers:entrypoint` builder
/// disabled, so `build_runner` doesn't compile the app with DDC (`web/*.dart`
/// to JS modules): the browser tests are compiled by `dart2js` from the
/// sources, and only need the sources, the generated files (e.g. Sass CSS)
/// and the `web/` assets.
///
/// Written as `build.bones_ui_test.yaml` in the project (YAML is a superset
/// of JSON: it's written as JSON) and passed to
/// `build_runner -c bones_ui_test`, which reads it instead of `build.yaml`.
class BonesUITestBuildConfig {
  /// The `build_runner` config name: the file `build.bones_ui_test.yaml`.
  static const String configName = 'bones_ui_test';

  /// The builder of the DDC entrypoints (it requests the DDC modules).
  static const String entrypointBuilder = 'build_web_compilers:entrypoint';

  final Directory projectDir;

  BonesUITestBuildConfig(this.projectDir);

  File get configFile =>
      File(pack_path.join(projectDir.path, 'build.$configName.yaml'));

  /// Builds the config from the project's `build.yaml` ([buildYaml], `null`
  /// if absent): [entrypointBuilder] disabled in every target (the
  /// `$default` target if none).
  static Map<String, Object?> buildConfig(String? buildYaml) {
    Map<String, Object?> config = {};

    if (buildYaml != null && buildYaml.trim().isNotEmpty) {
      var yaml = loadYaml(buildYaml);
      if (yaml is Map) {
        // A plain copy (not the unmodifiable `YamlMap`).
        config = (jsonDecode(jsonEncode(yaml)) as Map).cast<String, Object?>();
      }
    }

    var targets = (config['targets'] as Map?)?.cast<String, Object?>() ?? {};
    if (targets.isEmpty) targets[r'$default'] = <String, Object?>{};

    for (var targetName in targets.keys.toList()) {
      var target =
          (targets[targetName] as Map?)?.cast<String, Object?>() ??
          <String, Object?>{};
      var builders =
          (target['builders'] as Map?)?.cast<String, Object?>() ??
          <String, Object?>{};
      var entrypoint =
          (builders[entrypointBuilder] as Map?)?.cast<String, Object?>() ??
          <String, Object?>{};

      entrypoint['enabled'] = false;
      builders[entrypointBuilder] = entrypoint;
      target['builders'] = builders;
      targets[targetName] = target;
    }

    config['targets'] = targets;
    return config;
  }

  /// Writes [configFile] (see [buildConfig]). Returns the file, to delete
  /// after the build ([delete]).
  File write() {
    var buildYamlFile = File(pack_path.join(projectDir.path, 'build.yaml'));
    var buildYaml = buildYamlFile.existsSync()
        ? buildYamlFile.readAsStringSync()
        : null;

    var config = buildConfig(buildYaml);

    var content =
        '# AUTO GENERATED by `bones_ui test` (test-only build): deleted after\n'
        '# the build. The project `build.yaml` without the DDC entrypoints.\n'
        '${const JsonEncoder.withIndent('  ').convert(config)}\n';

    configFile.writeAsStringSync(content);
    return configFile;
  }

  void delete() {
    try {
      if (configFile.existsSync()) configFile.deleteSync();
    } catch (_) {}
  }
}

/// Compiles the browser test suites with `dart2js`, as `package:test` does,
/// into its precompiled layout (`--precompiled <dir>`): for `test/a_test.dart`,
/// `<dir>/test/a_test.dart.browser_test.dart.js` (and `.map`).
///
/// The [compileDir] is a `bones_ui test` compile directory (the build
/// output, with the `web/` assets): it's also the root served to the
/// browser, so a precompiled suite runs with its assets.
class BonesUIPrecompiler {
  /// The file, in the compile directory, describing the precompiled suites.
  static const String manifestFileName = '.bones_ui_precompiled.json';

  final Directory compileDir;

  /// The project directory (its `.dart_tool/package_config.json` resolves
  /// the packages).
  final Directory projectDir;

  /// The extra `dart2js` arguments (e.g. `-O2`, the `--dart2js-args`).
  final List<String> dart2jsArgs;

  BonesUIPrecompiler({
    required this.compileDir,
    required this.projectDir,
    this.dart2jsArgs = const [],
  });

  /// The precompiled JS path of [testPath] (relative to the project).
  String jsPathOf(String testPath) =>
      pack_path.join(compileDir.path, '$testPath.browser_test.dart.js');

  /// Whether all [testPaths] are precompiled.
  bool isPrecompiled(List<String> testPaths) =>
      testPaths.every((p) => File(jsPathOf(p)).existsSync());

  /// The precompiled suites listed in the manifest of [compileDir].
  static List<String> readManifestTests(Directory compileDir) {
    var file = File(pack_path.join(compileDir.path, manifestFileName));
    if (!file.existsSync()) return [];
    try {
      var json = jsonDecode(file.readAsStringSync()) as Map;
      return (json['tests'] as List).map((e) => '$e').toList();
    } catch (_) {
      return [];
    }
  }

  /// Compiles [testPaths], up to [parallelism] at once. Throws a
  /// [StateError] if a compilation fails.
  Future<void> precompile(List<String> testPaths, {int? parallelism}) async {
    parallelism ??= (Platform.numberOfProcessors ~/ 2).clamp(1, 4);

    var languageVersionComment = _rootPackageLanguageVersionComment();
    var queue = testPaths.toList();

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        var testPath = queue.removeAt(0);
        await _compile(testPath, languageVersionComment);
      }
    }

    await Future.wait([for (var i = 0; i < parallelism; ++i) worker()]);

    File(pack_path.join(compileDir.path, manifestFileName)).writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'bones_ui': BonesUI.version,
        'dart2jsArgs': dart2jsArgs,
        'tests': testPaths,
      }),
    );
  }

  Future<void> _compile(String testPath, String languageVersionComment) async {
    var testFile = File(pack_path.join(compileDir.path, testPath));
    if (!testFile.existsSync()) {
      throw StateError('Test file not in the compile directory: $testFile');
    }

    var bootstrapPath = pack_path.join(
      compileDir.path,
      '$testPath.browser_test.dart',
    );
    var jsPath = '$bootstrapPath.js';

    // The same bootstrap `package:test` compiles (`Dart2JsSupport`).
    File(bootstrapPath).writeAsStringSync('''
$languageVersionComment
import 'dart:js_interop';
import 'package:test/src/bootstrap/browser.dart';
import 'package:test/src/runner/browser/dom.dart' as dom;

import '${testFile.absolute.uri}' as test;

void main() {
  dom.window.console.log(r'Startup for test path $testPath'.toJS);
  internalBootstrapBrowserTest(() => test.main);
}
''');

    var packageConfig = pack_path.join(
      projectDir.path,
      '.dart_tool',
      'package_config.json',
    );

    // The same arguments of `package:test` (`Dart2JsCompilerPool`), and the
    // extra ones.
    var args = [
      'compile',
      'js',
      '--enable-asserts',
      bootstrapPath,
      '--out=$jsPath',
      '--packages=${File(packageConfig).absolute.uri}',
      '--disable-program-split',
      ...dart2jsArgs,
    ];

    print('** dart2js: $testPath ${dart2jsArgs.join(' ')}');

    var result = await Process.run(
      Platform.resolvedExecutable,
      args,
      workingDirectory: compileDir.path,
    );

    if (result.exitCode != 0) {
      print(result.stdout);
      print(result.stderr);
      throw StateError('dart2js failed for: $testPath');
    }

    _fixSourceMap('$jsPath.map');
  }

  /// As `package:test` does: the sources of the source map as absolute
  /// `file:` URIs, so the stack traces map to the package sources.
  static void _fixSourceMap(String mapPath) {
    var mapFile = File(mapPath);
    if (!mapFile.existsSync()) return;

    var map = jsonDecode(mapFile.readAsStringSync()) as Map;
    var root = map['sourceRoot'] as String? ?? '';
    var mapUri = pack_path.toUri(mapFile.absolute.path);

    map['sources'] = [
      for (var source in (map['sources'] as List))
        switch (Uri.parse('$root$source')) {
          Uri(hasScheme: true) && final uri => uri.toString(),
          final uri => mapUri.resolveUri(uri).toString(),
        },
    ];

    mapFile.writeAsStringSync(jsonEncode(map));
  }

  /// The `// @dart=X.Y` comment of the root package's language version
  /// (from `.dart_tool/package_config.json`), as `package:test` adds to the
  /// bootstrap. Empty if unknown.
  String _rootPackageLanguageVersionComment() {
    try {
      var configFile = File(
        pack_path.join(projectDir.path, '.dart_tool', 'package_config.json'),
      );
      var json = jsonDecode(configFile.readAsStringSync()) as Map;
      var configDirUri = configFile.absolute.parent.uri;
      var projectPath = pack_path.canonicalize(projectDir.path);

      for (var package in (json['packages'] as List).whereType<Map>()) {
        var root = configDirUri.resolve('${package['rootUri']}');
        if (root.scheme == 'file' &&
            pack_path.canonicalize(root.toFilePath()) == projectPath) {
          var version = package['languageVersion'];
          if (version is String) return '// @dart=$version';
        }
      }
    } catch (_) {}
    return '';
  }
}
