/// Around the whole app: the agent of a call sees the screen the user is on and helps there, as far as its owner allows.
/// The user is told so, and can stop it.
///
///     MaterialApp(
///       builder: (context, child) => AgentHelp(
///         call: call,
///         screens: [const AppScreen('Home'), AppScreen('My bookings', login: user == null)],
///         open: (name) => navigator.currentState!.pushNamed(routes[name]!),
///         child: child!,
///       ),
///     )
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../../telenow.dart' show HelpedCall;
import 'on_call.dart';
import 'reader.dart';
import 'screen.dart';

class NoteWords {
  final String on, off, stop;
  const NoteWords({this.on = 'I can see this screen and help you on it.', this.off = 'Help on the screen is off.', this.stop = 'Stop'});
}

/// Whether the agent of the call helps on the screen now, and how the user stops it.
class AgentHelpNow {
  final HelpState state;
  final VoidCallback stop;
  const AgentHelpNow._(this.state, this.stop);
}

class AgentHelp extends StatefulWidget {
  /// The call that is on, or about to start; `null` when there is none.
  final HelpedCall? call;

  /// The screens the agent may open, by the names users know them by. Leave out what it must not open.
  final List<AppScreen> screens;

  /// Opens one of them, as your own menu does.
  final void Function(String name)? open;

  /// Of the ring and the Stop button.
  final Color color;

  /// `false`: the app shows itself that the agent helps, with a way to stop it ([AgentHelp.of]).
  final bool note;

  /// The note in the user's language.
  final NoteWords words;
  final Widget child;

  const AgentHelp({
    super.key,
    required this.call,
    required this.child,
    this.screens = const [],
    this.open,
    this.color = const Color(0xFF4F46E5),
    this.note = true,
    this.words = const NoteWords(),
  });

  static AgentHelpNow of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Now>()?.now ?? AgentHelpNow._(HelpState.off, () {});

  @override
  State<AgentHelp> createState() => _AgentHelpState();
}

class _Now extends InheritedWidget {
  final AgentHelpNow now;
  const _Now({required this.now, required super.child});
  @override
  bool updateShouldNotify(_Now old) => old.now.state != now.state;
}

/// How long the ring stays.
const _stays = Duration(seconds: 8);
const _room = 6.0;

class _AgentHelpState extends State<AgentHelp> implements App {
  final _inside = GlobalKey();
  late final _screen = Screen(this);
  late Reader _reader;
  SemanticsHandle? _known;
  SemanticsOwner? _heard;
  HelpOnCall? _help;
  void Function()? _off;
  HelpState _state = HelpState.off;

  Part? _ringed;
  Rect? _ring;
  int _rings = 0;
  bool _over = false;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(AgentHelp old) {
    super.didUpdateWidget(old);
    if (old.call != widget.call) {
      _off?.call();
      _attach();
    } else if (!listEquals([for (final one in old.screens) (one.name, one.about, one.login)], [for (final one in widget.screens) (one.name, one.about, one.login)])) {
      _screen.changed();
    }
  }

  @override
  void dispose() {
    _over = true;
    _off?.call();
    super.dispose();
  }

  void _attach() {
    final call = widget.call;
    if (call == null) {
      _help = null;
      _off = null;
      return;
    }
    _off = call.attachHelp(_help = HelpOnCall(_screen, call.sendHelp, _becomes, kDebugMode ? debugPrint : null));
  }

  void _becomes(HelpState state) {
    _state = state;
    if (_over || !mounted) return;
    // The call may end while the app is being drawn.
    SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks
        ? SchedulerBinding.instance.addPostFrameCallback((_) => mounted ? setState(() {}) : null)
        : setState(() {});
  }

  // ---- What the screen needs to know ---------------------------------------------------------------------------------

  @override
  List<AppScreen> get screens => widget.screens;
  @override
  void Function(String name)? get open => widget.open;
  @override
  bool get inFront => (SchedulerBinding.instance.lifecycleState ?? AppLifecycleState.resumed) == AppLifecycleState.resumed;
  @override
  double get bottom {
    final view = View.of(context);
    return (view.physicalSize.height - view.viewInsets.bottom) / view.devicePixelRatio;
  }

  @override
  void hideKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

  @override
  Future<void> begins() async {
    if (_known != null || !mounted) return;
    _reader = Reader(_inside.currentContext!, () => MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    // From now on Flutter says what is on the screen, as it does for a screen reader. Not before, for it is work.
    _known = SemanticsBinding.instance.ensureSemantics();
    SchedulerBinding.instance.ensureVisualUpdate();
    await SchedulerBinding.instance.endOfFrame;
    if (_known == null) return;
    _heard = _reader.owner?..addListener(_drawn);
  }

  @override
  void ends() {
    _heard?.removeListener(_drawn);
    _heard = null;
    _known?.dispose();
    _known = null;
  }

  @override
  Seen look() => _known == null ? const Seen(null, []) : _reader.look();

  void _drawn() {
    _screen.changed();
    if (_ringed != null) SchedulerBinding.instance.addPostFrameCallback((_) => _follow());
  }

  @override
  void ring(Part? part) {
    _ringed = part;
    final own = ++_rings;
    if (part != null) Future<void>.delayed(_stays, () => own == _rings ? ring(null) : null);
    _follow();
  }

  void _follow() {
    if (_over || !mounted) return;
    final key = _ringed?.key;
    final box = key == null ? null : look().parts.where((one) => one.key == key).firstOrNull?.box;
    final over = _inside.currentContext?.findRenderObject();
    final at = over is RenderBox && over.hasSize ? over.localToGlobal(Offset.zero) : Offset.zero;
    final now = box == null ? null : Rect.fromLTWH(box.left - at.dx, box.top - at.dy, box.width, box.height);
    if (now != _ring) setState(() => _ring = now);
  }

  // ---- What the user sees --------------------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final noted = widget.note && _state != HelpState.off;
    final ring = _ring;
    // The note has a line of its own under the app, so that it covers nothing, and over the keyboard, so that the user can
    // always stop.
    return _Now(
      now: AgentHelpNow._(_state, () => _help?.stop()),
      child: Column(
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                MediaQuery(
                  data: noted ? media.removePadding(removeBottom: true).removeViewPadding(removeBottom: true).removeViewInsets(removeBottom: true) : media,
                  child: KeyedSubtree(key: _inside, child: widget.child),
                ),
                if (ring != null)
                  Positioned.fromRect(
                    key: ValueKey(_rings),
                    rect: ring.inflate(_room),
                    child: IgnorePointer(child: ExcludeSemantics(child: _Ring(widget.color, still: media.disableAnimations))),
                  ),
              ],
            ),
          ),
          if (noted) Mark(const Kept(), child: _Note(_state, widget.words, widget.color, () => _help?.stop())),
          if (noted) SizedBox(height: media.viewInsets.bottom),
        ],
      ),
    );
  }
}

/// Shows the user what the agent means: takes no touch, and goes by itself.
class _Ring extends StatelessWidget {
  final Color color;
  final bool still;
  const _Ring(this.color, {required this.still});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: still ? 1 : 0, end: 1),
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
        builder: (context, at, child) => Opacity(opacity: at, child: Transform.scale(scale: 1.12 - 0.12 * at, child: child)),
        child: DecoratedBox(
          key: const ValueKey('telenow-ring'),
          decoration: BoxDecoration(border: Border.all(color: color, width: 3), borderRadius: BorderRadius.circular(10)),
        ),
      );
}

class _Note extends StatelessWidget {
  final HelpState state;
  final NoteWords words;
  final Color color;
  final VoidCallback stop;
  const _Note(this.state, this.words, this.color, this.stop);
  @override
  Widget build(BuildContext context) => ColoredBox(
        color: const Color(0xFF111827),
        child: SafeArea(
          top: false,
          child: DefaultTextStyle(
            style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 14, height: 1.3, decoration: TextDecoration.none),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Semantics(liveRegion: true, child: Text(state == HelpState.on ? words.on : words.off)),
                    ),
                  ),
                  if (state == HelpState.on)
                    Semantics(
                      button: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: stop,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                          child: Center(
                            widthFactor: 1,
                            heightFactor: 1,
                            child: Padding(
                              padding: const EdgeInsetsDirectional.only(start: 12),
                              child: DecoratedBox(
                                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(16)),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  child: Text(words.stop, style: const TextStyle(fontWeight: FontWeight.w600)),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// One screen of the app, by the name users know it by. Without it the agent knows a screen by the title in its `AppBar`.
class AgentScreen extends StatelessWidget implements NamesScreen {
  @override
  final String name;
  final Widget child;
  const AgentScreen({super.key, required this.name, required this.child});
  @override
  Widget build(BuildContext context) => child;
}

/// The agent does not know what is in here: another person's data, a balance, a chat.
class AgentPrivate extends StatelessWidget {
  final Widget child;
  const AgentPrivate({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Mark(const Kept(), child: child);
}

/// Around a list to choose from that you have built yourself: the agent sees what there is, and chooses.
class AgentChoice extends StatelessWidget {
  /// What the agent calls it.
  final String label;
  final List<String> options;
  final String? value;

  /// `null`: it cannot be changed now.
  final void Function(String option)? onChoose;

  /// The agent can point at it, but only the user chooses.
  final bool private;
  final Widget child;
  const AgentChoice({super.key, required this.label, required this.options, required this.value, required this.onChoose, this.private = false, required this.child});
  @override
  Widget build(BuildContext context) =>
      Mark(Choice(label: label, options: options, value: value, onChoose: onChoose, private: private), child: child);
}
