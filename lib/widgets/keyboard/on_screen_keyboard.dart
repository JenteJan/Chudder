import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/keyboard/alpha_numeric_keyboard.dart';
import 'package:chudder/widgets/shared/look_button.dart';

/// Whether the app's keyboard is up.
final ValueNotifier<bool> isKeyboardOpen = ValueNotifier<bool>(false);

/// One pill over the keys while something is typed.
class KeyboardSuggestion {
  const KeyboardSuggestion(this.text, {this.subtitle, this.leading, this.value});

  final String text;
  final String? subtitle;

  /// A picture for it, where the suggestion is shown with one.
  final Widget? leading;

  /// What the pill stands for. Without one, picking the pill types its text
  /// into the field; with one, the keyboard closes handing it back as a
  /// [KeyboardPicked], for the field to open whatever it is.
  final Object? value;
}

/// How the keyboard was closed.
sealed class KeyboardOutcome {
  const KeyboardOutcome();
}

/// The main action (Search, Done, Next) was pressed.
final class KeyboardDone extends KeyboardOutcome {
  const KeyboardDone();
}

/// Back closed it while the selection was on the keys.
final class KeyboardDismissed extends KeyboardOutcome {
  const KeyboardDismissed();
}

/// A suggestion with a [KeyboardSuggestion.value] was picked.
final class KeyboardPicked extends KeyboardOutcome {
  const KeyboardPicked(this.suggestion);
  final KeyboardSuggestion suggestion;
}

/// The selection had gone on to the page - the results above the keys, or
/// somewhere else altogether - and stays where it is.
final class KeyboardLeftToPage extends KeyboardOutcome {
  const KeyboardLeftToPage();
}

/// The device's own keyboard was asked for, to type into the field itself.
final class KeyboardUseDevice extends KeyboardOutcome {
  const KeyboardUseDevice();
}

/// Holds the app's keyboard over everything under it, and lifts what is
/// under it when the field being typed into would be covered - as a phone
/// pans a page up over its keyboard.
///
/// Above the navigator, so the keyboard floats over every page, sheet and
/// dialog without being part of any, and the page under it can still be
/// moved through: up from the suggestions the results take the selection,
/// and down off the bottom of the page the keys come back.
class KeyboardHost extends StatefulWidget {
  const KeyboardHost({required this.child, super.key});

  final Widget child;

  @override
  State<KeyboardHost> createState() => _KeyboardHostState();
}

class _KeyboardHostState extends State<KeyboardHost> {
  static const Duration _liftDuration = Duration(milliseconds: 220);

  final GlobalKey<OverlayState> _overlay = GlobalKey();
  final GlobalKey _content = GlobalKey();
  final ValueNotifier<double> _lift = ValueNotifier(0);

  @override
  void dispose() {
    _lift.dispose();
    super.dispose();
  }

  /// Down from the page while the keys are stepped aside: when the page has
  /// nowhere further down to go - its bottom row - the keys come back.
  KeyEventResult _onPageKey(FocusNode node, KeyEvent event) {
    final session = _KeyboardSession.active;
    if (session == null || !session.collapsed.value || session.host != this) return KeyEventResult.ignored;
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.arrowDown) return KeyEventResult.ignored;
    final before = FocusManager.instance.primaryFocus;
    if (before == null || session.ownsFocus(before)) return KeyEventResult.ignored;
    // The page moves first, the way it always does; only if that left the
    // selection where it was is this the bottom.
    Timer(Duration.zero, () {
      if (identical(_KeyboardSession.active, session) && FocusManager.instance.primaryFocus == before) {
        session.expand(toSuggestions: true);
      }
    });
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: _onPageKey,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // What the lifted page leaves bare at the bottom: the page's own
          // ground, not the window's. Only while lifted, as a sibling, so the
          // page itself is never moved to another parent.
          Positioned.fill(
            child: ValueListenableBuilder<double>(
              valueListenable: _lift,
              builder: (context, lift, _) => TweenAnimationBuilder<double>(
                tween: Tween(end: lift),
                duration: _liftDuration,
                builder: (context, value, _) => value > 0.5
                    ? ColoredBox(color: Theme.of(context).scaffoldBackgroundColor)
                    : const SizedBox.shrink(),
              ),
            ),
          ),
          ValueListenableBuilder<double>(
            valueListenable: _lift,
            builder: (context, lift, child) => TweenAnimationBuilder<double>(
              tween: Tween(end: lift),
              duration: _liftDuration,
              curve: Curves.easeOutCubic,
              builder: (context, value, child) => Transform.translate(offset: Offset(0, -value), child: child),
              child: child,
            ),
            child: KeyedSubtree(key: _content, child: widget.child),
          ),
          Positioned.fill(child: Overlay(key: _overlay)),
        ],
      ),
    );
  }
}

/// The keyboard open now: one at a time, for one field.
class _KeyboardSession {
  _KeyboardSession({required this.controller, required this.fieldContext, required this.host, required this.options});

  static _KeyboardSession? active;

  final TextEditingController controller;
  final BuildContext fieldContext;
  final _KeyboardHostState? host;
  final _KeyboardOptions options;
  final Completer<KeyboardOutcome?> _done = Completer();
  final ValueNotifier<bool> collapsed = ValueNotifier(false);
  final FocusScopeNode scope = FocusScopeNode(debugLabel: 'On-screen keyboard');
  late final ModalRoute<Object?>? route = ModalRoute.of(fieldContext);
  late final _BackClosesKeyboard _back = _BackClosesKeyboard(this);
  OverlayEntry? _entry;
  _FloatingKeyboardState? view;

  Future<KeyboardOutcome?> get future => _done.future;
  bool get isOpen => !_done.isCompleted;

  bool ownsFocus(FocusNode node) => node == scope || node.ancestors.contains(scope);

  /// Whether [node] is on the field's own page: the results the keys step
  /// aside for, or the field.
  bool onFieldPage(FocusNode node) {
    final page = route?.subtreeContext;
    if (page == null || !page.mounted) return false;
    final scope = FocusScope.of(page);
    return node == scope || node.ancestors.contains(scope);
  }

  void open(OverlayState overlay) {
    active = this;
    isKeyboardOpen.value = true;
    _entry = OverlayEntry(builder: (context) => _FloatingKeyboard(session: this));
    overlay.insert(_entry!);
    route?.registerPopEntry(_back);
  }

  void collapse() {
    if (!collapsed.value) collapsed.value = true;
  }

  void expand({bool toSuggestions = false}) {
    collapsed.value = false;
    WidgetsBinding.instance.addPostFrameCallback((_) => view?.focusBack(toSuggestions: toSuggestions));
  }

  void close([KeyboardOutcome? outcome]) {
    if (_done.isCompleted) return;
    if (identical(active, this)) active = null;
    isKeyboardOpen.value = false;
    route?.unregisterPopEntry(_back);
    final host = this.host;
    if (host != null) {
      // Not while the tree is being built or torn down - a field closing its
      // keyboard as its page goes - but straight after.
      if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (host.mounted && _KeyboardSession.active == null) host._lift.value = 0;
        });
      } else {
        host._lift.value = 0;
      }
    }
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
    _done.complete(outcome);
    // After the frame that takes the keys down: their nodes are still in it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      collapsed.dispose();
      scope.dispose();
      _back.canPopNotifier.dispose();
    });
  }
}

/// Back while the keyboard is up closes it, the page staying where it is.
/// Back again does what back does there.
class _BackClosesKeyboard extends PopEntry<Object?> {
  _BackClosesKeyboard(this.session);

  final _KeyboardSession session;

  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier(false);

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (didPop) return;
    // After the other pop scopes on the page have heard this back: a search
    // field's (BackClearsSearch) sees the keyboard still up and leaves the
    // text alone - back is the keyboard's this time.
    scheduleMicrotask(
      () => session.close(session.collapsed.value ? const KeyboardLeftToPage() : const KeyboardDismissed()),
    );
  }
}

class _KeyboardOptions {
  const _KeyboardOptions({
    this.inputType,
    this.inputAction,
    this.suggestions,
    this.onUpToPage,
    this.onChanged,
    this.obscured,
  });

  final TextInputType? inputType;
  final TextInputAction? inputAction;
  final FutureOr<List<KeyboardSuggestion>> Function(String query)? suggestions;
  final bool Function()? onUpToPage;
  final VoidCallback? onChanged;
  final ValueNotifier<bool>? obscured;
}

/// Whether the app's keyboard is up for [controller].
bool keyboardOpenFor(TextEditingController controller) => _KeyboardSession.active?.controller == controller;

/// Brings the keys back for [controller] when the keyboard is up for it with
/// its keys stepped aside, and says whether it was up.
bool showKeyboardAgainFor(TextEditingController controller) {
  final session = _KeyboardSession.active;
  if (session == null || session.controller != controller) return false;
  session.expand();
  return true;
}

/// Takes the keyboard down if it is up for [controller] (a field going away).
void closeKeyboardFor(TextEditingController controller) {
  final session = _KeyboardSession.active;
  if (session != null && session.controller == controller) session.close();
}

/// Opens the app's keyboard for the field at [context], typing into
/// [controller], and completes once it is closed, saying how.
///
/// It floats at the bottom of the screen over the page, which is lifted if
/// the field would be under it. Pills float over the keys: [suggestions]
/// (asked again as the text changes, from the empty text on), [searchQuery]'s
/// plain lines, the helpers for an address, and for a password the key that
/// shows it ([obscured]).
///
/// Up from the top of the keys and the pills is [onUpToPage]'s: it moves the
/// selection on to the page and says whether it did, and the keys step aside
/// while the pills stay. Down off the bottom of the page brings them back.
Future<KeyboardOutcome?> openKeyboard(
  BuildContext context,
  TextEditingController controller, {
  TextInputType? inputType,
  TextInputAction? inputAction,
  FutureOr<List<String>> Function(String query)? searchQuery,
  FutureOr<List<KeyboardSuggestion>> Function(String query)? suggestions,
  bool Function()? onUpToPage,
  VoidCallback? onChanged,
  ValueNotifier<bool>? obscured,
}) {
  _KeyboardSession.active?.close(const KeyboardLeftToPage());
  final host = context.findAncestorStateOfType<_KeyboardHostState>();
  final overlay = host?._overlay.currentState ?? Overlay.of(context, rootOverlay: true);
  final lines =
      suggestions ??
      (searchQuery == null
          ? null
          : (String query) async => (await searchQuery(query)).map(KeyboardSuggestion.new).toList());
  final session = _KeyboardSession(
    controller: controller,
    fieldContext: context,
    host: host,
    options: _KeyboardOptions(
      inputType: inputType,
      inputAction: inputAction,
      suggestions: lines,
      onUpToPage: onUpToPage,
      onChanged: onChanged,
      obscured: obscured,
    ),
  )..open(overlay);
  return session.future;
}

/// A pill over the keys: a suggestion, a helper, or a switch.
class _Pill {
  const _Pill(this.label, this.onTap, {this.icon, this.semantics});

  final String label;
  final IconData? icon;
  final String? semantics;
  final VoidCallback onTap;
}

class _FloatingKeyboard extends StatefulWidget {
  const _FloatingKeyboard({required this.session});

  final _KeyboardSession session;

  @override
  State<_FloatingKeyboard> createState() => _FloatingKeyboardState();
}

class _FloatingKeyboardState extends State<_FloatingKeyboard> {
  _KeyboardSession get session => widget.session;
  TextEditingController get controller => session.controller;
  _KeyboardOptions get options => session.options;

  final GlobalKey<AlphaNumericKeyboardState> _keys = GlobalKey();
  final GlobalKey _floating = GlobalKey();
  final Map<int, FocusNode> _pillNodes = {};
  List<KeyboardSuggestion> _suggestions = const [];

  /// Set once the selection has been on the keyboard: until then a focus
  /// change is the keyboard's own opening.
  bool _armed = false;

  /// The field's page, left and right, on the screen: the keyboard is
  /// centred under the page, not the window - beside a side bar the page
  /// starts after it.
  ({double left, double right}) _page = (left: 0, right: 0);

  FocusNode _pillNode(int index) => _pillNodes.putIfAbsent(index, () => FocusNode(debugLabel: 'Keyboard pill $index'));

  @override
  void initState() {
    super.initState();
    session.view = this;
    session.collapsed.addListener(_collapsedChanged);
    FocusManager.instance.addListener(_focusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _keys.currentState?.focusKeys();
      _updateSuggestions();
      _measure();
    });
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusChanged);
    if (session.view == this) session.view = null;
    for (final node in _pillNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _collapsedChanged() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  /// The selection went somewhere. On the field's page the keys step aside,
  /// anywhere else - another page, the side bar - the keyboard goes.
  void _focusChanged() {
    if (!session.isOpen) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return;
    if (session.ownsFocus(primary)) {
      _armed = true;
      return;
    }
    if (!_armed) return;
    if (session.onFieldPage(primary)) {
      session.collapse();
    } else {
      session.close(const KeyboardLeftToPage());
    }
  }

  void focusBack({bool toSuggestions = false}) {
    if (!mounted) return;
    if (toSuggestions && _pills.isNotEmpty) {
      _pillNode(0).requestFocus();
    } else {
      _keys.currentState?.focusKeys();
    }
  }

  /// Where the keys type: the controller's caret, or the end of the text
  /// when it has none.
  int get cursor {
    final offset = controller.selection.baseOffset;
    return offset < 0 || offset > controller.text.length ? controller.text.length : offset;
  }

  void _edit(String text, int newCursor) {
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: newCursor.clamp(0, text.length)),
    );
    // Every key tells the field, as typing on a real keyboard does: a page
    // that filters as it is typed into shows it as it goes.
    options.onChanged?.call();
    _updateSuggestions();
  }

  void insert(String value) {
    final text = controller.text;
    final at = cursor;
    _edit(text.substring(0, at) + value + text.substring(at), at + value.length);
  }

  void backspace() {
    final text = controller.text;
    final at = cursor;
    if (at == 0) return;
    _edit(text.substring(0, at - 1) + text.substring(at), at - 1);
  }

  void moveCursor(int by) {
    controller.selection = TextSelection.collapsed(offset: (cursor + by).clamp(0, controller.text.length));
  }

  Future<void> _updateSuggestions() async {
    final source = options.suggestions;
    if (source == null) return;
    final query = controller.text;
    final found = await source(query);
    // Answers can come back in any order. One for text that has changed since
    // is for a search nobody is looking at any more.
    if (!mounted || !session.isOpen || controller.text != query) return;
    setState(() => _suggestions = found);
  }

  void _pick(KeyboardSuggestion suggestion) {
    if (suggestion.value != null) return session.close(KeyboardPicked(suggestion));
    _edit(suggestion.text, suggestion.text.length);
  }

  /// The helpers an address or an e-mail is typed with.
  List<String> get _helpers => switch (options.inputType) {
    TextInputType.url => const ['https://', 'http://', ':8096', '.local'],
    TextInputType.emailAddress => const ['@gmail.com', '@outlook.com'],
    _ => const [],
  };

  List<_Pill> get _pills {
    final obscured = options.obscured;
    return [
      for (final helper in _helpers) _Pill(helper, () => insert(helper)),
      // A password gets no suggestions: only the key that shows it.
      if (obscured == null)
        for (final suggestion in _suggestions.take(6)) _Pill(suggestion.text, () => _pick(suggestion)),
      if (obscured != null)
        _Pill(
          obscured.value ? context.localized.keyboardShowPassword : context.localized.keyboardHidePassword,
          () => setState(() => obscured.value = !obscured.value),
          icon: obscured.value ? IconsaxPlusLinear.eye : IconsaxPlusLinear.eye_slash,
        ),
      _Pill(
        '',
        () => session.close(const KeyboardUseDevice()),
        icon: IconsaxPlusLinear.keyboard,
        semantics: context.localized.openImeKeyboard,
      ),
    ];
  }

  /// Up from the top of the keyboard: on to the page, if it takes it.
  void _upToPage() {
    if (options.onUpToPage?.call() ?? false) session.collapse();
  }

  void _upFromKeys() {
    if (_pills.isNotEmpty) {
      _pillNode(0).requestFocus();
    } else {
      _upToPage();
    }
  }

  KeyEventResult _onPillKey(FocusNode node, KeyEvent event, int count) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final index = [for (var i = 0; i < count; i++) i].firstWhere((i) => _pillNode(i).hasPrimaryFocus, orElse: () => -1);
    if (index < 0) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        if (index > 0) _pillNode(index - 1).requestFocus();
      case LogicalKeyboardKey.arrowRight:
        if (index < count - 1) _pillNode(index + 1).requestFocus();
      case LogicalKeyboardKey.arrowUp:
        _upToPage();
      case LogicalKeyboardKey.arrowDown:
        if (session.collapsed.value) {
          session.expand();
        } else {
          _keys.currentState?.focusKeys();
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// A keyboard plugged in types too: a desk steered with the arrow keys, a
  /// television with one attached. Space and Enter press the key the
  /// selection is on, as they do any button.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      backspace();
      return KeyEventResult.handled;
    }
    final character = event.character;
    if (character != null &&
        character.isNotEmpty &&
        character != ' ' &&
        character.runes.every((rune) => rune >= 0x20 && rune != 0x7f)) {
      insert(character);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Lifts the page just enough for the field to sit above the keyboard.
  void _measure() {
    final host = session.host;
    if (!mounted || host == null || !session.isOpen) return;
    final content = host._content.currentContext?.findRenderObject() as RenderBox?;
    final hostBox = host.context.findRenderObject() as RenderBox?;
    final field = session.fieldContext.mounted ? session.fieldContext.findRenderObject() as RenderBox? : null;
    final floating = _floating.currentContext?.findRenderObject() as RenderBox?;
    if (content == null || hostBox == null || field == null || floating == null) return;
    if (!field.attached || !field.hasSize || !floating.hasSize) return;
    final page = session.route?.subtreeContext?.findRenderObject() as RenderBox?;
    if (page != null && page.attached && page.hasSize) {
      final rect = MatrixUtils.transformRect(page.getTransformTo(content), Offset.zero & page.size);
      // The side bar floats over the page's start, which keeps its width
      // clear (AdaptiveLayoutModel.sideBarWidth).
      final sideBar = AdaptiveLayout.of(session.fieldContext).sideBarWidth;
      final edges = (
        left: (rect.left + sideBar).clamp(0.0, hostBox.size.width),
        right: (hostBox.size.width - rect.right).clamp(0.0, hostBox.size.width),
      );
      if ((edges.left - _page.left).abs() > 0.5 || (edges.right - _page.right).abs() > 0.5) {
        setState(() => _page = edges);
      }
    }
    // The field where it is in the page before any lift, and the keyboard's
    // top on the screen.
    final fieldBottom = MatrixUtils.transformPoint(
      field.getTransformTo(content),
      field.size.bottomLeft(Offset.zero),
    ).dy;
    final top = MatrixUtils.transformPoint(floating.getTransformTo(hostBox), Offset.zero).dy;
    const clearance = 16.0;
    final lift = (fieldBottom + clearance - top).clamp(0.0, double.infinity);
    if ((host._lift.value - lift).abs() > 0.5) host._lift.value = lift;
  }

  Widget _pillRow(BuildContext context, KeyboardMetrics metrics, List<_Pill> pills) {
    final look = ButtonLookData.of(context);
    final colors = KeyboardColors.of(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) => _onPillKey(node, event, pills.length),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          for (var i = 0; i < pills.length; i++)
            Flexible(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: look.radiusFor(LookRole.chip),
                  boxShadow: const [BoxShadow(color: Color(0x59000000), blurRadius: 18, offset: Offset(0, 6))],
                ),
                child: Semantics(
                  label: pills[i].semantics,
                  child: LookButton(
                    role: LookRole.chip,
                    focusNode: _pillNode(i),
                    fill: colors.pillFill,
                    height: metrics.pillHeight,
                    padding: EdgeInsets.symmetric(horizontal: pills[i].label.isEmpty ? 12 : 16),
                    icon: pills[i].icon == null || pills[i].label.isEmpty ? null : Icon(pills[i].icon),
                    onTap: pills[i].onTap,
                    child: pills[i].label.isEmpty
                        ? Icon(pills[i].icon, size: LookButton.iconSize + 2)
                        : ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 260),
                            child: Text(pills[i].label, maxLines: 1, overflow: TextOverflow.ellipsis),
                          ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final metrics = KeyboardMetrics.of(context);
    final pills = _pills;
    final collapsed = session.collapsed.value;
    final bottom = (MediaQuery.paddingOf(context).bottom).clamp(12.0, 24.0);
    final keys = AlphaNumericKeyboard(
      key: _keys,
      autofocus: false,
      keyboardType: options.inputType ?? TextInputType.name,
      keyboardActionType: options.inputAction ?? TextInputAction.done,
      onCharacter: insert,
      onBackspace: backspace,
      onCursor: moveCursor,
      onDone: () => session.close(const KeyboardDone()),
      onUpFromTop: _upFromKeys,
    );
    return Positioned(
      left: _page.left,
      right: _page.right,
      bottom: bottom,
      child: FocusScope(
        node: session.scope,
        onKeyEvent: _onKey,
        child: NotificationListener<SizeChangedLayoutNotification>(
          onNotification: (_) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
            return true;
          },
          child: SizeChangedLayoutNotifier(
            child: Center(
              child: Column(
                key: _floating,
                mainAxisSize: MainAxisSize.min,
                spacing: 10,
                children: [
                  if (pills.isNotEmpty) _pillRow(context, metrics, pills),
                  // Stepped aside while the selection is on the page, still
                  // built: the layer and shift it had come back with it.
                  Visibility(visible: !collapsed, maintainState: true, child: keys),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Draws the caret where the app's keyboard types in [child]'s text, while
/// [visible]: the field is not focused while the keys are (only one thing
/// can be), so it shows no caret of its own, and the keyboard's arrows would
/// move one nobody can see.
class KeyboardCaret extends SingleChildRenderObjectWidget {
  const KeyboardCaret({required this.controller, required this.visible, required this.color, super.child, super.key});

  final TextEditingController controller;
  final bool visible;
  final Color color;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderKeyboardCaret(controller, visible, color);

  @override
  void updateRenderObject(BuildContext context, RenderKeyboardCaret renderObject) => renderObject
    ..controller = controller
    ..visible = visible
    ..color = color;
}

/// The render object of [KeyboardCaret].
class RenderKeyboardCaret extends RenderProxyBox {
  RenderKeyboardCaret(this._controller, this._visible, this._color);

  TextEditingController _controller;
  set controller(TextEditingController value) {
    if (value == _controller) return;
    if (attached) _controller.removeListener(markNeedsPaint);
    _controller = value;
    if (attached) _controller.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  bool _visible;
  set visible(bool value) {
    if (value == _visible) return;
    _visible = value;
    markNeedsPaint();
  }

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _controller.removeListener(markNeedsPaint);
    super.detach();
  }

  RenderEditable? _editable(RenderObject from) {
    RenderEditable? found;
    void visit(RenderObject child) {
      if (found != null) return;
      if (child is RenderEditable) {
        found = child;
        return;
      }
      child.visitChildren(visit);
    }

    from.visitChildren(visit);
    return found;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (!_visible || child == null) return;
    final editable = _editable(this);
    if (editable == null || !editable.hasSize) return;
    final text = _controller.text;
    final at = _controller.selection.baseOffset < 0 || _controller.selection.baseOffset > text.length
        ? text.length
        : _controller.selection.baseOffset;
    final caret = editable.getLocalRectForCaret(TextPosition(offset: at));
    final rect = MatrixUtils.transformRect(editable.getTransformTo(this), caret);
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(rect.left + offset.dx, rect.top + offset.dy, 2, rect.height),
        const Radius.circular(1),
      ),
      Paint()..color = _color,
    );
  }
}
