# Bones_UI

[![pub package](https://img.shields.io/pub/v/bones_ui.svg?logo=dart&logoColor=00b9fc)](https://pub.dartlang.org/packages/bones_ui)
[![Null Safety](https://img.shields.io/badge/null-safety-brightgreen)](https://dart.dev/null-safety)
[![Dart CI](https://github.com/Colossus-Services/bones_ui/actions/workflows/dart.yml/badge.svg?branch=master)](https://github.com/Colossus-Services/bones_ui/actions/workflows/dart.yml)
[![GitHub Tag](https://img.shields.io/github/v/tag/Colossus-Services/bones_ui?logo=git&logoColor=white)](https://github.com/Colossus-Services/bones_ui/releases)
[![New Commits](https://img.shields.io/github/commits-since/Colossus-Services/bones_ui/latest?logo=git&logoColor=white)](https://github.com/Colossus-Services/bones_ui/network)
[![Last Commits](https://img.shields.io/github/last-commit/Colossus-Services/bones_ui?logo=git&logoColor=white)](https://github.com/Colossus-Services/bones_ui/commits/master)
[![Pull Requests](https://img.shields.io/github/issues-pr/Colossus-Services/bones_ui?logo=github&logoColor=white)](https://github.com/Colossus-Services/bones_ui/pulls)
[![Code size](https://img.shields.io/github/languages/code-size/Colossus-Services/bones_ui?logo=github&logoColor=white)](https://github.com/Colossus-Services/bones_ui)
[![License](https://img.shields.io/github/license/Colossus-Services/bones_ui?logo=open-source-initiative&logoColor=green)](https://github.com/Colossus-Services/bones_ui/blob/master/LICENSE)


Bones_UI - An intuitive and user-friendly Web User Interface framework for Dart.

## CLI

You can use the *__command-line interface (CLI)__* `bones_ui` to create or serve a project:

To activate it globally:

```bash
  $> dart pub global activate bones_ui
```

Now you can use the CLI directly:

```bash
  $> bones_ui --help
```

To run `Bones_UI` unit tests in your project:

```bash
  $> bones_ui test
```

- See `bones_ui test --help` for more information.

To show the `Bones_UI` project template information:

```bash
  $> bones_ui info
```

To create a `Bones_UI` project from the default template:

```bash
  $> bones_ui create -o /path/to/workspace -p project_name_dir=simple_project -p "project_name=Simple Project"
```

## Usage

A simple usage example:

```dart
import 'dart:html';

import 'package:bones_ui/bones_ui_kit.dart';

void main() async {
  // Create `bones_ui` root and initialize it:
  var root = MyUIRoot(querySelector('#output'));
  root.initialize();
}

// `Bones_UI` UI root.
class MyUIRoot extends UIRoot {
  MyUIRoot(Element? rootContainer) : super(rootContainer);

  MyMenu _menu;
  MyHome _home;

  @override
  void configure() {
    _menu = MyMenu(content);
    _home = MyHome(content);
  }

  // Returns the menu component.
  @override
  UIComponent renderMenu() => _menu;

  // Returns the content component.
  @override
  UIComponent renderContent() => _home;
}

// Top menu.
class MyMenu extends UIComponent {
  MyMenu(Element parent) : super(parent);

  // Renders a fixed top menu with a title.
  @override
  dynamic render() {
    return $div(
        classes: 'menu',
        style: 'position: fixed; top: 0; left: 0; width: 100%; background-color: black; color: white; padding: 10px',
        content: '<span style="font-size: 120%; font-weight: bold">Bones_UI: '
            '<a hrf="#register">Register</a> | '
            '<a hrf="#login">Login</a>'
            '</span>'
    );
  }
}

// The `home` component.
class MyHome extends UIComponent {
  MyHome(Element parent) : super(parent);

  @override
  dynamic render() {
    return markdownToDiv(('''
    <br>
    
    # Home
    
    Welcome!
    
    This is a VERY simple example!
    '''));
  }
}

```

## Example from Sources

Get the source
```
  $> git clone https://github.com/Colossus-Services/bones_ui.git
```

...and see the [Web Example][example] (just follow the README file for instructions).

[example]: https://github.com/Colossus-Services/bones_ui/tree/master/example

## Bones_UI App Example

Also see the [App example @ GitHub][app_example]:

[app_example]: https://github.com/Colossus-Services/bones_ui_app_example

## Unite Tests

You can create unit tests for your `Bones_UI` app.

A Simple example with a login test:
```dart
@TestOn('browser')
import 'package:bones_ui/bones_ui_test.dart';
import 'package:test/test.dart';

// Import your `UIRoot` class
import '../web/lib/ui_root.dart'; // ignore: avoid_relative_lib_imports

void main() async {
  group('UIRoot', () {
    late MyUIRoot uiRoot;

    setUpAll(() async {
      // Initialize your `UIRoot`. After this group's tests, once idle,
      // it's closed (`closeOnTearDown`): no `tearDownAll` needed for it.
      uiRoot = await initializeTestUIRoot(MyUIRoot.new);
    });

    test('menu: routes', () async {
      await uiRoot.callRenderAndWait();
      await testUISleep(ms: 100);

      var menu = uiRoot.querySelector('.menu');
      expect(menu, isNotNull);

      var routes = menu!.selectAnchorLinksTargets();

      expect(routes,
          unorderedEquals(['register', 'login']));
    });

    test('login', () async {
      await uiRoot.callRenderAndWait();
      await testUISleep(ms: 100);

      var menu = uiRoot.querySelector('.menu');
      expect(menu, isNotNull);

      var linkLogin = menu!
          .selectAnchorElements()
          .firstWhere((e) => e.href?.endsWith('#login') ?? false);

      linkLogin.click();

      await testUISleepUntilRoute('login', timeoutMs: 2000, minMs: 100);

      expectUIRoute('login');

      var navigableContent = uiRoot.querySelector('.navigable-content');

      var inputElements = navigableContent!.selectInputElement();

      var emailInput = inputElements.withID('email').first;
      var passInput = inputElements.withID('password').first;

      emailInput.value = 'admin@mail.com';
      passInput.value = '123456';

      await testUISleep(ms: 100);

      var btnLoginDiv = uiRoot.querySelector('#btn-login');

      btnLoginDiv!.click();
      
      await testUISleepUntilRoutes(['home', ''], timeoutMs: 1000, minMs: 100);

      expectUIRoutes(['home', '']);
    });
  });
}

```

To run the unit tests, run the CLI in your project directory:

```bash
  $> bones_ui test
```
To see the browser running the tests:
```bash
  $> bones_ui test --show-ui
```

### Faster UI test runs

`bones_ui test` builds the project with `build_runner` and compiles the test files with `dart2js`. To make
large UI suites faster:

- **Test-only build (default)**: the build skips the DDC entrypoints of `web/` (the browser tests are compiled by
  `dart2js`, so they don't need DDC modules). `--full-build` restores the full build.
- **Reusable compile directory**: `--compile-dir <dir>` keeps the build between runs, and skips `build_runner`
  entirely when the build inputs (`pubspec.lock`, `build.yaml`, the build sources: the `sources:` of `build.yaml`
  or the `build_runner` defaults `lib/`, `bin/`, `web/`, `test/`, `assets/`, ...; path dependencies; symbolic
  links followed) are unchanged; the compile directory and the run's own outputs (`--log-dir`, `--report-dir`,
  `--coverage`) are never inputs. `--force-build` builds anyway. The build goes to `<dir>/out/`; `<dir>` is marked
  (`<dir>/.bones_ui_compile_dir`) before anything is written in it, and a rebuild only ever deletes `<dir>/out/`.
  A non-empty `<dir>` without that marker (not created by `bones_ui test`) is refused and left untouched.
- **Compiler options**: `--dart2js-opt O0..O4` sets the `dart2js` optimization level. Only `dart2js` is supported:
  `package:test` has no DDC compiler for browser tests (`--compiler ddc` is rejected).
- **Precompile once, run many**: `--precompile-only <dir>` builds and compiles the test files to `<dir>` (a
  compile directory, as `--compile-dir`: the suites in `<dir>/out/`);
  `--precompiled <dir>` runs them without building or compiling. The directory can be moved or copied (e.g. a CI
  artifact): its `test/ -> web/` links are relative, and repaired at the start of a `--precompiled` run.
- **Shards**: `--total-shards N --shard-index i` runs one shard (the test files must be in the arguments):
  - a test file using `testMultipleUI` runs in every shard, with its entries split (an empty shard passes); a
    `testUI` of that file declared outside `testMultipleUI` runs only in the shard 0 (a plain `test` there, outside
    any `testUI`, runs in every shard: keep those in other files);
  - any other test file runs whole in a single shard.

  A shard without a test matching `-n`/`-t`/`-x` passes (`package:test`'s "no tests ran", exit 79, is ignored in a
  shard). With `--parallel-shards`, the run exits 79 only if no test ran in any shard.

  With `--timing-file <bones_ui_timing_report.json>`, the `testMultipleUI` entries are balanced by the measured
  durations.
- **Parallel runs**: `--parallel-shards N` compiles once and runs N shards in parallel, each with its own headless
  browser. Their output lines are prefixed (`[s1/3]`), and the run fails if any shard fails. Each shard writes its
  own `--log-dir` (`shard_<n>/`) and `--file-reporter` files; the latter are appended in shard order to the given
  path. The `--coverage <dir>` is per shard too: `<dir>/shard_<n>/`. `--show-ui`, `--pause-after-load` and `--debug`
  are refused with it (the shards run headless, without a terminal; to watch or debug one, run it alone with
  `--total-shards N --shard-index i --show-ui`). On Ctrl-C (SIGINT) or
  SIGTERM the shards are stopped and waited for (bounded), the temporary files deleted, and the run exits 130/143.
  (`-j`/`--concurrency` stay the `dart test` option: test files in parallel.)
- **Auto-wait** (opt-in): `--auto-wait` or `testUI(..., autoWait: true)`. After each action of the test tools
  (click, input, selection, checkbox, route navigation), the next step waits until no `mercury_client` request is
  pending for 50 ms, the `UIRoot` is idle and one animation frame passed (at most 10 s, then a warning). While a
  `testUI` runs, requests without their own timeout time out after 30 s.
- **Sleep scale**: `--sleep-scale <x>` scales the fixed sleeps (`testUISleep`), not the timeouts of
  `testUISleepUntil*`.
- **Fail fast**: `--fail-fast` stops the run after the first failure: a failed test, or a failed `testUI`
  setup/teardown (e.g. its `spawnHybrid` server or initial render). The remaining `testUI`s of that test file are
  skipped, and the remaining test files don't run (`dart test --fail-fast` is passed through). With
  `--parallel-shards`, it also stops the other shards (as on Ctrl-C: each one finishes its current test, then
  stops).
- **Timing report**: `--report-dir <dir>` (or `--log-dir`) writes `bones_ui_timing_report.json` and `.md`: the
  compile phases, the slowest files and tests, and the top fixed-sleep call sites. It's read from a JSON events
  file written along with any `--file-reporter` of yours (a `json:<path>` one is used as that file).

The CLI passes these settings to the browser through the generated test HTML (`window.bonesUITestConfig`):
without the CLI (e.g. `dart test`), the defaults apply. The test configuration is always a generated one, that
`include:`s yours (`dart_test.yaml`, or the `--configuration` file) and sets that HTML template and the file
reporters: a `--configuration` setting `custom_html_template_path` (itself or through its `include:`s) is refused
(exit 64), since the generated template is required by these features. Test files must be inside the project
(relative or absolute paths); path options (`--precompiled`, `--report-dir`, `--log-dir`, ...) may be relative to
the current directory.

```bash
  # Compile once, run 3 shards in parallel, and write the timing report:
  $> bones_ui test --parallel-shards 3 --report-dir build/ui_report test/all_ui_test.dart

  # CI: one shard per job, balanced by a previous report:
  $> bones_ui test --total-shards 4 --shard-index 0 --timing-file ui_timing.json test/all_ui_test.dart
```

## Bootstrap Integration

You can use the Dart package [Bones_UI_Bootstrap][bones_ui_bootstrap]
to activate [Bootstrap][bootstrap] integration with `Bones_UI`.

[Bones_UI_Bootstrap][bones_ui_bootstrap] automatically handles loading of JavaScript libraries and CSS.
With it you don't need to add any HTML or JavaScript code to have full integration of [Bootstrap][bootstrap] with `Bones_UI`.

[bones_ui_bootstrap]: https://pub.dev/packages/bones_ui_bootstrap
[bootstrap]: https://getbootstrap.com/ 
 
## Features and bugs

Please file feature requests and bugs at the [issue tracker][tracker].

[tracker]: https://github.com/Colossus-Services/bones_ui/issues

## Colossus.Services

This is an open-source project from [Colossus.Services][colossus]:
the gateway for smooth solutions.

## Author

Graciliano M. Passos: [gmpassos@GitHub][gmpassos_github].

## License

[Artistic License - Version 2.0][artistic_license]


[gmpassos_github]: https://github.com/gmpassos
[colossus]: https://colossus.services/
[artistic_license]: https://github.com/Colossus-Services/bones_ui/blob/master/LICENSE

