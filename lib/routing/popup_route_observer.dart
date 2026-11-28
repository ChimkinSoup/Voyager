import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:voyager/core/platform/platform_info.dart';

/// Whether a popup route — a dialog, a popover, a menu — is open on any of
/// the app's navigators. The due-reminder stickies, which sit above every
/// navigator, step aside while one is (BUG-041).
ValueListenable<bool> get popupRouteOpen => _popupRouteOpen;
final _popupRouteOpen = ValueNotifier<bool>(false);
final _open = <Route<dynamic>>{};

/// Counts popups opened, so a listener also hears about one opened over
/// another, which leaves [popupRouteOpen] as it was.
ValueListenable<int> get popupRoutePushes => _popupRoutePushes;
final _popupRoutePushes = ValueNotifier<int>(0);
var _pushes = 0;

/// Feeds [popupRouteOpen]. The app opens popups on three levels of navigator
/// — dialogs on the root, the Inbox on the shell's, a page's popovers on its
/// branch's — and an observer can only be attached to one navigator at a
/// time, so each gets its own instance.
class PopupRouteObserver extends NavigatorObserver {
  PopupRouteObserver() {
    _watchKeyboard();
  }

  /// Forgets every popup: a new router's navigators replace the old ones
  /// without popping what was open on them.
  static void reset() {
    _open.clear();
    _publish();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) {
      _open.add(route);
      _pushes++;
      _releaseFieldWithKeyboardDown();
    }
    _publish();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _open.remove(route);
    _publish();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _open.remove(route);
    _publish();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _open.remove(oldRoute);
    if (newRoute is PopupRoute) {
      _open.add(newRoute);
      _pushes++;
    }
    _publish();
  }
}

/// On Android, unfocuses the text field a popup opens over when its soft
/// keyboard was up and is down now: Back puts the keyboard away and leaves
/// the field focused. A popup's route hands focus back to what it found when it
/// closes, and a text field taking focus raises the keyboard, so closing a
/// date popover, a menu or a picker brought the keyboard back up over the
/// page (BUG-413). A field with the keyboard up keeps its focus and gets the
/// keyboard back as it was, and so does one typed in on a hardware keyboard,
/// which never had the soft one up. Called before the popup takes focus,
/// which happens a frame later.
void _releaseFieldWithKeyboardDown() {
  if (!isAndroid) return;
  final focus = FocusManager.instance.primaryFocus;
  final context = focus?.context;
  if (focus == null || context == null || !context.mounted) return;
  if (context.findAncestorStateOfType<EditableTextState>() == null) return;
  if (focus != _keyboardUpFor || _keyboardUp(context)) return;
  focus.unfocus();
}

/// The focus whose soft keyboard has been up since it took focus.
FocusNode? _keyboardUpFor;
FocusManager? _watchedFocus;
var _watchingMetrics = false;

void _watchKeyboard() {
  if (!isAndroid) return;
  if (!_watchingMetrics) {
    _watchingMetrics = true;
    WidgetsBinding.instance.addObserver(_KeyboardWatch());
  }
  if (!identical(_watchedFocus, FocusManager.instance)) {
    _watchedFocus = FocusManager.instance..addListener(_noteKeyboard);
  }
}

bool _keyboardUp(BuildContext context) =>
    (View.maybeOf(context)?.viewInsets.bottom ?? 0) > 0;

void _noteKeyboard() {
  final focus = FocusManager.instance.primaryFocus;
  if (focus != _keyboardUpFor) _keyboardUpFor = null;
  final context = focus?.context;
  if (context != null && context.mounted && _keyboardUp(context)) {
    _keyboardUpFor = focus;
  }
}

class _KeyboardWatch with WidgetsBindingObserver {
  @override
  void didChangeMetrics() => _noteKeyboard();
}

/// Same as [ModalScrimObserver]'s: a navigator reports routes from inside
/// build, and the stickies listening here are not below it.
void _publish() {
  if (SchedulerBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _popupRouteOpen.value = _open.isNotEmpty;
      _popupRoutePushes.value = _pushes;
    });
  } else {
    _popupRouteOpen.value = _open.isNotEmpty;
    _popupRoutePushes.value = _pushes;
  }
}
