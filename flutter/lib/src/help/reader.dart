/// Reads a Flutter screen, and is the agent's hand on it.
///
/// Flutter itself knows what is on a screen: it tells screen readers (`Semantics`). So the app changes nothing: what
/// TalkBack and VoiceOver can use, the agent can use, and goes the way a user's touch does. What the system is not told,
/// and the agent needs to know, comes from the widgets: what a field is called, whether it is one for a card number, where
/// a list ends, what a `DropdownButton` offers.
///
/// Covered pages, closed tabs and what is under a dialog are not in there, for a screen reader must not read them either.
///
/// There are two sets of Flutter's Material and Cupertino widgets, in Flutter itself and in `material_ui` and
/// `cupertino_ui`. An app may have either, so nothing here is of them: they are known by what they have ([_Has]).
library;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'private_fields.dart';
import 'screen.dart';
import 'words.dart';

/// What [Mark] says of the part of the app in it.
sealed class Marked {
  const Marked();
}

/// The agent does not know that it is there.
class Kept extends Marked {
  const Kept();
}

/// Something of the app's own making to choose from.
class Choice extends Marked {
  final String label;
  final List<String> options;
  final String? value;
  final bool private;
  final void Function(String option)? onChoose;
  const Choice({required this.label, required this.options, required this.value, required this.onChoose, required this.private});
}

final _marks = Expando<Marked>();

/// Around a part of the app: a place of its own in what Flutter knows of the screen, and what the agent is to make of it.
class Mark extends SingleChildRenderObjectWidget {
  final Marked says;
  const Mark(this.says, {super.key, super.child});
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMark(says);
  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) => (renderObject as _RenderMark).says = says;
}

class _RenderMark extends RenderProxyBox {
  Marked _says;
  _RenderMark(this._says);
  set says(Marked says) {
    _says = says;
    markNeedsSemanticsUpdate();
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config.isSemanticBoundary = true;
  }

  @override
  void assembleSemanticsNode(SemanticsNode node, SemanticsConfiguration config, Iterable<SemanticsNode> children) {
    _marks[node] = _says;
    super.assembleSemanticsNode(node, config, children);
  }
}

/// The name of the screen in it. `AgentScreen` is one.
abstract interface class NamesScreen {
  String get name;
}

/// The app takes something over within this, or not at all.
const _takes = 600; // ms

class Reader {
  /// Around the app, under the `AgentHelp`.
  final BuildContext _app;

  /// The user wants less movement.
  final bool Function() _still;
  Reader(this._app, this._still);

  SemanticsOwner? get owner => _app.mounted ? _app.findRenderObject()?.owner?.semanticsOwner : null;

  Seen look() {
    final root = owner?.rootSemanticsNode;
    final widgets = _Widgets()..see(_app as Element);
    final parts = <Part>[];
    if (root != null) {
      // The root counts in the pixels of the phone, the app in Flutter's.
      final ratio = View.of(_app).devicePixelRatio;
      _see(root, Matrix4.diagonal3Values(1 / ratio, 1 / ratio, 1), const [], widgets, parts);
    }
    return Seen(widgets.here, parts);
  }

  void _see(SemanticsNode node, Matrix4 around, List<Area> areas, _Widgets widgets, List<Part> parts) {
    final mark = _marks[node];
    if (mark is Kept) return;
    final to = node.transform == null ? around : around.multiplied(node.transform!);
    final rect = MatrixUtils.transformRect(to, node.rect);
    final data = node.getSemanticsData();
    var within = areas;
    if (data.scrollPosition != null || _scrolls.any((one) => data.hasAction(one))) {
      final list = widgets.scrollableAt(rect);
      if (list != null) within = [...areas, _List(list, rect, _still())];
    }
    if (rect.width > 1 && rect.height > 1 && rect.isFinite) {
      final before = parts.length;
      parts.addAll(_partsOf(node, data, mark, rect, within, widgets));
      // Of a row that is one thing, as of a tick and its words, there is one part. A row that can be pressed may have a
      // button of its own.
      if (parts.length > before && (node.mergeAllDescendantsIntoThisNode || mark is Choice || parts.last.kind == Kind.field)) return;
    }
    node.visitChildren((child) {
      _see(child, to, within, widgets, parts);
      return true;
    });
  }

  Iterable<Part> _partsOf(SemanticsNode node, SemanticsData data, Marked? mark, Rect rect, List<Area> areas, _Widgets widgets) sync* {
    // Flutter's newer names for these are not in all versions this package is for.
    // ignore: deprecated_member_use
    bool isIt(SemanticsFlag flag) => data.hasFlag(flag);
    final box = Box(rect.left, rect.top, rect.width, rect.height);
    final taps = data.hasAction(SemanticsAction.tap);
    final disabled = isIt(SemanticsFlag.hasEnabledState) && !isIt(SemanticsFlag.isEnabled);
    void press() => owner?.performAction(node.id, SemanticsAction.tap);

    if (mark is Choice) {
      yield _choice(node, box, areas, mark.label, mark.options, () => _choiceNow(node)?.value, mark.onChoose, mark.private);
      return;
    }
    if (isIt(SemanticsFlag.isTextField)) {
      final field = widgets.fieldAt(rect);
      final own = field?.widget;
      final words = field == null ? null : _wordsOf(field.context);
      final hint = words?.hint ?? data.hint;
      final said = _labelOf(node).split('\n').where((line) => line != hint && line != words?.wrong && line != words?.helper).join(' ');
      final label = words?.label ?? (said.trim().isNotEmpty ? said : hint);
      final private = isPrivate(
        obscured: isIt(SemanticsFlag.isObscured) || own?.obscureText == true,
        hints: [...?own?.autofillHints, ...?words?.fills],
        names: [label, hint, data.identifier, ...?words?.keys],
      );
      final readOnly = isIt(SemanticsFlag.isReadOnly) || own?.readOnly == true;
      final keys = own?.keyboardType.index;
      yield Part(
        key: (node.id, plain(label)),
        kind: Kind.field,
        label: label,
        box: box,
        areas: areas,
        private: private,
        disabled: disabled,
        state: [
          if (!private) (own?.controller.text ?? data.value).isEmpty ? 'empty' : 'filled',
          if (keys == TextInputType.number.index) 'a number',
          if (readOnly) 'read only',
          if (words?.wrong != null) 'marked as wrong',
        ],
        // Flutter tells a field of a screen reader's press, but not the app: a field that opens a calendar would not.
        press: words?.tap ?? (taps ? press : null),
        fill: (text) async {
          if (readOnly || field == null) throw Refused('"${plain(label)}" cannot be written in. It may open something when it is pressed.');
          final before = field.widget.controller.text;
          // As from the keyboard: through the app's own `inputFormatters` and `onChanged`.
          field.userUpdateTextEditingValue(TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length)), SelectionChangedCause.keyboard);
          await _until(() => false, 100);
          return field.mounted ? taken(before, field.widget.controller.text, text) : text;
        },
      );
      if (words?.wrong case final wrong?) yield Part(key: (node.id, 'wrong'), kind: Kind.message, label: wrong, box: Box(box.left, box.bottom - 1, box.width, 1), areas: areas);
      return;
    }

    final label = _labelOf(node);
    if (isIt(SemanticsFlag.isSlider)) {
      yield Part(key: (node.id, plain(label)), kind: Kind.field, label: label, box: box, areas: areas, disabled: disabled, private: true);
      return;
    }
    if (isIt(SemanticsFlag.hasCheckedState) || isIt(SemanticsFlag.hasToggledState)) {
      bool isOn(SemanticsData data) {
        // ignore: deprecated_member_use
        return data.hasFlag(SemanticsFlag.isChecked) || data.hasFlag(SemanticsFlag.isToggled);
      }
      final on = isOn(data);
      // One of several: it is pressed, and never pressed away.
      if (isIt(SemanticsFlag.isInMutuallyExclusiveGroup)) {
        yield Part(key: (node.id, plain(label)), kind: Kind.button, label: label, box: box, areas: areas, disabled: disabled, state: [if (on) 'chosen'], press: press);
        return;
      }
      yield Part(
        key: (node.id, plain(label)),
        kind: Kind.box,
        label: label,
        box: box,
        areas: areas,
        disabled: disabled,
        state: [on ? 'ticked' : 'not ticked'],
        fill: (wanted) async {
          if (isOn(node.getSemanticsData()) != (wanted == 'on')) press();
          await _until(() => node.attached && isOn(node.getSemanticsData()) == (wanted == 'on'), _takes);
          return isOn(node.getSemanticsData()) ? 'on' : 'off';
        },
      );
      return;
    }
    if (taps || isIt(SemanticsFlag.isButton) || isIt(SemanticsFlag.isLink)) {
      if (widgets.menuAt(rect) case final menu?) {
        yield _choice(node, box, areas, menu.label ?? '', menu.options, () => menu.chosen, menu.choose, false);
        return;
      }
      // A button without a word is nothing the agent could speak of.
      if (label.trim().isEmpty) return;
      yield Part(
        key: (node.id, plain(label)),
        kind: Kind.button,
        label: label,
        box: box,
        areas: areas,
        disabled: disabled || !taps,
        state: [if (isIt(SemanticsFlag.isExpanded)) 'open', if (isIt(SemanticsFlag.isSelected)) 'chosen'],
        press: press,
      );
    } else if (label.trim().isNotEmpty && (isIt(SemanticsFlag.isHeader) || isIt(SemanticsFlag.isLiveRegion))) {
      yield Part(key: (node.id, plain(label)), kind: isIt(SemanticsFlag.isHeader) ? Kind.heading : Kind.message, label: label, box: box, areas: areas);
    }
  }

  Choice? _choiceNow(SemanticsNode node) => _marks[node] as Choice?;

  Part _choice(SemanticsNode node, Box box, List<Area> areas, String label, List<String> options, String? Function() chosen, void Function(String)? choose, bool private) => Part(
        key: (node.id, plain(label)),
        kind: Kind.choice,
        label: label,
        box: box,
        areas: areas,
        options: options,
        private: private || isPrivate(names: [label]),
        disabled: choose == null,
        state: [if (!private) (chosen() ?? '').isEmpty ? 'empty' : 'filled'],
        fill: (option) async {
          choose!(option);
          // What the app says after it has drawn itself anew.
          String? now() => _marks[node] is Choice ? _choiceNow(node)?.value : _Widgets.at(_app as Element, node.id, look)?.chosen ?? chosen();
          await _until(() => now() == option, _takes);
          return now() ?? '';
        },
      );

  /// What a screen reader says of it, without what is kept from the agent.
  String _labelOf(SemanticsNode node) {
    final says = <String>[];
    void hear(SemanticsNode one, bool all) {
      if (_marks[one] is Kept) return;
      final own = [one.label, if (one.label.isEmpty) one.tooltip].where((words) => words.trim().isNotEmpty);
      says.addAll(own);
      if (all) {
        one.visitChildren((child) {
          hear(child, true);
          return true;
        });
      }
    }

    hear(node, node.mergeAllDescendantsIntoThisNode);
    // A button whose words are parts of their own.
    if (says.isEmpty) hear(node, true);
    return says.join('\n');
  }
}

const _scrolls = [SemanticsAction.scrollUp, SemanticsAction.scrollDown, SemanticsAction.scrollLeft, SemanticsAction.scrollRight];

Future<void> _until(bool Function() done, int longest) async {
  for (var gone = 0; gone < longest && !done(); gone += 20) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

class _List implements Area {
  final ScrollableState _list;
  final bool _still;
  @override
  final Box box;
  _List(this._list, Rect rect, this._still) : box = Box(rect.left, rect.top, rect.width, rect.height);

  @override
  Object get key => _list;
  @override
  bool get sideways => axisDirectionToAxis(_list.axisDirection) == Axis.horizontal;

  /// A chat counts from below.
  bool get _backwards => axisDirectionIsReversed(_list.axisDirection);

  @override
  bool more({required bool ahead}) {
    final at = _list.position;
    if (!at.hasPixels || !at.hasContentDimensions) return false;
    return ahead != _backwards ? at.pixels < at.maxScrollExtent - 1 : at.pixels > at.minScrollExtent + 1;
  }

  @override
  bool get lazy {
    var lazy = false;
    void see(RenderObject one) {
      if (one is RenderViewportBase) {
        lazy = _list.position.extentAfter > RenderAbstractViewport.defaultCacheExtent;
      } else if (one is! RenderAbstractViewport) {
        one.visitChildren(see);
      }
    }

    _list.context.findRenderObject()?.visitChildren(see);
    return lazy;
  }

  @override
  void scrollBy(double by) => _to(_list.position.pixels + (_backwards ? -by : by));
  @override
  void scrollToEnd({required bool ahead}) => _to(ahead != _backwards ? _list.position.maxScrollExtent : _list.position.minScrollExtent);

  void _to(double offset) {
    final at = _list.position;
    final goal = offset.clamp(at.minScrollExtent, at.maxScrollExtent);
    _still ? at.jumpTo(goal) : at.animateTo(goal, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }
}

/// A `DropdownButton`, for whatever kind of values.
class _Menu {
  final Rect rect;
  // ignore: avoid_annotating_with_dynamic
  final dynamic _button;
  final String? label;
  _Menu(this.rect, this._button, this.label);

  Iterable<(String, dynamic)> get _items sync* {
    for (final dynamic item in (_button.items as List?) ?? const []) {
      if (item.enabled == true) yield (_textIn(item.child as Widget) ?? '${item.value}', item.value);
    }
  }

  List<String> get options => [for (final (words, _) in _items) words];
  String? get chosen => _button.value == null ? null : _items.where((one) => one.$2 == _button.value).map((one) => one.$1).firstOrNull;
  void Function(String)? get choose {
    if (_button.onChanged == null) return null;
    return (option) => _button.onChanged(_items.firstWhere((one) => one.$1 == option).$2);
  }
}

/// What only the widgets know, of those that are to be seen.
class _Widgets {
  String? here;
  final _fields = <(Rect, EditableTextState)>[];
  final _lists = <(Rect, ScrollableState)>[];
  final _menus = <_Menu>[];

  void see(Element element) => _see(element, false);

  /// [named]: the app itself gives this screen its name. Of two pages the one in front comes last.
  void _see(Element element, bool named) {
    final widget = element.widget;
    if (widget is NamesScreen) {
      here = (widget as NamesScreen).name;
      named = true;
    } else if (!named) {
      // An `AppBar`, a `CupertinoNavigationBar`.
      final title = widget is! PreferredSizeWidget ? null : _title.of(widget) ?? _middle.of(widget);
      if (title is Widget) here = _textIn(title) ?? here;
    }
    if (element is StatefulElement) {
      final state = element.state;
      final isMenu = state is! EditableTextState && state is! ScrollableState && _menu.of(widget) == true;
      final rect = isMenu || state is EditableTextState || state is ScrollableState ? _rectOf(element) : null;
      if (rect != null) {
        if (state is EditableTextState) {
          _fields.add((rect, state));
        } else if (state is ScrollableState) {
          _lists.add((rect, state));
        } else {
          final around = _wordsOf(element, isField: false);
          final hint = (widget as dynamic).hint;
          _menus.add(_Menu(rect, widget, around.label ?? around.hint ?? (hint is Widget ? _textIn(hint) : null)));
        }
      }
    }
    // Not those of a page that is covered or a tab that is closed.
    element.debugVisitOnstageChildren((child) => _see(child, named));
  }

  /// The one in front is the last.
  ScrollableState? scrollableAt(Rect rect) => _lists.where((one) => _alike(one.$1, rect)).lastOrNull?.$2;
  EditableTextState? fieldAt(Rect rect) => _fields.where((one) => rect.inflate(1).contains(one.$1.center)).lastOrNull?.$2;
  _Menu? menuAt(Rect rect) => _menus.where((one) => rect.inflate(1).contains(one.rect.center) && rect.height < one.rect.height * 2 + 40).lastOrNull;

  /// The menu of this part, as it is now.
  static _Menu? at(Element app, int id, Seen Function() look) {
    final part = look().parts.where((one) => one.key is (int, String) && (one.key as (int, String)).$1 == id).firstOrNull;
    if (part == null) return null;
    final Box(:left, :top, :width, :height) = part.box;
    return (_Widgets()..see(app)).menuAt(Rect.fromLTWH(left, top, width, height));
  }
}

bool _alike(Rect a, Rect b) => (a.left - b.left).abs() < 2 && (a.top - b.top).abs() < 2 && (a.right - b.right).abs() < 2 && (a.bottom - b.bottom).abs() < 2;

Rect? _rectOf(Element element) {
  final render = element.findRenderObject();
  if (render is! RenderBox || !render.attached || !render.hasSize) return null;
  return MatrixUtils.transformRect(render.getTransformTo(null), Offset.zero & render.size);
}

/// Something that widgets of some class have. Which ones is asked once for each class.
class _Has {
  final Object? Function(dynamic widget) _ask;
  final _not = <Type>{};
  _Has(this._ask);

  /// `null` when it has none.
  Object? of(Widget widget) {
    if (_not.contains(widget.runtimeType)) return null;
    try {
      return _ask(widget);
      // ignore: avoid_catching_errors
    } on NoSuchMethodError {
      _not.add(widget.runtimeType);
    } on TypeError {
      _not.add(widget.runtimeType);
    }
    return null;
  }
}

/// Not in place: Dart would take the thing for no more than that from then on.
Widget _plain(Object? widget) => widget as Widget;

final _title = _Has((bar) => bar.title);
final _middle = _Has((bar) => bar.middle);
final _placeholder = _Has((field) => field.placeholder);

/// `TextField`, `CupertinoTextField`.
final _field = _Has((field) => field is EditableText
    ? null
    : (
        label: null,
        hint: _placeholder.of(_plain(field)) as String?,
        helper: null,
        wrong: null,
        keys: const <String>[],
        fills: [...?field.autofillHints as Iterable<String>?],
        tap: field.readOnly == true ? field.onTap as VoidCallback? : null,
      ));

/// `InputDecorator`. A field without one has no decoration, and says nothing.
final _decoration = _Has((field) {
  final own = field.decoration;
  final words = own.label as Widget?;
  return (
    label: own.labelText as String? ?? (words == null ? null : _textIn(words)),
    hint: own.hintText as String?,
    helper: own.helperText as String?,
    wrong: own.errorText as String?,
    keys: const <String>[],
    fills: const <String>[],
    tap: null,
  );
});

/// `DropdownButton`.
final _menu = _Has((menu) {
  menu.value;
  menu.onChanged;
  return menu.hint is Widget? && menu.items is List? && (menu.items as List? ?? const []).every((dynamic item) => item.value == null || item.child is Widget);
});

typedef _Words = ({String? label, String? hint, String? helper, String? wrong, List<String> keys, List<String> fills, VoidCallback? tap});

/// What the app calls a field: in the decoration around it.
_Words _wordsOf(BuildContext field, {bool isField = true}) {
  String? label, hint, helper, wrong;
  VoidCallback? tap;
  final keys = <String>[], fills = <String>[];
  // A field has a row of its own in it, for icons. What is around the field is not of it.
  var inside = isField;
  field.visitAncestorElements((element) {
    final widget = element.widget;
    if (widget.key case ValueKey<String>(:final value)) keys.add(value);
    final own = widget is StatefulWidget ? _decoration.of(widget) : null;
    if (own is _Words) {
      label ??= own.label;
      hint ??= own.hint;
      helper ??= own.helper;
      wrong ??= own.wrong;
    }
    final whole = inside && widget is StatefulWidget ? _field.of(widget) : null;
    if (whole is _Words) {
      inside = false;
      hint ??= whole.hint;
      tap = whole.tap;
      fills.addAll(whole.fills);
    }
    // The next one out is the list or the page, whose key says nothing of the field.
    return inside || (widget is! Scrollable && widget is! FormField && widget is! Flex);
  });
  return (label: label, hint: hint, helper: helper, wrong: wrong, keys: keys, fills: fills, tap: tap);
}

/// The words of a widget that is not drawn, or not yet.
String? _textIn(Widget widget) => switch (widget) {
      Text(:final data, :final textSpan) => data ?? textSpan?.toPlainText(),
      RichText(:final text) => text.toPlainText(),
      SingleChildRenderObjectWidget(:final child?) => _textIn(child),
      Flex(:final children) => _joined(children),
      _ => null,
    };
String? _joined(List<Widget> widgets) {
  final words = widgets.map(_textIn).nonNulls.join(' ');
  return words.isEmpty ? null : words;
}
