@TestOn('browser')
library;

import 'dart:js_interop_unsafe';

import 'package:bones_ui/bones_ui_test.dart';
import 'package:test/test.dart';

/// Tests of the event listeners added for the attributes `action`,
/// `onEventClick` and `onEventKeyPress`:
/// - One per element and attribute, no matter how the element is parsed again.
/// - Tracked, as the ones of `addTrackedEventListener`.
/// - Not cancelled by a render.
/// - They don't keep the elements in memory.
void main() {
  late _Root uiRoot;

  setUpAll(() async {
    uiRoot = await initializeTestUIRoot(_Root.new);
    await uiRoot.callRenderAndWait();
  });

  Future<_Renderer> render(
    dynamic Function(_Renderer c) renderer, {
    bool preserveRender = false,
  }) async {
    final c = _Renderer(
      uiRoot.content,
      renderer,
      preserveRender: preserveRender,
    );
    addTearDown(() {
      c.dispose();
      c.delete();
    });
    await c.callRenderAndWait();
    return c;
  }

  group('called once per event', () {
    test('element returned by every `refresh`', () async {
      final c = await render((c) => [c.own('save')]);

      for (var i = 1; i <= 3; ++i) {
        expect(c.clickOn(c.own('save')), equals(['save']), reason: 'render $i');
        c.refresh();
      }
    });

    test('all the attributes in the same element', () async {
      final elem = _element({
        'action': 'a',
        'onEventClick': 'b',
        'onEventKeyPress': 'Enter:c',
      });
      final c = await render((c) => [elem]);

      for (var i = 1; i <= 3; ++i) {
        expect(c.clickOn(elem), equals(['a', 'b']), reason: 'render $i');
        expect(c.keyPress(elem, 'Enter'), equals(['c']), reason: 'render $i');
        expect(c.keyPress(elem, 'x'), isEmpty, reason: 'render $i');
        c.refresh();
      }
    });

    test('`onEventKeyPress` of any key', () async {
      final elem = _element({'onEventKeyPress': 'typed'});
      final c = await render((c) => [elem]);
      c.refresh();
      c.refresh();

      expect(c.keyPress(elem, 'x'), equals(['typed']));
    });

    test('`callRender` without `clear`, with `preserveRender`', () async {
      final c = await render((c) => [c.own('save')], preserveRender: true);
      c.callRender();
      c.callRender();
      expect(c.preserveRenderCount, equals(2));

      expect(c.clickOn(c.own('save')), equals(['save']));
    });

    test('`clear` and `callRender`', () async {
      final c = await render((c) => [c.own('save')]);
      for (var i = 0; i < 3; ++i) {
        c.clear();
        c.callRender();
      }

      expect(c.clickOn(c.own('save')), equals(['save']));
    });

    test('element removed by hand before the next render', () async {
      final c = await render((c) => [c.own('save')]);
      for (var i = 0; i < 3; ++i) {
        c.own('save').remove();
        c.refresh();
      }

      expect(c.clickOn(c.own('save')), equals(['save']));
    });

    test('element moved to the `body` and rendered again', () async {
      final c = await render((c) => [c.own('save')]);
      document.body!.appendChild(c.own('save'));
      c.refresh();

      expect(c.clickOn(c.own('save')), equals(['save']));
    });

    test('siblings of an async content, and its elements', () async {
      final loaded = _element({'action': 'loaded'});
      final c = await render(
        (c) => [
          c.own('save'),
          UIAsyncContent.provider(
            () => Future.delayed(Duration(milliseconds: 20), () => loaded),
            'loading',
          ),
        ],
      );
      await _waitFor(() => c.content!.contains(loaded));

      expect(c.clickOn(c.own('save')), equals(['save']));
      expect(c.clickOn(loaded), equals(['loaded']));

      c.refresh();
      await _waitFor(() => c.content!.contains(loaded));

      expect(c.clickOn(c.own('save')), equals(['save']));
      expect(c.clickOn(loaded), equals(['loaded']));
    });

    test('refreshed with an async content loading, `preserveRender`', () async {
      final completer = Completer<Object>();
      final asyncContent = UIAsyncContent.future(completer.future, 'loading');
      final c = await render(
        (c) => [c.own('save'), asyncContent],
        preserveRender: true,
      );
      expect(c.isLoadingUIAsyncContent, isTrue);

      c.refresh();
      expect(c.clickOn(c.own('save')), equals(['save']));

      completer.complete(HTMLSpanElement()..textContent = 'loaded');
      await _waitFor(() => c.content!.textContent!.contains('loaded'));
      expect(c.clickOn(c.own('save')), equals(['save']));
    });

    test('`Future` inside a `DOMElement`', () async {
      final c = await render(
        (c) => $div(
          content: [
            Future.delayed(
              Duration(milliseconds: 20),
              () => $button(attributes: {'action': 'late'}, content: 'x'),
            ),
          ],
        ),
      );

      for (var i = 1; i <= 2; ++i) {
        await _waitFor(() => c.content!.querySelector('button') != null);
        expect(c.clickOn(c.button), equals(['late']), reason: 'render $i');
        c.callRender();
        c.refresh();
      }
    });

    test('disposed and rendered again', () async {
      for (final preserveRender in [false, true]) {
        final c = await render(
          (c) => [c.own('save')],
          preserveRender: preserveRender,
        );
        c.dispose();
        c.callRender(clear: true);

        expect(
          c.clickOn(c.own('save')),
          equals(['save']),
          reason: 'preserveRender: $preserveRender',
        );
      }
    });

    test('element of a child component: once in each component', () async {
      late _Renderer child;
      final c = await render((c) {
        child = _Renderer(null, (c) => [c.own('save')])..callRender();
        return $div(content: [child]);
      });

      for (var i = 1; i <= 3; ++i) {
        c.actions.clear();
        expect(child.clickOn(child.own('save')), equals(['save']));
        expect(c.actions, equals(['save']), reason: 'render $i of the child');
        child.refresh();
      }
    });
  });

  group('value of the attribute', () {
    test('changed: only the new one', () async {
      final elem = _element({
        'action': 'a1',
        'onEventClick': 'b1',
        'onEventKeyPress': 'Enter:c1',
      });
      final c = await render((c) => [elem]);
      expect(c.clickOn(elem), equals(['a1', 'b1']));

      elem
        ..setAttribute('action', 'a2')
        ..setAttribute('onEventKeyPress', 'x:c2');
      c.refresh();

      expect(c.clickOn(elem), unorderedEquals(['a2', 'b1']));
      expect(c.keyPress(elem, 'Enter'), isEmpty);
      expect(c.keyPress(elem, 'x'), equals(['c2']));
    });

    test('back to a previous one', () async {
      final elem = _element({'action': 'a1'});
      final c = await render((c) => [elem]);

      for (final value in ['a2', 'a1', 'a1']) {
        elem.setAttribute('action', value);
        c.refresh();
        expect(c.clickOn(elem), equals([value]));
      }
    });
  });

  group('not cancelled by a render', () {
    test('`action` that refreshes: the next listener of the element', () async {
      final c = await render(
        (c) => [
          _element({'action': 'refresh', 'onEventClick': 'second'}),
        ],
      );

      for (var i = 1; i <= 2; ++i) {
        final renderCount = c.renderCount;
        expect(c.clickOn(c.button), equals(['refresh', 'second']));
        expect(c.renderCount, equals(renderCount + 1));
      }
    });

    test('`action` that refreshes: the one of the outer element', () async {
      final c = await render((c) {
        final outer = HTMLDivElement()..setAttribute('action', 'outer');
        return [
          outer..appendChild(_element({'action': 'refresh'})),
        ];
      });

      expect(c.clickOn(c.button), equals(['refresh', 'outer']));
      expect(c.clickOn(c.button), equals(['refresh', 'outer']));
    });

    test('element of a previous render, put back by hand', () async {
      final c = await render((c) => c.renderCount <= 1 ? c.own('save') : '-');
      c.refresh();
      expect(c.content!.contains(c.own('save')), isFalse);

      c.content!.appendChild(c.own('save'));
      expect(c.clickOn(c.own('save')), equals(['save']));
    });

    test('element parsed once and put by `posRender`', () async {
      final c = await render((c) => '-');
      c.onPosRender = () => c.content!.appendChild(c.own('save'));
      c.componentInternals.parseAttributes([c.own('save')]);

      for (var i = 1; i <= 3; ++i) {
        c.refresh();
        expect(c.clickOn(c.own('save')), equals(['save']), reason: 'render $i');
      }
    });
  });

  group('tracked listeners', () {
    test('`cancelRegisteredEventListeners` cancels them', () async {
      final elem = _element({
        'action': 'a',
        'onEventClick': 'b',
        'onEventKeyPress': 'c',
      });
      final c = await render((c) => [elem, c.own('save')]);
      c.refresh();

      var ownClicks = 0;
      c.addTrackedEventListener(elem, EventType.click, (_) => ownClicks++);

      c.cancelRegisteredEventListeners();
      expect(c.clickOn(elem), isEmpty);
      expect(c.keyPress(elem, 'x'), isEmpty);
      expect(c.clickOn(c.own('save')), isEmpty);
      expect(ownClicks, equals(0));

      // Nothing to cancel:
      c.cancelRegisteredEventListeners();

      // Parsed again by the next render:
      c.refresh();
      expect(c.clickOn(elem), equals(['a', 'b']));
      expect(c.keyPress(elem, 'x'), equals(['c']));
      expect(ownClicks, equals(0));
    });

    test('`cancelRegisteredEventListeners`: elements not in use', () async {
      final elements = <HTMLElement>[];
      final c = await render((c) {
        final elem = _element({'action': 'save'});
        elements.add(elem);
        return [elem];
      });
      c.refresh();
      document.body!.appendChild(elements.last);
      final moved = elements.last;
      addTearDown(() => moved.remove());
      c.refresh();
      expect(elements, hasLength(3));

      c.cancelRegisteredEventListeners();
      for (final elem in elements) {
        expect(c.clickOn(elem), isEmpty);
      }
    });

    test('`dispose` cancels them, except with `preserveRender`', () async {
      final c = await render((c) => [c.own('save')]);
      c.refresh();
      c.dispose();
      expect(c.clickOn(c.own('save')), isEmpty);

      final c2 = await render((c) => [c.own('save')], preserveRender: true);
      c2.dispose();
      expect(c2.clickOn(c2.own('save')), equals(['save']));
    });

    test('added through `addTrackedEventListener`', () async {
      final elem = _element({
        'action': 'a',
        'onEventClick': 'b',
        'onEventKeyPress': 'Enter:c',
      });
      final c = await render((c) => [elem]);
      expect(
        c.trackedListeners.map((l) => l.type),
        equals(['click', 'keypress', 'click']),
      );

      c.refresh();
      expect(c.trackedListeners, hasLength(3), reason: 'already added');
    });

    test('`untrackRegisteredEventListener`', () async {
      final c = await render((c) => [c.own('save'), c.own('other')]);

      final listener = c.trackedListeners.first;
      expect(c.untrackRegisteredEventListener(listener), isTrue);
      expect(c.untrackRegisteredEventListener(listener), isFalse);

      c.cancelRegisteredEventListeners();
      expect(c.clickOn(c.own('save')), equals(['save']), reason: 'untracked');
      expect(c.clickOn(c.own('other')), isEmpty);

      listener.unregister();
      expect(c.clickOn(c.own('save')), isEmpty);
      expect(c.untrackRegisteredEventListener(listener), isFalse);
    });

    test('`untrackRegisteredEventListener`: other listeners', () async {
      final c = await render((c) => '-');
      final target = HTMLButtonElement();
      var clicks = 0;

      RegisteredEventListener add() =>
          c.addTrackedEventListener(target, EventType.click, (_) => clicks++);

      final listeners = [add(), add(), add()];
      expect(c.untrackRegisteredEventListener(listeners[1]), isTrue);
      expect(c.untrackRegisteredEventListener(listeners[1]), isFalse);

      c.cancelRegisteredEventListeners();
      target.click();
      expect(clicks, equals(1), reason: 'only the untracked one');
    });
  });

  group('memory', skip: _hasGC ? null : 'No `gc()` in this browser', () {
    // More than the elements that trigger the purge of the references:
    const elementsPerRender = 100;

    test('replaced elements are released, the ones in use work', () async {
      final kept = _element({'action': 'kept'});
      final replaced = <_WeakRef>[];

      final c = await render((c) {
        final elements = List.generate(
          elementsPerRender,
          (i) => _element({'action': 'a$i', 'onEventClick': 'b$i'}),
        );
        replaced.addAll(elements.map((e) => _WeakRef(e)));
        return [kept, ...elements];
      });

      for (var i = 0; i < 4; ++i) {
        c.refresh();
        c.trackedListeners.clear(); // They reference the elements.
        await _collectGarbage();
      }

      expect(replaced, hasLength(elementsPerRender * 5));
      final replacedBefore = replaced.take(elementsPerRender * 4);
      final current = replaced.skip(elementsPerRender * 4);

      // A few can still be referenced by the browser or by the stack:
      expect(_countAlive(replacedBefore), lessThan(elementsPerRender ~/ 10));
      expect(_countAlive(current), equals(elementsPerRender));

      // The garbage collection doesn't lose the listeners of the ones in use,
      // nor adds them again:
      final button = c.content!.lastElementChild as HTMLElement;
      final last = elementsPerRender - 1;
      expect(c.clickOn(kept), equals(['kept']));
      expect(c.clickOn(button), equals(['a$last', 'b$last']));

      c.cancelRegisteredEventListeners();
      expect(c.clickOn(kept), isEmpty);
      expect(c.clickOn(button), isEmpty);
    });

    test('replaced elements of `DOMElement`s are released', () async {
      final rendered = <_WeakRef>[];

      final c = await render(
        (c) => List.generate(
          elementsPerRender,
          (i) => $button(attributes: {'action': 'a$i'}, content: 'x'),
        ),
      );

      const renders = 8;
      for (var i = 0; i < renders; ++i) {
        rendered.addAll(_weakChildren(c.content!));
        c.refresh();
        c.trackedListeners.clear(); // They reference the elements.
        await _collectGarbage();
      }
      expect(rendered, hasLength(elementsPerRender * renders));

      // At most the ones of a single render, no matter how many renders.
      // `dom_builder` references an element for up to some seconds:
      for (var i = 0; i < 30; ++i) {
        if (_countAlive(rendered) <= elementsPerRender) break;
        await Future.delayed(Duration(milliseconds: 500));
        await _collectGarbage();
      }
      expect(_countAlive(rendered), lessThanOrEqualTo(elementsPerRender));
    });
  });
}

/// In a function, to not reference the elements from the `async` test.
List<_WeakRef> _weakChildren(HTMLElement elem) => [
  for (var i = 0; i < elem.children.length; ++i)
    _WeakRef(elem.children.item(i)!),
];

int _countAlive(Iterable<_WeakRef> refs) =>
    refs.where((ref) => ref.deref() != null).length;

HTMLElement _element(Map<String, String> attributes) {
  final elem = HTMLButtonElement();
  attributes.forEach((name, value) => elem.setAttribute(name, value));
  return elem;
}

Future<void> _waitFor(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); ++i) {
    await Future.delayed(Duration(milliseconds: 10));
  }
  expect(condition(), isTrue, reason: 'timeout');
}

@JS('WeakRef')
extension type _WeakRef._(JSObject _) implements JSObject {
  external _WeakRef(JSObject target);

  external JSObject? deref();
}

/// `gc()` is exposed to the tests by a flag of Chrome (see `dart_test.yaml`).
bool get _hasGC => globalContext.has('gc');

Future<void> _collectGarbage() async {
  // `WeakRef` keeps its target until the end of the current task:
  await Future.delayed(Duration(milliseconds: 10));

  // Asynchronous: runs without the references of the current stack.
  final options = {'type': 'major', 'execution': 'async'}.jsify();
  await globalContext.callMethod<JSPromise>('gc'.toJS, options).toDart;
}

class _Root extends UIRoot {
  _Root(super.rootContainer);

  @override
  UIComponent? renderContent() => null;
}

class _Renderer extends UIComponent {
  final dynamic Function(_Renderer c) renderer;

  /// The calls to [action]. The action `refresh` calls [refresh].
  final List<String> actions = [];

  /// The listeners added through [addTrackedEventListener].
  final List<RegisteredEventListener> trackedListeners = [];

  void Function()? onPosRender;

  final Map<String, HTMLElement> _ownElements = {};

  _Renderer(super.parent, this.renderer, {super.preserveRender});

  /// An element of this component, the same in every render.
  HTMLElement own(String action) =>
      _ownElements[action] ??= _element({'action': action});

  HTMLElement get button => content!.querySelector('button') as HTMLElement;

  /// Returns the [actions] of a click in [elem].
  List<String> clickOn(HTMLElement elem) {
    actions.clear();
    elem.click();
    return actions.toList();
  }

  /// Returns the [actions] of a [key] pressed in [elem].
  List<String> keyPress(HTMLElement elem, String key) {
    actions.clear();
    elem.dispatchEvent(KeyboardEvent('keypress', KeyboardEventInit(key: key)));
    return actions.toList();
  }

  @override
  RegisteredEventListener addTrackedEventListener<
    T extends EventTarget,
    E extends Event
  >(T target, EventType<E> type, void Function(E event) callback) {
    final listener = super.addTrackedEventListener(target, type, callback);
    trackedListeners.add(listener);
    return listener;
  }

  @override
  dynamic render() => renderer(this);

  @override
  void posRender() => onPosRender?.call();

  @override
  void action(String action) {
    actions.add(action);
    if (action == 'refresh') refresh();
  }
}
