@TestOn('browser')
library;

import 'package:bones_ui/bones_ui_test.dart';
import 'package:test/test.dart';

/// Tests of what a component keeps of a render replaced by another one: its
/// elements were kept (`domTreeMap`, listeners) until the component's dispose.
void main() {
  late _Root uiRoot;

  setUpAll(() async {
    uiRoot = await initializeTestUIRoot(_Root.new);
    await uiRoot.callRenderAndWait();
  });

  Future<_Buttons> render({bool preserveRender = false}) async {
    final c = _Buttons(uiRoot.content, preserveRender: preserveRender);
    addTearDown(c.delete);
    await c.callRenderAndWait();
    return c;
  }

  test('a replaced render is released', () async {
    final c = await render();

    final treeMap = c.domTreeMap;
    final button = c.button;
    expect(treeMap.isMappedElement(button), isTrue);

    c.refresh();

    expect(c.button == button, isFalse);
    expect(c.domTreeMap, isNot(same(treeMap)));
    expect(c.domTreeMap.isMappedElement(button), isFalse);
    expect(c.domTreeMap.isMappedElement(c.button), isTrue);

    // The replaced element has no listener of the component anymore:
    button.click();
    expect(c.actions, isEmpty);

    c.button.click();
    expect(c.actions, equals(['save']));
  });

  test('an element and a node of the component, in every render', () async {
    final c = await render();

    for (var i = 1; i <= 3; ++i) {
      c.actions.clear();
      c.ownElementClicks = c.ownNodeClicks = 0;

      c.ownElement.click();
      expect(c.ownElementClicks, equals(1), reason: 'render $i: tracked');
      expect(c.actions, equals(['own']), reason: 'render $i: attribute');

      c.select('.own-node').click();
      await Future.delayed(Duration.zero); // `DOMNode` events are async.
      expect(c.ownNodeClicks, equals(1), reason: 'render $i: DOMNode');

      c.refresh();
    }
  });

  test('`preserveRender` keeps the elements and their map', () async {
    final c = await render(preserveRender: true);

    final treeMap = c.domTreeMap;
    final button = c.button;

    c.callRender();

    expect(c.button == button, isTrue);
    expect(c.domTreeMap, same(treeMap));

    // `refresh` clears the elements, also with `preserveRender`:
    c.refresh();

    expect(c.button == button, isFalse);
    expect(c.domTreeMap, isNot(same(treeMap)));
    c.button.click();
    expect(c.actions, equals(['save']));
  });

  test('`dispose` cancels the listeners', () async {
    final c = await render();
    c.refresh();

    final button = c.button;
    c.dispose();

    button.click();
    c.ownElement.click();
    expect(c.actions, isEmpty);
    expect(c.ownElementClicks, equals(0));
  });

  test('an element moved outside the component keeps its listener', () async {
    final c = await render();

    final moved = c.button;
    document.body!.appendChild(moved);
    addTearDown(() => moved.remove());

    c.refresh();
    c.refresh();

    moved.click();
    expect(c.actions, equals(['save']));

    c.actions.clear();
    c.dispose();
    moved.click();
    expect(c.actions, isEmpty);
  });

  test('tracked subscriptions pass to the new map', () async {
    final c = await render();

    // A stream that outlives the elements:
    final controller = StreamController<int>.broadcast();
    addTearDown(controller.close);
    final events = <int>[];
    final button = c.button;
    final subscription = controller.stream
        .listen(events.add)
        .trackSubscription(c, button);

    c.refresh();
    c.refresh();

    controller.add(1);
    await Future.delayed(Duration.zero);
    expect(events, equals([1]), reason: 'not cancelled by a render');

    expect(c.domTreeMap.isMappedElement(button), isFalse);
    expect(c.domTreeMap.getSubscriptions(button), equals([subscription]));
  });

  test('a sub-component kept between renders uses the current map', () async {
    final c = _Parent(uiRoot.content);
    addTearDown(c.delete);
    await c.callRenderAndWait();

    for (var i = 1; i <= 3; ++i) {
      expect(c.sub.domTreeMap, same(c.domTreeMap), reason: 'render $i');

      c.subClicks = 0;
      (c.sub.content!.querySelector('button') as HTMLElement).click();
      await Future.delayed(Duration.zero); // `DOMNode` events are async.
      expect(c.subClicks, equals(1), reason: 'render $i');

      c.refresh();
    }

    // Disposing it doesn't detach it from the map of the parent:
    c.sub.dispose();
    expect(c.sub.domTreeMap, same(c.domTreeMap));
    expect(c.domTreeMap.isDisposed, isFalse);
  });
}

class _Root extends UIRoot {
  _Root(super.rootContainer);

  @override
  UIComponent? renderContent() => null;
}

/// Keeps the same sub-component in every render.
class _Parent extends UIComponent {
  int subClicks = 0;

  late final _Sub sub = _Sub(this);

  _Parent(super.parent);

  @override
  dynamic render() => $div(content: [sub]);
}

class _Sub extends UIComponent {
  final _Parent parentComponent;

  _Sub(this.parentComponent)
    : super.subComponent(null, parentComponent: parentComponent);

  @override
  dynamic render() =>
      $button(content: 'sub')
        ..onClick.listen((_) => parentComponent.subClicks++);
}

/// Renders a new button, and an element and a [DOMNode] of its own, the same
/// in every render.
class _Buttons extends UIComponent {
  final List<String> actions = [];

  int ownElementClicks = 0;
  int ownNodeClicks = 0;

  late final HTMLButtonElement ownElement = HTMLButtonElement()
    ..setAttribute('action', 'own');

  late final DOMElement ownNode = $button(classes: 'own-node', content: 'own')
    ..onClick.listen((_) => ownNodeClicks++);

  _Buttons(super.parent, {super.preserveRender});

  HTMLElement get button => select('.new-button');

  HTMLElement select(String selectors) =>
      querySelectorNonTyped(selectors) as HTMLElement;

  @override
  void configure() {
    addTrackedEventListener(
      ownElement,
      EventType.click,
      (_) => ownElementClicks++,
    );
  }

  @override
  dynamic render() => [
    $button(
      classes: 'new-button',
      attributes: {'action': 'save'},
      content: 'Save',
    ),
    ownElement,
    ownNode,
  ];

  @override
  void action(String action) => actions.add(action);
}
