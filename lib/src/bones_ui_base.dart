import 'dart:js_interop_unsafe';

import 'package:dom_builder/dom_builder_web.dart';
import 'package:dom_tools/dom_tools.dart';
import 'package:intl_messages/intl_messages.dart';
import 'package:web_utils/web_utils.dart' hide CSS;

import 'bones_ui_async_content.dart';
import 'bones_ui_component.dart';
import 'bones_ui_log.dart';
import 'bones_ui_web.dart';

typedef UIEventListener = void Function(dynamic event, List? params);

abstract class UIEventHandler extends _EventHandlerPrivate {
  List<MapEntry<String, List<UIEventListener>>> get eventListeners =>
      _eventListeners?.entries.toList() ?? [];

  void addEventListener(String type, UIEventListener listener) =>
      _addEventListener(type, listener);

  void removeEventListener(String type) => _removeEventListener(type);

  void clearEventListeners() => _clearEventListeners();

  void fireEvent(String type, dynamic event, [List? params]) =>
      _fireEvent(type, event, params);

  RegisteredEventListener
  addTrackedEventListener<T extends EventTarget, E extends Event>(
    T target,
    EventType<E> type,
    EventCallback<E> callback,
  ) => _addTrackedEventListener<T, E>(target, type, callback);

  void trackRegisteredEventListener(
    RegisteredEventListener registeredEventListener,
  ) => _trackRegisteredEventListener(registeredEventListener);

  void trackAllRegisteredEventListeners(
    List<RegisteredEventListener> registeredEventListener,
  ) => _trackAllRegisteredEventListeners(registeredEventListener);

  bool untrackRegisteredEventListener(
    RegisteredEventListener registeredEventListener,
  ) => _untrackRegisteredEventListener(registeredEventListener);

  void cancelRegisteredEventListeners() => _cancelRegisteredEventListeners();
}

abstract class _EventHandlerPrivate {
  Map<String, List<UIEventListener>>? _eventListeners;

  void _addEventListener(String type, UIEventListener listener) {
    var eventListeners = _eventListeners ??= {};
    var events = eventListeners[type] ??= [];
    events.add(listener);
  }

  void _removeEventListener(String type) {
    var events = _eventListeners?.remove(type);
    events?.clear();
  }

  void _clearEventListeners() {
    _eventListeners?.clear();
    _eventListeners = null;
  }

  void _fireEvent(String type, dynamic event, [List? params]) {
    var eventListeners = _eventListeners?[type];

    if (eventListeners != null) {
      try {
        for (var listener in eventListeners) {
          listener(event, params);
        }
      } catch (exception, stackTrace) {
        UIConsole.error(
          'Error firing event: type: $type ; event: $event ; params: $params',
          exception,
          stackTrace,
        );
      }
    }
  }

  RegisteredEventListener _addTrackedEventListener<
    T extends EventTarget,
    E extends Event
  >(T target, EventType<E> type, EventCallback<E> callback) {
    var registeredEventListener = target.addEventListenerTyped(type, callback);
    _trackRegisteredEventListener(registeredEventListener);
    return registeredEventListener;
  }

  List<RegisteredEventListener>? _registeredEventListeners;

  void _trackRegisteredEventListener(
    RegisteredEventListener registeredEventListener,
  ) {
    var registeredEventListeners = _registeredEventListeners ??= [];
    registeredEventListeners.add(registeredEventListener);
  }

  void _trackAllRegisteredEventListeners(
    List<RegisteredEventListener>? listeners,
  ) {
    if (listeners == null || listeners.isEmpty) return;

    var registeredEventListeners = _registeredEventListeners ??= [];
    registeredEventListeners.addAll(listeners);
  }

  bool _untrackRegisteredEventListener(
    RegisteredEventListener registeredEventListener,
  ) {
    final registeredEventListeners = _registeredEventListeners;
    if (registeredEventListeners == null) return false;

    // From the end: usually a listener added recently.
    final idx = registeredEventListeners.lastIndexOf(registeredEventListener);
    if (idx < 0) return false;

    registeredEventListeners.removeAt(idx);
    return true;
  }

  void _cancelRegisteredEventListeners() {
    final registeredEventListeners = _registeredEventListeners;
    if (registeredEventListeners == null || registeredEventListeners.isEmpty) {
      return;
    }

    _registeredEventListeners = null;

    for (var reg in registeredEventListeners) {
      reg.unregister();
    }
  }
}

/// Tracks and fires events of device orientation changes.
class UIDeviceOrientation extends _EventHandlerPrivate {
  static final eventChangeOrientation = 'CHANGE_ORIENTATION';

  static UIDeviceOrientation? _instance;

  static UIDeviceOrientation? get() {
    _instance ??= UIDeviceOrientation._internal();
    return _instance;
  }

  UIDeviceOrientation._internal() {
    window.onDeviceOrientation.listen(_onChangeOrientation);
  }

  /// Registers [listen] for device orientation changes.
  static void listen(UIEventListener listener) {
    get()!._listen(listener);
  }

  void _listen(UIEventListener listener) {
    _addEventListener(eventChangeOrientation, listener);
  }

  int? _lastOrientation;

  void _onChangeOrientation(DeviceOrientationEvent event) {
    // `window.orientation` is only defined in mobile browsers (reading it as
    // an `int` throws when it's `undefined`):
    var orientationValue = window.getProperty<JSAny?>('orientation'.toJS);
    var orientation = orientationValue.isA<JSNumber>()
        ? (orientationValue as JSNumber).toDartInt
        : null;

    if (_lastOrientation != orientation) {
      _fireEvent(eventChangeOrientation, event, [orientation]);
    }

    _lastOrientation = orientation;
  }

  /// Returns [true] if device is in landscape orientation.
  static bool isLandscape() {
    var orientation = window.screen.orientation;
    var angle = orientation.angle;
    return angle == -90 || angle == 90;
  }
}

/// Returns [true] if a `Bones_UI` component is in DOM.
bool isComponentInDOM(Object? element) {
  if (element == null) return false;

  if (element.isNode) {
    return document.body!.contains(element as UINode);
  } else if (element is UIComponent) {
    return isComponentInDOM(element.renderedElements);
  } else if (element is UIAsyncContent) {
    return isComponentInDOM(element.content);
  } else if (element is List) {
    for (var elem in element) {
      var inDom = isComponentInDOM(elem);
      if (inDom) return true;
    }
    return false;
  }

  return false;
}

/// Returns [true] if [element] type is able to be in DOM.
bool canBeInDOM(Object? element) {
  if (element == null) return false;

  if (element.isNode) {
    return true;
  } else if (element is UIComponent) {
    return true;
  } else if (element is UIAsyncContent) {
    return true;
  } else if (element is List) {
    return true;
  }

  return false;
}

typedef FilterRendered = bool Function(Object? elem);
typedef FilterElement = bool Function(UIElement elem);
typedef ForEachElement = void Function(UIElement elem);
typedef ForEachComponent = void Function(Object elem);
typedef ParametersProvider = Map<String, String> Function();

/// For a [UIComponent] that is a field (has a value).
abstract class UIField<V> {
  String get fieldName;

  V? getFieldValue();

  void setFieldValue(V? value);
}

/// For a [UIComponent] that is a field with a Map value.
abstract class UIFieldMap<V> {
  Map<String, V> getFieldMap();
}

class TextProvider {
  Object? _object;

  String? _text;

  String Function()? _function;

  IntlKey? _intlKey;

  ElementProvider? _elementProvider;

  TextProvider.fromText(this._text);

  TextProvider.fromObject(this._object);

  TextProvider.fromFunction(this._function);

  TextProvider.fromElementProvider(this._elementProvider);

  TextProvider.fromIntlKey(this._intlKey);

  TextProvider.fromMessages(
    IntlMessages intlMessages,
    String key, {
    Map<String, dynamic>? variables,
    IntlVariablesProvider? variablesProvider,
  }) : this.fromIntlKey(
         IntlKey(
           intlMessages,
           key,
           variables: variables,
           variablesProvider: variablesProvider,
         ),
       );

  static TextProvider? from(Object? text) {
    if (text == null) return null;
    if (text is TextProvider) return text;

    if (text is String) return TextProvider.fromText(text);
    if (text is Function) {
      return TextProvider.fromFunction(text as String Function()?);
    }
    if (text is IntlKey) return TextProvider.fromIntlKey(text);

    if (text is ElementProvider) return TextProvider.fromElementProvider(text);

    if (ElementProvider.accepts(text)) {
      return TextProvider.fromElementProvider(ElementProvider.from(text));
    } else {
      return TextProvider.fromObject(text);
    }
  }

  static bool accepts(dynamic text) {
    if (text == null) return false;
    if (text is TextProvider) return true;

    if (text is String) return true;
    if (text is Function) return true;
    if (ElementProvider.accepts(text)) return true;

    return false;
  }

  bool singleCall = false;

  String get text {
    if (_text != null) {
      return _text!;
    }

    dynamic value;

    if (_object != null) {
      value = _object.toString();
    } else if (_function != null) {
      value = _function!();
    } else if (_elementProvider != null) {
      value = _elementProvider!.element!.text;
    } else if (_intlKey != null) {
      value = _intlKey!.message;
    } else {
      // Not `$this`: `toString` calls `text`, recursing until a stack overflow.
      throw StateError("Can't provide a text: no text source");
    }

    var text = value != null ? value.toString() : '';

    if (singleCall) {
      _text = text;
    }

    return text;
  }

  @override
  String toString() => text;
}

class ElementProvider {
  UIElement? _element;

  String? _html;

  UIComponent? _uiComponent;

  DOMNode? _domNode;

  ElementProvider.fromElement(this._element);

  ElementProvider.fromHTML(this._html);

  ElementProvider.fromUIComponent(this._uiComponent);

  ElementProvider.fromDOMNode(this._domNode);

  static ElementProvider? from(Object? element) {
    if (element == null) return null;

    if (element is ElementProvider) return element;
    if (element is String) return ElementProvider.fromHTML(element);

    if (element.isElement) {
      return ElementProvider.fromElement(element as UIElement);
    }

    if (element is UIComponent) return ElementProvider.fromUIComponent(element);
    if (element is DOMNode) return ElementProvider.fromDOMNode(element);

    return null;
  }

  static bool accepts(Object? element) {
    if (element == null) return false;
    if (element is ElementProvider) return true;
    if (element is String) return true;
    if (element.isElement) return true;
    if (element is UIComponent) return true;
    if (element is DOMNode) return true;
    return false;
  }

  String? get elementAsHTML {
    var elem = element;
    return elem?.outerHTML.dartify()?.toString();
  }

  UIElement? get element {
    if (_element != null) {
      return _element;
    }

    if (_html != null) {
      _element = createHTML(html: _html);
      return _element;
    }

    if (_uiComponent != null) {
      _uiComponent!.ensureRendered();
      _element = _uiComponent!.content;
      return _element;
    }

    if (_domNode != null) {
      var runtime = _domNode!.runtime;
      if (runtime.exists) {
        return runtime.node as UIElement?;
      } else {
        return _domNode!.buildDOM(
          generator: UIComponent.domGenerator,
          treeMap: UIComponent.domTreeMapDummy,
          setTreeMapRoot: false,
        ) as UIElement?;
      }
    }

    throw StateError("Can't provide an UIElement: $this");
  }

  @override
  String toString() {
    return 'ElementProvider{_element: $_element, _html: $_html, _uiComponent: $_uiComponent, _domNode: $_domNode}';
  }
}

class CSSProvider {
  Element? _element;

  String? _html;

  UIComponent? _uiComponent;

  DOMNode? _domNode;

  CSSProvider.fromElement(this._element);

  CSSProvider.fromHTML(this._html);

  CSSProvider.fromUIComponent(this._uiComponent);

  CSSProvider.fromDOMNode(this._domNode);

  static CSSProvider? from(Object? provider) {
    if (provider == null) return null;
    if (provider is CSSProvider) return provider;
    if (provider is String) return CSSProvider.fromHTML(provider);
    if (provider.isElement) return CSSProvider.fromElement(provider as Element);
    if (provider is UIComponent) return CSSProvider.fromUIComponent(provider);
    if (provider is DOMNode) return CSSProvider.fromDOMNode(provider);
    return null;
  }

  static bool accepts(Object? element) {
    if (element == null) return false;
    if (element is CSSProvider) return true;
    if (element is String) return true;
    if (element.isElement) return true;
    if (element is UIComponent) return true;
    if (element is DOMNode) return true;
    return false;
  }

  String get cssAsString => css.style;

  CSS get css {
    if (_element != null) {
      return cssFromElement(_element!);
    }

    if (_html != null) {
      _element = createHTML(html: _html);
      return cssFromElement(_element!);
    }

    if (_uiComponent != null) {
      _uiComponent!.ensureRendered();
      _element = _uiComponent!.content;
      return cssFromElement(_element!);
    }

    if (_domNode != null) {
      var runtime = _domNode!.runtime;
      if (runtime.exists) {
        return cssFromElement(runtime.node as UIElement);
      } else {
        var element = _domNode!.buildDOM(
          generator: UIComponent.domGenerator,
          treeMap: UIComponent.domTreeMapDummy,
          setTreeMapRoot: false,
        ) as UIElement;
        return cssFromElement(element);
      }
    }

    throw StateError("Can't provide CSS from: $this");
  }

  static CSS cssFromElement(UIElement element) {
    if (isNodeInDOM(element)) {
      // A computed style's `cssText` is empty in Chromium (and Firefox), so
      // copy property by property:
      var computed = element.getComputedStyle();
      var css = StringBuffer();
      for (var i = 0; i < computed.length; ++i) {
        var name = computed.item(i);
        css.write('$name: ${computed.getPropertyValue(name)}; ');
      }
      return CSS(css.toString());
    } else {
      return CSS(element.style?.cssText);
    }
  }

  @override
  String toString() {
    return 'CSSProvider{_element: $_element, _html: $_html, _uiComponent: $_uiComponent, _domNode: $_domNode}';
  }
}
