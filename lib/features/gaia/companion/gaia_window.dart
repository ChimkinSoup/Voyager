import 'dart:ffi' hide Size;
import 'dart:ui' show Size;

import 'package:ffi/ffi.dart';
import 'package:flutter/scheduler.dart';
import 'package:voyager/features/gaia/host/gaia_window_context.dart';
import 'package:win32/win32.dart';
import 'package:window_manager/window_manager.dart';

/// The companion window's modes (GAIA_HLD.md §3.3), the overlay that
/// covers a monitor for a region capture's crop (§3.2), and pick-up mode's
/// "selecting" pill (§15.3).
/// [panel] is a routine run's side panel (GAIA_ROUTINES_HLD.md §11).
enum GaiaMode { small, large, window, overlay, pickUp, panel }

/// A window frame in physical pixels.
typedef GaiaFrame = ({int left, int top, int width, int height});

/// Logical sizes. The Gaia window and the floaters remember their own once
/// moved or resized.
const _smallSize = Size(560, 720);
const _largeSize = Size(980, 760);
const _windowSize = Size(1200, 820);
const _pickUpSize = Size(460, 48);

/// The routine panel's width; it's as tall as the work area.
const _panelWidth = 340.0;

/// How narrow the user can make the routine panel (BUG-499).
const _panelMinimumSize = Size(200, 1);

/// How far the user can shrink any mode: the Gaia window's sidebar plus a
/// usable chat. No larger than [_smallSize], so it never clamps a mode.
const _minimumSize = Size(kGaiaMinimumWidth, 360);

/// The companion's one OS window, in whichever mode it's in. Floaters are
/// topmost tool windows, out of the taskbar and Alt+Tab; the Gaia window is
/// an ordinary app window. Raw Win32, like `FloaterWindow`: window_manager
/// can't set tool-window style or place on the monitor under the cursor.
class GaiaWindow {
  int _hwnd = 0;

  /// The mode on screen; null while hidden.
  GaiaMode? shown;

  /// On screen and in front: not behind other apps or minimised.
  bool get foreground => shown != null && GetForegroundWindow() == _hwnd;

  /// Most of it can be seen: in front, or behind another app's window that
  /// leaves most of it uncovered, not a sliver. Not minimised, nor on another
  /// virtual desktop. Sampled at a grid of points over the window, five of
  /// the nine uncovered. A floater is
  /// topmost, and click-through while Gaia sends input, which sampling
  /// would miss: shown is seen.
  bool get visible {
    if (foreground) return true;
    if (shown == GaiaMode.small || shown == GaiaMode.large) return true;
    if (shown == null || IsIconic(_hwnd) != 0 || !_onScreen(_hwnd)) {
      return false;
    }
    final frame = _readFrame(_hwnd);
    final point = calloc<POINT>();
    var uncovered = 0;
    try {
      for (final fx in const [0.1, 0.5, 0.9]) {
        for (final fy in const [0.1, 0.5, 0.9]) {
          point.ref
            ..x = frame.left + (frame.width * fx).round()
            ..y = frame.top + (frame.height * fy).round();
          final under = WindowFromPoint(point.ref);
          if (under != 0 && GetAncestor(under, GA_ROOT) == _hwnd) {
            uncovered++;
          }
        }
      }
      return uncovered >= 5;
    } finally {
      free(point);
    }
  }

  /// Where the client area starts on screen, in physical pixels.
  ({int x, int y}) get clientOrigin {
    final origin = calloc<POINT>();
    try {
      ClientToScreen(_hwnd, origin);
      return (x: origin.ref.x, y: origin.ref.y);
    } finally {
      free(origin);
    }
  }

  /// The window [hide] gives the foreground back to: the app Gaia was
  /// summoned from. 0 for none, which leaves it to Windows.
  int returnTo = 0;

  /// Where the Gaia window was when last on screen, so it opens again
  /// there, a floater having taken its place or not: its frame when not
  /// maximised or minimised (in workspace coordinates, as
  /// [GetWindowPlacement] gives them) and whether it was maximised or
  /// minimised.
  ({
    ({int left, int top, int width, int height}) frame,
    bool maximized,
    bool minimized,
  })?
  _windowPlacement;

  /// Where each floater was when last on screen, so it opens again there,
  /// at the size the user left it, or at that spot on another monitor the
  /// cursor has gone to.
  final _floaterFrames = <GaiaMode, GaiaFrame>{};

  /// The Gaia window covers the monitor under the cursor, taskbar and all,
  /// whenever it's shown, until it's left, a floater taking its place in
  /// between included. [_windowPlacement] stays where it was before, to
  /// leave it for.
  bool get fullScreen => _fullScreen;
  var _fullScreen = false;

  /// The full-screen window was minimised when last on screen.
  var _fullScreenMinimized = false;

  /// Keeps where the mode on screen is, for the next time it's shown.
  void _rememberFrame() {
    switch (shown) {
      case GaiaMode.window:
        if (_fullScreen) {
          _fullScreenMinimized = IsIconic(_hwnd) != 0;
        } else {
          _windowPlacement = _readPlacement(_hwnd);
        }
      case final mode? when mode == GaiaMode.small || mode == GaiaMode.large:
        if (IsIconic(_hwnd) == 0) _floaterFrames[mode] = _readFrame(_hwnd);
      case _:
    }
  }

  Future<void> init() async {
    await windowManager.ensureInitialized();
    await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
    await windowManager.setTitle('Gaia');
    // Closing hides; the companion is resident (§3.2).
    await windowManager.setPreventClose(true);
    await windowManager.setMinimumSize(_minimumSize);
    _hwnd = _findOwnWindow();
    setCapturable(false);
    // Hidden until shown; see [hide].
    EnableWindow(_hwnd, FALSE);
  }

  /// Out of its own screenshots — and the user's screen shares (§3.2) —
  /// unless the debug menu lets them in.
  void setCapturable(bool capturable) {
    _capturable = capturable;
    if (shown != null) _applyCapturable();
  }

  var _capturable = false;

  /// Again on every show: hiding the window clears its affinity. Never on
  /// the hidden window: setting it on one that hasn't been shown leaves a
  /// blank white frame on screen at the window's startup rect.
  void _applyCapturable() => SetWindowDisplayAffinity(
    _hwnd,
    _capturable ? WDA_NONE : WDA_EXCLUDEFROMCAPTURE,
  );

  /// Puts the window on screen in [mode]. [layout] swaps the content to
  /// [mode]'s layout; it runs before the resize when the window shrinks, and
  /// after the frame at the new size when it grows, so a grow never shows
  /// the uncovered area black and a shrink never squeezes the old layout.
  /// [frame] is what the client area is to cover: the monitor for
  /// [GaiaMode.overlay], which always takes one, or the split's half for the
  /// Gaia window. [fullScreen] enters or leaves [GaiaWindow.fullScreen].
  /// [GaiaMode.pickUp] shows without taking the focus, which the user is
  /// selecting in.
  /// [behind] puts it back behind the app that was in front when Gaia last
  /// came up, which gets the foreground back: a crop cancelled over a Gaia
  /// window the user wasn't in. Without [activate], it comes up without the
  /// focus too, as [attend] does it.
  Future<void> show(
    GaiaMode mode,
    void Function() layout, {
    GaiaFrame? frame,
    bool behind = false,
    bool? fullScreen,
    bool activate = true,
  }) async {
    final hwnd = _hwnd;
    // The routine panel never takes the run's foreground (§11.1).
    final focusless =
        mode == GaiaMode.pickUp || mode == GaiaMode.panel || !activate;
    final moving = frame != null || (fullScreen ?? _fullScreen) != _fullScreen;
    // Already up in this mode, as a hotkey pressed again finds it: only
    // brought to the front. Going through the hide and re-show would flash.
    if (mode == shown &&
        mode != GaiaMode.overlay &&
        !moving &&
        IsIconic(hwnd) == 0) {
      if (!focusless) _takeForeground(hwnd);
      return;
    }
    _showing = true;
    final front = GetForegroundWindow();
    if (front != hwnd) _cameFrom = front;
    final back = _cameFrom;
    behind = behind && IsWindowVisible(back) != 0 && IsIconic(back) == 0;
    // The chat's minimum size would hold the pill at the size of one; the
    // routine panel has its own, which its rows wrap down to (BUG-499).
    final minimum = switch (mode) {
      GaiaMode.pickUp => const Size(1, 1),
      GaiaMode.panel => _panelMinimumSize,
      _ => _minimumSize,
    };
    if (minimum != _minimum) {
      _minimum = minimum;
      await windowManager.setMinimumSize(minimum);
    }
    // Taking the Gaia window's place, as a floater does: put back behind
    // the user's app, it goes back to where it was among their windows, not
    // straight under that app, where it would be Alt+Tab's next.
    if (shown == GaiaMode.window && mode != GaiaMode.window) {
      _windowAbove = _visibleAbove(hwnd);
    }
    _rememberFrame();
    _fullScreen = fullScreen ?? _fullScreen;
    final full = mode == GaiaMode.window && _fullScreen;
    final coversClient = frame != null || full;
    final placement = mode == GaiaMode.window && !coversClient
        ? _windowPlacement
        : null;
    frame ??=
        (full ? _monitorUnderCursor() : null) ??
        placement?.frame ??
        _underCursor(_floaterFrames[mode]) ??
        _frameFor(mode);
    final old = _readFrame(hwnd);
    final oldView = _viewSize();
    // Put back behind the user's app, a window they had minimised stays
    // minimised, and never paints at its size.
    final minimized = behind && (placement?.minimized ?? false);
    // A maximised window fills the work area: no floater is bigger.
    final grows =
        !minimized &&
        (shown == null ||
            (placement?.maximized ?? false) ||
            frame.width * frame.height > old.width * old.height);
    final floater = mode != GaiaMode.window;

    while (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.idle) {
      await Future<void>(() {});
    }
    EnableWindow(hwnd, TRUE);
    // Cloaked first, so it's never set on the bare hidden window.
    _cloak(hwnd, true);
    _applyCapturable();
    // Whether it goes through the size it restores to on the way to its new
    // one; see [_settleView].
    var throughRestored =
        (placement?.maximized ?? false) && !minimized && IsZoomed(hwnd) == 0;
    // SetWindowPos doesn't bring a window out of minimised or maximised; a
    // window minimised from maximised restores to maximised first.
    // SetWindowPlacement does, so a placement skips this. Nor out of snapped:
    // a floater left snapped goes back to the size before the snap on the
    // user's first drag of it.
    for (
      var i = 0;
      placement == null &&
          i < 2 &&
          (IsIconic(hwnd) != 0 ||
              IsZoomed(hwnd) != 0 ||
              _isWindowArranged(hwnd) != 0);
      i++
    ) {
      // SW_RESTORE would activate it.
      ShowWindow(hwnd, focusless ? SW_SHOWNOACTIVATE : SW_RESTORE);
      throughRestored = true;
    }
    // The shell only notices a tool-window style change on a window that is
    // shown again after it. A floater is layered, at full opacity, so that the
    // main instance can let its actions' mouse input through it to the window
    // under it (WS_EX_TRANSPARENT, only while it sends). Never left let
    // through here.
    final exStyle = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
    final wantStyle = floater
        ? (exStyle | WS_EX_TOOLWINDOW | WS_EX_LAYERED) &
              ~(WS_EX_APPWINDOW | WS_EX_TRANSPARENT)
        : (exStyle & ~(WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_TRANSPARENT)) |
              WS_EX_APPWINDOW;
    if (wantStyle != exStyle) {
      ShowWindow(hwnd, SW_HIDE);
      SetWindowLongPtr(hwnd, GWL_EXSTYLE, wantStyle);
      if (floater) SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA);
    }
    // Without a maximise box, a floater dragged to the screen's edge isn't
    // snapped to half of it or maximised; nor is Win+Up a full-screen window.
    final style = GetWindowLongPtr(hwnd, GWL_STYLE);
    SetWindowLongPtr(
      hwnd,
      GWL_STYLE,
      floater || full ? style & ~WS_MAXIMIZEBOX : style | WS_MAXIMIZEBOX,
    );
    // Square to the monitor's edges over all of it; rounded otherwise.
    _setCorners(
      hwnd,
      mode == GaiaMode.overlay || full ? DWMWCP_DONOTROUND : DWMWCP_DEFAULT,
    );
    if (!grows) layout();
    if (placement != null) {
      _setPlacement(
        hwnd,
        placement.frame,
        placement.maximized,
        minimized: minimized,
      );
    }
    final client = coversClient ? frame : null;
    if (client != null) frame = _aroundClient(hwnd, client);
    SetWindowPos(
      hwnd,
      floater ? HWND_TOPMOST : HWND_NOTOPMOST,
      frame.left,
      frame.top,
      frame.width,
      frame.height,
      SWP_SHOWWINDOW |
          SWP_FRAMECHANGED |
          (focusless ? SWP_NOACTIVATE : 0) |
          (placement != null ? SWP_NOMOVE | SWP_NOSIZE : 0),
    );
    if (client != null) {
      // Onto a monitor of another scale, WM_DPICHANGED has resized it to
      // Windows' suggested rect, and the borders have changed with the scale.
      final fitted = _aroundClient(hwnd, client);
      if (fitted != _readFrame(hwnd)) {
        SetWindowPos(
          hwnd,
          0,
          fitted.left,
          fitted.top,
          fitted.width,
          fitted.height,
          SWP_NOZORDER | SWP_NOACTIVATE,
        );
      }
    }
    if (throughRestored && _viewSize() == oldView) await _settleView();
    if (!minimized) await _paintedAt();
    if (grows) {
      layout();
      await _paintedAt();
    }
    if (behind) {
      // Still cloaked, so it never shows in front on the way.
      SetForegroundWindow(back);
      if (!floater) {
        // Not after one minimised since, which sits at the bottom.
        final above = _onScreen(_windowAbove) && IsIconic(_windowAbove) == 0;
        SetWindowPos(
          hwnd,
          above ? _windowAbove : back,
          0,
          0,
          0,
          0,
          SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
        );
      }
      // Sized first, so it restores from the taskbar still over the monitor.
      if (full && _fullScreenMinimized) ShowWindow(hwnd, SW_SHOWMINNOACTIVE);
    }
    _cloak(hwnd, false);
    if (!focusless && !behind) _takeForeground(hwnd);
    if (!floater) _windowAbove = 0;
    shown = mode;
    _showing = false;
  }

  /// Mid-[show], which can hide the window on the way.
  var _showing = false;

  /// The window the Gaia window was just under when a floater took its
  /// place; 0 for none.
  int _windowAbove = 0;

  /// The nearest visible window above [hwnd] that isn't topmost; 0 when
  /// [hwnd] is under none.
  static int _visibleAbove(int hwnd) {
    for (
      var above = GetWindow(hwnd, GW_HWNDPREV);
      above != 0;
      above = GetWindow(above, GW_HWNDPREV)
    ) {
      // Topmost windows are all above the rest.
      if (GetWindowLongPtr(above, GWL_EXSTYLE) & WS_EX_TOPMOST != 0) return 0;
      if (_onScreen(above)) return above;
    }
    return 0;
  }

  /// Visible and not cloaked: suspended store apps and windows on other
  /// virtual desktops are "visible" but cloaked.
  static bool _onScreen(int hwnd) {
    if (IsWindowVisible(hwnd) == 0) return false;
    final cloaked = calloc<Int32>();
    try {
      DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, cloaked, sizeOf<Int32>());
      return cloaked.value == 0;
    } finally {
      free(cloaked);
    }
  }

  /// A card waits on the user, who is in another app: the window on screen
  /// comes in front of it, out of the taskbar if minimised, without the
  /// focus, so the keys they're typing stay in their app. The Gaia window's
  /// taskbar button flashes until they go to it; floaters have none.
  void attend() {
    final hwnd = _hwnd;
    final mode = shown;
    if (mode == null || foreground || _showing) return;
    if (IsIconic(hwnd) != 0) ShowWindow(hwnd, SW_SHOWNOACTIVATE);
    // Windows leaves a background app's HWND_TOP under the foreground window,
    // restored ones too, but not a window made topmost: the Gaia window goes
    // topmost and straight back, which leaves it over the user's app.
    final order = mode == GaiaMode.window
        ? [HWND_TOPMOST, HWND_NOTOPMOST]
        : [HWND_TOPMOST];
    for (final after in order) {
      SetWindowPos(
        hwnd,
        after,
        0,
        0,
        0,
        0,
        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
      );
    }
    if (mode != GaiaMode.window) return;
    final info = calloc<_FlashInfo>()
      ..ref.cbSize = sizeOf<_FlashInfo>()
      ..ref.hwnd = hwnd
      ..ref.dwFlags = _flashTray | _flashUntilForeground;
    try {
      _flashWindowEx(info);
    } finally {
      free(info);
    }
  }

  /// The window lost the foreground. To another app the user went to, the
  /// app [returnTo] names is no longer the one they were last in: Windows
  /// gives the foreground to that one when Gaia hides.
  void blurred() {
    if (shown == null || _showing) return;
    returnTo = 0;
    final front = GetForegroundWindow();
    // Not the taskbar or the desktop: no app to put Gaia behind.
    if (front != 0 && front != _hwnd && !gaiaIsShellWindow(front)) {
      _cameFrom = front;
    }
  }

  /// The app in front when Gaia last came up; see [show]'s `behind`.
  int _cameFrom = 0;

  /// The minimum size set: lifted for the pick-up pill, and the routine
  /// panel's own for it.
  var _minimum = _minimumSize;

  /// [between] hides it on the way to showing it again, as a crop does
  /// while it renders: [returnTo] isn't used up, and keeps the foreground.
  void hide({bool between = false}) {
    _rememberFrame();
    // Windows would activate whichever window was active before Gaia. Over
    // a Voyager floater that's Voyager's main window, which has gone back
    // behind the app the user was in by now, and would come up over it.
    final back = between ? 0 : returnTo;
    if (!between) returnTo = 0;
    if (GetForegroundWindow() == _hwnd &&
        back != 0 &&
        IsWindowVisible(back) != 0 &&
        IsIconic(back) == 0) {
      SetForegroundWindow(back);
    }
    ShowWindow(_hwnd, SW_HIDE);
    // Content that takes the focus while hidden, as the composer does when
    // a crop ends, asks for the window's focus, which would activate it
    // unseen, in front of the app the user went back to. A disabled window
    // can't be activated.
    EnableWindow(_hwnd, FALSE);
    shown = null;
  }

  ({int left, int top, int width, int height}) _frameFor(GaiaMode mode) {
    final cursor = calloc<POINT>();
    try {
      GetCursorPos(cursor);
      final (:work, :scale) = _monitor(
        MonitorFromPoint(cursor.ref, MONITOR_DEFAULTTONEAREST),
      );
      final workWidth = work.right - work.left;
      final workHeight = work.bottom - work.top;
      final size = switch (mode) {
        GaiaMode.small => _smallSize,
        GaiaMode.large => _largeSize,
        GaiaMode.window => _windowSize,
        // Always given its monitor's frame.
        GaiaMode.overlay => _largeSize,
        GaiaMode.pickUp => _pickUpSize,
        GaiaMode.panel => const Size(_panelWidth, 0),
      };
      final width = (size.width * scale).round().clamp(1, workWidth);
      final height = mode == GaiaMode.panel
          ? workHeight
          : (size.height * scale).round().clamp(1, workHeight);
      // The routine panel docks to the right edge (§11.1).
      final left = mode == GaiaMode.panel
          ? work.right - width
          : work.left + (workWidth - width) ~/ 2;
      // The small floater sits in the upper third, out of the way of what
      // the user was looking at, and the pick-up pill at the very top; the
      // others are centred.
      final top = switch (mode) {
        GaiaMode.small => work.top + (workHeight - height) ~/ 4,
        GaiaMode.pickUp => work.top + (16 * scale).round(),
        GaiaMode.panel => work.top,
        _ => work.top + (workHeight - height) ~/ 2,
      };
      return (left: left, top: top, width: width, height: height);
    } finally {
      free(cursor);
    }
  }

  /// All of the monitor under the cursor.
  static GaiaFrame _monitorUnderCursor() {
    final cursor = calloc<POINT>();
    final info = calloc<MONITORINFO>()..ref.cbSize = sizeOf<MONITORINFO>();
    try {
      GetCursorPos(cursor);
      GetMonitorInfo(
        MonitorFromPoint(cursor.ref, MONITOR_DEFAULTTONEAREST),
        info,
      );
      final monitor = info.ref.rcMonitor;
      return (
        left: monitor.left,
        top: monitor.top,
        width: monitor.right - monitor.left,
        height: monitor.bottom - monitor.top,
      );
    } finally {
      free(cursor);
      free(info);
    }
  }

  /// [frame] on the monitor under the cursor, at the same logical size and
  /// spot in the work area, kept inside it: also on its own monitor, whose
  /// work area or scale may have changed since.
  static GaiaFrame? _underCursor(GaiaFrame? frame) {
    if (frame == null) return null;
    final cursor = calloc<POINT>();
    final rect = calloc<RECT>()
      ..ref.left = frame.left
      ..ref.top = frame.top
      ..ref.right = frame.left + frame.width
      ..ref.bottom = frame.top + frame.height;
    try {
      GetCursorPos(cursor);
      final to = MonitorFromPoint(cursor.ref, MONITOR_DEFAULTTONEAREST);
      // Nearest, for a monitor that has been unplugged since.
      final from = MonitorFromRect(rect, MONITOR_DEFAULTTONEAREST);
      final old = _monitor(from);
      final now = _monitor(to);
      final scale = now.scale / old.scale;
      final workWidth = now.work.right - now.work.left;
      final workHeight = now.work.bottom - now.work.top;
      final width = (frame.width * scale).round().clamp(1, workWidth);
      final height = (frame.height * scale).round().clamp(1, workHeight);
      return (
        left: (now.work.left + ((frame.left - old.work.left) * scale).round())
            .clamp(now.work.left, now.work.right - width),
        top: (now.work.top + ((frame.top - old.work.top) * scale).round())
            .clamp(now.work.top, now.work.bottom - height),
        width: width,
        height: height,
      );
    } finally {
      free(cursor);
      free(rect);
    }
  }

  /// [monitor]'s work area and its scale against 96 DPI.
  static ({({int left, int top, int right, int bottom}) work, double scale})
  _monitor(int monitor) {
    final info = calloc<MONITORINFO>()..ref.cbSize = sizeOf<MONITORINFO>();
    final dpiX = calloc<Uint32>();
    final dpiY = calloc<Uint32>();
    try {
      GetMonitorInfo(monitor, info);
      GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, dpiX, dpiY);
      final work = info.ref.rcWork;
      return (
        work: (
          left: work.left,
          top: work.top,
          right: work.right,
          bottom: work.bottom,
        ),
        scale: dpiX.value / 96,
      );
    } finally {
      free(info);
      free(dpiX);
      free(dpiY);
    }
  }

  static ({int left, int top, int width, int height}) _readFrame(int hwnd) {
    final rect = calloc<RECT>();
    try {
      GetWindowRect(hwnd, rect);
      return (
        left: rect.ref.left,
        top: rect.ref.top,
        width: rect.ref.right - rect.ref.left,
        height: rect.ref.bottom - rect.ref.top,
      );
    } finally {
      free(rect);
    }
  }

  /// The window frame that has [client] as its client area, for it at 1:1: the
  /// hidden title bar still leaves resize borders around it.
  static GaiaFrame _aroundClient(int hwnd, GaiaFrame client) {
    final inset = _insets(hwnd);
    return (
      left: client.left - inset.left,
      top: client.top - inset.top,
      width: client.width + inset.left + inset.right,
      height: client.height + inset.top + inset.bottom,
    );
  }

  /// How far inside the window its client area sits, on each side.
  static ({int left, int top, int right, int bottom}) _insets(int hwnd) {
    final window = calloc<RECT>();
    final client = calloc<RECT>();
    final origin = calloc<POINT>();
    try {
      GetWindowRect(hwnd, window);
      GetClientRect(hwnd, client);
      ClientToScreen(hwnd, origin);
      return (
        left: origin.ref.x - window.ref.left,
        top: origin.ref.y - window.ref.top,
        right: window.ref.right - (origin.ref.x + client.ref.right),
        bottom: window.ref.bottom - (origin.ref.y + client.ref.bottom),
      );
    } finally {
      free(window);
      free(client);
      free(origin);
    }
  }

  static ({
    ({int left, int top, int width, int height}) frame,
    bool maximized,
    bool minimized,
  })
  _readPlacement(int hwnd) {
    final placement = calloc<WINDOWPLACEMENT>()
      ..ref.length = sizeOf<WINDOWPLACEMENT>();
    try {
      GetWindowPlacement(hwnd, placement);
      final normal = placement.ref.rcNormalPosition;
      return (
        frame: (
          left: normal.left,
          top: normal.top,
          width: normal.right - normal.left,
          height: normal.bottom - normal.top,
        ),
        maximized:
            IsZoomed(hwnd) != 0 ||
            (IsIconic(hwnd) != 0 &&
                placement.ref.flags & WPF_RESTORETOMAXIMIZED != 0),
        minimized: IsIconic(hwnd) != 0,
      );
    } finally {
      free(placement);
    }
  }

  static void _setPlacement(
    int hwnd,
    ({int left, int top, int width, int height}) frame,
    bool maximized, {
    bool minimized = false,
  }) {
    final placement = calloc<WINDOWPLACEMENT>()
      ..ref.length = sizeOf<WINDOWPLACEMENT>()
      ..ref.showCmd = minimized
          ? SW_SHOWMINNOACTIVE
          : maximized
          ? SW_SHOWMAXIMIZED
          : SW_SHOWNORMAL
      // Restored from minimised, it comes back maximised.
      ..ref.flags = minimized && maximized ? WPF_RESTORETOMAXIMIZED : 0;
    placement.ref.rcNormalPosition
      ..left = frame.left
      ..top = frame.top
      ..right = frame.left + frame.width
      ..bottom = frame.top + frame.height;
    try {
      SetWindowPlacement(hwnd, placement);
    } finally {
      free(placement);
    }
  }

  static void _setCorners(int hwnd, int preference) {
    final value = calloc<Int32>()..value = preference;
    try {
      DwmSetWindowAttribute(
        hwnd,
        DWMWA_WINDOW_CORNER_PREFERENCE,
        value,
        sizeOf<Int32>(),
      );
    } finally {
      free(value);
    }
  }

  /// The right to the foreground the hotkey passed on is gone if the user
  /// typed on in their app before it was used: Windows then shows the window
  /// inactive, the composer drawn focused while the keys go to that app.
  /// Joined to the foreground window's input, the switch isn't refused.
  static void _takeForeground(int hwnd) {
    if (SetForegroundWindow(hwnd) != 0 && GetForegroundWindow() == hwnd) {
      return;
    }
    final front = GetForegroundWindow();
    final frontThread = front == 0
        ? 0
        : GetWindowThreadProcessId(front, nullptr);
    final ownThread = GetCurrentThreadId();
    // Not to a hung app's thread: joining its input queue can block ours.
    final attached =
        frontThread != 0 &&
        frontThread != ownThread &&
        IsHungAppWindow(front) == 0 &&
        AttachThreadInput(ownThread, frontThread, TRUE) != 0;
    try {
      BringWindowToTop(hwnd);
      SetForegroundWindow(hwnd);
    } finally {
      if (attached) AttachThreadInput(ownThread, frontThread, FALSE);
    }
  }

  static void _cloak(int hwnd, bool cloaked) {
    final value = calloc<Int32>()..value = cloaked ? TRUE : FALSE;
    try {
      DwmSetWindowAttribute(hwnd, DWMWA_CLOAK, value, sizeOf<Int32>());
    } finally {
      free(value);
    }
  }

  /// The Flutter view's size, in physical pixels.
  Size _viewSize() {
    final rect = calloc<RECT>();
    try {
      GetClientRect(GetWindow(_hwnd, GW_CHILD), rect);
      return Size(
        (rect.ref.right - rect.ref.left).toDouble(),
        (rect.ref.bottom - rect.ref.top).toDouble(),
      );
    } finally {
      free(rect);
    }
  }

  /// Resized and back before it painted the size in between, the view is left
  /// waiting for a frame at that size, and the engine drops every other one:
  /// the window stays white. A pixel shorter and back, each painted, ends the
  /// wait.
  Future<void> _settleView() async {
    final view = GetWindow(_hwnd, GW_CHILD);
    final size = _viewSize();
    for (final height in [size.height - 1, size.height]) {
      SetWindowPos(
        view,
        0,
        0,
        0,
        size.width.toInt(),
        height.toInt(),
        SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE,
      );
      await _paintedAt();
    }
  }

  /// Waits for a frame at the Flutter view's new size, and one more, by the
  /// end of which it has been rasterized. As `FloaterWindow._paintedAt`.
  Future<void> _paintedAt() async {
    final binding = SchedulerBinding.instance;
    final view = binding.platformDispatcher.implicitView;
    final size = _viewSize();
    Future<void> frame() {
      binding.scheduleFrame();
      return binding.endOfFrame.timeout(
        const Duration(milliseconds: 100),
        onTimeout: () {},
      );
    }

    final waited = Stopwatch()..start();
    do {
      await frame();
    } while (view != null &&
        view.physicalSize != size &&
        waited.elapsed < const Duration(milliseconds: 500));
    await frame();
  }

  static var _found = 0;

  static int _findOwnWindow() {
    _found = 0;
    final callback = Pointer.fromFunction<WNDENUMPROC>(_matchWindow, 1);
    EnumWindows(callback, GetCurrentProcessId());
    return _found;
  }

  static int _matchWindow(int hwnd, int processId) {
    final owner = calloc<Uint32>();
    final className = wsalloc(64);
    try {
      GetWindowThreadProcessId(hwnd, owner);
      if (owner.value != processId) return 1;
      GetClassName(hwnd, className, 64);
      if (className.toDartString() != 'FLUTTER_RUNNER_WIN32_WINDOW') return 1;
      _found = hwnd;
      return 0;
    } finally {
      free(owner);
      free(className);
    }
  }
}

/// How long since the user's last keyboard or mouse input anywhere in the
/// session (GAIA_ROUTINES_HLD.md §9.3).
Duration gaiaUserIdle() {
  final info = calloc<LASTINPUTINFO>()..ref.cbSize = sizeOf<LASTINPUTINFO>();
  try {
    if (GetLastInputInfo(info) == 0) return Duration.zero;
    return Duration(
      milliseconds: (GetTickCount() - info.ref.dwTime).toUnsigned(32),
    );
  } finally {
    free(info);
  }
}

/// `FLASHWINFO`, which the win32 package has no binding for, nor for
/// [_flashWindowEx].
final class _FlashInfo extends Struct {
  @Uint32()
  external int cbSize;

  @IntPtr()
  external int hwnd;

  @Uint32()
  external int dwFlags;

  @Uint32()
  external int uCount;

  @Uint32()
  external int dwTimeout;
}

/// `FLASHW_TRAY` and `FLASHW_TIMERNOFG`: the taskbar button, until the
/// window comes to the foreground.
const _flashTray = 0x2;
const _flashUntilForeground = 0xC;

final _flashWindowEx = DynamicLibrary.open('user32.dll')
    .lookupFunction<
      Int32 Function(Pointer<_FlashInfo>),
      int Function(Pointer<_FlashInfo>)
    >('FlashWindowEx');

/// Whether the window is snapped (Windows 10 1903 and later); never, on a
/// Windows without it.
final int Function(int) _isWindowArranged = () {
  try {
    return DynamicLibrary.open(
      'user32.dll',
    ).lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'IsWindowArranged',
    );
  } on ArgumentError {
    return (int _) => 0;
  }
}();
