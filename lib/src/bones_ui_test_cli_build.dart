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
/// `.dart_tool/package_config.json`, the build sources of the package
/// ([sourceRoots]: the `sources:` of the `build.yaml` targets, or the
/// `build_runner` defaults: `lib/`, `bin/`, `web/`, `test/`, `assets/`, ...),
/// and the `lib/` of the path dependencies (packages outside the pub cache).
/// A file counts by its path, size and modification time (not its content:
/// reading every file would cost more than the check saves). Symbolic links
/// are followed (a cycle is visited once).
///
/// An input it can't see (e.g. a file read by a builder outside its
/// sources): `bones_ui test --force-build`.
class BonesUIBuildInputs {
  /// The file, in the compile directory, with the hash of the inputs of its
  /// last successful build.
  static const String hashFileName = '.bones_ui_build_inputs';

  /// The `build_runner` default sources of a target without `sources:` (its
  /// `defaultInBuildPackageSources`).
  static const List<String> defaultSources = [
    'assets/**',
    'benchmark/**',
    'bin/**',
    'CHANGELOG*',
    'example/**',
    'lib/**',
    'test/**',
    'integration_test/**',
    'tool/**',
    'web/**',
    'node/**',
    'LICENSE*',
    'pubspec.yaml',
    'pubspec.lock',
    'README*',
  ];

  /// The top-level directories never hashed in the whole-package fallback:
  /// outputs, caches and the VCS.
  static const Set<String> excludedTopLevelDirs = {
    'build',
    '.dart_tool',
    '.git',
  };

  final Directory projectDir;

  /// The build mode (`test-only` or `full`): a different mode builds
  /// different outputs.
  final String mode;

  /// Directories never hashed: e.g. a compile directory inside the project
  /// (its own outputs would change the hash on every build), and the output
  /// directories of a run (`--log-dir`, `--report-dir`, `--coverage`).
  final List<Directory> excludedDirs;

  BonesUIBuildInputs(
    this.projectDir, {
    required this.mode,
    this.excludedDirs = const [],
  });

  /// The `.dart_tool/package_config.json` that resolves the packages of
  /// [projectDir], found as `package:test` and `pub` do: in [projectDir] or
  /// the nearest parent directory that has one. In a pub workspace member
  /// it's the one at the workspace root (the member has none of its own).
  /// If none is found: the one [projectDir] would have (absent).
  static File findPackageConfigFile(Directory projectDir) {
    var dir = Directory(pack_path.normalize(projectDir.absolute.path));
    while (true) {
      var file = File(
        pack_path.join(dir.path, '.dart_tool', 'package_config.json'),
      );
      if (file.existsSync()) return file;

      var parent = dir.parent;
      // The file system root: its parent is itself.
      if (parent.path == dir.path) break;
      dir = parent;
    }
    return File(
      pack_path.join(
        projectDir.absolute.path,
        '.dart_tool',
        'package_config.json',
      ),
    );
  }

  /// The package config of [projectDir], resolved once (see
  /// [findPackageConfigFile]): read by [computeHash] and
  /// [_pathDependenciesLibDirs].
  late final File _packageConfigFileResolved = findPackageConfigFile(
    projectDir,
  );

  /// Computes the hash of the inputs (hex).
  String computeHash() {
    var hasher = _Fnv1a64();

    hasher.addString('mode:$mode');
    hasher.addString('bones_ui:${BonesUI.version}');
    hasher.addString('dart:${Platform.version}');

    var buildYamlFile = File(pack_path.join(projectDir.path, 'build.yaml'));

    for (var file in ['pubspec.yaml', 'pubspec.lock', 'build.yaml']) {
      _addFile(hasher, File(pack_path.join(projectDir.path, file)), file);
    }

    // Possibly outside the project (a pub workspace root): hashed under a
    // fixed name, so moving the checkout doesn't change the hash.
    _addFile(
      hasher,
      _packageConfigFileResolved,
      pack_path.join('.dart_tool', 'package_config.json'),
    );

    var roots = sourceRoots(
      buildYamlFile.existsSync() ? buildYamlFile.readAsStringSync() : null,
    );

    if (roots.wholePackage) {
      _addDirectory(
        hasher,
        projectDir,
        excludedTopLevel: excludedTopLevelDirs,
        skipHiddenTopLevel: true,
      );
    } else {
      if (roots.topLevelFiles) {
        _addTopLevelFiles(hasher);
      }
      for (var root in roots.paths) {
        var path = pack_path.join(projectDir.path, root);
        if (FileSystemEntity.isDirectorySync(path)) {
          _addDirectory(hasher, Directory(path));
        } else {
          _addFile(hasher, File(path), root);
        }
      }
    }

    for (var pathPackageLib in _pathDependenciesLibDirs()) {
      _addDirectory(hasher, pathPackageLib);
    }

    return hasher.hex;
  }

  /// The roots of the build sources of the package, from its `build.yaml`
  /// ([buildYaml], `null` if absent): the `sources:` globs of its targets
  /// (a list, or a map's `include:`; [defaultSources] for a target without
  /// them), reduced to a superset that needs no glob matching:
  ///
  /// - [paths]: the literal leading part of each glob (`assets/img/**` ->
  ///   `assets/img`, `lib/a.dart` -> `lib/a.dart`), hashed whole.
  /// - [topLevelFiles]: a glob of top-level files (`README*`): all the
  ///   top-level files are hashed.
  /// - [wholePackage]: a glob starting with a wildcard directory
  ///   (`**/*.scss`), or an unreadable `build.yaml`: the whole package is
  ///   hashed (without [excludedTopLevelDirs]).
  ///
  /// The `exclude:` globs are ignored (a superset only costs a rebuild).
  static ({List<String> paths, bool topLevelFiles, bool wholePackage})
  sourceRoots(String? buildYaml) {
    var globs = <String>{};

    try {
      var yaml = buildYaml != null && buildYaml.trim().isNotEmpty
          ? loadYaml(buildYaml)
          : null;
      var targets = yaml is Map ? yaml['targets'] : null;

      if (targets is Map && targets.isNotEmpty) {
        for (var target in targets.values) {
          var sources = target is Map ? target['sources'] : null;
          var include = sources is Map ? sources['include'] : sources;
          if (include is List) {
            globs.addAll(include.map((e) => '$e'));
          } else {
            globs.addAll(defaultSources);
          }
        }
      } else {
        globs.addAll(defaultSources);
      }
    } catch (_) {
      return (paths: const [], topLevelFiles: false, wholePackage: true);
    }

    var paths = <String>{};
    var topLevelFiles = false;

    for (var glob in globs) {
      var segments = glob.trim().split('/')
        ..removeWhere((s) => s.isEmpty || s == '.');
      if (segments.isEmpty) continue;

      bool isWildcard(String s) => s.contains(RegExp(r'[*?\[\]{}]'));

      var literal = segments.takeWhile((s) => !isWildcard(s)).toList();
      if (literal.isEmpty) {
        // `README*`, `*.yaml` (not `**`: any depth).
        if (segments.length == 1 && !segments.first.contains('**')) {
          topLevelFiles = true;
          continue;
        }
        return (paths: const [], topLevelFiles: false, wholePackage: true);
      }
      paths.add(literal.join('/'));
    }

    return (
      paths: paths.toList()..sort(),
      topLevelFiles: topLevelFiles,
      wholePackage: false,
    );
  }

  /// Adds the (non-hidden) top-level files of the package.
  void _addTopLevelFiles(_Fnv1a64 hasher) {
    hasher.addString('top-level-files');
    var files =
        projectDir
            .listSync(followLinks: false)
            .where((e) => FileSystemEntity.isFileSync(e.path))
            .where((e) => !pack_path.basename(e.path).startsWith('.'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (var file in files) {
      _addFile(hasher, File(file.path), pack_path.basename(file.path));
    }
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

  /// Adds [file] by its [relativePath], size and modification time (a
  /// symbolic link: of its target, as `statSync` follows links).
  void _addFile(_Fnv1a64 hasher, File file, String relativePath) {
    hasher.addString(relativePath);
    var stat = file.statSync();
    if (stat.type == FileSystemEntityType.notFound) {
      hasher.addString('<absent>');
      return;
    }
    hasher.addString('${stat.size}:${stat.modified.millisecondsSinceEpoch}');
  }

  /// The canonical paths of the [excludedDirs] (resolved once per hash).
  late final Set<String> _excludedDirsCanonical = {
    for (var dir in excludedDirs) _canonicalPath(dir.path),
  };

  /// [path] with its symbolic links resolved (or just canonicalized if it
  /// doesn't exist).
  static String _canonicalPath(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } catch (_) {
      return pack_path.canonicalize(path);
    }
  }

  /// Adds the (non-hidden) files of [dir] recursively, by their paths
  /// relative to [dir], sorted (the listing order of the file system is not
  /// guaranteed).
  ///
  /// Symbolic links are followed: a linked directory's files count (a link
  /// to shared assets is an input too). A directory is visited once, by its
  /// canonical path: a link cycle ends there. A broken link counts as
  /// absent. The [excludedDirs], and at the top level the
  /// [excludedTopLevel] names (and, with [skipHiddenTopLevel], the hidden
  /// entries: IDE and tool directories), are skipped.
  void _addDirectory(
    _Fnv1a64 hasher,
    Directory dir, {
    Set<String> excludedTopLevel = const {},
    bool skipHiddenTopLevel = false,
  }) {
    hasher.addString('dir:${dir.path}');
    if (!dir.existsSync()) return;

    var visitedCanonical = <String>{};
    var files = <String, File>{};

    void walk(Directory d, String relative) {
      var canonical = _canonicalPath(d.path);
      if (_excludedDirsCanonical.contains(canonical)) return;
      if (!visitedCanonical.add(canonical)) return;

      List<FileSystemEntity> entries;
      try {
        entries = d.listSync(followLinks: false)
          ..sort((a, b) => a.path.compareTo(b.path));
      } catch (_) {
        return;
      }

      for (var entry in entries) {
        var name = pack_path.basename(entry.path);
        if (relative.isEmpty &&
            (excludedTopLevel.contains(name) ||
                (skipHiddenTopLevel && name.startsWith('.')))) {
          continue;
        }

        var entryRelative = relative.isEmpty ? name : '$relative/$name';

        // `type` follows the links (`typeSync` with `followLinks: true`).
        switch (FileSystemEntity.typeSync(entry.path)) {
          case FileSystemEntityType.directory:
            walk(Directory(entry.path), entryRelative);
          case FileSystemEntityType.notFound:
            // A broken link.
            files[entryRelative] = File(entry.path);
          default:
            if (!name.startsWith('.')) files[entryRelative] = File(entry.path);
        }
      }
    }

    walk(dir, '');

    for (var relative in files.keys.toList()..sort()) {
      _addFile(hasher, files[relative]!, relative);
    }
  }

  /// The `lib/` of the packages resolved outside the pub cache (path
  /// dependencies), from `.dart_tool/package_config.json`
  /// ([findPackageConfigFile]). Not the root package (its `lib/` is already
  /// an input).
  List<Directory> _pathDependenciesLibDirs() {
    var configFile = _packageConfigFileResolved;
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
/// into its precompiled layout (`--precompiled <dir>/out`): for
/// `test/a_test.dart`, `<dir>/out/test/a_test.dart.browser_test.dart.js`
/// (and `.map`).
///
/// The [outputDir] is the build output of a `bones_ui test` compile
/// directory (`<compile dir>/out`, `BonesUICompiler.outputDir`, with the
/// `web/` assets): it's also the root served to the browser, so a
/// precompiled suite runs with its assets.
class BonesUIPrecompiler {
  /// The file, in the [outputDir], describing the precompiled suites.
  static const String manifestFileName = '.bones_ui_precompiled.json';

  /// The build output where the suites are compiled (and served from).
  final Directory outputDir;

  /// The project directory (its `.dart_tool/package_config.json`, or the
  /// pub workspace's, resolves the packages: [packageConfigFile]).
  final Directory projectDir;

  /// The extra `dart2js` arguments (e.g. `-O2`, the `--dart2js-args`).
  final List<String> dart2jsArgs;

  BonesUIPrecompiler({
    required this.outputDir,
    required this.projectDir,
    this.dart2jsArgs = const [],
  });

  /// The package config of [projectDir]
  /// ([BonesUIBuildInputs.findPackageConfigFile]): passed to `dart2js`
  /// (`--packages`) and read for the root package's language version.
  late final File packageConfigFile = BonesUIBuildInputs.findPackageConfigFile(
    projectDir,
  );

  /// The precompiled JS path of [testPath] (relative to the project).
  String jsPathOf(String testPath) =>
      pack_path.join(outputDir.path, '$testPath.browser_test.dart.js');

  /// Whether all [testPaths] are precompiled.
  bool isPrecompiled(List<String> testPaths) =>
      testPaths.every((p) => File(jsPathOf(p)).existsSync());

  /// The precompiled suites listed in the manifest of [outputDir].
  static List<String> readManifestTests(Directory outputDir) {
    var file = File(pack_path.join(outputDir.path, manifestFileName));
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

    File(pack_path.join(outputDir.path, manifestFileName)).writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'bones_ui': BonesUI.version,
        'dart2jsArgs': dart2jsArgs,
        'tests': testPaths,
      }),
    );
  }

  Future<void> _compile(String testPath, String languageVersionComment) async {
    var testFile = File(pack_path.join(outputDir.path, testPath));
    if (!testFile.existsSync()) {
      throw StateError('Test file not in the build output: $testFile');
    }

    var bootstrapPath = pack_path.join(
      outputDir.path,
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

    // The same arguments of `package:test` (`Dart2JsCompilerPool`), and the
    // extra ones.
    var args = [
      'compile',
      'js',
      '--enable-asserts',
      bootstrapPath,
      '--out=$jsPath',
      '--packages=${packageConfigFile.absolute.uri}',
      '--disable-program-split',
      ...dart2jsArgs,
    ];

    print('** dart2js: $testPath ${dart2jsArgs.join(' ')}');

    var result = await Process.run(
      Platform.resolvedExecutable,
      args,
      workingDirectory: outputDir.path,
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
  /// (from [packageConfigFile]), as `package:test` adds to the bootstrap.
  /// Empty if unknown.
  String _rootPackageLanguageVersionComment() {
    try {
      var configFile = packageConfigFile;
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
