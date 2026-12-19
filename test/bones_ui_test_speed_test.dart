@TestOn('browser')
library;

import 'dart:js_interop_unsafe';

import 'package:bones_ui/bones_ui_test.dart';
import 'package:mercury_client/mercury_client.dart' as mercury;
import 'package:test/test.dart';

/// The browser side of the `bones_ui test` speed features: the test-config
/// channel (`window.bonesUITestConfig`), the sleep scale, sharding, the
/// auto-wait and `--fail-fast`. The tests run in declaration order, and the
/// config is global: each test sets it and resets it.
void main() {
  // The `<meta>` of the CLI template with the page's test file (read once,
  // by the sharding of `testUI`/`testMultipleUI`): `dart test` has none.
  document.head!.append(
    document.createElement('meta')
      ..setAttribute('name', BonesUITestConfig.testFileMetaName)
      ..setAttribute('content', 'test/$_thisTestFile'),
  );

  tearDownAll(() {
    globalContext.delete(BonesUITestConfig.jsGlobalName.toJS);
    bonesUITestConfig = BonesUITestConfig.defaults;
    testUIFailFastTriggered = false;
  });

  group('test-config channel', () {
    test('without `window.bonesUITestConfig`: the defaults', () {
      globalContext.delete(BonesUITestConfig.jsGlobalName.toJS);
      bonesUITestConfig = null;
      expect(
        bonesUITestConfig.toJson(),
        equals(BonesUITestConfig.defaults.toJson()),
      );
    });

    test('reads `window.bonesUITestConfig` (as injected by the CLI)', () {
      var config = BonesUITestConfig(
        shardIndex: 1,
        totalShards: 2,
        sleepScale: 0.5,
        autoWait: true,
        failFast: true,
        report: true,
        durationsMs: {'a_testui.dart': 100},
      );

      // The `<script>` of the CLI template:
      globalContext.callMethod<JSAny?>('eval'.toJS, config.toJavaScript().toJS);
      bonesUITestConfig = null;

      expect(bonesUITestConfig.toJson(), equals(config.toJson()));

      globalContext.delete(BonesUITestConfig.jsGlobalName.toJS);
      bonesUITestConfig = BonesUITestConfig.defaults;
    });
  });

  group('sleep scale', () {
    tearDown(() => bonesUITestConfig = BonesUITestConfig.defaults);

    test('scales the fixed sleeps', () async {
      bonesUITestConfig = BonesUITestConfig(sleepScale: 0.1);

      var stopwatch = Stopwatch()..start();
      var ms = await testUISleep(ms: 1000);
      expect(ms, equals(100));
      expect(stopwatch.elapsedMilliseconds, lessThan(700));
    });

    test('not the timeouts of `testUISleepUntil`', () async {
      bonesUITestConfig = BonesUITestConfig(sleepScale: 0.01);

      var stopwatch = Stopwatch()..start();
      var ready = await testUISleepUntil(
        () => false,
        timeoutMs: 300,
        intervalMs: 50,
      );
      expect(ready, isFalse);
      expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(300));
    });
  });

  group('sharding', () {
    tearDown(() => bonesUITestConfig = BonesUITestConfig.defaults);

    test('testMultipleUI runs only its shard', () async {
      var calls = <String>[];
      var mains = {
        for (var p in ['a', 'b', 'c', 'd', 'e'])
          '${p}_testui.dart': () => calls.add(p),
      };

      var runs = <List<String>>[];
      for (var i = 0; i < 2; ++i) {
        calls.clear();
        bonesUITestConfig = BonesUITestConfig(shardIndex: i, totalShards: 2);
        await testMultipleUI(mains);
        runs.add(calls.toList());
      }

      expect(
        runs,
        equals([
          ['a', 'b', 'c'],
          ['d', 'e'],
        ]),
      );

      // Balanced by the measured durations:
      calls.clear();
      bonesUITestConfig = BonesUITestConfig(
        shardIndex: 0,
        totalShards: 2,
        durationsMs: {
          'a_testui.dart': 1000,
          'b_testui.dart': 10,
          'c_testui.dart': 10,
          'd_testui.dart': 10,
          'e_testui.dart': 10,
        },
      );
      await testMultipleUI(mains);
      expect(calls, equals(['a']));

      // A file given whole to this shard by the CLI: all its entries.
      calls.clear();
      bonesUITestConfig = BonesUITestConfig(
        shardIndex: 1,
        totalShards: 2,
        wholeFiles: [_thisTestFile],
      );
      await testMultipleUI(mains);
      expect(calls, equals(['a', 'b', 'c', 'd', 'e']));
    });
  });

  group('sharding: a testUI outside testMultipleUI', () {
    var runs = <String>[];

    test('shard 2 of 2 (simulated)', () {
      bonesUITestConfig = BonesUITestConfig(shardIndex: 1, totalShards: 2);
    });

    testUI<_Root>(
      'skipped: only the shard 0 runs it',
      (container) {
        runs.add('skipped root');
        return _Root(container, mercury.HttpClient('http://localhost/'));
      },
      (context) {
        test('never runs', () => runs.add('skipped test'));
      },
      // Skipped by the shard: no UI and no channel to finalize or tear down.
      teardown: (context) => runs.add('skipped teardown'),
    );

    test('the file is whole in this shard (simulated)', () {
      expect(runs, isEmpty);
      bonesUITestConfig = BonesUITestConfig(
        shardIndex: 1,
        totalShards: 2,
        wholeFiles: [_thisTestFile],
      );
    });

    testUI<_Root>(
      'runs: the whole file is in this shard',
      (container) {
        runs.add('root');
        return _Root(container, mercury.HttpClient('http://localhost/'));
      },
      (context) {
        test('runs', () => runs.add('test'));
      },
      teardown: (context) => runs.add('teardown'),
    );

    test('only the whole-file testUI ran', () {
      expect(runs, equals(['root', 'test', 'teardown']));
      bonesUITestConfig = BonesUITestConfig.defaults;
    });
  });

  // An empty shard (shard 5 of 5, 2 entries): `testMultipleUI` declares one
  // passing test (a run without tests fails).
  var emptyShardCalls = <String>[];
  group('empty shard', () {
    bonesUITestConfig = BonesUITestConfig(shardIndex: 4, totalShards: 5);
    testMultipleUI({
      'a_testui.dart': () => emptyShardCalls.add('a'),
      'b_testui.dart': () => emptyShardCalls.add('b'),
    });
    bonesUITestConfig = BonesUITestConfig.defaults;
  });

  test('empty shard: no entry run', () {
    expect(emptyShardCalls, isEmpty);
  });

  group('auto-wait', () {
    // The requests of the page: answered after 300 ms.
    var client = mercury.HttpClient(
      'http://localhost/fake',
      _SlowRequester(Duration(milliseconds: 300)),
    );

    testUI<_Root>(
      'autoWait: true',
      (container) => _Root(container, client),
      autoWait: true,
      (context) {
        test('waits the request of a click', () async {
          context.root.select('#load').click();

          // A 1 ms sleep: the auto-wait of the click goes first.
          await testUISleep(ms: 1);

          expect(mercury.HttpClient.pendingRequests, equals(0));
          expect(
            context.uiRoot.page.result,
            equals('loaded: http://localhost/fake/data'),
          );
          expect(
            document.querySelector('#result')?.textContent,
            equals('loaded: http://localhost/fake/data'),
          );
        });

        test('a request timeout while the test tools run', () {
          expect(
            mercury.HttpClient.defaultRequestTimeout,
            equals(Duration(seconds: 30)),
          );
        });
      },
    );

    testUI<_Root>('autoWait: false', (container) => _Root(container, client), (
      context,
    ) {
      test('does not wait', () async {
        context.root.select('#load').click();
        await testUISleep(ms: 1);

        expect(mercury.HttpClient.pendingRequests, equals(1));
        expect(context.uiRoot.page.result, isNull);

        // Settles before the next test:
        expect(
          await mercury.HttpClient.whenIdle(timeout: Duration(seconds: 5)),
          isTrue,
        );
      });
    });

    test('the request timeout is restored', () {
      expect(mercury.HttpClient.defaultRequestTimeout, isNull);
    });
  });

  group('fail-fast', () {
    var skippedBodyRuns = 0;

    test('a previous failure (simulated)', () {
      bonesUITestConfig = BonesUITestConfig(failFast: true);
      testUIFailFastTriggered = true;
    });

    testUI<_Root>(
      'skipped by fail-fast',
      (container) {
        skippedBodyRuns++;
        return _Root(container, mercury.HttpClient('http://localhost/'));
      },
      (context) {
        test('never runs', () {
          skippedBodyRuns++;
        });
      },
    );

    test('the testUI was skipped (no UIRoot, no test body)', () {
      expect(skippedBodyRuns, equals(0));
      testUIFailFastTriggered = false;
      bonesUITestConfig = BonesUITestConfig.defaults;
    });

    // A skipped `testUI` never set the request timeout: it must not
    // "restore" it (to the never-captured `null`), wiping the app's own.
    const appRequestTimeout = Duration(seconds: 7);

    test('the app sets its own request timeout; a failure (simulated)', () {
      mercury.HttpClient.defaultRequestTimeout = appRequestTimeout;
      bonesUITestConfig = BonesUITestConfig(failFast: true);
      testUIFailFastTriggered = true;
    });

    // Run by a skipped `testUI` they would see a `null` channel and no UI
    // (e.g. a `StateError("Null uiRoot")`): never called.
    var skippedFinalizerRuns = 0;
    var skippedTeardownRuns = 0;

    testUI<_Root>(
      'skipped by fail-fast (app request timeout)',
      (container) => _Root(container, mercury.HttpClient('http://localhost/')),
      (context) {
        test('never runs', () {});
      },
      // Never spawned (skipped before the `setUpAll` spawns it):
      spawnHybrid: SpawnHybrid(
        'never_spawned.dart',
        finalizer: (channel) => skippedFinalizerRuns++,
      ),
      teardown: (context) => skippedTeardownRuns++,
    );

    test('a skipped testUI keeps the app request timeout', () {
      expect(
        mercury.HttpClient.defaultRequestTimeout,
        equals(appRequestTimeout),
      );
      expect(skippedFinalizerRuns, equals(0));
      expect(skippedTeardownRuns, equals(0));
      mercury.HttpClient.defaultRequestTimeout = null;
      testUIFailFastTriggered = false;
      bonesUITestConfig = BonesUITestConfig.defaults;
    });

    test('a failed setUpAll/tearDownAll triggers it', () async {
      bonesUITestConfig = BonesUITestConfig(failFast: true);
      testUIFailFastTriggered = false;

      // As a `testUI` runs its `setUpAll` (e.g. a `spawnHybrid` failure):
      // rethrown, and fail-fast triggered.
      await expectLater(
        testUIRunTriggeringFailFast(
          '`x` (setUpAll)',
          () async => throw StateError('server failed'),
        ),
        throwsStateError,
      );
      expect(testUIFailFastTriggered, isTrue);

      // Without `--fail-fast`: not triggered.
      bonesUITestConfig = BonesUITestConfig.defaults;
      testUIFailFastTriggered = false;
      await expectLater(
        testUIRunTriggeringFailFast('`x`', () async => throw StateError('x')),
        throwsStateError,
      );
      expect(testUIFailFastTriggered, isFalse);

      // A successful one doesn't trigger it:
      bonesUITestConfig = BonesUITestConfig(failFast: true);
      await testUIRunTriggeringFailFast('`x`', () async {});
      expect(testUIFailFastTriggered, isFalse);
      bonesUITestConfig = BonesUITestConfig.defaults;
    });
  });
}

/// This test file, as in the `<meta>` of the CLI template.
const String _thisTestFile = 'bones_ui_test_speed_test.dart';

/// Answers every request after [delay], with its URL.
class _SlowRequester extends mercury.HttpClientRequester {
  final Duration delay;

  _SlowRequester(this.delay);

  @override
  bool setupUserAgent(String? userAgent) => false;

  @override
  Future<mercury.HttpResponse> doHttpRequest(
    mercury.HttpClient client,
    mercury.HttpRequest request,
    mercury.ProgressListener? progressListener,
    bool log,
  ) async {
    await Future.delayed(delay);
    return mercury.HttpResponse(
      request.method,
      request.url,
      request.requestURL,
      200,
      mercury.HttpBody.from('loaded: ${request.url}'),
    );
  }
}

class _Root extends UIRoot {
  final mercury.HttpClient client;

  _Root(super.rootContainer, this.client) : super(id: 'test-speed-root');

  late final _Page page = _Page(content, client);

  @override
  UIComponent? renderContent() => page;
}

class _Page extends UIComponent {
  final mercury.HttpClient client;

  String? result;

  _Page(super.parent, this.client) : super(id: 'test-speed-page');

  @override
  dynamic render() {
    var button = $button(id: 'load', content: 'Load');
    button.onClick.listen((_) async {
      var response = await client.get('data');
      result = response.bodyAsString;
      requestRefresh();
    });
    return [button, $div(id: 'result', content: result ?? '')];
  }
}
