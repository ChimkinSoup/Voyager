import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui show BoxWidthStyle, Image, lerpDouble;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/gestures.dart'
    show computeHitSlop, kDoubleTapSlop, kDoubleTapTimeout, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart'
    show
        RenderAbstractViewport,
        RenderFlex,
        FlexParentData,
        RenderRepaintBoundary;
import 'package:intl/intl.dart';
import 'package:super_clipboard/super_clipboard.dart';
import 'package:voyager/app/providers.dart'
    show voyagerSpellCheckServiceProvider;
import 'package:voyager/core/media/media_clipboard.dart';
import 'package:voyager/core/media/widgets/media_paste_scope.dart';
import 'package:voyager/core/platform/windows_folder_picker.dart';
import 'package:voyager/core/snippets/snippet_enabled_scope.dart';
import 'package:voyager/core/snippets/snippet_index.dart';
import 'package:voyager/core/spellcheck/autocorrect_enabled_scope.dart';
import 'package:voyager/core/spellcheck/dictionary_loader.dart';
import 'package:voyager/core/spellcheck/voyager_spell_check_service.dart';
import 'package:voyager/core/text/list_text_editing.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/time_format.dart';
import 'package:voyager/core/vim/vim_enabled_scope.dart';
import 'package:voyager/core/vim/vim_text_scope.dart';
import 'package:voyager/features/gaia/adapters/gaia_agent_runner.dart';
import 'package:voyager/features/gaia/adapters/gaia_clis.dart';
import 'package:voyager/features/gaia/companion/gaia_aurora_edge.dart';
import 'package:voyager/features/gaia/companion/gaia_btw.dart';
import 'package:voyager/features/gaia/companion/gaia_btw_fork.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_controls.dart';
import 'package:voyager/features/gaia/companion/gaia_card_view.dart';
import 'package:voyager/features/gaia/companion/gaia_chat_body.dart';
import 'package:voyager/features/gaia/companion/gaia_commands.dart';
import 'package:voyager/features/gaia/companion/gaia_composer_text.dart';
import 'package:voyager/features/dev/dev_fps_counter_tile.dart';
import 'package:voyager/features/gaia/companion/gaia_composer_box.dart';
import 'package:voyager/features/gaia/companion/gaia_anim_panel.dart';
import 'package:voyager/features/gaia/companion/gaia_debug.dart';
import 'package:voyager/features/gaia/companion/gaia_context_count.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/usage/gaia_usage.dart';
import 'package:voyager/features/gaia/usage/gaia_usage_bar.dart';
import 'package:voyager/features/gaia/usage/gaia_usage_limits.dart';
import 'package:voyager/features/gaia/companion/gaia_crop_overlay.dart';
import 'package:voyager/features/gaia/companion/gaia_debug_menu.dart';
import 'package:voyager/features/gaia/companion/gaia_file_card.dart';
import 'package:voyager/features/gaia/companion/gaia_paste_card.dart';
import 'package:voyager/features/gaia/companion/gaia_action_icon.dart';
import 'package:voyager/features/gaia/companion/gaia_activity_chip.dart';
import 'package:voyager/features/gaia/companion/gaia_appear.dart';
import 'package:voyager/features/gaia/companion/gaia_attachments.dart';
import 'package:voyager/features/gaia/companion/gaia_image_editor.dart';
import 'package:voyager/features/gaia/companion/gaia_image_thumb.dart';
import 'package:voyager/features/gaia/companion/gaia_lightbox.dart';
import 'package:voyager/features/gaia/companion/gaia_markdown.dart';
import 'package:voyager/features/gaia/companion/gaia_memory_card.dart';
import 'package:voyager/features/gaia/companion/gaia_notch.dart';
import 'package:voyager/features/gaia/companion/gaia_retry_line.dart';
import 'package:voyager/features/gaia/companion/gaia_scroll_fade.dart';
import 'package:voyager/features/gaia/companion/gaia_search.dart';
import 'package:voyager/features/gaia/companion/gaia_stats.dart';
import 'package:voyager/features/gaia/companion/gaia_offline_icon.dart';
import 'package:voyager/features/gaia/companion/gaia_orb.dart';
import 'package:voyager/features/gaia/companion/gaia_orb_materials.dart';
import 'package:voyager/features/gaia/companion/gaia_pinned_prompt.dart';
import 'package:voyager/features/gaia/companion/gaia_tier_picker.dart';
import 'package:voyager/features/gaia/companion/gaia_routine_card.dart';
import 'package:voyager/features/gaia/companion/gaia_routine_panel.dart';
import 'package:voyager/features/gaia/companion/gaia_settings_panel.dart';
import 'package:voyager/features/gaia/companion/gaia_sidebar.dart';
import 'package:voyager/features/gaia/companion/gaia_moon.dart';
import 'package:voyager/features/gaia/companion/gaia_sky.dart';
import 'package:voyager/features/gaia/companion/gaia_spinner.dart';
import 'package:voyager/features/gaia/companion/gaia_compacting.dart';
import 'package:voyager/features/gaia/companion/gaia_starfield.dart';
import 'package:voyager/features/gaia/companion/gaia_steady_list.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';
import 'package:voyager/features/gaia/companion/gaia_tier_commands.dart';
import 'package:voyager/features/gaia/companion/gaia_text_field.dart';
import 'package:voyager/features/gaia/companion/gaia_toast.dart';
import 'package:voyager/features/gaia/companion/gaia_vanish.dart';
import 'package:voyager/features/gaia/companion/gaia_window.dart';
import 'package:voyager/features/gaia/companion/gaia_zoom.dart';
import 'package:voyager/features/gaia/gaia_keybinds.dart';
import 'package:voyager/features/gaia/gaia_pipe.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/domain/services/media_ingest.dart';
import 'package:window_manager/window_manager.dart';

/// The companion's UI (GAIA_HLD.md §3.3): the small and large floaters show
/// the whole chat, and the Gaia window adds a chat sidebar.
class GaiaApp extends StatefulWidget {
  const GaiaApp({super.key, required this.controller});

  final GaiaController controller;

  @override
  State<GaiaApp> createState() => _GaiaAppState();
}

class _GaiaAppState extends State<GaiaApp> {
  final _popups = _Popups();
  late final StreamSubscription<void> _captures;

  /// The composer's own checker (§9.5): Voyager's, on the user's words from
  /// the main instance, skipping what isn't prose in a prompt.
  final _spelling = VoyagerSpellCheckService(skipZones: gaiaComposerSkipZones);
  var _snippets = SnippetScopeData.disabled;

  GaiaController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    // The crop overlay is the chat's route turned into the overlay, so any
    // dialog or menu open over the chat would stay on top of it.
    _captures = controller.captures.listen((_) => _popups.dismiss());
    // A right-click menu is always in the app's overlay, so it would stay on
    // top of the settings panel as it opens, or of the chat as it closes.
    controller.panel.addListener(ContextMenuController.removeAny);
    controller.addListener(_onLayout);
    unawaited(loadDictionaryFromAssets().then(_spelling.updateDictionary));
    controller.textSettings.addListener(_onTextSettings);
    _onTextSettings();
  }

  /// The layout last seen, for [_onLayout].
  late var _layout = controller.layout;

  /// A dialog or menu opened in the Gaia window, from the settings panel say,
  /// is the window's: a floater summoned in its place would show it on top.
  void _onLayout() {
    final was = _layout;
    _layout = controller.layout;
    if (was == GaiaMode.window && _layout != GaiaMode.window) {
      _popups.dismiss();
    }
  }

  /// The words and snippets as they now stand; the toggles are read where
  /// they're built.
  void _onTextSettings() {
    final settings = controller.textSettings.value;
    _spelling
      ..updateCustomWords(settings.customWords)
      ..updateFlaggedWords(settings.flaggedWords);
    _snippets = SnippetScopeData(
      enabled: settings.snippetsEnabled,
      expandKey: settings.expandKey,
      index: SnippetIndex.from(settings.snippets),
    );
  }

  @override
  void dispose() {
    unawaited(_captures.cancel());
    controller.panel.removeListener(ContextMenuController.removeAny);
    controller.removeListener(_onLayout);
    controller.textSettings.removeListener(_onTextSettings);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: controller.onScreen,
      builder: (context, onScreen, child) =>
          TickerMode(enabled: onScreen, child: child!),
      child: _Ambient(
        focused: controller.focused,
        // Above the app, so its dialogs and menus see them too. The checker
        // is read from a provider by Voyager's spellcheck layers.
        child: ProviderScope(
          overrides: [
            voyagerSpellCheckServiceProvider.overrideWithValue(_spelling),
          ],
          child: ValueListenableBuilder(
            valueListenable: controller.textSettings,
            builder: (context, settings, child) => VimEnabledScope(
              enabled: settings.vim,
              child: AutocorrectEnabledScope(
                data: AutocorrectScopeData(
                  enabled: settings.autocorrect,
                  service: _spelling,
                ),
                child: SnippetEnabledScope(data: _snippets, child: child!),
              ),
            ),
            child: _app(),
          ),
        ),
      ),
    );
  }

  Widget _app() => ValueListenableBuilder(
    valueListenable: controller.accent,
    builder: (context, accent, _) => MaterialApp(
      title: 'Gaia',
      debugShowCheckedModeBanner: false,
      theme: _onGaiaSurface(Color(accent)),
      navigatorObservers: [_popups],
      // Above the Navigator, so dialogs and menus zoom with the chat, and
      // the keys work while one has focus.
      builder: (context, child) => GaiaZoom(
        level: controller.zoom,
        // The image viewer pinches its picture; dialogs and menus
        // close before anyone thinks to.
        pinchable: () => _popups.isEmpty,
        child: child!,
      ),
      home: _RunToasts(
        controller: controller,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            controller,
            controller.debug,
            controller.panel,
          ]),
          builder: (context, _) => _GaiaShell(controller: controller),
        ),
      ),
    ),
  );

  /// Voyager's dark theme with [accent], on Gaia's own surface tinted by it.
  static ThemeData _onGaiaSurface(Color accent) {
    final theme = VoyagerTheme.dark(accent: accent);
    final surface = gaiaSurface(accent);
    final colors = theme.colorScheme.copyWith(surface: surface);
    return theme.copyWith(
      scaffoldBackgroundColor: surface,
      canvasColor: surface,
      colorScheme: colors,
      dialogTheme: theme.dialogTheme.copyWith(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
      ),
      // On the menus' floating panel, after a short wait.
      tooltipTheme: theme.tooltipTheme.copyWith(
        textStyle: theme.textTheme.bodySmall?.copyWith(color: GaiaInk.dim),
        decoration: gaiaFloating(colors, radius: GaiaRadius.row),
        waitDuration: const Duration(milliseconds: 400),
      ),
      // Squared off with the composer's corners, as GaiaButton is.
      iconButtonTheme: IconButtonThemeData(
        style: theme.iconButtonTheme.style?.copyWith(
          shape: const WidgetStatePropertyAll(_chipShape),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: theme.textButtonTheme.style?.copyWith(
          shape: const WidgetStatePropertyAll(_chipShape),
        ),
      ),
    );
  }
}

/// A button's shape: square, with the composer's corners.
const _chipShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(GaiaRadius.chip)),
);

/// The routes pushed over the chat's: dialogs and menus.
class _Popups extends NavigatorObserver {
  final _routes = <Route<dynamic>>[];

  bool get isEmpty => _routes.isEmpty;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) _routes.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);

  /// Gone at once, no exit animation; whoever awaits one gets null. The
  /// right-click menu too, an overlay entry rather than a route.
  void dismiss() {
    ContextMenuController.removeAny();
    for (final route in _routes.reversed.toList()) {
      navigator!.removeRoute(route);
    }
  }
}

/// Provides [GaiaAmbient]: running while Gaia is [focused] and the cursor is
/// in its window. Above the app, so dialogs and toasts count as in it.
class _Ambient extends StatefulWidget {
  const _Ambient({required this.focused, required this.child});

  final ValueNotifier<bool> focused;
  final Widget child;

  @override
  State<_Ambient> createState() => _AmbientState();
}

class _AmbientState extends State<_Ambient> {
  var _pointerIn = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _pointerIn = true),
      onExit: (_) => setState(() => _pointerIn = false),
      child: ValueListenableBuilder(
        valueListenable: widget.focused,
        builder: (context, focused, child) => GaiaAmbient(
          running:
              focused &&
              _pointerIn &&
              !(MediaQuery.maybeDisableAnimationsOf(context) ?? false),
          child: child!,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Shows Gaia's toast for each run the controller says finished while Gaia
/// was on screen. Clicked, it opens that chat.
class _RunToasts extends StatefulWidget {
  const _RunToasts({required this.controller, required this.child});

  final GaiaController controller;
  final Widget child;

  @override
  State<_RunToasts> createState() => _RunToastsState();
}

class _RunToastsState extends State<_RunToasts> {
  late final StreamSubscription<GaiaRunToast> _toasts;
  late final StreamSubscription<({GaiaRunToast toast, String btwId})>
  _btwToasts;
  late final StreamSubscription<
    ({GaiaRunToast toast, Future<void> Function() undo})
  >
  _undoToasts;
  late final StreamSubscription<GaiaRunToast> _tidyToasts;

  @override
  void initState() {
    super.initState();
    _toasts = widget.controller.toasts.listen(_show);
    _btwToasts = widget.controller.btwToasts.listen(
      (toast) => _show(toast.toast, btwId: toast.btwId),
    );
    _undoToasts = widget.controller.undoToasts.listen(
      (toast) => _show(toast.toast, undo: toast.undo),
    );
    _tidyToasts = widget.controller.tidyToasts.listen((toast) {
      if (!mounted) return;
      showGaiaToast(
        context,
        mark: toast.error ? GaiaToastMark.error : GaiaToastMark.done,
        title: toast.title,
        body: toast.body,
        onTap: () => unawaited(widget.controller.openInbox()),
        lingers: true,
      );
    });
  }

  @override
  void dispose() {
    unawaited(_toasts.cancel());
    unawaited(_btwToasts.cancel());
    unawaited(_undoToasts.cancel());
    unawaited(_tidyToasts.cancel());
    super.dispose();
  }

  /// With [btwId], a side question's, which a click opens; with [undo], one
  /// with an Undo button.
  void _show(
    GaiaRunToast toast, {
    String? btwId,
    Future<void> Function()? undo,
  }) {
    if (!mounted) return;
    showGaiaToast(
      context,
      mark: toast.error
          ? GaiaToastMark.error
          : toast.question
          ? GaiaToastMark.question
          : GaiaToastMark.done,
      title: toast.title,
      body: toast.body,
      onTap: toast.chatId.isEmpty
          ? null
          : btwId != null
          ? () => widget.controller.revealBtw(toast.chatId, btwId)
          : () => widget.controller.selectChat(toast.chatId),
      onUndo: undo == null ? null : () => unawaited(undo()),
    );
    // A run's toast, not the UI's own, into Voyager's notification history.
    widget.controller.toastShown(toast.title, toast.body);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A floater's: no sidebar, so its chat starts at the window's edge.
final _noSidebar = ValueNotifier(0.0);

class _GaiaShell extends StatefulWidget {
  const _GaiaShell({required this.controller});

  final GaiaController controller;

  @override
  State<_GaiaShell> createState() => _GaiaShellState();
}

class _GaiaShellState extends State<_GaiaShell> {
  GaiaController get controller => widget.controller;

  /// What the window showed before the crop overlay, kept under it.
  var _underCrop = GaiaMode.small;

  @override
  Widget build(BuildContext context) {
    final capture = controller.layout == GaiaMode.overlay
        ? controller.cropping
        : null;
    if (capture == null) _underCrop = controller.layout;
    return Stack(
      children: [
        _UnderCrop(
          hidden: capture != null,
          onBack: controller.focusComposer,
          child: _content(
            context,
            capture == null ? controller.layout : _underCrop,
          ),
        ),
        if (capture != null)
          Positioned.fill(
            // A Material for its hint's text style, as the chat's Scaffold
            // gives.
            child: Material(
              type: MaterialType.transparency,
              child: GaiaCropOverlay(
                key: ValueKey(capture.path),
                path: capture.path,
                pixelWidth: capture.frame.width,
                onDone: controller.finishCrop,
              ),
            ),
          ),
      ],
    );
  }

  Widget _content(BuildContext context, GaiaMode layout) {
    gaiaToastLeft = layout == GaiaMode.window
        ? controller.sidebar.edge
        : _noSidebar;
    if (layout == GaiaMode.pickUp) {
      return _PickUpPill(controller: controller);
    }
    // A routine run's side panel (GAIA_ROUTINES_HLD.md §11).
    if (layout == GaiaMode.panel) {
      return Scaffold(body: GaiaRoutinePanel(controller: controller));
    }
    final floater = layout != GaiaMode.window;
    // In the Gaia window, floating over the dimmed sidebar and chat
    // (GAIA_SETTINGS_HLD.md §2.2), which are kept as they were underneath.
    final panelShown = !floater && controller.panel.open;
    // An Ask Gaia chat or a review card's source chat is the current chat,
    // shown in the panel: the one under it isn't built meanwhile, so there's
    // only ever one (§2.2).
    final source = panelShown && controller.showingSource != null;
    final asking = source || (panelShown && controller.asking != null);
    // The sidebar layout's, set as it builds, for Ctrl+B.
    VoidCallback? toggleSidebar;
    Widget chat({bool sidebarShown = false, VoidCallback? toggleSidebar}) =>
        Column(
          children: [
            _Header(
              controller: controller,
              sidebarShown: sidebarShown,
              toggleSidebar: toggleSidebar,
            ),
            const Divider(height: 1),
            Expanded(
              child: asking
                  ? const SizedBox.shrink()
                  : _ChatColumn(controller: controller),
            ),
          ],
        );
    return CallbackShortcuts(
      bindings: {
        // A text box eats Esc, so it never closes the floater from inside
        // one, whatever Vim's mode.
        if (floater)
          const SingleActivator(LogicalKeyboardKey.escape): () {
            final focused = FocusManager.instance.primaryFocus?.context;
            if (focused?.findAncestorStateOfType<EditableTextState>() == null) {
              controller.dismiss();
            }
          },
        // The chat's, so not while it's under the panel.
        if (!panelShown) ...{
          GaiaFixedKey.newChat.activator: controller.newChat,
          GaiaFixedKey.draftToNewChat.activator: controller.moveDraftToNewChat,
        },
        GaiaFixedKey.search.activator: () =>
            showGaiaSearch(context, controller),
        if (!floater && !panelShown)
          GaiaFixedKey.sidebar.activator: () => toggleSidebar?.call(),
        GaiaFixedKey.debugMenu.activator: () =>
            showGaiaDebugMenu(context, controller),
        if (parseGaiaCombo(
              gaiaComboFor(GaiaKeybind.settings, controller.keybinds),
            )
            case final combo?)
          combo.activator: () => unawaited(controller.togglePanel()),
      },
      // Focus leaving a text box lands here, under the bindings, so Esc
      // still reaches them with nothing focused.
      child: FocusScope(
        onKeyEvent: (_, event) {
          // The chat's keys are the chat's, not the panel's over it.
          if (panelShown) return KeyEventResult.ignored;
          final card = _cardKey(controller, event);
          if (card == KeyEventResult.handled) return card;
          return _typeToComposer(controller, event);
        },
        child: _ClickToComposer(
          controller: controller,
          child: Scaffold(
            body: Stack(
              children: [
                // Behind the whole window, so the sidebar coming, going or
                // resizing covers stars rather than moving them.
                Positioned.fill(
                  child: GaiaStarfield(
                    active: controller.skyActive,
                    // Turning on as the sky did, once it has gone.
                    rotation: controller.debug.skyRotation,
                    maxStepMove: controller.debug.starStep,
                    // Below the header and its divider.
                    top: kGaiaHeaderHeight + 1,
                    left: floater ? null : controller.sidebar.edge,
                    placing: controller.debug.placeStars,
                    under: controller.scrolledUnder,
                    moonlight: () => gaiaMoonlight(
                      controller.debug.skyMoon,
                      controller.debug.skyMoonPhase,
                      controller.debug.skyMoonHour,
                    ),
                    child: GaiaSky(
                      active: controller.skyActive,
                      shown:
                          controller.messages.isEmpty &&
                          controller.messagesLoaded,
                      // Anything else, like opening another chat, fades
                      // the sky out instead.
                      sent: controller.justSent,
                      rotation: controller.debug.skyRotation,
                      restRate: controller.debug.skyRestRate,
                      stars: controller.debug.skyStars,
                      twinkle: controller.debug.skyTwinkle,
                      sparkles: controller.debug.skySparkles,
                      traceSpeed: controller.debug.skyTraceSpeed,
                      figures: controller.debug.skyFigures,
                      eventInterval: controller.debug.skyEventInterval,
                      aurora: controller.debug.skyAurora,
                      auroraExit: controller.debug.skyAuroraExit,
                      auroraDrift: controller.debug.skyAuroraDrift,
                      rareAurora: controller.debug.skyRareAurora,
                      rareColours: controller.debug.skyRareColours,
                      shower: controller.debug.skyShower,
                      moon: controller.debug.skyMoon,
                      moonPhase: controller.debug.skyMoonPhase,
                      moonHour: controller.debug.skyMoonHour,
                      moonModel: controller.debug.skyMoonModel,
                      moonPlace: controller.debug.skyMoonPlace,
                      satellite: controller.debug.skySatellite,
                      exit: controller.debug.skyExit,
                      plainBlink: controller.debug.skyPlainBlink,
                      exitTime: controller.debug.skyExitTime,
                      exitTest: controller.debug.skyExitTest,
                      burstTest: controller.debug.skyBurstTest,
                      satelliteTest: controller.debug.skySatelliteTest,
                      cometTest: controller.debug.skyCometTest,
                      cometLook: controller.debug.skyComet,
                      cometHead: controller.debug.skyCometHead,
                      top: kGaiaHeaderHeight + 1,
                      left: floater ? null : controller.sidebar.edge,
                      // Nothing counts in dummy mode, which the sky tour
                      // turns on too (GAIA_STATS_HLD.md §3.1).
                      onSighting: controller.debug.dummyMode
                          ? null
                          : controller.noteSighting,
                      // An overlay of its own, so what floats over the chat
                      // from the nearest one (the palette, the side
                      // questions, open notches, tooltips) stays under the
                      // panel.
                      child: Overlay.wrap(
                        child: floater
                            ? chat()
                            // Left as it is under the panel, for when it closes.
                            : ExcludeFocus(
                                excluding: panelShown,
                                child: GaiaSidebarLayout(
                                  sidebar: controller.sidebar,
                                  // A Material, which the sidebar's
                                  // buttons paint their ink on.
                                  side: Material(
                                    color: Theme.of(
                                      context,
                                    ).scaffoldBackgroundColor,
                                    child: _Sidebar(controller: controller),
                                  ),
                                  chat: (shown, toggle) {
                                    toggleSidebar = toggle;
                                    return chat(
                                      sidebarShown: shown,
                                      toggleSidebar: toggle,
                                    );
                                  },
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: _PanelReveal(
                    shown: panelShown,
                    builder: (shown) => _PanelCard(
                      controller: controller,
                      shown: shown,
                      askChat: asking
                          ? _ChatColumn(
                              controller: controller,
                              readOnly: source,
                            )
                          : null,
                    ),
                  ),
                ),
                if (controller.debug.animPanel)
                  Positioned(
                    top: kGaiaHeaderHeight + 12,
                    // Beside the sky panel, 328 wide, which may be open too.
                    right: controller.debug.skyPanel ? 12 + 328 + 12 : 12,
                    child: GaiaAnimPanel(debug: controller.debug),
                  ),
                if (controller.debug.skyPanel)
                  Positioned(
                    top: kGaiaHeaderHeight + 12,
                    right: 12,
                    // Kept within the window, scrolling past its foot.
                    bottom: 12,
                    child: Align(
                      alignment: Alignment.topRight,
                      child: GaiaSkyPanel(
                        debug: controller.debug,
                        onTour: () => unawaited(controller.playSkyTour()),
                      ),
                    ),
                  ),
                if (controller.debug.showFps)
                  Positioned(
                    // Above the composer, clear of the toasts below the header.
                    bottom: 102,
                    right: 12,
                    child: IgnorePointer(
                      child: FpsCounterCard(monitor: controller.debug.fps),
                    ),
                  )
                else if (controller.debug.fpsAlertShown)
                  Positioned(
                    bottom: 102,
                    right: 12,
                    child: Stack(
                      children: [
                        FpsCounterCard(monitor: controller.debug.fps),
                        Positioned(
                          top: 2,
                          right: 2,
                          child: IconButton(
                            icon: const Icon(Icons.close),
                            iconSize: 14,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 22,
                              height: 22,
                            ),
                            tooltip: 'Close',
                            onPressed: controller.debug.closeFpsAlert,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// [child] while [hidden], kept built under the crop overlay as it was:
/// at its size before the overlay, so neither its build nor its layout is
/// done again. Built afresh after each crop, a long reply full of equations
/// took a second or more to come back. [onBack] as the overlay goes, whose
/// focus it took.
class _UnderCrop extends StatefulWidget {
  const _UnderCrop({
    required this.hidden,
    required this.onBack,
    required this.child,
  });

  final bool hidden;
  final VoidCallback onBack;
  final Widget child;

  @override
  State<_UnderCrop> createState() => _UnderCropState();
}

class _UnderCropState extends State<_UnderCrop> {
  Size? _size;

  @override
  void didUpdateWidget(_UnderCrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hidden && !widget.hidden) {
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onBack());
    }
  }

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: widget.hidden,
    child: TickerMode(
      enabled: !widget.hidden,
      child: ExcludeFocus(
        excluding: widget.hidden,
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (!widget.hidden || _size == null) _size = constraints.biggest;
            final size = _size!;
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(size: size),
              child: SizedBox.fromSize(size: size, child: widget.child),
            );
          },
        ),
      ),
    ),
  );
}

/// The settings panel (GAIA_SETTINGS_HLD.md §2.2), floating over the dimmed
/// Gaia window: its tabs and its own ×, so the window's × above it isn't
/// taken for the panel's. A click on the dimmed window around it closes it.
/// The settings panel while [shown], coming in over the chat and going: what
/// [builder] makes of how far in it is. Going, it's what it was as it left,
/// and clicks go through it.
class _PanelReveal extends StatefulWidget {
  const _PanelReveal({required this.shown, required this.builder});

  final bool shown;
  final Widget Function(Animation<double> shown) builder;

  @override
  State<_PanelReveal> createState() => _PanelRevealState();
}

class _PanelRevealState extends State<_PanelReveal>
    with SingleTickerProviderStateMixin {
  late final _shown =
      AnimationController(
        vsync: this,
        duration: GaiaMotion.move,
        reverseDuration: GaiaMotion.quick,
        value: widget.shown ? 1 : 0,
      )..addStatusListener((status) {
        if (status == AnimationStatus.dismissed && mounted) setState(() {});
      });
  late final _curve = CurvedAnimation(
    parent: _shown,
    curve: GaiaMotion.curve,
    reverseCurve: Curves.easeInCubic,
  );
  Widget? _last;

  @override
  void didUpdateWidget(_PanelReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.shown == oldWidget.shown) return;
    if (widget.shown) {
      _shown.forward();
    } else {
      _shown.reverse();
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.shown) {
      _last = widget.builder(_curve);
    } else if (_shown.isDismissed) {
      _last = null;
    }
    final last = _last;
    if (last == null) return const SizedBox.shrink();
    return IgnorePointer(ignoring: !widget.shown, child: last);
  }
}

class _PanelCard extends StatelessWidget {
  const _PanelCard({
    required this.controller,
    required this.shown,
    required this.askChat,
  });

  final GaiaController controller;

  /// How far in it is: the backdrop fades, the panel fades as it grows a
  /// little to its size.
  final Animation<double> shown;
  final Widget? askChat;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: FadeTransition(
          opacity: shown,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: controller.closePanel,
            child: const ColoredBox(color: Color(0x99000000)),
          ),
        ),
      ),
      Positioned.fill(
        child: FadeTransition(
          opacity: shown,
          child: ScaleTransition(
            scale: Tween(begin: 0.97, end: 1.0).animate(shown),
            // Its own layer, so it isn't painted again at each new scale.
            child: RepaintBoundary(
              child: Padding(
                // Below the window's header, dimmed with the rest.
                padding: const EdgeInsets.fromLTRB(
                  40,
                  kGaiaHeaderHeight + 9,
                  40,
                  16,
                ),
                child: Container(
                  // The tabs' row in the body's colour, not the rim's darker one.
                  decoration: gaiaFloating(
                    Theme.of(context).colorScheme,
                    radius: GaiaRadius.panel,
                  ).copyWith(color: Theme.of(context).scaffoldBackgroundColor),
                  clipBehavior: Clip.antiAlias,
                  child: LayoutBuilder(
                    builder: (context, constraints) => Column(
                      children: [
                        // The window still moves by its top edge.
                        _DragArea(
                          floater: false,
                          fullScreen: controller.fullScreen,
                          child: SizedBox(
                            height: kGaiaHeaderHeight,
                            child: Row(
                              children: [
                                const SizedBox(width: 12),
                                Expanded(
                                  child: GaiaPanelTabs(
                                    controller: controller,
                                    width: constraints.maxWidth,
                                    start: 12,
                                  ),
                                ),
                                Tooltip(
                                  message: 'Close settings (Esc)',
                                  child: GaiaButton(
                                    icon: Icons.close,
                                    size: 34,
                                    onPressed: controller.closePanel,
                                  ),
                                ),
                                const SizedBox(width: 12),
                              ],
                            ),
                          ),
                        ),
                        const Divider(height: 1),
                        Expanded(
                          child: GaiaSettingsPanelView(
                            controller: controller,
                            askChat: askChat,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

/// The current chat's messages over its composer: the chat in the Gaia
/// window and the floaters, or an Ask Gaia chat in the settings panel
/// (GAIA_SETTINGS_HLD.md §7.2). Only one is ever built.
class _ChatColumn extends StatelessWidget {
  const _ChatColumn({required this.controller, this.readOnly = false});

  final GaiaController controller;

  /// A review card's source chat (§6.2): its messages alone, with nothing
  /// that writes to it.
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    // Built once out here, so a scroll's rebuild of the chat body around
    // them leaves them be. Also rebuilt alone as a reply's text streams in.
    final messages = ValueListenableBuilder(
      valueListenable: controller.streamed,
      builder: (context, _, _) => _Messages(
        messages: controller.messages,
        imageFile: controller.imageFile,
        uploading: controller.uploadingImages,
        tier: controller.nextTier,
        running: controller.currentRunning,
        onEdit: (message) => _editMessage(context, controller, message),
        onAttach: controller.attachMessage,
        controller: controller,
        readOnly: readOnly,
      ),
    );
    if (readOnly) return messages;
    final composer = _Composer(controller: controller);
    // The composer's chips float over the messages' foot.
    return ValueListenableBuilder(
      valueListenable: controller.scrolledUnder,
      builder: (context, under, _) => GaiaChatBody(
        messages: messages,
        composer: composer,
        halo: Theme.of(context).scaffoldBackgroundColor,
        haloFade: kGaiaChatFade,
        haloShown: under.composer,
      ),
    );
  }
}

/// A plain click anywhere in Gaia, on the chat or a card, a button or the
/// sidebar, gives the composer the focus, so its keys work from there. Not
/// a click into another text box, which keeps it, nor one that opened a
/// menu or a dialog; and not a drag, a double or triple click or a
/// Shift+click, which select the chat's text, and would lose it with the
/// focus.
class _ClickToComposer extends StatefulWidget {
  const _ClickToComposer({required this.controller, required this.child});

  final GaiaController controller;
  final Widget child;

  @override
  State<_ClickToComposer> createState() => _ClickToComposerState();
}

class _ClickToComposerState extends State<_ClickToComposer> {
  /// Where the click in progress went down; null for one that doesn't count.
  Offset? _down;

  /// The last click's release, for telling a double click.
  ({Duration at, Offset where})? _lastUp;

  /// The composer taking the focus, once the click turns out not to be a
  /// double click's first: the second and third clicks select without taking
  /// the focus back, so Ctrl+C would go to the composer.
  Timer? _pending;

  @override
  void dispose() {
    _pending?.cancel();
    // A click still in progress lets the composer's edge go; not while the
    // tree is torn down, which the edge's rebuild would be.
    final clickPending = widget.controller.clickPending;
    if (clickPending.value) scheduleMicrotask(() => clickPending.value = false);
    super.dispose();
  }

  void _onDown(PointerDownEvent event) {
    _pending?.cancel();
    final last = _lastUp;
    final repeat =
        last != null &&
        event.timeStamp - last.at < kDoubleTapTimeout &&
        (event.position - last.where).distance < kDoubleTapSlop;
    _down =
        event.buttons == kPrimaryButton &&
            !repeat &&
            !HardwareKeyboard.instance.isShiftPressed
        ? event.position
        : null;
    widget.controller.clickPending.value = _down != null;
  }

  void _release() => widget.controller.clickPending.value = false;

  void _onUp(PointerUpEvent event) {
    final down = _down;
    _down = null;
    _lastUp = (at: event.timeStamp, where: event.position);
    if (down == null ||
        (event.position - down).distance > computeHitSlop(event.kind, null)) {
      _release();
      return;
    }
    // A click into another text box keeps the focus it took.
    if (_inTextField()) _release();
    // After the click's own tap, which may open a menu or focus a field, and
    // after the time a second click would have come in.
    _pending = Timer(kDoubleTapTimeout, () {
      // Once the focus is back, if it comes: the summon, and the focus it
      // asks for, each land a microtask later.
      Timer.run(_release);
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      // The settings panel keeps its own focus; the composer's under it.
      if (widget.controller.panel.open &&
          widget.controller.layout == GaiaMode.window) {
        return;
      }
      if (_inTextField() || _inBtwDock()) return;
      widget.controller.focusComposer();
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onDown,
    onPointerUp: _onUp,
    onPointerCancel: (_) {
      _down = null;
      _release();
    },
    child: widget.child,
  );
}

/// Pick-up mode's indicator (§15.3), at the top of the screen while the
/// user selects something: F again takes it, Esc or the button cancels.
class _PickUpPill extends StatelessWidget {
  const _PickUpPill({required this.controller});

  final GaiaController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final combo = gaiaComboFor(GaiaKeybind.pickUp, controller.keybinds);
    return Scaffold(
      body: _DragArea(
        floater: true,
        child: Row(
          children: [
            const SizedBox(width: 14),
            const GaiaSpinner(size: 20, label: 'Picking up'),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                combo.isEmpty
                    ? 'Selecting… press pick-up again, or Esc'
                    : 'Selecting… press $combo to bring it to Gaia',
                style: theme.textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Tooltip(
              message: 'Cancel (Esc)',
              child: GaiaButton(
                icon: Icons.close,
                onPressed: controller.cancelPickUp,
                size: 28,
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

/// A project menu's Set folder… (GAIA_PROJECTS_HLD.md §4): picks its folder
/// on this device, the one it has here as the detail.
GaiaMenuItem _setFolderItem(GaiaController controller, GaiaProject project) =>
    GaiaMenuItem(
      label: 'Set folder…',
      icon: Icons.folder_open_outlined,
      detail: controller.projectFolder(project.id),
      onPressed: () async {
        final path = await pickFolder(title: 'Folder for ${project.name}');
        if (path != null) await controller.setProjectFolder(project.id, path);
      },
    );

/// A project menu's Remove folder (GAIA_PROJECTS_HLD.md §4): unbinds its
/// folder on this device, leaving the folder on disk; null with none here.
GaiaMenuItem? _removeFolderItem(
  GaiaController controller,
  GaiaProject project,
) => controller.projectFolder(project.id) == null
    ? null
    : GaiaMenuItem(
        label: 'Remove folder',
        icon: Icons.folder_off_outlined,
        onPressed: () => controller.setProjectFolder(project.id, null),
      );

/// New chat's buttons: with Shift held, the draft goes with it.
void _newChat(GaiaController controller) =>
    HardwareKeyboard.instance.isShiftPressed
    ? controller.moveDraftToNewChat()
    : controller.newChat();

class _Header extends StatelessWidget {
  const _Header({
    required this.controller,
    required this.sidebarShown,
    required this.toggleSidebar,
  });

  final GaiaController controller;
  final bool sidebarShown;

  /// Null in the floaters, which have no sidebar.
  final VoidCallback? toggleSidebar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The CLI the next message runs on.
    final adapter = controller.agentFor(controller.nextTier)?.adapter;
    final cli = kGaiaClis[adapter];
    final version = controller.cliVersions[adapter];
    final chip = !controller.cliChecked || cli == null
        ? null
        : version == null
        ? '${cli.name} not found'
        : isVersionInRange(version, cli.tested) ||
              !controller.unreadableClis.contains(adapter)
        ? null
        : 'Untested ${cli.name} ${version.$1}.${version.$2}.${version.$3}';
    final inbox = controller.inboxCount >= controller.memoryAlertAt;
    final temporary =
        controller.currentChat?.temporary ?? controller.draftTemporary;
    final floater = controller.layout != GaiaMode.window;
    final project = controller.project(
      controller.currentChatId == null
          ? controller.newChatProject
          : controller.currentChat?.projectId,
    );
    return _DragArea(
      floater: floater,
      fullScreen: controller.fullScreen,
      // Over the stars, as the sidebar is: one drifting behind the title
      // reads as a stray full stop in it.
      child: Container(
        color: theme.scaffoldBackgroundColor,
        height: kGaiaHeaderHeight,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Narrow, as zoomed in or beside the sidebar: the chips' icons
            // alone. Two need more room than one.
            final iconChips =
                constraints.maxWidth < (inbox && chip != null ? 760 : 560);
            return Row(
              children: [
                if (toggleSidebar case final toggle?) ...[
                  const SizedBox(width: 12),
                  Tooltip(
                    message: 'Toggle sidebar (Ctrl+B)',
                    child: GaiaButton(
                      icon: Icons.view_sidebar_outlined,
                      size: 34,
                      onPressed: toggle,
                    ),
                  ),
                  const SizedBox(width: 10),
                ] else
                  const SizedBox(width: 16),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) => Row(
                      children: [
                        if (project != null || controller.projects.isNotEmpty)
                          _ProjectCrumb(
                            controller: controller,
                            project: project,
                            // Narrow, as in the floaters: the icon alone.
                            // Temporary's icon needs room too.
                            compact:
                                constraints.maxWidth < (temporary ? 320 : 240),
                          ),
                        Flexible(child: _ChatSwitcher(controller: controller)),
                        // A click makes it an ordinary chat, as /temp
                        // does (GAIA_TEMP_HLD.md §4). Narrow, as in the
                        // floaters: the icon alone. In a new chat, after
                        // /temp, it stands for what the first send makes
                        // (§3.2).
                        if (temporary) ...[
                          const SizedBox(width: 8),
                          GaiaButton(
                            icon: Icons.hourglass_empty,
                            label: constraints.maxWidth < 420
                                ? null
                                : 'Temporary',
                            size: 28,
                            padding: 10,
                            iconSize: 14,
                            tooltip: controller.currentChat == null
                                ? constraints.maxWidth < 420
                                      ? 'Temporary: turn off'
                                      : 'Turn off temporary'
                                : constraints.maxWidth < 420
                                ? 'Temporary: keep this chat'
                                : 'Keep this chat',
                            onPressed: () async {
                              // A new chat's turns off silently: there's no chat
                              // yet for the note to speak of.
                              final fresh = controller.currentChat == null;
                              final List<String>? thrown;
                              try {
                                thrown = await controller.toggleTemporary();
                              } on GaiaPipeException catch (error) {
                                if (!context.mounted) return;
                                showGaiaToast(
                                  context,
                                  mark: GaiaToastMark.error,
                                  title: 'Temporary chat not changed',
                                  body: '$error',
                                );
                                return;
                              }
                              if (fresh) return;
                              final note = controller.temporaryNote(thrown);
                              if (!context.mounted) return;
                              showGaiaToast(
                                context,
                                mark: GaiaToastMark.done,
                                title: note.title,
                                body: note.body,
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (controller.connectivity case final connectivity?)
                  ListenableBuilder(
                    listenable: connectivity,
                    builder: (context, _) => connectivity.isOnline
                        ? const SizedBox.shrink()
                        : GaiaOfflineIcon(
                            cli: cli?.name,
                            retrying: connectivity.isRetrying,
                            onRetry: () => unawaited(connectivity.retryNow()),
                          ),
                  ),
                if (inbox) ...[
                  _InboxChip(
                    count: controller.inboxCount,
                    compact: iconChips,
                    onTap: () => unawaited(controller.openInbox()),
                  ),
                  SizedBox(width: iconChips ? 4 : 10),
                ],
                if (chip != null) ...[
                  // A warning, in the status lines' rose, in a context chip's
                  // shape.
                  Tooltip(
                    message: iconChips ? chip : '',
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: iconChips ? 4 : 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: kGaiaStatusRose.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(GaiaRadius.chip),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.warning_amber,
                            size: 12,
                            color: kGaiaStatusRose,
                          ),
                          if (!iconChips) ...[
                            const SizedBox(width: 4),
                            Text(
                              chip,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: kGaiaStatusRose,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  SizedBox(width: iconChips ? 4 : 10),
                ],
                // The sidebar's New chat, when there's no sidebar.
                if (!sidebarShown) ...[
                  GaiaButton(
                    icon: Icons.add,
                    size: 32,
                    onPressed: () => _newChat(controller),
                  ),
                  const SizedBox(width: 10),
                ],
                if (floater) ...[
                  Tooltip(
                    message:
                        'Settings in the Gaia window '
                        '(${gaiaComboFor(GaiaKeybind.settings, controller.keybinds)})',
                    child: GaiaButton(
                      icon: Icons.settings_outlined,
                      size: 32,
                      onPressed: () => unawaited(controller.openPanel()),
                    ),
                  ),
                  const SizedBox(width: 10),
                  GaiaButton(
                    icon: Icons.open_in_full,
                    size: 32,
                    onPressed: controller.openWindow,
                  ),
                  const SizedBox(width: 10),
                ],
                if (!floater) _WindowButtons(controller: controller),
                GaiaButton(
                  icon: Icons.close,
                  size: 34,
                  onPressed: controller.dismiss,
                ),
                const SizedBox(width: 12),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The header's inbox alert (GAIA_SETTINGS_HLD.md §5.5): how many memories
/// wait for a decision, once there are at least the number set. The
/// untested-CLI chip's shape, in gold rather than rose, as it isn't urgent.
/// A click opens the settings panel's Memories tab, in the Gaia window.
/// [compact] shows the icon alone.
class _InboxChip extends StatelessWidget {
  const _InboxChip({
    required this.count,
    required this.compact,
    required this.onTap,
  });

  final int count;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gold = theme.brightness == Brightness.light
        ? kGaiaAstralGoldOnLight
        : kGaiaAstralGold;
    final label = count == 1
        ? '1 memory to review'
        : '$count memories to review';
    final chip = Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 8, vertical: 3),
      decoration: BoxDecoration(
        color: gold.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(GaiaRadius.chip),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.inbox_outlined, size: 12, color: gold),
          if (!compact) ...[
            const SizedBox(width: 4),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(color: gold),
            ),
          ],
        ],
      ),
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Tooltip(
        message: compact ? label : '',
        child: GestureDetector(onTap: onTap, child: chip),
      ),
    );
  }
}

/// Between the header's title or crumb and the menu it opens.
const _titleMenuGap = 6.0;

/// The chat's project before its title in the header (GAIA_PROJECTS_HLD.md
/// §7.2), "Trip › title" with the folder and name in the accent, the folder
/// crossed out and saying "no folder" when the project has none, or "no
/// folder here" when it's on other devices only; with no project, a dimmed
/// folder. A click opens
/// the move, then the project's New chat and Set folder…; the sidebar's menu
/// has the rest. A new chat's moves change the project its first send goes
/// in. [compact] shows the folder alone. A click while the menu is open just
/// closes it.
class _ProjectCrumb extends StatefulWidget {
  const _ProjectCrumb({
    required this.controller,
    required this.project,
    required this.compact,
  });

  final GaiaController controller;
  final GaiaProject? project;
  final bool compact;

  @override
  State<_ProjectCrumb> createState() => _ProjectCrumbState();
}

class _ProjectCrumbState extends State<_ProjectCrumb> {
  ContextMenuController? _menu;

  /// Whether the menu was open as the click went down, before the click
  /// outside it closed it.
  var _wasOpen = false;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final project = widget.project;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final accent = theme.colorScheme.primary;
    final noFolder =
        project == null || controller.projectFolder(project.id) != null
        ? ''
        : project.folderPaths.isEmpty
        ? ' · no folder'
        : ' · no folder here';
    final chatId = controller.currentChatId;
    void move(String? projectId) => chatId == null
        ? controller.pickNewChatProject(projectId)
        : unawaited(controller.moveChat(chatId, projectId));
    return Tooltip(
      message: project == null ? 'Add to project' : '${project.name}$noFolder',
      child: Listener(
        onPointerDown: (_) => _wasOpen = _menu?.isShown ?? false,
        child: GestureDetector(
          onTapUp: (details) {
            if (_wasOpen) return;
            // Under the crumb, not over it.
            final crumb = context.findRenderObject()! as RenderBox;
            _menu = showGaiaMenu(
              context,
              crumb.localToGlobal(Offset(0, crumb.size.height + _titleMenuGap)),
              drops: true,
              [
                for (final other in gaiaProjectsListed(
                  controller.chats,
                  controller.projects,
                ))
                  if (other.id != project?.id)
                    GaiaMenuItem(
                      label: 'Move to ',
                      accented: other.name,
                      icon: Icons.folder_outlined,
                      onPressed: () => move(other.id),
                    ),
                if (project != null) ...[
                  GaiaMenuItem(
                    label: 'Remove from project',
                    icon: Icons.folder_off_outlined,
                    onPressed: () => move(null),
                  ),
                  if (chatId != null)
                    GaiaMenuItem(
                      label: 'New chat in project',
                      icon: Icons.add,
                      onPressed: () {
                        controller.newChatIn(project.id);
                        controller.focusComposer();
                      },
                    ),
                  _setFolderItem(controller, project),
                  ?_removeFolderItem(controller, project),
                ],
              ],
            );
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    noFolder.isEmpty
                        ? Icons.folder_outlined
                        : Icons.folder_off_outlined,
                    size: 16,
                    color: project == null ? muted.withAlpha(110) : accent,
                  ),
                  if (project != null && !widget.compact) ...[
                    const SizedBox(width: 4),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              project.name,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: accent,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          // Its own text: on the name's baseline, being
                          // smaller, it sat lower than the › beside it.
                          if (noFolder.isNotEmpty)
                            Text(
                              noFolder,
                              style: GaiaType.label.copyWith(
                                color: GaiaInk.faint,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 16, color: muted),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The chat's title in the header: a click opens the most recent other
/// chats to switch to, then Search. A click
/// while the menu is open just closes it.
class _ChatSwitcher extends StatefulWidget {
  const _ChatSwitcher({required this.controller});

  final GaiaController controller;

  @override
  State<_ChatSwitcher> createState() => _ChatSwitcherState();
}

class _ChatSwitcherState extends State<_ChatSwitcher> {
  /// How many chats the menu lists; Search finds the rest.
  static const _shown = 8;

  ContextMenuController? _menu;

  /// Whether the menu was open as the click went down, before the click
  /// outside it closed it.
  var _wasOpen = false;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    return Listener(
      onPointerDown: (_) => _wasOpen = _menu?.isShown ?? false,
      child: GestureDetector(
        onTapUp: (details) {
          if (_wasOpen) return;
          final recent = [
            for (final chat in controller.chats)
              if (chat.id != controller.currentChatId && !chat.archived) chat,
          ]..sort((a, b) => b.lastMessageAt.compareTo(a.lastMessageAt));
          // Under the title, not over it.
          final title = context.findRenderObject()! as RenderBox;
          _menu = showGaiaMenu(
            context,
            title.localToGlobal(Offset(0, title.size.height + _titleMenuGap)),
            drops: true,
            [
              for (final chat in recent.take(_shown))
                GaiaMenuItem(
                  label: chat.title,
                  icon: Icons.chat_bubble_outline,
                  onPressed: () => unawaited(controller.selectChat(chat.id)),
                ),
              GaiaMenuItem(
                label: 'Search chats',
                icon: Icons.search,
                shortcut: 'Ctrl+F',
                onPressed: () => showGaiaSearch(context, controller),
              ),
            ],
          );
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  controller.currentChat?.title ?? 'New chat',
                  style: theme.textTheme.titleSmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(
                Icons.expand_more,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Drags the window by its header. A double click does nothing; the
/// Maximize button is how the window grows. A full-screen window stays put.
class _DragArea extends StatelessWidget {
  const _DragArea({
    required this.floater,
    this.fullScreen = false,
    required this.child,
  });

  final bool floater;
  final bool fullScreen;
  final Widget child;

  @override
  Widget build(BuildContext context) => fullScreen && !floater
      ? child
      : GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanStart: (_) => windowManager.startDragging(),
          child: child,
        );
}

/// The Gaia window's Minimize and Maximize or Restore, beside its close.
/// The floaters have neither.
class _WindowButtons extends StatefulWidget {
  const _WindowButtons({required this.controller});

  final GaiaController controller;

  @override
  State<_WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<_WindowButtons> with WindowListener {
  var _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.isMaximized().then((maximized) {
      if (mounted) setState(() => _maximized = maximized);
    });
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);

  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  Widget build(BuildContext context) {
    final fullScreen = widget.controller.fullScreen;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GaiaButton(
          icon: Icons.remove,
          size: 34,
          onPressed: windowManager.minimize,
        ),
        const SizedBox(width: 10),
        GaiaButton(
          icon: fullScreen || _maximized
              ? Icons.filter_none
              : Icons.crop_square,
          size: 34,
          onPressed: fullScreen
              ? widget.controller.leaveFullScreen
              : _maximized
              ? windowManager.unmaximize
              : windowManager.maximize,
        ),
        const SizedBox(width: 10),
      ],
    );
  }
}

class _Sidebar extends StatefulWidget {
  const _Sidebar({required this.controller});

  final GaiaController controller;

  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  /// Each chat's tile as last built. Every change to Gaia rebuilds the
  /// sidebar, and its tiles are costly to build: one whose chat, selection
  /// and spinner haven't changed is given back as it was, which Flutter
  /// skips.
  final _tiles =
      <
        String,
        ({
          GaiaChat chat,
          bool selected,
          bool picked,
          bool running,
          bool? open,
          Widget tile,
        })
      >{};

  /// Each chat's and project's row, by `chat <id>` or `project <id>`: a
  /// row dragged is taken out of its list and put back on the drop, and
  /// keeps its hover through it rather than lighting up again.
  final _rowKeys = <String, GlobalKey>{};
  GlobalKey _rowKey(String key) => _rowKeys[key] ??= GlobalKey();

  /// A project's chat dragged: its list doesn't scroll, so the sidebar's
  /// scrolled as the chat nears its top or bottom, as the other lists do
  /// themselves. [_nestedRow]: its row, from the pointer.
  EdgeDraggingAutoScroller? _nestedScroll;
  Rect? _nestedRow;
  Offset? _nestedDown;

  /// The chat or project being renamed in its row, and its field.
  String? _renaming;
  var _renamingProject = false;
  final _rename = TextEditingController();

  /// Whether the Archived chats show; folded away each time Gaia opens.
  var _archivedOpen = false;
  final _renameFocus = FocusNode();

  /// The chats Ctrl+ or Shift+clicked, for the menu of what's done to them
  /// all; [_anchor], the one a Shift+click's range runs from. Only chats
  /// shown: [_shown], in the order they are, as last built.
  final _picked = <String>{};
  String? _anchor;
  var _shown = <String>[];

  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.sidebar.revealChat = _reveal;
  }

  @override
  void didUpdateWidget(_Sidebar old) {
    super.didUpdateWidget(old);
    // The tiles' taps go to the controller they were built with.
    if (widget.controller != old.controller) {
      _tiles.clear();
      if (old.controller.sidebar.revealChat == _reveal) {
        old.controller.sidebar.revealChat = null;
      }
      widget.controller.sidebar.revealChat = _reveal;
    }
  }

  @override
  void dispose() {
    // A new project still being named when the sidebar goes, as by Ctrl+B:
    // as a click away, its name is kept, or it's dropped. After teardown,
    // since both notify.
    final id = _renaming;
    final controller = widget.controller;
    if (id != null && _renamingProject && controller.isUnnamed(id)) {
      final name = _rename.text.trim();
      scheduleMicrotask(() {
        if (name.isEmpty || name == controller.project(id)?.name) {
          controller.dropProject(id);
          unawaited(controller.sidebar.setProjectOpen(id, false));
        } else {
          unawaited(controller.renameProject(id, name));
        }
      });
    }
    _rename.dispose();
    _renameFocus.dispose();
    _nestedScroll?.stopAutoScroll();
    if (controller.sidebar.revealChat == _reveal) {
      controller.sidebar.revealChat = null;
    }
    _scroll.dispose();
    super.dispose();
  }

  void _unfold(String section) {
    final sidebar = widget.controller.sidebar;
    if (sidebar.foldedSections.contains(section)) {
      unawaited(sidebar.setSectionFolded(section, false));
      setState(() {});
    }
  }

  /// [section]'s heading, with a chevron folding it to the heading; folded,
  /// it says how many [count] it holds.
  Widget _sectionLabel(String section, int count, {Widget? action}) {
    final sidebar = widget.controller.sidebar;
    final folded = sidebar.foldedSections.contains(section);
    final fold = GaiaButton(
      semanticLabel: folded ? 'Show $section' : 'Hide $section',
      icon: folded ? Icons.expand_more : Icons.expand_less,
      size: 24,
      iconSize: 16,
      onPressed: () {
        unawaited(sidebar.setSectionFolded(section, !folded));
        setState(() {});
      },
    );
    return SliverToBoxAdapter(
      child: _SidebarLabel(
        folded ? '$section · $count' : section,
        trailing: action == null
            ? fold
            : Row(mainAxisSize: MainAxisSize.min, children: [action, fold]),
      ),
    );
  }

  /// [chatId]'s row scrolled to the middle of the list unless it's in view,
  /// the project, fork fold or Archived hiding it opened first: a chat
  /// opened from search.
  void _reveal(String chatId) {
    final controller = widget.controller;
    if (!_shown.contains(chatId)) {
      final sections = gaiaChatSections(
        controller.chats,
        controller.projects,
        inView: controller.currentChatId,
      );
      final lists = <(List<GaiaForkGroup>, VoidCallback?)>[
        (sections.pinned, () => _unfold('Pinned')),
        for (final section in sections.projects)
          (
            section.groups,
            () {
              _unfold('Projects');
              unawaited(
                controller.sidebar.setProjectOpen(section.project.id, true),
              );
            },
          ),
        (sections.chats, () => _unfold('Chats')),
        (sections.archived, () => setState(() => _archivedOpen = true)),
      ];
      for (final (groups, open) in lists) {
        final group = groups
            .where(
              (g) => g.chat.id == chatId || g.forks.any((f) => f.id == chatId),
            )
            .firstOrNull;
        if (group == null) continue;
        open?.call();
        if (controller.sidebar.collapsed.contains(group.chat.id)) {
          unawaited(controller.sidebar.setCollapsed(group.chat.id, false));
        }
        break;
      }
    }
    _scrollTo(chatId, 4);
  }

  /// After this frame, [chatId]'s row scrolled to, as [_reveal] says. Only
  /// the rows near the view are built: one that isn't is scrolled towards
  /// from the nearest that is, by rows' height, and looked for again, up to
  /// [tries] times.
  void _scrollTo(String chatId, int tries) =>
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || !_scroll.hasClients || tries == 0) return;
        final position = _scroll.position;
        Future<void> go(double to) {
          to = to.clamp(position.minScrollExtent, position.maxScrollExtent);
          if (MediaQuery.disableAnimationsOf(context)) {
            _scroll.jumpTo(to);
            return Future.value();
          }
          return _scroll.animateTo(
            to,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
          );
        }

        RenderBox? row(String id) =>
            switch (_rowKeys['chat $id']?.currentContext?.findRenderObject()) {
              final RenderBox box when box.attached => box,
              _ => null,
            };
        if (row(chatId) case final box?) {
          final viewport = RenderAbstractViewport.of(box);
          // The offsets that put it at the top, and at the bottom.
          final top = viewport.getOffsetToReveal(box, 0).offset;
          final bottom = viewport.getOffsetToReveal(box, 1).offset;
          if (position.pixels >= bottom && position.pixels <= top) return;
          await go((top + bottom) / 2);
          return;
        }
        final at = _shown.indexOf(chatId);
        if (at < 0) return;
        int? near;
        RenderBox? nearBox;
        for (final (i, id) in _shown.indexed) {
          if (near != null && (i - at).abs() >= (near - at).abs()) continue;
          if (row(id) case final box?) {
            near = i;
            nearBox = box;
          }
        }
        if (near == null || nearBox == null) return;
        final from = RenderAbstractViewport.of(
          nearBox,
        ).getOffsetToReveal(nearBox, 0.5).offset;
        // A chat's row is 36 high, and 2 apart.
        await go(from + (at - near) * 38);
        if (mounted) _scrollTo(chatId, tries - 1);
      });

  /// Renames chat or [project] [id], from [name], in its row.
  void _startRename(String id, String name, {bool project = false}) {
    _rename.value = TextEditingValue(
      text: name,
      selection: TextSelection(baseOffset: 0, extentOffset: name.length),
    );
    setState(() {
      _renaming = id;
      _renamingProject = project;
    });
    // Asked for, not autofocused: the composer, or the menu's giving it
    // back, has the scope's focus already.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _renaming == id) _renameFocus.requestFocus();
    });
  }

  /// Enter or a click away keeps the new name; Esc doesn't. A new project
  /// left unnamed isn't kept.
  void _endRename({required bool keep}) {
    final id = _renaming;
    if (id == null) return;
    setState(() => _renaming = null);
    final controller = widget.controller;
    final name = _rename.text.trim();
    if (_renamingProject &&
        controller.isUnnamed(id) &&
        (!keep || name.isEmpty || name == controller.project(id)?.name)) {
      controller.dropProject(id);
      unawaited(controller.sidebar.setProjectOpen(id, false));
      return;
    }
    if (!keep) return;
    unawaited(
      _renamingProject
          ? widget.controller.renameProject(id, name)
          : widget.controller.renameChat(id, name),
    );
  }

  /// The name being typed, in its row's own text style, as its name was,
  /// in Gaia's field: its fill, and its aurora edge, scaled down. Out past
  /// the name on both sides by its padding, and the text collapsed and
  /// centred as the name is, so the text stays put.
  Widget _renameField() => LayoutBuilder(
    builder: (context, constraints) => OverflowBox(
      maxWidth: constraints.maxWidth + 8,
      child: GaiaAuroraEdge(
        focusNode: _renameFocus,
        radius: GaiaRadius.chip,
        scale: 0.5,
        child: Container(
          height: 30,
          // The 4 it's out by.
          padding: const EdgeInsets.symmetric(horizontal: 4),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: gaiaFieldFill,
            borderRadius: BorderRadius.circular(GaiaRadius.chip),
          ),
          // A click on another field, such as the composer, isn't outside:
          // every field's tap region is in one group. Its focus going is.
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            // Not when the window does: Flutter parks focus on the root
            // while the app's inactive, and gives it back on resume.
            onFocusChange: (focused) {
              if (!focused &&
                  (WidgetsBinding.instance.lifecycleState ??
                          AppLifecycleState.resumed) ==
                      AppLifecycleState.resumed) {
                _endRename(keep: true);
              }
            },
            child: TextField(
              controller: _rename,
              focusNode: _renameFocus,
              autofocus: true,
              // Not merged over the theme's text style, whose line height and
              // spacing would move the text.
              style: DefaultTextStyle.of(context).style.copyWith(
                inherit: false,
                textBaseline: TextBaseline.alphabetic,
              ),
              decoration: const InputDecoration(
                isCollapsed: true,
                // The box above is the fill: the theme's would show as a faint
                // one round the text.
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
              contextMenuBuilder: gaiaTextMenu,
              onSubmitted: (_) => _endRename(keep: true),
              onTapOutside: (_) => _endRename(keep: true),
            ),
          ),
        ),
      ),
    ),
  );

  /// [row] while it's being renamed: Esc keeps its old name.
  Widget _escapable(Key key, Widget row) => CallbackShortcuts(
    key: key,
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          _endRename(keep: false),
    },
    child: row,
  );

  /// A chat list's group (GAIA_PROJECTS_HLD.md §7.1): the chat's tile, its
  /// forks bracketed under it unless folded away.
  Widget _group(GaiaForkGroup group) {
    final (:chat, :forks) = group;
    if (forks.isEmpty) return _tile(chat);
    if (widget.controller.sidebar.collapsed.contains(chat.id)) {
      return _tile(chat, open: false);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tile(chat, open: true),
        // A side question's fork flying in grows in under it, its line
        // drawn down to it when it's the chat's first.
        ValueListenableBuilder(
          key: ValueKey('forks of ${chat.id}'),
          valueListenable: _growthOf(widget.controller),
          builder: (context, growing, _) {
            final fresh = {
              for (final fork in forks)
                if (growing != null && !growing.before.contains(fork.id))
                  fork.id,
            };
            final motion = fresh.isEmpty
                ? kAlwaysCompleteAnimation
                : growing!.motion;
            return AnimatedBuilder(
              animation: motion,
              builder: (context, _) {
                final grown = fresh.isEmpty
                    ? 1.0
                    : Interval(
                        0.1,
                        0.8,
                        curve: GaiaMotion.curve,
                      ).transform(motion.value);
                return _ForkBracket(
                  drawn: fresh.length == forks.length ? grown : 1,
                  children: [
                    for (final fork in forks)
                      _grown(fresh.contains(fork.id) ? grown : 1, _tile(fork)),
                  ],
                );
              },
            );
          },
        ),
      ],
    );
  }

  /// A fork's tile [grown] in under its chat, 0 to 1.
  Widget _grown(double grown, Widget tile) => ClipRect(
    clipBehavior: grown < 1 ? Clip.hardEdge : Clip.none,
    child: Align(
      alignment: Alignment.topCenter,
      heightFactor: grown,
      child: Opacity(opacity: grown, child: tile),
    ),
  );

  /// [groups] as a list whose chats drag up and down, forks and all;
  /// [nested] in a project's row, which is itself in a list.
  Widget _chatList(List<GaiaForkGroup> groups, {bool nested = false}) {
    Widget item(BuildContext context, int index) {
      final group = groups[index];
      return ReorderableDragStartListener(
        key: ValueKey('group ${group.chat.id}'),
        index: index,
        enabled: _renaming == null,
        child: _group(group),
      );
    }

    void drop(int from, int to) => _dropChat(groups, from, to);
    return nested
        ? Builder(
            builder: (context) => Listener(
              onPointerDown: (event) => _nestedDown = event.position,
              onPointerMove: (event) {
                final row = _nestedRow;
                if (row == null) return;
                _nestedScroll?.startAutoScrollIfNecessary(
                  row.shift(event.position),
                );
              },
              child: ReorderableList(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: groups.length,
                itemBuilder: item,
                onReorderItem: drop,
                onReorderStart: (index) {
                  final box = _rowKeys['chat ${groups[index].chat.id}']
                      ?.currentContext
                      ?.findRenderObject();
                  final down = _nestedDown;
                  if (box is! RenderBox || down == null) return;
                  _nestedRow = (box.localToGlobal(Offset.zero) & box.size)
                      .shift(-down);
                  _nestedScroll = EdgeDraggingAutoScroller(
                    Scrollable.of(context),
                    velocityScalar: 50,
                  );
                },
                onReorderEnd: (_) {
                  _nestedScroll?.stopAutoScroll();
                  _nestedScroll = null;
                  _nestedRow = null;
                },
                proxyDecorator: _lifted,
              ),
            ),
          )
        : SliverReorderableList(
            itemCount: groups.length,
            itemBuilder: item,
            onReorderItem: drop,
            proxyDecorator: _lifted,
          );
  }

  /// [groups]' chat at [from] dropped at [to], counted without it: among
  /// its own kind, so a chat dragged past the pinned/unpinned line stops at
  /// it.
  void _dropChat(List<GaiaForkGroup> groups, int from, int to) {
    if (to == from) return;
    final moved = groups[from].chat;
    final rest = [
      for (final (i, group) in groups.indexed)
        if (i != from) group.chat,
    ];
    final kind = [
      for (final chat in rest)
        if (chat.pinned == moved.pinned) chat,
    ];
    final at = rest.take(to).where((c) => c.pinned == moved.pinned).length;
    final order = gaiaDropRank(
      at > 0 ? kind[at - 1].listRank : null,
      at < kind.length ? kind[at].listRank : null,
    );
    if (order != null) {
      unawaited(widget.controller.reorderChat(moved.id, order));
    }
  }

  /// [sections]' project at [from] dropped at [to], counted without it.
  void _dropProject(List<GaiaProjectSection> sections, int from, int to) {
    if (to == from) return;
    final rest = [...sections]..removeAt(from);
    final order = gaiaDropRank(
      to > 0 ? rest[to - 1].rank : null,
      to < rest.length ? rest[to].rank : null,
    );
    if (order != null) {
      unawaited(
        widget.controller.reorderProject(sections[from].project.id, order),
      );
    }
  }

  /// A row as it's dragged: on the sidebar's own fill, so the rows it
  /// passes over don't show through.
  Widget _lifted(Widget child, int index, Animation<double> animation) =>
      Material(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(GaiaRadius.row),
        child: child,
      );

  /// A project made, open and named "New project" in its row, ready to be
  /// renamed; with [moving], those chats moved into it. Without, it's only
  /// saved once it's named.
  Future<void> _newProject({List<GaiaChat> moving = const []}) async {
    final controller = widget.controller;
    final project = await controller.createProject(
      'New project',
      unnamed: moving.isEmpty,
    );
    if (mounted) _unfold('Projects');
    unawaited(controller.sidebar.setProjectOpen(project.id, true));
    for (final chat in moving) {
      await controller.moveChat(chat.id, project.id);
    }
    if (mounted) _startRename(project.id, project.name, project: true);
  }

  /// Move to project's list (GAIA_PROJECTS_HLD.md §3.2): the projects
  /// [chats] aren't all in, a new one, and out of the ones they are in.
  void _moveMenu(List<GaiaChat> chats, Offset position) {
    final controller = widget.controller;
    final inProjects = {
      for (final chat in chats) controller.project(chat.projectId)?.id,
    };
    Future<void> moveAll(String? projectId) async {
      for (final chat in chats) {
        if (controller.project(chat.projectId)?.id == projectId) continue;
        await controller.moveChat(chat.id, projectId);
      }
    }

    showGaiaMenu(context, position, [
      for (final project in gaiaProjectsListed(
        controller.chats,
        controller.projects,
      ))
        if (!(inProjects.length == 1 && inProjects.single == project.id))
          GaiaMenuItem(
            label: '',
            accented: project.name,
            icon: Icons.folder_outlined,
            onPressed: () => moveAll(project.id),
          ),
      GaiaMenuItem(
        label: 'New project…',
        icon: Icons.create_new_folder_outlined,
        onPressed: () => _newProject(moving: chats),
      ),
      if (inProjects.any((id) => id != null))
        GaiaMenuItem(
          label: 'Remove from project',
          icon: Icons.folder_off_outlined,
          onPressed: () => moveAll(null),
        ),
    ]);
  }

  void _projectMenu(GaiaProject project, Offset position) {
    showGaiaMenu(context, position, [
      GaiaMenuItem(
        label: 'New chat',
        icon: Icons.add,
        onPressed: () => _newChatIn(project),
      ),
      GaiaMenuItem(
        label: 'Rename',
        icon: Icons.edit_outlined,
        onPressed: () => _startRename(project.id, project.name, project: true),
      ),
      _setFolderItem(widget.controller, project),
      ?_removeFolderItem(widget.controller, project),
      GaiaMenuItem(
        label: 'Delete project…',
        icon: Icons.delete_outline,
        destructive: true,
        onPressed: () => _deleteProject(project),
      ),
    ]);
  }

  void _newChatIn(GaiaProject project) {
    widget.controller.newChatIn(project.id);
    widget.controller.focusComposer();
  }

  /// The delete dialog (GAIA_PROJECTS_HLD.md §3.3): its chats stay, as
  /// chats with no project, unless the box is ticked. Not while one of them
  /// is running, which the run would write back.
  Future<void> _deleteProject(GaiaProject project) async {
    final controller = widget.controller;
    final chats = [
      for (final chat in controller.chats)
        if (chat.projectId == project.id) chat,
    ];
    final running = chats.any((chat) => controller.isRunning(chat.id));
    final its = chats.length == 1 ? 'its chat' : 'its ${chats.length} chats';
    var withChats = false;
    final confirmed = await showGaiaDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => GaiaDialog(
          title: Text('Delete "${project.name}"?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                chats.isEmpty
                    ? 'It has no chats.'
                    : withChats
                    ? '${its[0].toUpperCase()}${its.substring(1)} will go '
                          'to the trash with it.'
                    : '${its[0].toUpperCase()}${its.substring(1)} will stay, '
                          'as ${chats.length == 1 ? 'a chat' : 'chats'} with '
                          'no project.',
              ),
              if (chats.isNotEmpty) ...[
                const SizedBox(height: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(GaiaRadius.chip),
                  onTap: running
                      ? null
                      : () => setState(() => withChats = !withChats),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IgnorePointer(
                          child: GaiaCheckbox(
                            value: withChats,
                            onChanged: running ? null : (_) {},
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            running
                                ? 'Also delete $its (stop the one running '
                                      'first)'
                                : 'Also delete $its',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            GaiaButton(
              label: 'Cancel',
              onPressed: () => Navigator.of(context).pop(false),
            ),
            GaiaButton(
              label: 'Delete',
              onPressed: () => Navigator.of(context).pop(true),
              color: Theme.of(context).colorScheme.error,
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    // One may have started while the dialog was open.
    if (withChats && chats.any((chat) => controller.isRunning(chat.id))) {
      showGaiaToast(
        context,
        mark: GaiaToastMark.error,
        title: "Didn't delete ${project.name}",
        body: 'One of its chats started running',
      );
      return;
    }
    await controller.deleteProject(project.id, withChats: withChats);
    if (!mounted) return;
    showGaiaToast(
      context,
      mark: GaiaToastMark.done,
      title: 'Deleted ${project.name}',
      body: 'It can be restored from the trash',
    );
  }

  /// A project's row (GAIA_PROJECTS_HLD.md §7.1): it folds open to its
  /// chats, with a + for a new chat in it, and how many it has while
  /// folded.
  Widget _projectRow(GaiaProjectSection section) {
    final controller = widget.controller;
    final project = section.project;
    final open = controller.sidebar.openProjects.contains(project.id);
    final renaming = project.id == _renaming && _renamingProject;
    final row = GestureDetector(
      key: _rowKey('project ${project.id}'),
      onSecondaryTapUp: (details) =>
          _projectMenu(project, details.globalPosition),
      child: _ChatTile(
        selected: false,
        title: Row(
          children: [
            AnimatedRotation(
              turns: open ? 0 : -0.25,
              duration: GaiaMotion.quick,
              child: Icon(
                Icons.expand_more,
                size: 16,
                color: DefaultTextStyle.of(context).style.color,
                semanticLabel: open ? 'Close project' : 'Open project',
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: renaming
                  ? _renameField()
                  : Text(project.name, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        trailing: !open && section.count > 0
            ? Text(
                section.count == 1 ? '1 chat' : '${section.count} chats',
                style: GaiaType.label.copyWith(
                  color: GaiaInk.faint,
                  fontWeight: FontWeight.w400,
                ),
              )
            : null,
        // One on every project would be a column of buttons: the row under
        // the cursor shows its own.
        action: GaiaButton(
          semanticLabel: 'New chat in ${project.name}',
          icon: Icons.add,
          size: 24,
          iconSize: 16,
          onPressed: () => _newChatIn(project),
        ),
        onTap: renaming
            ? null
            : () {
                unawaited(controller.sidebar.setProjectOpen(project.id, !open));
                setState(() {});
              },
      ),
    );
    return renaming ? _escapable(ValueKey('project ${project.id}'), row) : row;
  }

  /// Off the list at once; the toast, once it's deleted, undoes it.
  Future<void> _delete(GaiaChat chat) async {
    final controller = widget.controller;
    final open = controller.currentChatId == chat.id;
    final String? media;
    try {
      media = await controller.deleteChat(chat.id);
    } on GaiaPipeException catch (error) {
      if (!mounted) return;
      showGaiaToast(
        context,
        mark: GaiaToastMark.error,
        title: '${chat.title} not deleted',
        body: '$error',
      );
      return;
    }
    if (!mounted) return;
    showGaiaToast(
      context,
      mark: GaiaToastMark.done,
      title: 'Deleted ${chat.title}',
      body: 'Click to undo',
      onTap: () => controller.restoreChat(chat.id, media, open: open),
    );
  }

  void _menu(GaiaChat chat, Offset position) {
    final controller = widget.controller;
    final running = controller.isRunning(chat.id);
    showGaiaMenu(context, position, [
      GaiaMenuItem(
        label: 'Rename',
        icon: Icons.edit_outlined,
        onPressed: () => _startRename(chat.id, chat.title),
      ),
      GaiaMenuItem(
        label: chat.pinned ? 'Unpin' : 'Pin',
        icon: chat.pinned ? Icons.push_pin : Icons.push_pin_outlined,
        onPressed: () => controller.setPinned(chat.id, !chat.pinned),
      ),
      GaiaMenuItem(
        label: 'Move to project',
        icon: Icons.drive_file_move_outlined,
        onPressed: () => _moveMenu([chat], position),
      ),
      GaiaMenuItem(
        // The temporary chat in view is listed as if it weren't archived
        // (GAIA_TEMP_HLD.md §4); unarchived, it's an ordinary chat.
        label: chat.temporary && chat.id == controller.currentChatId
            ? 'Keep this chat'
            : chat.archived
            ? 'Unarchive'
            : 'Archive',
        icon: chat.archived ? Icons.unarchive_outlined : Icons.archive_outlined,
        onPressed: () => controller.setArchived(chat.id, !chat.archived),
      ),
      GaiaMenuItem(
        label: 'Copy title',
        icon: Icons.content_copy,
        onPressed: () => Clipboard.setData(ClipboardData(text: chat.title)),
      ),
      GaiaMenuItem(
        label: 'Copy transcript paths',
        icon: Icons.bug_report_outlined,
        onPressed: () async => Clipboard.setData(
          ClipboardData(text: await controller.transcriptPaths(chat)),
        ),
      ),
      if (running)
        GaiaMenuItem(
          label: 'Stop',
          icon: Icons.stop,
          onPressed: () => controller.stop(chat.id),
        )
      else
        // Not mid-run: the run would write it back.
        GaiaMenuItem(
          label: 'Delete',
          icon: Icons.delete_outline,
          destructive: true,
          onPressed: () => _delete(chat),
        ),
    ]);
  }

  /// The picked chats, in the order shown.
  List<GaiaChat> _pickedChats() {
    final byId = {for (final chat in widget.controller.chats) chat.id: chat};
    return [
      for (final id in _shown)
        if (_picked.contains(id)) ?byId[id],
    ];
  }

  void _clearPicked() => setState(() {
    _picked.clear();
    _anchor = null;
  });

  /// A click on [chat]'s row: with Ctrl, it's picked or unpicked; with
  /// Shift, the shown chats from the last one picked (or the open one) to
  /// it are; otherwise it opens, and the picked are let go.
  void _tapChat(GaiaChat chat) {
    final keyboard = HardwareKeyboard.instance;
    final controller = widget.controller;
    if (keyboard.isControlPressed) {
      setState(() {
        if (!_picked.remove(chat.id)) _picked.add(chat.id);
        _anchor = chat.id;
      });
      return;
    }
    if (keyboard.isShiftPressed) {
      final to = _shown.indexOf(chat.id);
      var from = _shown.indexOf(_anchor ?? controller.currentChatId ?? '');
      if (from < 0) from = to;
      setState(() {
        _picked
          ..clear()
          ..addAll(_shown.sublist(min(from, to), max(from, to) + 1));
        _anchor ??= _shown[from];
      });
      return;
    }
    if (_picked.isNotEmpty) _clearPicked();
    unawaited(controller.selectChat(chat.id));
  }

  /// What's done to all the picked chats at once.
  void _pickedMenu(Offset position) {
    final controller = widget.controller;
    final chats = _pickedChats();
    if (chats.isEmpty) return;
    final allPinned = chats.every((chat) => chat.pinned);
    final allArchived = chats.every((chat) => chat.archived);
    Future<void> each(Future<void> Function(GaiaChat chat) action) async {
      for (final chat in chats) {
        await action(chat);
      }
    }

    showGaiaMenu(context, position, [
      GaiaMenuItem(
        label: allPinned ? 'Unpin' : 'Pin',
        icon: allPinned ? Icons.push_pin : Icons.push_pin_outlined,
        onPressed: () => each(
          (chat) => chat.pinned == !allPinned
              ? Future.value()
              : controller.setPinned(chat.id, !allPinned),
        ),
      ),
      GaiaMenuItem(
        label: 'Move to project',
        icon: Icons.drive_file_move_outlined,
        onPressed: () => _moveMenu(chats, position),
      ),
      GaiaMenuItem(
        label: allArchived ? 'Unarchive' : 'Archive',
        icon: allArchived ? Icons.unarchive_outlined : Icons.archive_outlined,
        onPressed: () => each(
          (chat) => chat.archived == !allArchived
              ? Future.value()
              : controller.setArchived(chat.id, !allArchived),
        ),
      ),
      GaiaMenuItem(
        label: chats.length == 1 ? 'Delete' : 'Delete ${chats.length} chats',
        icon: Icons.delete_outline,
        destructive: true,
        onPressed: () => _deletePicked(chats),
      ),
    ]);
  }

  /// [chats] off the list at once, after asking when any is running, which
  /// is stopped first: the run would write it back. The toast undoes it.
  Future<void> _deletePicked(List<GaiaChat> chats) async {
    final controller = widget.controller;
    final ids = [for (final chat in chats) chat.id];
    final running = ids.where(controller.isRunning).length;
    if (running > 0) {
      final them = ids.length == 1 ? 'it' : 'them';
      final confirmed = await showGaiaDialog<bool>(
        context: context,
        builder: (context) => GaiaDialog(
          title: Text(
            ids.length == 1
                ? 'Delete a running chat?'
                : 'Delete ${ids.length} chats?',
          ),
          content: Text(
            running == 1
                ? '1 chat is still running. Deleting $them stops it.'
                : '$running chats are still running. Deleting $them stops '
                      'them.',
          ),
          actions: [
            GaiaButton(
              label: 'Cancel',
              onPressed: () => Navigator.of(context).pop(false),
            ),
            GaiaButton(
              label: 'Delete anyway',
              onPressed: () => Navigator.of(context).pop(true),
              color: Theme.of(context).colorScheme.error,
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    _clearPicked();
    final open = ids.contains(controller.currentChatId)
        ? controller.currentChatId
        : null;
    // One may have started since it was asked about, or with none running.
    await controller.stopAll(ids);
    final Map<String, String?> deleted;
    try {
      deleted = await controller.deleteChats(ids);
    } on GaiaPipeException catch (error) {
      if (!mounted) return;
      showGaiaToast(
        context,
        mark: GaiaToastMark.error,
        title: ids.length == 1
            ? '${chats.single.title} not deleted'
            : 'Chats not deleted',
        body: '$error',
      );
      return;
    }
    if (!mounted || deleted.isEmpty) return;
    showGaiaToast(
      context,
      mark: GaiaToastMark.done,
      title: deleted.length == 1
          ? 'Deleted ${chats.firstWhere((c) => deleted.containsKey(c.id)).title}'
          : 'Deleted ${deleted.length} chats',
      body: 'Click to undo',
      onTap: () => controller.restoreChats(deleted, open: open),
    );
  }

  /// [open]: whether the chat's forks show under it; null when it has none.
  Widget _tile(GaiaChat chat, {bool? open}) {
    final controller = widget.controller;
    final selected = chat.id == controller.currentChatId;
    final picked = _picked.contains(chat.id);
    final running = controller.isRunning(chat.id);
    final renaming = chat.id == _renaming && !_renamingProject;
    if (_tiles[chat.id] case final last?
        when !renaming &&
            identical(last.chat, chat) &&
            last.selected == selected &&
            last.picked == picked &&
            last.running == running &&
            last.open == open) {
      return last.tile;
    }
    final tile = GestureDetector(
      key: _rowKey('chat ${chat.id}'),
      onSecondaryTapUp: (details) => _picked.contains(chat.id)
          ? _pickedMenu(details.globalPosition)
          : _menu(chat, details.globalPosition),
      child: _ChatTile(
        selected: selected,
        picked: picked,
        title: renaming
            ? _renameField()
            : Text(
                chat.title,
                overflow: TextOverflow.ellipsis,
                // Dimmed while temporary (GAIA_TEMP_HLD.md §4).
                style: chat.temporary
                    ? const TextStyle(color: GaiaInk.faint)
                    : null,
              ),
        chevron: open == null
            ? null
            : _ForksChevron(
                open: open,
                onTap: () {
                  unawaited(controller.sidebar.setCollapsed(chat.id, open));
                  setState(() {});
                },
              ),
        trailing: chat.pinned || running || chat.temporary
            ? Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  if (chat.temporary)
                    const Icon(
                      Icons.hourglass_empty,
                      size: 14,
                      color: GaiaInk.faint,
                      semanticLabel: 'Temporary',
                    ),
                  if (chat.pinned)
                    // Its own context, so the accent changing reaches a tile
                    // that's given back as it was.
                    Builder(
                      builder: (context) => Icon(
                        Icons.push_pin,
                        size: 14,
                        color: Theme.of(context).colorScheme.primary,
                        semanticLabel: 'Pinned',
                      ),
                    ),
                  if (running) const GaiaSpinner(size: 16, label: 'Running'),
                ],
              )
            : null,
        onTap: renaming ? null : () => _tapChat(chat),
      ),
    );
    if (renaming) {
      // Not kept: the field's tile is built afresh as it's typed in.
      _tiles.remove(chat.id);
      return _escapable(ValueKey(chat.id), tile);
    }
    _tiles[chat.id] = (
      chat: chat,
      selected: selected,
      picked: picked,
      running: running,
      open: open,
      tile: tile,
    );
    return tile;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    final ids = {for (final chat in controller.chats) chat.id};
    _tiles.removeWhere((id, _) => !ids.contains(id));
    final rows = {
      for (final id in ids) 'chat $id',
      for (final project in controller.projects) 'project ${project.id}',
    };
    _rowKeys.removeWhere((key, _) => !rows.contains(key));
    // The temporary chat in view stays where it is (GAIA_TEMP_HLD.md §4).
    final sections = gaiaChatSections(
      controller.chats,
      controller.projects,
      inView: controller.currentChatId,
    );
    Iterable<String> shownIn(List<GaiaForkGroup> groups) sync* {
      for (final (:chat, :forks) in groups) {
        yield chat.id;
        if (!controller.sidebar.collapsed.contains(chat.id)) {
          yield* forks.map((fork) => fork.id);
        }
      }
    }

    final folded = controller.sidebar.foldedSections;
    _shown = [
      if (!folded.contains('Pinned')) ...shownIn(sections.pinned),
      if (!folded.contains('Projects'))
        for (final section in sections.projects)
          if (controller.sidebar.openProjects.contains(section.project.id))
            ...shownIn(section.groups),
      if (!folded.contains('Chats')) ...shownIn(sections.chats),
      if (_archivedOpen) ...shownIn(sections.archived),
    ];
    // One folded away or deleted is let go.
    _picked.retainAll(_shown);
    // Kept though unpicked, as a Ctrl+click that unpicks still moves it.
    if (!_shown.contains(_anchor)) _anchor = null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 52,
          child: Row(
            children: [
              _DragArea(
                floater: false,
                child: Padding(
                  padding: const EdgeInsets.only(left: 16, right: 4),
                  child: Center(
                    // The app's name as its mark: bigger and bolder.
                    child: Text(
                      'Gaia',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              // Out of the drag area, as the search is below, and opening
              // the stats (GAIA_STATS_HLD.md §2).
              if (_placedMoon(controller, GaiaMoonPlace.sidebar, size: 18)
                  case final moon?)
                _MoonButton(
                  onPressed: () => showGaiaStats(context, controller),
                  child: moon,
                ),
              const Expanded(
                child: _DragArea(floater: false, child: SizedBox.expand()),
              ),
              // Not in the drag area.
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: GaiaButton(
                  icon: Icons.search,
                  size: 34,
                  onPressed: () => showGaiaSearch(context, controller),
                ),
              ),
            ],
          ),
        ),
        // While chats are picked, what's picked in New chat's place, at its
        // height: the rows don't move under the cursor between clicks.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: _picked.isEmpty
              ? GaiaButton(
                  icon: Icons.add,
                  label: 'New chat',
                  onPressed: () => _newChat(controller),
                )
              : SizedBox(
                  height: 36,
                  child: Row(
                    children: [
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '${_picked.length} selected',
                          style: GaiaType.label.copyWith(color: GaiaInk.muted),
                        ),
                      ),
                      if (_picked.length < _shown.length) ...[
                        const SizedBox(width: 8),
                        GaiaButton(
                          label: 'Select all',
                          size: 28,
                          padding: 10,
                          onPressed: () =>
                              setState(() => _picked.addAll(_shown)),
                        ),
                      ],
                      const SizedBox(width: 4),
                      GaiaButton(
                        tooltip: 'Clear selection',
                        icon: Icons.close,
                        size: 24,
                        iconSize: 16,
                        onPressed: _clearPicked,
                      ),
                    ],
                  ),
                ),
        ),
        Expanded(
          child: ScrollConfiguration(
            // Scrolls without a bar.
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: GaiaScrollFade(
              child: CustomScrollView(
                controller: _scroll,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    sliver: SliverMainAxisGroup(
                      slivers: [
                        if (sections.pinned.isNotEmpty) ...[
                          _sectionLabel('Pinned', sections.pinned.length),
                          if (!folded.contains('Pinned'))
                            _chatList(sections.pinned),
                        ],
                        _sectionLabel(
                          'Projects',
                          sections.projects.length,
                          action: GaiaButton(
                            semanticLabel: 'New project',
                            icon: Icons.add,
                            size: 24,
                            iconSize: 16,
                            onPressed: _newProject,
                          ),
                        ),
                        if (!folded.contains('Projects'))
                          SliverReorderableList(
                            itemCount: sections.projects.length,
                            itemBuilder: (context, index) {
                              final section = sections.projects[index];
                              final id = section.project.id;
                              return Column(
                                key: ValueKey('section $id'),
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  ReorderableDragStartListener(
                                    index: index,
                                    enabled: _renaming == null,
                                    child: _projectRow(section),
                                  ),
                                  if (controller.sidebar.openProjects.contains(
                                    id,
                                  ))
                                    // A line down their left, in the fork
                                    // bracket's look, ties them to the project.
                                    Stack(
                                      key: ValueKey('chats of $id'),
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            left: _projectIndent,
                                          ),
                                          child: _chatList(
                                            section.groups,
                                            nested: true,
                                          ),
                                        ),
                                        // Ending at the last chat, not its 2
                                        // of margin below.
                                        Positioned(
                                          left: 7,
                                          top: 0,
                                          bottom: 2,
                                          width: 1,
                                          child: ColoredBox(
                                            color: Colors.white.withValues(
                                              alpha: 0.2,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              );
                            },
                            onReorderItem: (from, to) =>
                                _dropProject(sections.projects, from, to),
                            proxyDecorator: _lifted,
                          ),
                        if (sections.chats.isNotEmpty) ...[
                          _sectionLabel('Chats', sections.chats.length),
                          if (!folded.contains('Chats'))
                            _chatList(sections.chats),
                        ],
                        if (sections.archived.isNotEmpty) ...[
                          SliverToBoxAdapter(
                            child: _SidebarLabel(
                              'Archived',
                              trailing: GaiaButton(
                                semanticLabel: _archivedOpen
                                    ? 'Hide archived'
                                    : 'Show archived',
                                icon: _archivedOpen
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: 24,
                                iconSize: 16,
                                onPressed: () => setState(
                                  () => _archivedOpen = !_archivedOpen,
                                ),
                              ),
                            ),
                          ),
                          // Not dragged: they're in no order but recency.
                          if (_archivedOpen)
                            SliverList.list(
                              children: [
                                for (final group in sections.archived)
                                  _group(group),
                              ],
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Tooltip(
                message: 'Debug menu (Ctrl+Shift+D)',
                child: GaiaButton(
                  icon: Icons.bug_report_outlined,
                  size: 32,
                  onPressed: () => showGaiaDebugMenu(context, controller),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message:
                    'Settings '
                    '(${gaiaComboFor(GaiaKeybind.settings, controller.keybinds)})',
                child: GaiaButton(
                  icon: Icons.settings_outlined,
                  size: 32,
                  onPressed: () => unawaited(controller.togglePanel()),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A chat in the sidebar, in the look of a [GaiaMenu]'s rows: dim text that
/// whitens over a faint fill on hover, and the open chat lit and edged in
/// the glow rings' rim.
class _ChatTile extends StatefulWidget {
  const _ChatTile({
    required this.selected,
    this.picked = false,
    required this.title,
    this.chevron,
    required this.trailing,
    this.action,
    required this.onTap,
  });

  final bool selected;

  /// Ctrl+ or Shift+clicked, among the chats something's done to at once:
  /// tinted in the accent.
  final bool picked;
  final Widget title;

  /// Right after the title: a chat's fold for its forks.
  final Widget? chevron;
  final Widget? trailing;

  /// After [trailing], shown only while the cursor's over the row, or it has
  /// the focus. Its room is always kept, so the title doesn't move.
  final Widget? action;

  /// Null while it's being renamed.
  final VoidCallback? onTap;

  @override
  State<_ChatTile> createState() => _ChatTileState();
}

class _ChatTileState extends State<_ChatTile> {
  var _hovered = false;

  /// The focus is on [_ChatTile.action], tabbed to: it shows as on hover.
  var _actionFocused = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    // Not while it's being renamed: the field is what's under the cursor.
    final hovered = _hovered && widget.onTap != null;
    final picked = widget.picked;
    final accent = Theme.of(context).colorScheme.primary;
    final lit = selected || hovered || picked;
    return MouseRegion(
      cursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: GaiaMotion.quick,
          height: 36,
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: picked
                ? accent.withValues(alpha: hovered ? 0.22 : 0.16)
                : selected
                ? GaiaInk.selected
                : hovered
                ? GaiaInk.hover
                : GaiaInk.hover.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(GaiaRadius.row),
            border: Border.all(
              color: picked
                  ? accent.withValues(alpha: 0.45)
                  : selected
                  ? GaiaInk.hairline
                  : GaiaInk.hairline.withValues(alpha: 0),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: AnimatedDefaultTextStyle(
                  duration: GaiaMotion.quick,
                  // Over the text style around it, for its typeface: on its
                  // own, the row falls back to the system's.
                  style: DefaultTextStyle.of(context).style
                      .merge(GaiaType.row)
                      .copyWith(color: lit ? Colors.white : GaiaInk.muted),
                  child: widget.chevron == null
                      ? widget.title
                      : Row(
                          children: [
                            Flexible(child: widget.title),
                            const SizedBox(width: 4),
                            widget.chevron!,
                          ],
                        ),
                ),
              ),
              if (widget.trailing case final trailing?) ...[
                const SizedBox(width: 8),
                trailing,
              ],
              if (widget.action case final action?) ...[
                const SizedBox(width: 4),
                Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onFocusChange: (focused) =>
                      setState(() => _actionFocused = focused),
                  child: AnimatedOpacity(
                    duration: GaiaMotion.quick,
                    opacity: hovered || _actionFocused ? 1 : 0,
                    // Unseen, it isn't clicked: a row being renamed.
                    child: IgnorePointer(
                      ignoring: !hovered && !_actionFocused,
                      child: action,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// How far a project's chats sit in from its row.
const _projectIndent = 14.0;

/// A heading in the sidebar's list (GAIA_PROJECTS_HLD.md §7.1), with
/// [trailing] at its right, such as Projects' +.
class _SidebarLabel extends StatelessWidget {
  const _SidebarLabel(this.text, {this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
    child: SizedBox(
      height: 24,
      child: Row(
        children: [
          Expanded(child: Text(text, style: GaiaType.heading)),
          ?trailing,
        ],
      ),
    ),
  );
}

/// Folds a chat's forks away under it, or shows them.
class _ForksChevron extends StatelessWidget {
  const _ForksChevron({required this.open, required this.onTap});

  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: AnimatedRotation(
          turns: open ? 0 : -0.25,
          duration: GaiaMotion.quick,
          child: Icon(
            Icons.expand_more,
            size: 16,
            color: DefaultTextStyle.of(context).style.color,
            semanticLabel: open ? 'Hide forks' : 'Show forks',
          ),
        ),
      ),
    ),
  );
}

/// How far a chat's forks sit in from it.
const _forkIndent = 22.0;

/// A chat's forks, in under it, with a line down from the chat that turns
/// into the last of them.
class _ForkBracket extends StatelessWidget {
  const _ForkBracket({required this.children, this.drawn = 1});

  final List<Widget> children;

  /// How much of the line's drawn, 0 to 1.
  final double drawn;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _ForkBracketPainter(drawn),
    child: Padding(
      padding: const EdgeInsets.only(left: _forkIndent),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

class _ForkBracketPainter extends CustomPainter {
  const _ForkBracketPainter(this.drawn);

  final double drawn;

  @override
  void paint(Canvas canvas, Size size) {
    const x = 12.0;
    const radius = 6.0;
    // The last tile's middle: 36 high, then its 2 below.
    final y = size.height - 2 - 18;
    final line = Path()
      ..moveTo(x, 0)
      ..lineTo(x, y - radius)
      ..quadraticBezierTo(x, y, x + radius, y)
      // Short of the tile, which starts at _forkIndent.
      ..lineTo(_forkIndent - 4, y);
    final metric = drawn < 1 ? line.computeMetrics().single : null;
    canvas.drawPath(
      metric == null ? line : metric.extractPath(0, metric.length * drawn),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.2),
    );
  }

  @override
  bool shouldRepaint(_ForkBracketPainter oldDelegate) =>
      drawn != oldDelegate.drawn;
}

/// The width messages keep to: about 115 characters a line.
const _column = 860.0;

class _Messages extends StatefulWidget {
  const _Messages({
    required this.messages,
    required this.imageFile,
    required this.uploading,
    required this.tier,
    required this.running,
    required this.onEdit,
    required this.onAttach,
    required this.controller,
    this.readOnly = false,
  });

  final List<GaiaMessage> messages;
  final Future<String?> Function(String mediaId) imageFile;

  /// The media ids of sent images still being attached.
  final Set<String> uploading;

  /// The one the next message goes on, which the latest reply's orb
  /// compacts into.
  final GaiaTier tier;

  /// The chat has a reply running from this window.
  final bool running;

  /// A message of the user's to edit and resend: it into the composer.
  final void Function(GaiaMessage message) onEdit;

  /// A message to attach to the draft as context (§9.3).
  final void Function(GaiaMessage message, {String? part}) onAttach;

  /// For the cards in replies (§10), which answer through it.
  final GaiaController controller;

  /// As on [_ChatColumn].
  final bool readOnly;

  @override
  State<_Messages> createState() => _MessagesState();
}

GaiaMessage? _latestReply(List<GaiaMessage> messages) => messages
    .where((message) => message.role == GaiaMessageRole.assistant)
    .lastOrNull;

class _MessagesState extends State<_Messages>
    with TickerProviderStateMixin
    implements GaiaBtwForkLander {
  /// Whether `/routine`'s card is open over this chat (GAIA_ROUTINES_HLD.md
  /// §7.1), as the composer shows it.
  bool get _routineCardShown {
    final launch = widget.controller.routineLaunch;
    return launch != null && launch.chatId == widget.controller.currentChatId;
  }

  final _scroll = ScrollController();

  /// A side question's fork flying in ([land]); null while none is.
  _Landing? _landing;

  /// The side question a flight's drawn unseen with ([warmUp]); null while
  /// none is.
  GaiaBtw? _warmUp;

  /// The list and what's over it, which a fork takes a picture of to fly
  /// from.
  final _shotKey = GlobalKey();

  /// The bubbles a fork flew into, by message, found by [_fly] and kept
  /// while their chat's shown, so they aren't built afresh.
  final _bubbleKeys = <String, GlobalKey>{};

  /// One per chat, so its orb is carried on from one reply to the next: the
  /// last one's glyph flies to the new one, rather than a new orb blooming.
  /// This list's own, so a list built afresh (the window switching to or
  /// from a floater) starts its orbs where they are rather than flying them
  /// in from the old layout.
  final _orbKeys = <String, GlobalKey>{};

  /// The reply that keeps the orb while the chat scrolls down to a new one,
  /// so its glyph can fly there once the new reply's in view.
  String? _held;

  /// The latest reply as last built. The controller changes the list it
  /// gave last time in place, so the old widget's list can't tell.
  GaiaMessage? _reply;

  /// The chat as last built, so switching to one running here isn't taken
  /// for a message sent in it.
  String? _chatId;

  /// The greeting in view, by its chat's key; and the one still leaving
  /// after a prompt sent under it, going with the sky rather than ahead.
  /// Its line is kept: sending hands the new chat's line on, so the next
  /// new chat draws its own.
  String? _greeting;
  String? _greetingLeaving;
  var _greetingLine = '';

  /// The frame the greeting started leaving; and, its chat empty again
  /// before it had gone, how long it had been going, which it comes back
  /// over, as the sky plays its exit back.
  Duration? _greetingLeftAt;
  var _greetingBack = Duration.zero;

  /// The greeting left for a filled chat opened, not a prompt sent: gone
  /// quickly, before the chat's messages rise in over it.
  var _greetingQuick = false;

  /// The height the greeting was last centred in while shown. Leaving, it
  /// keeps to it, so the composer changing under it, as another chat's
  /// opens, doesn't move it.
  var _greetingHeight = 0.0;

  /// The messages coming into view as a chat opens: those first built,
  /// newest first, each in its [_enterSlots] order rising in a little
  /// after the one below. Only those, not the whole chat; nothing scrolled
  /// to once it's done. Done, it's at 1.
  late final _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
    value: 1,
  );
  final _enterSlots = <String, int>{};

  /// Each message's view as last built. Every change to Gaia rebuilds the
  /// list, and a message's view is costly to build: one whose message and
  /// placing haven't changed is given back as it was, which Flutter skips.
  final _views = <String, _MessageView>{};

  /// The messages this list has shown, in any chat, and those of them
  /// gathering in. Kept across chats, so one still running here isn't sent
  /// again on coming back to it.
  late Set<String> _seen;
  final _appearing = <String>{};

  /// Done once the list's down at a message just sent, so it gathers in
  /// where it's seen rather than below the list.
  Future<void>? _scrolled;

  /// Each built message's context, so the list can tell where it sits.
  final _placed = <String, BuildContext>{};

  /// What the list's scroll shows over it, as [_cutOff] finds it, and
  /// [scrolledUp] far enough from the newest to offer a way back down; in
  /// [chat]. Its own notifier, so scrolling rebuilds only what's over the
  /// list.
  final _over =
      ValueNotifier<
        ({
          String? chat,
          String? pinned,
          String? chapter,
          bool chapterOff,
          bool scrolledUp,
        })
      >((
        chat: null,
        pinned: null,
        chapter: null,
        chapterOff: false,
        scrolledUp: false,
      ));
  bool _placing = false;

  /// [_over], found in [chat], is of the chat as it's shown: not the last
  /// chat's, a frame on from switching, nor before it's back where it was
  /// left. Until then nothing's shown over the list, so what was over the
  /// last chat doesn't fade out over this one.
  bool _overShown(String? chat) => _overSettled(chat) && _landing == null;

  /// [_overShown] but for a fork flying in, which what's over the list
  /// fades out and back in for, rather than going and coming at once.
  bool _overSettled(String? chat) => chat == _chatId && _restoring == null;

  /// What's over the list at its top, the pinned prompt or chapter, for a
  /// fork flying in to find.
  final _pinnedKey = GlobalKey();

  /// The message whose chapter is being renamed in its divider, and its
  /// field.
  String? _renaming;
  final _rename = TextEditingController();
  final _renameFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _seen = {for (final message in widget.messages) message.id};
    _reply = _latestReply(widget.messages);
    _chatId = widget.messages.firstOrNull?.chatId;
    if (!widget.readOnly) gaiaBtwForkLanders[widget.controller] = this;
    // The chapter being read, for the rail, before any scroll.
    _place();
    if (!_takeReveal()) _arrive(animate: false);
  }

  /// The message a search just scrolled to, lit a moment so it's found.
  String? _flashed;

  /// Up to the message a search picked ([GaiaController.revealing]), once
  /// the list has it; whether it was.
  bool _takeReveal() {
    final id = widget.controller.revealing;
    if (id == null || !widget.messages.any((message) => message.id == id)) {
      return false;
    }
    widget.controller.revealing = null;
    // Not mid-build, as scrolling notifies.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await _reveal(id);
      if (mounted) setState(() => _flashed = id);
    });
    return true;
  }

  /// The chat going back to where it was left scrolled up to
  /// ([GaiaController.scrolledTo]), which isn't saved over meanwhile.
  String? _restoring;

  /// [_chatId] newly in the list: back where it was left scrolled up to, or
  /// at its newest, rather than at the last chat's scroll; with [animate],
  /// its messages in view [_enter]ing once it's shown there.
  void _arrive({required bool animate}) {
    _restoring = null;
    _enterSlots.clear();
    if (animate && !MediaQuery.disableAnimationsOf(context)) {
      _enter.value = 0;
      final chatId = _chatId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _restoring == null && _chatId == chatId) {
          unawaited(_enter.forward());
        }
      });
    } else {
      _enter.value = 1;
    }
    // Silently, as mid-build; the list lays out afresh for the new chat.
    if (_scroll.hasClients) _scroll.position.correctPixels(0);
    final chatId = _chatId;
    final at = widget.controller.scrolledTo[chatId];
    if (chatId == null ||
        at == null ||
        !widget.messages.any((message) => message.id == at.id)) {
      return;
    }
    _restoring = chatId;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Gone on to another chat since.
      if (!mounted || _restoring != chatId) return;
      await _restore(at);
      // A frame more unshown, for [_place] to find what's over it there.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _restoring != chatId) return;
      // Entering from what's shown now, not what was built at the bottom.
      _enterSlots.clear();
      setState(() => _restoring = null);
      if (_enter.value < 1) unawaited(_enter.forward());
      _place();
    });
  }

  /// [at]'s message as far above the list's top as it was.
  Future<void> _restore(({String id, double into}) at) async {
    if (!_scroll.hasClients) return;
    final chatId = _restoring;
    // Not built, laid out around it first, as in [_reveal].
    if (_placed[at.id] == null) {
      final i = widget.messages.indexWhere((message) => message.id == at.id);
      final built = _placed.values.firstOrNull;
      final to = built == null
          ? null
          : GaiaSteadyList.jumpTo(built, widget.messages.length - 1 - i);
      if (to == null) return;
      _scroll.jumpTo(max(0.0, to - _scroll.position.viewportDimension));
      await WidgetsBinding.instance.endOfFrame;
      // Gone on to another chat since.
      if (!mounted || _restoring != chatId) return;
    }
    final list = context.findRenderObject();
    final box = _placed[at.id]?.findRenderObject();
    if (list is! RenderBox || box is! RenderBox || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero, ancestor: list).dy;
    // Reversed: scrolling further up moves it down as much.
    final position = _scroll.position;
    _scroll.jumpTo(
      (position.pixels - at.into - top).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  void _startRename(GaiaMessage message) {
    final title = message.chapter ?? '';
    _rename.value = TextEditingValue(
      text: title,
      selection: TextSelection(baseOffset: 0, extentOffset: title.length),
    );
    setState(() => _renaming = message.id);
    // Asked for, not autofocused, as the sidebar's rename.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _renaming == message.id) _renameFocus.requestFocus();
    });
  }

  /// Enter or a click away keeps the new title; Esc doesn't, nor does an
  /// empty one, which doesn't unpin.
  void _endRename({required bool keep}) {
    final id = _renaming;
    if (id == null) return;
    setState(() => _renaming = null);
    final message = widget.messages.where((m) => m.id == id).firstOrNull;
    if (keep && message != null) {
      unawaited(widget.controller.setChapter(message, _rename.text));
    }
  }

  /// What right-clicking a chapter's divider offers.
  List<GaiaMenuItem> _chapterMenu(GaiaMessage message) => [
    GaiaMenuItem(
      label: 'Rename chapter',
      icon: Icons.edit_outlined,
      onPressed: () => _startRename(message),
    ),
    GaiaMenuItem(
      label: 'Unpin chapter',
      icon: Icons.bookmark_remove_outlined,
      onPressed: () => unawaited(widget.controller.setChapter(message, null)),
    ),
  ];

  @override
  void didUpdateWidget(_Messages old) {
    super.didUpdateWidget(old);
    _place();
    final revealed = _takeReveal();
    final chatId = widget.messages.firstOrNull?.chatId;
    final sameChat = chatId == _chatId;
    _chatId = chatId;
    // A fork flying in ([land]): its chat shown, which it lands in, opened
    // where it lands rather than entering; or another, and it's off.
    var landing = false;
    if (_landing case final flying? when !sameChat) {
      if (flying.chat == null && _landsIn(flying.btw, widget.messages)) {
        landing = true;
        final [..., question, reply] = widget.messages;
        final anchor = widget.messages.length > 2
            ? widget.messages[widget.messages.length - 3]
            : null;
        flying
          ..chat = chatId
          ..question = question.id
          ..reply = reply.id
          ..anchor = anchor?.id;
        _bubbleKeys[question.id] = GlobalKey();
        _bubbleKeys[reply.id] = GlobalKey();
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => unawaited(_fly(flying)),
        );
      } else {
        _endLanding(rebuild: false);
      }
    }
    // The user's latest message new while a reply's claimed here: just sent
    // from this window, so it gathers in. Its reply may already be in after
    // it. The controller adds to the list it gave last time, so it's told
    // apart by [_seen]. Sent in the chat in view, or as a new chat's first
    // prompt: not one switched to, which a list built afresh since leaving
    // it hasn't seen.
    final question = widget.messages
        .where((message) => message.role == GaiaMessageRole.user)
        .lastOrNull;
    final sent =
        question != null &&
        widget.running &&
        !_seen.contains(question.id) &&
        (sameChat || widget.controller.justSent);
    if (sent) _appearing.add(question.id);
    _seen.addAll(widget.messages.map((message) => message.id));
    // A reveal places the new chat itself, unentered; the last chat's
    // restore, and its entrance, are off.
    if (!sameChat && revealed) {
      _restoring = null;
      _enterSlots.clear();
      _enter.value = 1;
    }
    // Not a first prompt sent from a new chat, which gathers in instead.
    if (!sameChat && !revealed) _arrive(animate: !sent && !landing);
    final was = _reply;
    final now = _reply = _latestReply(widget.messages);
    // A new reply in the same chat, running here: a message was sent from
    // this window, so down to it. One synced in from elsewhere leaves the
    // chat where it is.
    final replied =
        widget.running &&
        was != null &&
        now != null &&
        was.id != now.id &&
        was.chatId == now.chatId;
    // Down at once on sending too, not once its images are attached and its
    // reply starts. Not on switching to a chat running here, nor for a prompt
    // the queue or a paired device sent: the user may be reading further up.
    if ((!(sent && sameChat) && !replied) ||
        (question != null && widget.controller.sentAway(question.id)) ||
        !_scroll.hasClients ||
        _scroll.offset == 0) {
      return;
    }
    final reduced = MediaQuery.disableAnimationsOf(context);
    final held = _held = reduced || !replied ? null : was.id;
    final scrolled = Completer<void>();
    if (sent) _scrolled = scrolled.future;
    // Not mid-build, as scrolling notifies.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return scrolled.complete();
      if (reduced) {
        _scroll.jumpTo(0);
        return scrolled.complete();
      }
      _scroll
          .animateTo(
            0,
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeInOutCubic,
          )
          .then((_) {
            scrolled.complete();
            if (mounted && _held == held) setState(() => _held = null);
          });
    });
  }

  /// Whether [messages] end in [btw] forked: its question and answer.
  static bool _landsIn(GaiaBtw btw, List<GaiaMessage> messages) =>
      switch (messages) {
        [..., final question, final reply] =>
          question.role == GaiaMessageRole.user &&
              reply.role == GaiaMessageRole.assistant &&
              reply.text == btw.answer &&
              question.parts.whereType<GaiaTextPart>().firstOrNull?.text ==
                  btw.question,
        _ => false,
      };

  @override
  Future<void> land(
    GaiaBtw btw,
    GaiaBtwForkCard card,
    Future<void> Function() fork,
  ) async {
    final list = context.findRenderObject();
    final shot = _shotKey.currentContext?.findRenderObject();
    if (_landing != null ||
        _restoring != null ||
        list is! RenderBox ||
        shot is! RenderRepaintBoundary ||
        !_scroll.hasClients) {
      card.dispose();
      return fork();
    }
    // The last message the fork copies, which its history ends at.
    final copied = widget.messages
        .where((message) => message.seq <= btw.anchorSeq && !message.isDeleted)
        .lastOrNull;
    final anchor = _placed[copied?.id]?.findRenderObject();
    final pinned = _pinnedKey.currentContext?.findRenderObject();
    Rect local(Rect global) => list.globalToLocal(global.topLeft) & global.size;
    final landing = _Landing(
      btw: btw,
      card: card,
      panel: (panel: local(card.panel), view: local(card.view)),
      oldChat: shot.toImageSync(
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
      ),
      oldAnchor: anchor is RenderBox && anchor.attached && anchor.hasSize
          ? anchor.localToGlobal(Offset.zero, ancestor: list).dy
          : null,
      oldShared: anchor is RenderBox && anchor.attached && anchor.hasSize
          ? anchor.localToGlobal(Offset.zero, ancestor: list).dy +
                anchor.size.height
          : null,
      oldPinned: pinned is RenderBox && pinned.hasSize && !pinned.size.isEmpty
          ? pinned.localToGlobal(Offset.zero, ancestor: list) & pinned.size
          : null,
      oldUnder: _under(),
      motion: AnimationController(vsync: this, duration: kGaiaBtwForkDuration),
    );
    // Flown now: there's nothing left to draw beforehand.
    GaiaBtwForkWarmUp.done = true;
    _warmUp = null;
    landing.motion.addListener(() {
      if (!identical(_landing, landing) || landing.places == null) return;
      // The history down from where the old chat had it by scrolling, so
      // the list builds what comes into view.
      if (landing.scrolled != 0 && _scroll.hasClients) {
        // Less what it's scrolled itself since, as its foot's changed.
        final jumped = landing.jumped;
        if (jumped != null) landing.kept += _scroll.offset - jumped;
        landing.jumped = max(
          0.0,
          landing.shift +
              landing.scrolled * (1 - gaiaBtwForkMoved(landing.motion.value)) +
              landing.kept,
        );
        _scroll.jumpTo(landing.jumped!);
      }
      // The fades at the chat's edges come in as the panel goes.
      widget.controller.scrolledUnder.value = _under();
      WidgetsBinding.instance.addPostFrameCallback((_) => _follow(landing));
    });
    // The chat as it was, over the list, until the new one's there.
    setState(() => _landing = landing);
    widget.controller.refreshHeld = true;
    _growthOf(widget.controller).value = (
      before: {for (final chat in widget.controller.chats) chat.id},
      motion: landing.motion,
    );
    try {
      await fork();
    } catch (_) {
      if (mounted && identical(_landing, landing)) _endLanding();
      rethrow;
    }
    // Shown, the new chat is built a frame or so later.
    for (var i = 0; i < 3 && identical(_landing, landing); i++) {
      if (landing.chat != null) return;
      await WidgetsBinding.instance.endOfFrame;
    }
    if (mounted && identical(_landing, landing) && landing.chat == null) {
      _endLanding();
    }
  }

  @override
  void warmUp(GaiaBtw btw) {
    if (GaiaBtwForkWarmUp.done ||
        _warmUp != null ||
        _landing != null ||
        !mounted) {
      return;
    }
    setState(() => _warmUp = btw);
  }

  /// [landing]'s chat opened at the lines the panel showed, then the card
  /// flown into it.
  Future<void> _fly(_Landing landing) async {
    bool gone() => !mounted || !identical(_landing, landing);
    if (gone()) return;
    final list = context.findRenderObject();
    if (list is! RenderBox || !_scroll.hasClients) return _endLanding();
    Rect? at(BuildContext? built) => switch (built?.findRenderObject()) {
      final RenderBox box when box.attached && box.hasSize =>
        box.localToGlobal(Offset.zero, ancestor: list) & box.size,
      _ => null,
    };
    Rect? bubble(String? id) => at(_bubbleKeys[id]?.currentContext);
    final room = 8 + GaiaPinnedPrompt.heightOf(context) + 8;
    final reply = bubble(landing.reply);
    if (reply == null) return _endLanding();
    // The reply's text where the card's answer is, no further down than the
    // chat's end; then no further up than its question in view, clear of
    // the pinned prompt over the top, as in [_reveal].
    final answer = list.globalToLocal(landing.card.answer.topLeft);
    var shift = (answer.dy - reply.top - _MessageView._replyPadding.top).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    _scroll.jumpTo(shift);
    await WidgetsBinding.instance.endOfFrame;
    if (gone()) return;
    var question = bubble(landing.question);
    if (question != null && question.top > room) {
      shift = max(0.0, shift - (question.top - room));
      _scroll.jumpTo(shift);
      await WidgetsBinding.instance.endOfFrame;
      if (gone()) return;
      question = bubble(landing.question);
    }
    final landed = bubble(landing.reply);
    if (question == null || landed == null) return _endLanding();
    // The history from where the old chat had it, unless that's too far to
    // follow, or wasn't built, and it fades across.
    final from = landing.oldAnchor;
    final to = at(_placed[landing.anchor]);
    final historyBy = from == null || to == null ? null : from - to.top;
    final follows =
        historyBy != null && historyBy.abs() <= list.size.height * 0.8;
    // As much of it as the list scrolls; the rest moved as a whole.
    final scrolled = follows
        ? historyBy.clamp(-shift, _scroll.position.maxScrollExtent - shift)
        : 0.0;
    landing
      ..shift = shift
      ..scrolled = scrolled;
    _scroll.jumpTo(shift + scrolled);
    landing.jumped = shift + scrolled;
    setState(() {
      landing
        ..places = GaiaBtwForkPlaces.measure(
          landing.card,
          local: list.globalToLocal,
          area: list.size,
          bubble: question!,
          reply: landed,
        )
        ..historyBy = follows ? historyBy : null
        ..anchorTo = follows ? to?.top : null;
    });
    await landing.motion.forward();
    if (!gone()) _endLanding();
  }

  /// [landing]'s places, and its history's way, moved with the chat as laid
  /// out: the chat can still be moving under the flight once it's measured,
  /// as the panel closing gives it room. The history still starts where the
  /// old chat had it, and the card lands where its messages are.
  void _follow(_Landing landing) {
    final places = landing.places;
    final list = context.findRenderObject();
    if (!identical(_landing, landing) || places == null || list is! RenderBox) {
      return;
    }
    double? top(RenderObject? box) =>
        box is RenderBox && box.attached && box.hasSize
        ? box.localToGlobal(Offset.zero, ancestor: list).dy
        : null;
    final historyBy = landing.historyBy;
    final anchorTo = landing.anchorTo;
    // Where the last copied message is, against where it's due: where it
    // lands, and as far again as the history has still to come; else the
    // question or reply, against where they land.
    double? drift;
    if (historyBy != null && anchorTo != null) {
      final at = top(_placed[landing.anchor]?.findRenderObject());
      if (at != null) {
        drift =
            at -
            (anchorTo +
                historyBy * (1 - gaiaBtwForkMoved(landing.motion.value)));
      }
    } else {
      for (final (id, landed) in [
        (landing.question, places.bubble),
        (landing.reply, places.reply),
      ]) {
        final at = top(_bubbleKeys[id]?.currentContext?.findRenderObject());
        if (at == null) continue;
        drift = at - landed.top;
        break;
      }
    }
    if (drift == null || drift.abs() < 0.5) return;
    setState(() {
      landing.places = places.shifted(Offset(0, drift!));
      if (historyBy != null && anchorTo != null) {
        landing
          ..anchorTo = anchorTo + drift
          ..historyBy = historyBy - drift;
      }
    });
  }

  /// [_landing] done or off; with [rebuild], as it isn't mid-build.
  void _endLanding({bool rebuild = true}) {
    final landing = _landing;
    if (landing == null) return;
    if (rebuild) {
      setState(() => _landing = null);
    } else {
      _landing = null;
    }
    final controller = widget.controller;
    void release() {
      controller.refreshHeld = false;
      final growth = _growthOf(controller);
      if (identical(growth.value?.motion, landing.motion)) growth.value = null;
    }

    // Mid-build, the sidebar listening to the growth isn't marked then.
    if (rebuild) release();
    // Its pictures are painted until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!rebuild) release();
      landing.dispose();
    });
    _place();
  }

  @override
  void dispose() {
    if (identical(gaiaBtwForkLanders[widget.controller], this)) {
      gaiaBtwForkLanders[widget.controller] = null;
    }
    final growth = _growthOf(widget.controller);
    if (identical(growth.value?.motion, _landing?.motion)) growth.value = null;
    if (_landing != null) widget.controller.refreshHeld = false;
    _landing?.dispose();
    _rename.dispose();
    _renameFocus.dispose();
    _scroll.dispose();
    _over.dispose();
    _enter.dispose();
    super.dispose();
  }

  /// A clicked image opens among every image in the chat so far.
  void _open(GaiaImagePart image) {
    final images = [
      for (final message in widget.messages)
        ...message.parts.whereType<GaiaImagePart>(),
    ];
    showGaiaLightbox(
      context,
      images: images,
      initial: images.indexOf(image),
      imageFile: widget.imageFile,
    );
  }

  /// How far the list runs on under the header and the composer, over the
  /// fades there. None while it's unshown, going back to where it was.
  /// A fork flying in, they come in as its panel goes: the header's from
  /// none, the old chat's picture having its own; the composer's from the
  /// old chat's.
  ({double header, double composer}) _under() {
    final ({double header, double composer}) under =
        _scroll.hasClients && _restoring == null
        // Reversed: before is under the composer, after under the header.
        ? (
            header: (_scroll.position.extentAfter / kGaiaChatFade).clamp(
              0.0,
              1.0,
            ),
            composer: (_scroll.position.extentBefore / kGaiaChatFade).clamp(
              0.0,
              1.0,
            ),
          )
        : (header: 0.0, composer: 0.0);
    final landing = _landing;
    if (landing == null) return under;
    final shown = landing.places == null
        ? 0.0
        : gaiaBtwForkPanelGone(landing.motion.value);
    return (
      header: under.header * shown,
      composer: ui.lerpDouble(
        landing.oldUnder.composer,
        under.composer,
        shown,
      )!,
    );
  }

  /// [_over] afresh once the list's laid out.
  void _place() {
    if (_placing) return;
    _placing = true;
    // Called after a frame too, as a metrics notification comes: the
    // callback would otherwise wait for a frame nothing has asked for.
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _placing = false;
      if (!mounted) return;
      final (:pinned, :chapter, :chapterOff, :across) = _cutOff();
      final scrolledUp = _scroll.hasClients && _scroll.offset > 100;
      widget.controller.scrolledUnder.value = _under();
      final chatId = _chatId;
      // A source chat seen read-only leaves where it was last left.
      if (_restoring == null && chatId != null && !widget.readOnly) {
        final places = widget.controller.scrolledTo;
        !scrolledUp || across == null
            ? places.remove(chatId)
            : places[chatId] = across;
      }
      // Diagnostic for the to-bottom button stuck on screen.
      if (scrolledUp != _over.value.scrolledUp) {
        debugPrint(
          '[gaia] to-bottom ${scrolledUp ? 'shown' : 'hidden'}: offset '
          '${_scroll.hasClients ? _scroll.offset.round() : 'none'}, '
          'animations ${widget.controller.onScreen.value ? 'on' : 'off'}',
        );
      }
      _over.value = (
        chat: chatId,
        pinned: pinned,
        chapter: chapter,
        chapterOff: chapterOff,
        scrolledUp: scrolledUp,
      );
    });
    // Told of a change after a frame, as of metrics, there may be no next.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// [pinned]: the user's message, with text, heading the turn across the
  /// list's top, when that's scrolled above it. [chapter]: the message
  /// heading the chapter across the top, and [chapterOff] when its divider
  /// is scrolled above it. [across]: the message across the top, and how
  /// far it's scrolled above it.
  ({
    String? pinned,
    String? chapter,
    bool chapterOff,
    ({String id, double into})? across,
  })
  _cutOff() {
    const none = (pinned: null, chapter: null, chapterOff: false, across: null);
    final list = context.findRenderObject();
    if (list is! RenderBox) return none;
    final messages = widget.messages;
    for (final (i, message) in messages.indexed) {
      // Unbuilt messages have no place yet.
      final box = _placed[message.id]?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: list).dy;
      if (top + box.size.height <= 0) continue;
      // The first message reaching below the top: the one across it.
      final prompt = messages.lastIndexWhere(
        (message) => message.role == GaiaMessageRole.user,
        i,
      );
      var chapter = messages.lastIndexWhere(
        (message) => message.chapter != null,
        i,
      );
      // At the bottom, a chapter too near the end to reach the top is still
      // the one being read: the last whose divider is on screen.
      if (_scroll.hasClients &&
          _scroll.offset <= _scroll.position.minScrollExtent) {
        final last = messages.lastIndexWhere((message) {
          if (message.chapter == null) return false;
          final box = _placed[message.id]?.findRenderObject();
          return box is RenderBox &&
              box.hasSize &&
              box.localToGlobal(Offset.zero, ancestor: list).dy <
                  list.size.height;
        });
        if (last > chapter) chapter = last;
      }
      return (
        pinned:
            prompt < 0 ||
                (prompt == i && top >= 0) ||
                _pinnedLabel(messages[prompt]).isEmpty
            ? null
            : messages[prompt].id,
        chapter: chapter < 0 ? null : messages[chapter].id,
        // One below the top, from the bottom, has its divider in view.
        chapterOff: chapter >= 0 && chapter <= i && !(chapter == i && top >= 0),
        across: (id: message.id, into: -top),
      );
    }
    return none;
  }

  /// Up to [id]'s message, its top to the list's.
  Future<void> _reveal(String id) async {
    // Not built, the list is laid out around it, just above the top, rather
    // than through every message between, each costly to build; then the
    // last of the way is a glide.
    final i = widget.messages.indexWhere((message) => message.id == id);
    if (_placed[id] == null && i >= 0) {
      final built = _placed.values.firstOrNull;
      final at = built == null
          ? null
          : GaiaSteadyList.jumpTo(built, widget.messages.length - 1 - i);
      if (at == null) return;
      _scroll.jumpTo(max(0.0, at - _scroll.position.viewportDimension));
      await WidgetsBinding.instance.endOfFrame;
    }
    final box = _placed[id]?.findRenderObject();
    if (!mounted || box is! RenderBox) return;
    // With its top at the list's, the pinned prompt shows over it when its
    // turn's prompt or chapter's divider is above it ([_cutOff]): it's put
    // below that box instead, so the box doesn't cover its top.
    final messages = widget.messages;
    final prompt = messages.lastIndexWhere(
      (message) => message.role == GaiaMessageRole.user,
      i,
    );
    final chapter = messages.lastIndexWhere(
      (message) => message.chapter != null,
      i,
    );
    final pinned =
        (prompt >= 0 &&
            prompt != i &&
            _pinnedLabel(messages[prompt]).isNotEmpty) ||
        (chapter >= 0 && chapter < i);
    // The box's top, its height, and a gap under it.
    final room = pinned ? 8 + GaiaPinnedPrompt.heightOf(context) + 8 : 0.0;
    // Reversed, so its top to the list's, less [room].
    double offsetOf(RenderBox box) => min(
      RenderAbstractViewport.of(box).getOffsetToReveal(box, 1).offset + room,
      _scroll.position.maxScrollExtent,
    );
    var target = offsetOf(box);
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      final distance = target - _scroll.offset;
      final position = _scroll.position as ScrollPositionWithSingleContext;
      final glide = _GlideToMessage(
        position,
        target: () {
          final now = _placed[id]?.findRenderObject();
          if (now is RenderBox && now.attached) target = offsetOf(now);
          return target;
        },
        distance: distance,
        // Longer the further it goes, so a long way isn't a blur.
        duration: Duration(
          milliseconds: (250 + distance.abs() / 8).clamp(250, 600).round(),
        ),
        curve: Curves.easeInOutCubic,
        vsync: position.context.vsync,
      );
      position.beginActivity(glide);
      await glide.done;
    }
  }

  /// Down to the newest message.
  void _toBottom() {
    // Diagnostic for the to-bottom button stuck on screen.
    debugPrint('[gaia] to-bottom tapped');
    if (!_scroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) return _scroll.jumpTo(0);
    _scroll.animateTo(
      0,
      // Longer the further it goes, as in [_reveal].
      duration: Duration(
        milliseconds: (250 + _scroll.offset / 8).clamp(250, 600).round(),
      ),
      curve: Curves.easeInOutCubic,
    );
  }

  void _edit(GaiaMessage message) => widget.onEdit(message);

  void _attach(GaiaMessage message, {String? part}) =>
      widget.onAttach(message, part: part);

  /// An image's bytes onto the clipboard, as stored.
  Future<void> _copyImage(GaiaImagePart image) async {
    final path = await widget.imageFile(image.mediaId);
    final clipboard = SystemClipboard.instance;
    if (!mounted) return;
    if (path == null || clipboard == null) {
      showGaiaToast(
        context,
        mark: GaiaToastMark.error,
        title: 'Image not copied',
        body: path == null
            ? "It isn't on this device yet."
            : "Copying images isn't supported here.",
      );
      return;
    }
    try {
      final bytes = await File(path).readAsBytes();
      await clipboard.write([DataWriterItem()..add(_imageFormat(bytes))]);
    } on Exception catch (error) {
      if (!mounted) return;
      showGaiaToast(
        context,
        mark: GaiaToastMark.error,
        title: 'Image not copied',
        body: '$error',
      );
    }
  }

  /// [bytes] in its format, by its signature: a draft's still uploading
  /// can be a GIF or a BMP, a stored one a WebP; anything else is a JPEG.
  static FutureOr<EncodedData> _imageFormat(Uint8List bytes) {
    if (bytes.length > 1 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return Formats.bmp(bytes);
    }
    return switch (sniffImageFormat(bytes)) {
      SniffedImageFormat.png => Formats.png(bytes),
      SniffedImageFormat.gif => Formats.gif(bytes),
      SniffedImageFormat.webp => Formats.webp(bytes),
      _ => Formats.jpeg(bytes),
    };
  }

  /// [message]'s view: the one built last time while nothing it shows has
  /// changed.
  _MessageView _view(
    GaiaMessage message, {
    required double gutter,
    required GaiaTier? orbTier,
    required GlobalKey? orbKey,
    required GlobalKey? bubbleKey,
  }) {
    final uploading = {
      for (final part in message.parts)
        if (part is GaiaImagePart && widget.uploading.contains(part.mediaId))
          part.mediaId,
    };
    final appear = _appearing.contains(message.id);
    final scrolled = appear ? _scrolled : null;
    final last = _views[message.id];
    if (last != null &&
        last.appear == appear &&
        identical(last.scrolled, scrolled) &&
        identical(last.message, message) &&
        last.imageFile == widget.imageFile &&
        last.gutter == gutter &&
        last.orbTier == orbTier &&
        identical(last.orbKey, orbKey) &&
        identical(last.bubbleKey, bubbleKey) &&
        setEquals(last.uploading, uploading)) {
      return last;
    }
    return _views[message.id] = _MessageView(
      message: message,
      imageFile: widget.imageFile,
      uploading: uploading,
      onOpen: _open,
      onCopyImage: _copyImage,
      onEdit: _edit,
      onAttach: _attach,
      onRenameChapter: _startRename,
      controller: widget.controller,
      readOnly: widget.readOnly,
      gutter: gutter,
      orbTier: orbTier,
      orbKey: orbKey,
      bubbleKey: bubbleKey,
      appear: appear,
      scrolled: scrolled,
      onAppeared: () {
        if (mounted) setState(() => _appearing.remove(message.id));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final _Messages(:messages, :tier) = widget;
    // Where each message sits in the reversed list.
    final indices = {
      for (final (i, message) in messages.indexed)
        message.id: messages.length - 1 - i,
    };
    _views.removeWhere((id, _) => !indices.containsKey(id));
    _bubbleKeys.removeWhere((id, _) => !indices.containsKey(id));
    final landing = _landing;
    final held = messages.indexWhere((message) => message.id == _held);
    final latest = held >= 0
        ? held
        : messages.lastIndexWhere(
            (message) => message.role == GaiaMessageRole.assistant,
          );
    // Reversed, so the newest stays in view as a reply streams in.
    return LayoutBuilder(
      // Messages keep to a middle column of about 115 characters a line, as
      // in Claude's apps; narrower chats keep only a small gutter.
      builder: (context, constraints) {
        final gutter = max(16.0, (constraints.maxWidth - _column) / 2);
        final empty = messages.isEmpty && widget.controller.messagesLoaded;
        if (empty) {
          _greeting = widget.controller.currentChatId ?? GaiaDraft.newChatId;
          if (_greetingLeaving != null && _greetingLeftAt != null) {
            _greetingBack =
                SchedulerBinding.instance.currentFrameTimeStamp -
                _greetingLeftAt!;
          }
          _greetingLeaving = null;
          _greetingLine = widget.controller.greetingFor(_greeting!);
          _greetingHeight = constraints.maxHeight;
        } else if (_greeting != null) {
          // Sent from, or another chat opened: it goes with the sky. Only
          // where it's shown, and moving: otherwise nothing would see it
          // out (_EmptyChat.onLeft).
          if (constraints.maxHeight >= 200 &&
              !MediaQuery.disableAnimationsOf(context)) {
            _greetingLeaving = _greeting;
            _greetingLeftAt = SchedulerBinding.instance.currentFrameTimeStamp;
            _greetingQuick = !widget.controller.justSent;
          }
          _greeting = null;
        }
        final greeting = empty ? _greeting : _greetingLeaving;
        // The rail's entries (GAIA_CHAPTERS_HLD.md §6.3): the chat's start,
        // while no chapter heads it, then each chapter in order.
        final chapters = [
          if (messages.any((message) => message.chapter != null) &&
              messages.first.chapter == null)
            (id: messages.first.id, title: 'Start of chat'),
          for (final message in messages)
            if (message.chapter case final title?)
              (id: message.id, title: title),
        ];
        // Clear of the chapter rail where the gutter's too narrow.
        final left = chapters.isEmpty ? gutter : max(gutter, _railWidth);
        final list = ScrollConfiguration(
          // Scrolls without a bar.
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: GaiaSteadyList.builder(
            steady: true,
            controller: _scroll,
            reverse: true,
            padding: EdgeInsets.fromLTRB(left, 16, gutter, 4),
            // Clear of the composer's chips, which float over the list.
            foot: const GaiaFloatGap(),
            itemCount: messages.length,
            // A new message shifts the rest along; found by their keys,
            // they keep their views rather than each taking its neighbour's.
            findChildIndexCallback: (key) =>
                indices[(key as ValueKey<String>).value],
            itemBuilder: (context, index) {
              final i = messages.length - 1 - index;
              final message = messages[i];
              final movedReply = _replyHeadedBy(messages, i);
              final switched = movedReply == null
                  ? null
                  : _switchedFrom(messages, movedReply);
              final moved = movedReply == null || switched != null
                  ? null
                  : _movedAccount(messages, movedReply, widget.controller);
              final view = _view(
                message,
                gutter: left,
                orbTier: i == latest ? tier : null,
                orbKey: i == latest
                    ? _orbKeys.putIfAbsent(message.chatId, GlobalKey.new)
                    : null,
                bubbleKey: _bubbleKeys[message.id],
              );
              // The orb's reply is kept when scrolled out of the list, so
              // its orb doesn't bloom again on coming back.
              return _KeepAlive(
                key: ValueKey(message.id),
                keep: i == latest,
                child: _Placed(
                  id: message.id,
                  placed: _placed,
                  child: _Enter(
                    animation: _enter,
                    slot: _enter.value < 1
                        ? _enterSlots.putIfAbsent(
                            message.id,
                            () => _enterSlots.length,
                          )
                        : _enterSlots[message.id],
                    // A Column with or without a divider, since a prompt gets its
                    // divider once its reply starts: its view must carry on.
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Above a vendor divider: it heads the section.
                        if (message.chapter case final chapter?)
                          _ChapterDivider(
                            title: chapter,
                            renaming: _renaming == message.id,
                            rename: _rename,
                            renameFocus: _renameFocus,
                            onEndRename: _endRename,
                            menu: widget.readOnly
                                ? null
                                : () => _chapterMenu(message),
                          ),
                        if (switched != null || moved != null)
                          _VendorDivider(
                            text: moved == null
                                ? 'Switched to '
                                      '${kGaiaClis[messages[movedReply!].adapter]?.name ?? messages[movedReply].adapter} '
                                      '· a transcript carried over'
                                : 'Switched to $moved',
                          ),
                        _Flash(
                          on: _flashed == message.id,
                          onDone: () {
                            if (mounted && _flashed == message.id) {
                              setState(() => _flashed = null);
                            }
                          },
                          // A fork's question and answer, unseen as they fly
                          // in.
                          child: Opacity(
                            opacity: landing?.hides(message.id) ?? false
                                ? 0
                                : 1,
                            child: view,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
        return NotificationListener<Notification>(
          onNotification: (notification) {
            // The list's own, not a code block's scrolled sideways.
            if ((notification is ScrollNotification &&
                    notification.depth == 0) ||
                (notification is ScrollMetricsNotification &&
                    notification.depth == 0)) {
              _place();
              // The fades in the same frame as the scroll, not the next,
              // unless it's mid-frame.
              if (SchedulerBinding.instance.schedulerPhase !=
                  SchedulerPhase.persistentCallbacks) {
                widget.controller.scrolledUnder.value = _under();
              }
            }
            return false;
          },
          // Unpainted while going back to where the chat was left, so its
          // newest doesn't flash up first.
          child: Opacity(
            opacity: _restoring == null ? 1 : 0,
            child: RepaintBoundary(
              key: _shotKey,
              child: Stack(
                children: [
                  // A fork flying in: unseen until it's opened where it lands,
                  // then its history from where the old chat's was, under the
                  // old chat going. Always this deep, so the list is kept.
                  IgnorePointer(
                    ignoring: landing != null,
                    child: ClipRect(
                      // Until then clipped away rather than unpainted, so it
                      // isn't all painted for the first time on the flight's
                      // first frame.
                      clipper: landing != null && landing.places == null
                          ? const _Unseen()
                          : null,
                      clipBehavior: landing == null ? Clip.none : Clip.hardEdge,
                      child: AnimatedBuilder(
                        animation: landing?.motion ?? kAlwaysCompleteAnimation,
                        child: list,
                        builder: (context, list) {
                          final t = landing?.motion.value ?? 1;
                          return Opacity(
                            opacity: landing == null || landing.places == null
                                ? 1
                                : landing.historyBy == null
                                ? const Interval(0.5, 1).transform(t)
                                : 1,
                            child: Transform.translate(
                              offset: Offset(
                                0,
                                (landing?.moved ?? 0) *
                                    (1 - gaiaBtwForkMoved(t)),
                              ),
                              child: list,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  // The chat going under the header, and under the pinned
                  // prompt while there is one, fades into the surface: its
                  // lines aren't cut through the middle at either's edge.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: ValueListenableBuilder(
                        valueListenable: widget.controller.scrolledUnder,
                        builder: (context, under, _) => ValueListenableBuilder(
                          valueListenable: _over,
                          builder: (context, over, _) => _TopFade(
                            color: Theme.of(context).scaffoldBackgroundColor,
                            shown: under.header,
                            band: 8 + GaiaPinnedPrompt.heightOf(context),
                            covered:
                                _overShown(over.chat) &&
                                (over.pinned != null || over.chapterOff),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // A new chat says what the composer takes, rather than
                  // nothing at all: only where there's room for it. Rising in
                  // with the sky, and across from one new chat's line to
                  // another's. Left, it stays as the sky's exit passes it,
                  // under the same key so it isn't swapped out, and where it
                  // was.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: empty ? constraints.maxHeight : _greetingHeight,
                    // Listening: the card opens and closes with no rebuild here.
                    child: ListenableBuilder(
                      listenable: widget.controller,
                      builder: (context, _) => AnimatedSwitcher(
                        duration: GaiaMotion.move,
                        reverseDuration: GaiaMotion.quick,
                        // Only going fades here: coming, it rises in itself.
                        transitionBuilder: (child, animation) =>
                            AnimatedBuilder(
                              animation: animation,
                              child: child,
                              builder: (context, child) => Opacity(
                                opacity:
                                    animation.status == AnimationStatus.reverse
                                    ? animation.value
                                    : 1,
                                child: child,
                              ),
                            ),
                        // Not under `/routine`'s card, which floats over this
                        // (BUG-443).
                        child:
                            greeting != null &&
                                constraints.maxHeight >= 200 &&
                                !_routineCardShown
                            ? _EmptyChat(
                                key: ValueKey(greeting),
                                greeting: _greetingLine,
                                moon: _placedMoon(
                                  widget.controller,
                                  GaiaMoonPlace.greeting,
                                  size: 22,
                                ),
                                sendKey: '${_sendCombo(widget.controller)}',
                                leaving: empty
                                    ? null
                                    : _greetingQuick
                                    ? GaiaMotion.move
                                    : Duration(
                                        milliseconds:
                                            (widget
                                                        .controller
                                                        .debug
                                                        .skyExitTime *
                                                    1000)
                                                .round(),
                                      ),
                                back: _greetingBack,
                                onLeft: () {
                                  if (_greetingLeaving == greeting) {
                                    setState(() => _greetingLeaving = null);
                                  }
                                },
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    left: left,
                    right: gutter,
                    child: ValueListenableBuilder(
                      key: _pinnedKey,
                      valueListenable: _over,
                      builder: (context, over, _) {
                        final shown = _overShown(over.chat);
                        final pinned = !shown
                            ? null
                            : messages
                                  .where((message) => message.id == over.pinned)
                                  .firstOrNull;
                        final chapter = shown && over.chapterOff
                            ? messages
                                  .where(
                                    (message) =>
                                        message.id == over.chapter &&
                                        message.chapter != null,
                                  )
                                  .firstOrNull
                            : null;
                        return AnimatedSwitcher(
                          // Afresh as it's shown or not, so from one chat to
                          // another nothing fades; but going as a fork flies
                          // in, and coming as it's landed.
                          key: ValueKey(_overSettled(over.chat)),
                          duration: GaiaMotion.quick,
                          transitionBuilder: gaiaPinnedFade,
                          child: pinned == null && chapter == null
                              ? const SizedBox.shrink()
                              // One key for every prompt, so only coming and
                              // going fades the box.
                              : GaiaPinnedPrompt(
                                  key: const ValueKey('pinned'),
                                  id: pinned?.id,
                                  text: pinned == null
                                      ? null
                                      : _pinnedLabel(pinned),
                                  onTap: pinned == null
                                      ? null
                                      : () => _reveal(pinned.id),
                                  chapterId: chapter?.id,
                                  chapter: chapter?.chapter,
                                  onChapterTap: chapter == null
                                      ? null
                                      : () => _reveal(chapter.id),
                                ),
                        );
                      },
                    ),
                  ),
                  if (chapters.isNotEmpty)
                    Positioned(
                      top: 8,
                      left: 0,
                      child: ValueListenableBuilder(
                        valueListenable: _over,
                        builder: (context, over, _) => _ChapterRail(
                          chapters: chapters,
                          current:
                              chapters
                                  .where((entry) => entry.id == over.chapter)
                                  .map((entry) => entry.id)
                                  .firstOrNull ??
                              chapters.first.id,
                          onPick: (id) => unawaited(_reveal(id)),
                        ),
                      ),
                    ),
                  Positioned(
                    bottom: 20,
                    left: 0,
                    right: 0,
                    // Above the composer's chips under it.
                    child: GaiaAboveFloat(
                      child: Center(
                        child: ValueListenableBuilder(
                          valueListenable: _over,
                          // Not clicked while it fades out.
                          builder: (context, over, _) {
                            final shown = _overShown(over.chat);
                            return IgnorePointer(
                              ignoring: !(shown && over.scrolledUp),
                              // Over the composer's halo, not faded into it
                              // with the messages; outside the button's fade.
                              child: GaiaHaloHole(
                                child: AnimatedSwitcher(
                                  // As over the top.
                                  key: ValueKey(_overSettled(over.chat)),
                                  duration: GaiaMotion.quick,
                                  transitionBuilder: gaiaPinnedFade,
                                  child: shown && over.scrolledUp
                                      ? _ToBottom(onTap: _toBottom)
                                      : const SizedBox.shrink(),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  if (landing != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: GaiaBtwForkFlight(
                          motion: landing.motion,
                          card: landing.card,
                          panel: landing.panel,
                          oldChat: landing.oldChat,
                          places: landing.places,
                          historyBy: landing.historyBy,
                          oldShared: landing.oldShared,
                          oldPinned: landing.oldPinned,
                          btw: landing.btw,
                        ),
                      ),
                    ),
                  if (_warmUp case final btw? when landing == null)
                    Positioned.fill(
                      child: GaiaBtwForkWarmUp(
                        btw: btw,
                        onDone: () {
                          if (mounted) setState(() => _warmUp = null);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// None of what it clips: the chat a fork flies into, until it's placed.
class _Unseen extends CustomClipper<Rect> {
  const _Unseen();

  @override
  Rect getClip(Size size) => Rect.zero;

  @override
  bool shouldReclip(_Unseen oldClipper) => false;
}

/// A side question's fork flying into the chat ([GaiaBtwForkLander]).
/// A side question's fork flying in, by controller: the chats there were
/// as it started, and its motion, which its tile in the sidebar grows in
/// with.
typedef _Growth = ({Set<String> before, Animation<double> motion});
final _forkGrowth = Expando<ValueNotifier<_Growth?>>('btw fork growth');
ValueNotifier<_Growth?> _growthOf(GaiaController controller) =>
    _forkGrowth[controller] ??= ValueNotifier(null);

class _Landing {
  _Landing({
    required this.btw,
    required this.card,
    required this.panel,
    required this.oldChat,
    required this.oldAnchor,
    required this.oldShared,
    required this.oldPinned,
    required this.oldUnder,
    required this.motion,
  });

  final GaiaBtw btw;
  final GaiaBtwForkCard card;

  /// The panel and its card's view, in the list's box.
  final ({Rect panel, Rect view}) panel;

  /// The chat it was forked from as it showed, the top of the last message
  /// the fork copies there, unless it wasn't built, and how far the chat
  /// ran under its edges.
  final ui.Image oldChat;
  final double? oldAnchor;

  /// The bottom of the last message the fork copies, as [oldAnchor].
  final double? oldShared;

  /// Where the chat's pinned prompt was, if it had one.
  final Rect? oldPinned;
  final ({double header, double composer}) oldUnder;

  final AnimationController motion;

  /// The new chat, its question and reply, and the last message it copied,
  /// once it's shown.
  String? chat, question, reply, anchor;

  /// Where everything is, once the new chat's opened where it lands; and how
  /// far its history moves up from where the old chat had it, null for
  /// fading across.
  GaiaBtwForkPlaces? places;
  double? historyBy;

  /// Where the last message it copied lands, with [historyBy].
  double? anchorTo;

  /// Where the list was last scrolled to as the history moves, and how far
  /// it's since scrolled itself, as its foot changes under the panel
  /// closing: it keeps its text where it was so.
  double? jumped;
  double kept = 0;

  /// Where the new chat's scrolled to as it lands, and how much of
  /// [historyBy] it's scrolled from there as it starts; the rest, [moved],
  /// moves the list as a whole.
  double shift = 0, scrolled = 0;
  double get moved => (historyBy ?? 0) - scrolled;

  bool hides(String id) => id == question || id == reply;

  void dispose() {
    motion.dispose();
    card.dispose();
    oldChat.dispose();
  }
}

/// The chat's top edge: [color], the surface's, fading out downwards over
/// [kGaiaChatFade], as much as [shown]: as far as the messages are scrolled
/// under the header, so at the chat's start it isn't over its first. While
/// [covered] by the pinned prompt, solid for [band], the prompt's depth,
/// first, then fading out in full. A gradient over the list rather than a
/// mask on it, which would composite the whole chat every frame it scrolls.
class _TopFade extends StatelessWidget {
  const _TopFade({
    required this.color,
    required this.shown,
    required this.band,
    required this.covered,
  });

  final Color color;
  final double shown;
  final double band;
  final bool covered;

  @override
  Widget build(BuildContext context) {
    const fade = kGaiaChatFade;
    final top = gaiaFade(
      color.withValues(alpha: color.a * shown),
      clear: 1,
      full: 0,
    );
    final under = gaiaFade(color, clear: 1, full: band / (band + fade));
    return Stack(
      children: [
        Container(
          height: fade,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: top.colors,
              stops: top.stops,
            ),
          ),
        ),
        AnimatedOpacity(
          duration: GaiaMotion.quick,
          opacity: covered ? 1 : 0,
          child: Container(
            height: band + fade,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [color, ...under.colors],
                stops: [0, ...under.stops],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A message coming into view as its chat opens: rising a little as it
/// fades in, at its [slot] among those coming, from the newest up. A
/// message with no slot is simply there.
class _Enter extends StatelessWidget {
  const _Enter({
    required this.animation,
    required this.slot,
    required this.child,
  });

  final Animation<double> animation;
  final int? slot;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    builder: (context, child) {
      final slot = this.slot;
      // Past the eighth, they all come with it.
      final start = min(slot ?? 0, 7) * 0.06;
      final t = slot == null
          ? 1.0
          : Curves.easeOutCubic.transform(
              ((animation.value - start) / 0.5).clamp(0.0, 1.0),
            );
      return Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - t)),
          child: child,
        ),
      );
    },
    // Its own layer, so the message isn't painted again on each frame of it.
    child: RepaintBoundary(child: child),
  );
}

/// The sidebar's moon, clickable: an accent glow behind it on hover.
class _MoonButton extends StatefulWidget {
  const _MoonButton({required this.onPressed, required this.child});

  final VoidCallback onPressed;
  final Widget child;

  @override
  State<_MoonButton> createState() => _MoonButtonState();
}

class _MoonButtonState extends State<_MoonButton> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: GaiaMotion.quick,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                accent.withValues(alpha: _hovered ? 0.35 : 0),
                accent.withValues(alpha: 0),
              ],
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// The moon for [place], if it's placed there and on.
Widget? _placedMoon(
  GaiaController controller,
  GaiaMoonPlace place, {
  required double size,
}) {
  final debug = controller.debug;
  if (debug.skyMoonPlace != place) return null;
  final moon = gaiaMoonTime(
    debug.skyMoon,
    debug.skyMoonPhase,
    debug.skyMoonHour,
  );
  if (moon == null) return null;
  return GaiaMoonIcon(phase: moon.phase, model: debug.skyMoonModel, size: size);
}

/// What a chat with no messages shows: a line to start from, and the keys
/// worth knowing before the first message. Not clickable: the composer under
/// it already has the focus.
class _EmptyChat extends StatelessWidget {
  const _EmptyChat({
    super.key,
    required this.greeting,
    this.moon,
    required this.sendKey,
    this.leaving,
    this.back = Duration.zero,
    this.onLeft,
  });

  /// The chat's line, drawn once for it (GAIA_GREETINGS_HLD.md §5): this is
  /// rebuilt on every keystroke and resize.
  final String greeting;

  /// Before the line, at its height.
  final Widget? moon;

  /// The send keybind, as the user set it.
  final String sendKey;

  /// The sky's exit, a prompt sent or another chat opened: it goes through
  /// the first half of it, with the stars, and then [onLeft].
  final Duration? leaving;

  /// How long it comes back over, no longer [leaving] before it had gone.
  final Duration back;
  final VoidCallback? onLeft;

  @override
  Widget build(BuildContext context) {
    Widget hint(String key, String does) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(GaiaRadius.chip),
            border: Border.all(color: GaiaInk.hairline),
          ),
          child: Text(
            key,
            style: GaiaType.label.copyWith(color: GaiaInk.muted),
          ),
        ),
        const SizedBox(width: 6),
        Text(does, style: GaiaType.label.copyWith(color: GaiaInk.faint)),
      ],
    );
    // Shown at [rise] of the way in, and gone [fall] of the way: rising
    // in from a little below, and away above.
    Widget part(double rise, double fall, double by, Widget child) {
      final shown = Curves.easeOutCubic.transform(rise);
      final gone = Curves.easeInCubic.transform(fall);
      return Opacity(
        opacity: (shown * (1 - gone)).clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, by * (1 - shown) - by * gone),
          child: child,
        ),
      );
    }

    final text = Text(
      greeting,
      textAlign: TextAlign.center,
      style: const TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w500,
        color: GaiaInk.dim,
      ),
    );
    final line = moon == null
        ? text
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              moon!,
              const SizedBox(width: 12),
              Flexible(child: text),
            ],
          );
    final hints = Wrap(
      alignment: WrapAlignment.center,
      spacing: 20,
      runSpacing: 8,
      children: [
        hint('/', 'commands'),
        hint('Ctrl+V', 'paste an image'),
        hint(sendKey, 'send'),
      ],
    );
    return IgnorePointer(
      // In as it's built: the line, then the keys under it.
      child: TweenAnimationBuilder(
        tween: Tween(begin: 0.0, end: 1.0),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 750),
        builder: (context, enter, _) => TweenAnimationBuilder(
          // Out through the sky's exit: the keys first, then the line.
          tween: Tween(begin: 0.0, end: leaving == null ? 0.0 : 1.0),
          duration: leaving ?? back,
          onEnd: onLeft,
          builder: (context, leave, _) => Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              // The sky's stars kept out from behind it.
              child: GaiaSkyClear(
                // Going as the line does, the last of it to go.
                opacity:
                    1 -
                    Curves.easeInCubic.transform(
                      const Interval(0.15, 0.55).transform(leave),
                    ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    part(
                      const Interval(0, 0.7).transform(enter),
                      const Interval(0.15, 0.55).transform(leave),
                      10,
                      line,
                    ),
                    const SizedBox(height: 16),
                    part(
                      const Interval(0.3, 1).transform(enter),
                      const Interval(0.05, 0.4).transform(leave),
                      8,
                      hints,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Back down to the newest message, while scrolled up from it: a little
/// wider than tall, in the pinned prompt's colours.
class _ToBottom extends StatelessWidget {
  const _ToBottom({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.all(Radius.circular(GaiaRadius.chip)),
        boxShadow: [kGaiaChipShadow],
      ),
      child: Material(
        color: gaiaPromptColor(theme),
        shape: _chipShape,
        child: InkWell(
          customBorder: _chipShape,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Icon(
              Icons.keyboard_double_arrow_down_rounded,
              size: 18,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Notes its context in [placed], under [id], while it's built.
class _Placed extends StatefulWidget {
  const _Placed({required this.id, required this.placed, required this.child});

  final String id;
  final Map<String, BuildContext> placed;
  final Widget child;

  @override
  State<_Placed> createState() => _PlacedState();
}

class _PlacedState extends State<_Placed> {
  @override
  void initState() {
    super.initState();
    widget.placed[widget.id] = context;
  }

  @override
  void dispose() {
    if (widget.placed[widget.id] == context) widget.placed.remove(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Lights [child] in the accent as [on] turns true, and fades it back out,
/// then calls [onDone]: a message a search scrolled to, so it's found.
class _Flash extends StatefulWidget {
  const _Flash({required this.on, required this.onDone, required this.child});

  final bool on;
  final VoidCallback onDone;
  final Widget child;

  @override
  State<_Flash> createState() => _FlashState();
}

class _FlashState extends State<_Flash> with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void initState() {
    super.initState();
    if (widget.on) _run();
  }

  @override
  void didUpdateWidget(_Flash old) {
    super.didUpdateWidget(old);
    if (widget.on && !old.on) _run();
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    try {
      await _fade.forward(from: 0).orCancel;
    } on TickerCanceled {
      // Scrolled away mid-flash: done, or it would flash again rebuilt.
      if (!mounted) widget.onDone();
      return;
    }
    if (mounted) widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: _fade,
      builder: (context, child) {
        // Held lit for the first third, then faded out.
        final t = _fade.isAnimating
            ? 1 -
                  Curves.easeOut.transform(
                    ((_fade.value - 1 / 3) * 1.5).clamp(0.0, 1.0),
                  )
            : 0.0;
        // Unlit, nothing painted; kept in the tree, so the message isn't
        // rebuilt afresh as it lights. In front, as a bubble painted in the
        // chat's background would hide it behind.
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: t == 0
              ? const BoxDecoration()
              : BoxDecoration(
                  color: accent.withValues(alpha: 0.1 * t),
                  borderRadius: BorderRadius.circular(GaiaRadius.panel),
                  border: Border.all(color: accent.withValues(alpha: 0.4 * t)),
                ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

/// What [message] shows pinned over the chat: its first line, or failing
/// that what it attached, as "2 images, PDF file".
String _pinnedLabel(GaiaMessage message) {
  // A long paste as its token: its first line could be the whole log.
  final text = message.shownText.trim();
  if (text.isNotEmpty) return text.split('\n').first;
  final images = message.parts.whereType<GaiaImagePart>().length;
  final files = message.parts.whereType<GaiaFilePart>().toList();
  final type = files.length == 1 ? gaiaFileType(files.single) : null;
  return [
    if (images > 0) images == 1 ? '1 image' : '$images images',
    if (type == 'Folder' || type == 'File')
      type
    else if (type != null)
      '$type file'
    else if (files.length > 1)
      '${files.length} files',
  ].join(', ');
}

/// Scrolling to a message that a reply growing below keeps moving along the
/// list: what's animated is the distance left to it, as of each frame, rather
/// than the way to where it was when this started.
class _GlideToMessage extends DrivenScrollActivity {
  _GlideToMessage(
    super.delegate, {
    required this.target,
    required double distance,
    required super.duration,
    required super.curve,
    required super.vsync,
  }) : super(from: distance, to: 0);

  /// The list's offset with the message in place, now.
  final double Function() target;

  @override
  bool applyMoveTo(double value) => super.applyMoveTo(target() - value);
}

/// Keeps [child] built while scrolled out of its list, when [keep].
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({super.key, required this.keep, required this.child});

  final bool keep;
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.keep;

  @override
  void didUpdateWidget(_KeepAlive old) {
    super.didUpdateWidget(old);
    if (old.keep != widget.keep) updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// The adapter of the reply before [index]'s, when [index] is a reply on
/// another one: the point a chat moved between vendors (§7.4).
String? _switchedFrom(List<GaiaMessage> messages, int index) {
  final adapter = messages[index].adapter;
  // A reply that failed before any output may never have carried the
  // transcript over (a CLI command refused before catching up), so the
  // divider waits for one that got going. One that streamed some and then
  // failed had its session, and the transcript with it.
  bool neverStarted(GaiaMessage message) =>
      message.status == GaiaMessageStatus.error && message.parts.isEmpty;
  if (messages[index].role != GaiaMessageRole.assistant ||
      adapter == null ||
      neverStarted(messages[index])) {
    return null;
  }
  for (var i = index - 1; i >= 0; i--) {
    final earlier = messages[i];
    if (earlier.role != GaiaMessageRole.assistant ||
        earlier.adapter == null ||
        neverStarted(earlier)) {
      continue;
    }
    return earlier.adapter == adapter ? null : earlier.adapter;
  }
  return null;
}

/// The name of [index]'s account when it's a reply on another account than
/// the reply before it, on the same adapter: the point a chat moved (§6.5).
String? _movedAccount(
  List<GaiaMessage> messages,
  int index,
  GaiaController controller,
) {
  final message = messages[index];
  final adapter = message.adapter;
  if (message.role != GaiaMessageRole.assistant || adapter == null) return null;
  final account = message.account ?? kGaiaDefaultAccountId;
  for (var i = index - 1; i >= 0; i--) {
    final earlier = messages[i];
    if (earlier.role != GaiaMessageRole.assistant || earlier.adapter == null) {
      continue;
    }
    if (earlier.adapter != adapter ||
        (earlier.account ?? kGaiaDefaultAccountId) == account) {
      return null;
    }
    return controller
            .accountsFor(adapter)
            .where((known) => known.id == account)
            .firstOrNull
            ?.label ??
        'another account';
  }
  return null;
}

/// The reply whose divider, if it has one, would go before [index] (§6.5,
/// §7.4): a prompt carries its reply's, and a reply only its own when it has no
/// prompt.
int? _replyHeadedBy(List<GaiaMessage> messages, int index) {
  bool isPrompt(int i) => messages[i].role == GaiaMessageRole.user;
  if (isPrompt(index)) {
    return index + 1 < messages.length && !isPrompt(index + 1)
        ? index + 1
        : null;
  }
  return index > 0 && isPrompt(index - 1) ? null : index;
}

class _VendorDivider extends StatelessWidget {
  const _VendorDivider({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.labelSmall?.copyWith(color: kGaiaStatusRose);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          const Expanded(child: Divider()),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(text, style: muted),
          ),
          const Expanded(child: Divider()),
        ],
      ),
    );
  }
}

/// Above a message that starts a chapter (GAIA_CHAPTERS_HLD.md §6.2): its
/// title in the accent, with a bookmark, in [_VendorDivider]'s look. Renamed
/// in place, as the sidebar renames a chat.
class _ChapterDivider extends StatelessWidget {
  const _ChapterDivider({
    required this.title,
    required this.renaming,
    required this.rename,
    required this.renameFocus,
    required this.onEndRename,
    required this.menu,
  });

  final String title;
  final bool renaming;
  final TextEditingController rename;
  final FocusNode renameFocus;
  final void Function({required bool keep}) onEndRename;

  /// Null in a read-only chat.
  final List<GaiaMenuItem> Function()? menu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final style = theme.textTheme.labelSmall?.copyWith(color: accent);
    final label = renaming
        ? SizedBox(
            width: 240,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    onEndRename(keep: false),
              },
              // Out past the title a little, as it has no box of its own.
              child: GaiaAuroraEdge(
                focusNode: renameFocus,
                radius: GaiaRadius.chip,
                scale: 0.5,
                outset: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                // As the sidebar's rename: a click on the composer isn't
                // outside, but its focus going is.
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onFocusChange: (focused) {
                    if (!focused &&
                        (WidgetsBinding.instance.lifecycleState ??
                                AppLifecycleState.resumed) ==
                            AppLifecycleState.resumed) {
                      onEndRename(keep: true);
                    }
                  },
                  child: TextField(
                    controller: rename,
                    focusNode: renameFocus,
                    style: style,
                    decoration: const InputDecoration(
                      isCollapsed: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                    contextMenuBuilder: gaiaTextMenu,
                    onSubmitted: (_) => onEndRename(keep: true),
                    onTapOutside: (_) => onEndRename(keep: true),
                  ),
                ),
              ),
            ),
          )
        : null;
    final menu = this.menu;
    return GestureDetector(
      onSecondaryTapUp: menu == null
          ? null
          : (details) => showGaiaMenu(context, details.globalPosition, menu()),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        // The title isn't flexible, so the lines split all the room it leaves
        // and reach both edges; it is capped so a long one still ellipsizes.
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              const Expanded(child: Divider()),
              const SizedBox(width: 8),
              Icon(Icons.bookmark, size: 12, color: accent),
              const SizedBox(width: 4),
              label ??
                  ConstrainedBox(
                    // The gaps and bookmark, and 24 of line either side.
                    constraints: BoxConstraints(
                      maxWidth: max(0, constraints.maxWidth - 32 - 48),
                    ),
                    child: Text(
                      title,
                      style: style,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              const SizedBox(width: 8),
              const Expanded(child: Divider()),
            ],
          ),
        ),
      ),
    );
  }
}

/// How much of the chat's left the chapter rail takes, which the pinned bar
/// keeps clear of.
const _railWidth = 44.0;

/// The chat's chapters as faint lines down its top left
/// (GAIA_CHAPTERS_HLD.md §6.3): the one being read longer and in the accent,
/// the lines easing between lengths as the chat scrolls from one chapter to
/// the next. Hovered, they open into the chapters' titles, each clicked to
/// glide to it.
class _ChapterRail extends StatefulWidget {
  const _ChapterRail({
    required this.chapters,
    required this.current,
    required this.onPick,
  });

  final List<({String id, String title})> chapters;

  /// The id of the chapter being read.
  final String current;
  final void Function(String id) onPick;

  @override
  State<_ChapterRail> createState() => _ChapterRailState();
}

class _ChapterRailState extends State<_ChapterRail> {
  bool _open = false;

  /// A chapter's dash, in the rail and the list alike.
  Widget _dash(bool current, ThemeData theme, {double long = 18}) =>
      AnimatedContainer(
        duration: GaiaMotion.move,
        curve: Curves.easeOutCubic,
        width: current ? long : 10,
        height: 2,
        decoration: BoxDecoration(
          color: current
              ? theme.colorScheme.primary
              : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(1),
        ),
      );

  Widget _lines(ThemeData theme) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
    child: SizedBox(
      width: _railWidth - 26,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          for (final chapter in widget.chapters)
            _dash(chapter.id == widget.current, theme),
        ],
      ),
    ),
  );

  Widget _list(ThemeData theme) => Padding(
    // Its first dash where the rail's was.
    padding: const EdgeInsets.only(left: 6),
    child: Container(
      decoration: gaiaFloating(theme.colorScheme, radius: GaiaRadius.panel),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300, maxHeight: 360),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(4),
          child: IntrinsicWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final chapter in widget.chapters)
                  _row(chapter, chapter.id == widget.current, theme),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _row(
    ({String id, String title}) chapter,
    bool current,
    ThemeData theme,
  ) => Material(
    color: current ? GaiaInk.selected : Colors.transparent,
    borderRadius: BorderRadius.circular(GaiaRadius.chip),
    child: InkWell(
      borderRadius: BorderRadius.circular(GaiaRadius.chip),
      hoverColor: GaiaInk.hover,
      onTap: () {
        setState(() => _open = false);
        widget.onPick(chapter.id);
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 7, 12, 7),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _dash(current, theme, long: 14),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                chapter.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GaiaType.row.copyWith(
                  color: current ? Colors.white : GaiaInk.dim,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _open = true),
      onExit: (_) => setState(() => _open = false),
      child: AnimatedSwitcher(
        duration: GaiaMotion.quick,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            alignment: Alignment.topLeft,
            scale: Tween(begin: 0.96, end: 1.0).animate(animation),
            child: child,
          ),
        ),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topLeft,
          children: [...previous, ?current],
        ),
        child: _open
            ? KeyedSubtree(key: const ValueKey('list'), child: _list(theme))
            : KeyedSubtree(key: const ValueKey('rail'), child: _lines(theme)),
      ),
    );
  }
}

class _MessageView extends StatelessWidget {
  const _MessageView({
    required this.message,
    required this.imageFile,
    required this.uploading,
    required this.onOpen,
    required this.onCopyImage,
    required this.onEdit,
    required this.onAttach,
    required this.onRenameChapter,
    required this.controller,
    required this.readOnly,
    required this.gutter,
    required this.orbTier,
    required this.orbKey,
    this.bubbleKey,
    required this.appear,
    required this.scrolled,
    required this.onAppeared,
  });

  final GaiaMessage message;
  final Future<String?> Function(String mediaId) imageFile;
  final Set<String> uploading;
  final void Function(GaiaImagePart image) onOpen;
  final void Function(GaiaImagePart image) onCopyImage;
  final void Function(GaiaMessage message) onEdit;
  final void Function(GaiaMessage message, {String? part}) onAttach;

  /// Its chapter's title to edit in its divider.
  final void Function(GaiaMessage message) onRenameChapter;
  final GaiaController controller;

  /// As on [_ChatColumn]: copying only, its cards and checkboxes shown as
  /// they are.
  final bool readOnly;

  /// The list's margin either side of the messages.
  final double gutter;

  /// For the chat's latest reply, the tier its orb compacts into once it's
  /// done: the next message's; null for the rest, which have no orb.
  final GaiaTier? orbTier;

  /// The chat's orb's, which carries it on from one reply to the next.
  final GlobalKey? orbKey;

  /// Its bubble's, for a fork flying into it to find.
  final GlobalKey? bubbleKey;

  /// A message of the user's just sent from this window, to gather in;
  /// [onAppeared] once it has.
  final bool appear;

  /// Done once the list's down at it, for [appear] to wait for.
  final Future<void>? scrolled;
  final VoidCallback onAppeared;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    if (message.role == GaiaMessageRole.user) {
      final images = message.parts.whereType<GaiaImagePart>();
      final files = message.parts.whereType<GaiaFilePart>();
      // Long pastes float as cards with the files; the bubble shows only
      // their tokens, and none when that's all the text there is.
      final pastes = message.parts.whereType<GaiaPastePart>();
      final shown = message.shownText;
      final hasText = shown
          .replaceAll(gaiaPasteTokenPattern, '')
          .trim()
          .isNotEmpty;
      final window = message.parts.whereType<GaiaContextPart>().firstOrNull;
      final control = message.parts.whereType<GaiaElementPart>().firstOrNull;
      final quotes = message.parts.whereType<GaiaQuotePart>();
      final about = message.parts.whereType<GaiaMemoryRefPart>().firstOrNull;
      // Images and files float on their own above the prompt's bubble; a
      // message of only those has no bubble. Just sent, its text and
      // attachments gather in out of particles.
      return _HoverActions(
        alignment: Alignment.centerRight,
        inset: 0,
        copy: message.text,
        actions: readOnly ? _noActions : _actions,
        at: message.createdAt,
        controller: controller,
        child: GaiaAppear(
          play: appear,
          ready: images.isEmpty && scrolled == null
              ? null
              : () => Future.wait([
                  ?scrolled,
                  for (final image in images)
                    GaiaImageThumb.precache(
                      context,
                      imageFile(image.mediaId),
                      96,
                    ),
                ]),
          onDone: onAppeared,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (images.isNotEmpty || files.isNotEmpty || pastes.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 48, bottom: 8),
                  child: GaiaAppearPart(
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final image in images)
                          GestureDetector(
                            onSecondaryTapUp: (details) =>
                                showGaiaMenu(context, details.globalPosition, [
                                  GaiaMenuItem(
                                    label: 'Open',
                                    icon: Icons.open_in_full,
                                    onPressed: () => onOpen(image),
                                  ),
                                  GaiaMenuItem(
                                    label: 'Copy image',
                                    icon: Icons.content_copy,
                                    onPressed: () => onCopyImage(image),
                                  ),
                                ]),
                            child: GaiaImageThumb(
                              file: imageFile(image.mediaId),
                              label: image.label,
                              height: 96,
                              uploading: uploading.contains(image.mediaId),
                              onTap: () => onOpen(image),
                            ),
                          ),
                        for (final file in files)
                          GaiaFileCard(file: file, height: 56),
                        for (final paste in pastes)
                          GaiaPasteCard(paste: paste, height: 56),
                      ],
                    ),
                  ),
                ),
              if (window != null ||
                  control != null ||
                  quotes.isNotEmpty ||
                  about != null ||
                  hasText)
                _bubble(
                  key: bubbleKey,
                  gaiaPromptColor(theme),
                  Alignment.centerRight,
                  GaiaAppearPart(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (window != null) ...[
                          _ContextChip(label: window.label),
                          const SizedBox(height: 6),
                        ],
                        if (control != null) ...[
                          _ContextChip(
                            label: control.label,
                            icon: Icons.ads_click,
                          ),
                          const SizedBox(height: 6),
                        ],
                        // Each opens to the whole quote on a click.
                        for (final quote in quotes) ...[
                          GaiaQuoteReveal(
                            text: quote.text,
                            alignment: CrossAxisAlignment.end,
                            chip: _ContextChip(
                              label: quote.label,
                              icon: Icons.format_quote,
                            ),
                          ),
                          const SizedBox(height: 6),
                        ],
                        if (about != null) ...[
                          _ContextChip(
                            label: about.label,
                            icon: Icons.bookmark_outline,
                          ),
                          const SizedBox(height: 6),
                        ],
                        if (hasText) _text(shown),
                        _forking(muted),
                      ],
                    ),
                  ),
                )
              else
                const SizedBox(height: 4),
            ],
          ),
        ),
      );
    }
    final status = switch (message.status) {
      GaiaMessageStatus.streaming || GaiaMessageStatus.complete => null,
      // What it got as far as stays above this (§6.5).
      GaiaMessageStatus.error when gaiaRunLimited(message.error ?? '') =>
        'Stopped at the usage limit${_detail(message.error)}',
      GaiaMessageStatus.error => 'Error${_detail(message.error)}',
      GaiaMessageStatus.cancelled => 'Stopped',
      GaiaMessageStatus.interrupted => 'Interrupted',
      GaiaMessageStatus.aborted => 'Aborted',
    };
    final streaming = message.status == GaiaMessageStatus.streaming;
    // The orb sits just left of Gaia's text, in the gutter and the bubble's
    // padding. Where those are narrower than the orb and its margin, every
    // reply of hers is indented to make room, so none of them moves when one
    // starts or finishes.
    final indent = max(
      0.0,
      _orbMargin + kGaiaOrbSize + _orbGap - gutter - _bubblePadding.left,
    );
    final cardListsActions = message.parts.any(
      (part) => part is GaiaCardPart && gaiaListsEveryAction(part),
    );
    // The chat's own background, so Gaia's bubble shows only as the stars
    // fading behind it: behind each of its parts, not the widest one's
    // rectangle, so no starless band runs past a narrower card.
    final bubble = _bubble(
      key: bubbleKey,
      indent: indent,
      padding: _replyPadding,
      null,
      Alignment.centerLeft,
      _PartsBackdrop(
        color: theme.scaffoldBackgroundColor.withValues(alpha: 0.92),
        padding: _replyPadding,
        children: [
          for (final (index, part) in message.parts.indexed)
            _inert(
              part,
              _arrival(index, switch (part) {
                GaiaTextPart(:final text, :final checks) => _MessageText(
                  text: text,
                  message: message.text,
                  markdown: true,
                  menu: _menu,
                  onQuote: _onQuote,
                  checks: checks,
                  onCheck: readOnly
                      ? null
                      : (task) => controller.toggleCheck(message, index, task),
                ),
                // Its actions are on the activity card already: only the
                // reads show here, and nothing when there were none.
                GaiaActivityPart() => switch (cardListsActions
                    ? gaiaWithoutControls(part)
                    : part) {
                  null => const SizedBox.shrink(),
                  final part => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    // Rebuilt with the controller too: a result is kept after its
                    // call shows.
                    child: ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) => GaiaActivityChip(
                        label: gaiaActivityLabel(part.tools),
                        part: part,
                        subagents: controller.subagentsIn(message.id, index),
                        hasResult: (id) =>
                            controller.hasToolResult(message.chatId, id),
                        result: (id) =>
                            controller.toolResult(message.chatId, id),
                        openId: 'gaia open activity ${message.id} $index',
                      ),
                    ),
                  ),
                },
                GaiaRecallPart() => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: GaiaRecallChip(
                    part: part,
                    onOpen: controller.openMemory,
                    openId: 'gaia open recall ${message.id} $index',
                  ),
                ),
                // Padded as the compacting line it replaces is, so it lands
                // exactly where that was, for Comet's head to run along it:
                // space below only once something follows it.
                GaiaCompactPart() => Padding(
                  padding: EdgeInsets.only(
                    top: index == 0 ? 0 : 6,
                    bottom: index == message.parts.length - 1 ? 0 : 6,
                  ),
                  child: GaiaCompactChip(part: part),
                ),
                GaiaOverlapPart() => Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: GaiaOverlapChip(part: part),
                ),
                // Rebuilt with the controller, not the message: whether it's
                // waiting and what's picked aren't on the message.
                GaiaCardPart() => ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => GaiaCardView(
                    card: part,
                    waiting: controller.cards.isWaiting(part.id),
                    picks: controller.cardPicks(part.id),
                    fields: part.kind == GaiaCardKind.proposal
                        ? controller.proposalFields(part)
                        : null,
                    sendKey: '${_sendCombo(controller)}',
                    onPick: (index) => _clickOption(controller, part, index),
                    onAnswer: () => _answerQuestion(controller, part),
                    onAllow: part.kind == GaiaCardKind.proposal
                        ? () => controller.acceptProposal(part)
                        : () => controller.allowCard(part),
                    onReject: () => controller.rejectCard(part),
                    onEdit: (key, value) =>
                        controller.editProposal(part, key, value),
                    onAcceptAll: controller.openProposals.length > 1
                        ? controller.acceptAllProposals
                        : null,
                    onRunAll: () => controller.approveControl(part, once: true),
                    onRunNext: () =>
                        controller.approveControl(part, once: false),
                  ),
                ),
                // Rebuilt with the controller too: its edited text and topics,
                // and where placement filed it, aren't on the message.
                GaiaMemoryPart() => ListenableBuilder(
                  key: ValueKey(part.memoryId),
                  listenable: controller,
                  builder: (context, _) => GaiaMemoryCard(
                    memory: part,
                    text: controller.memoryText(part),
                    onEdit: (text) => controller.editMemory(part, text),
                    filing: controller.memoryFiling(part),
                    onTopics: (topics) =>
                        controller.editMemoryTopics(part, topics),
                    onNewTopic: (take) => controller.takeNewTopic(part, take),
                    topicChoices: controller.memoryTopics,
                    onRemember: (pin) => controller.decideMemory(
                      message,
                      part,
                      accept: true,
                      pin: pin,
                    ),
                    // "Update this?" (GAIA_MEMORY_TOPICS_HLD.md §27.3), undone
                    // from its toast.
                    onUpdate: () async {
                      final undo = await controller.updateMemoryCard(
                        message,
                        part,
                      );
                      if (undo == null || !context.mounted) return;
                      showGaiaToast(
                        context,
                        mark: GaiaToastMark.done,
                        title: 'Updated',
                        body: part.was ?? '',
                        onUndo: () => unawaited(undo()),
                      );
                    },
                    onDismiss: () async {
                      // Undoable, as the memory inbox's Dismiss is.
                      if (!await controller.decideMemory(
                            message,
                            part,
                            accept: false,
                          ) ||
                          !context.mounted) {
                        return;
                      }
                      showGaiaToast(
                        context,
                        mark: GaiaToastMark.done,
                        title: 'Dismissed',
                        body: 'Click to undo',
                        onTap: () => controller.restoreMemory(message, part),
                      );
                    },
                  ),
                ),
                GaiaRevisionPart() => GaiaRevisionCard(
                  key: ValueKey(part.id),
                  revision: part,
                  sendKey:
                      controller.asking == part.memoryId &&
                          controller.openRevision(part.memoryId)?.$2.id ==
                              part.id
                      ? '${_sendCombo(controller)}'
                      : null,
                  onEdit: (text, topics) =>
                      controller.editRevision(part, text, topics),
                  onGone: () => controller.forgetRevisionEdit(part),
                  onApply: (text, topics) => unawaited(
                    controller.decideRevision(
                      message,
                      part,
                      accept: true,
                      text: text,
                      topics: topics,
                    ),
                  ),
                  onDismiss: () => unawaited(
                    controller.decideRevision(message, part, accept: false),
                  ),
                ),
                GaiaTopicMovePart() => GaiaTopicMoveCard(
                  key: ValueKey(part.id),
                  move: part,
                  onApply: () => unawaited(
                    controller.decideTopicMove(message, part, accept: true),
                  ),
                  onDismiss: () => unawaited(
                    controller.decideTopicMove(message, part, accept: false),
                  ),
                ),
                // Only the user's messages carry attachments and context.
                GaiaImagePart() ||
                GaiaFilePart() ||
                GaiaPastePart() ||
                GaiaContextPart() ||
                GaiaElementPart() ||
                GaiaQuotePart() ||
                GaiaMemoryRefPart() ||
                GaiaUnknownPart() => const SizedBox.shrink(),
              }),
            ),
          // Rebuilt with the controller: a compaction isn't on the message.
          // With the debug menu too, for the look it's shown in.
          if (streaming)
            ListenableBuilder(
              listenable: Listenable.merge([controller, controller.debug]),
              builder: (context, _) => !controller.compacting(message.id)
                  ? const SizedBox.shrink()
                  // In the reply's own text, where what follows it will
                  // show: on the first line when nothing came before it.
                  // Padded as the chip that replaces it is, so the reply
                  // keeps its height and, pinned at the bottom, nothing moves.
                  : Padding(
                      padding: EdgeInsets.only(
                        top: message.parts.isEmpty ? 0 : 6,
                      ),
                      child: GaiaCompactingLine(
                        look: controller.debug.compactLook,
                        style: DefaultTextStyle.of(context).style.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
            ),
          // Rebuilt with the controller: a retry isn't on the message. The
          // CLI's own retry line, with its countdown, over a cut-off note,
          // under the cut-off text, faded, for reading while it retries.
          if (streaming)
            ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final line = switch ((
                  controller.retryingOf(message.id),
                  controller.cutOff(message.id),
                )) {
                  // Text that stopped coming, with nothing said of why.
                  (null, false) => switch (controller.waitingSince(
                    message.id,
                  )) {
                    final since? when !controller.compacting(message.id) =>
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: GaiaWaitingLine(
                          key: ValueKey(since),
                          since: since,
                          style: muted,
                        ),
                      ),
                    _ => const SizedBox.shrink(),
                  },
                  (final retry?, _) => Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: GaiaRetryLine(
                      key: ValueKey(retry),
                      retry: retry,
                      style: muted?.copyWith(color: kGaiaStatusRose),
                    ),
                  ),
                  (null, true) => Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Connection dropped, retrying…',
                      style: muted?.copyWith(color: kGaiaStatusRose),
                    ),
                  ),
                };
                final cut = controller.cutOffText(message.id);
                if (cut == null || cut.isEmpty) return line;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Opacity(
                      opacity: 0.4,
                      child: _MessageText(
                        text: cut,
                        message: cut,
                        markdown: true,
                        menu: _menu,
                        onQuote: _onQuote,
                      ),
                    ),
                    line,
                  ],
                );
              },
            ),
          if (status != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                status,
                style: muted?.copyWith(
                  color: message.status == GaiaMessageStatus.error
                      ? theme.colorScheme.error
                      : kGaiaStatusRose,
                ),
              ),
            ),
          // Rebuilt with the controller: whether it's still the last reply
          // isn't on the message.
          if (message.status == GaiaMessageStatus.error && !readOnly)
            ListenableBuilder(
              listenable: controller,
              builder: (context, _) => controller.canRetry(message)
                  ? Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: GaiaButton(
                        label: 'Retry',
                        size: 28,
                        padding: 12,
                        onPressed: () => unawaited(controller.retryFailed()),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          _forking(muted),
        ],
      ),
    );
    final tier = orbTier;
    final replyLabel = controller.replyLabel(message);
    // Just off the text, however wide the gutter, and level with
    // the newest line: the bubble's margin and padding below it, then half a
    // line. A Stack with or without the orb, so the bubble isn't built
    // afresh as the orb comes and goes. Its actions' icons line up with its
    // text; none while it streams.
    return _HoverActions(
      alignment: Alignment.centerLeft,
      inset: indent + _bubblePadding.left - kGaiaActionIconPadding,
      above: _HoverActions._above - _replyPadding.bottom,
      copy: message.text,
      actions: streaming
          ? null
          : readOnly
          ? _noActions
          : _actions,
      label: replyLabel?.model,
      labelTip: replyLabel?.account,
      at: message.createdAt,
      controller: controller,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          bubble,
          if (tier != null)
            Positioned(
              left: indent + _bubblePadding.left - kGaiaOrbSize - _orbGap,
              bottom:
                  _bubbleMargin + _replyPadding.bottom + 10 - kGaiaOrbSize / 2,
              // Rebuilt with the controller: a wait isn't on the message.
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => GaiaOrb(
                  key: orbKey,
                  tier: tier.index,
                  startedAt: message.createdAt,
                  state: !streaming
                      ? GaiaOrbState.glyph
                      : message.parts.lastOrNull is GaiaTextPart &&
                            controller.waitingSince(message.id) == null
                      ? GaiaOrbState.speaking
                      : GaiaOrbState.thinking,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// A read-only chat's hover bar: Copy and when, nothing that acts.
  static List<GaiaMenuItem> _noActions() => const [];

  /// The part at [index], arriving out of Stardust alone's core when it's
  /// what took a compaction's place.
  Widget _arrival(int index, Widget view) => GaiaCompactArrival(
    play:
        controller.compactArrival(message.id) == index &&
        controller.debug.compactLook == GaiaCompactLook.stardustAlone,
    ending: controller.debug.compactEnding,
    child: view,
  );

  /// [part]'s view, taking no clicks in a read-only chat where a click
  /// would write or leave it: a card's answers, the recall chip's link.
  Widget _inert(GaiaPart part, Widget view) =>
      readOnly && part is! GaiaTextPart && part is! GaiaActivityPart
      ? IgnorePointer(child: view)
      : view;

  /// A message's rectangle, hugging its text. Nearly opaque, so the
  /// starfield behind it is almost gone but the stars around it aren't.
  /// No [color] leaves the backdrop to [child], as Gaia's [_PartsBackdrop].
  Widget _bubble(
    Color? color,
    Alignment alignment,
    Widget child, {
    double indent = 0,
    EdgeInsets padding = _bubblePadding,
    Key? key,
  }) {
    return Align(
      alignment: alignment,
      child: _menuArea(
        Padding(
          // The user's keep clear of the left, so their side stays theirs.
          padding: EdgeInsets.only(
            bottom: _bubbleMargin,
            left: alignment == Alignment.centerRight ? 48 : indent,
          ),
          child: Container(
            key: key,
            padding: padding,
            decoration: color == null
                ? null
                : BoxDecoration(
                    color: color.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(GaiaRadius.panel),
                  ),
            child: child,
          ),
        ),
      ),
    );
  }

  /// What right-clicking the message offers, beyond its text's own and
  /// [target]'s.
  List<GaiaMenuItem> _menu([
    GaiaMarkdownTarget target = const GaiaMarkdownTarget(),
  ]) => [
    if (message.text.isNotEmpty)
      GaiaMenuItem(
        label: 'Copy message',
        icon: Icons.copy_all,
        onPressed: () => Clipboard.setData(ClipboardData(text: message.text)),
      ),
    // On a code block, [target] copies that one.
    if (gaiaCodeBlocks(message.text) case final code
        when code.isNotEmpty && target.code == null)
      GaiaMenuItem(
        label: code.length == 1 ? 'Copy code' : 'Copy all code',
        icon: Icons.code,
        onPressed: () =>
            Clipboard.setData(ClipboardData(text: code.join('\n\n'))),
      ),
    if (!readOnly) ...[
      if (target.section case final section?)
        GaiaMenuItem(
          label: 'Attach section',
          icon: Icons.format_quote,
          onPressed: () => onAttach(message, part: section),
        ),
      if (target.selected case final selected?)
        GaiaMenuItem(
          label: 'Attach selection',
          icon: Icons.format_quote,
          onPressed: () => onAttach(message, part: selected),
        )
      else if (message.text.isNotEmpty)
        GaiaMenuItem(
          label: 'Attach as context',
          icon: Icons.format_quote,
          onPressed: () => onAttach(message),
        ),
    ],
    if (!readOnly) ..._actions(),
    if (message.chapter != null && !readOnly) ...[
      GaiaMenuItem(
        label: 'Rename chapter',
        icon: Icons.edit_outlined,
        onPressed: () => onRenameChapter(message),
      ),
      GaiaMenuItem(
        label: 'Unpin chapter',
        icon: Icons.bookmark_remove_outlined,
        onPressed: () => unawaited(controller.setChapter(message, null)),
      ),
    ],
  ];

  /// What the bar under the message offers on hover after copying it, as
  /// Claude's desktop app does: those of [_menu] that act on the message.
  List<GaiaMenuItem> _actions() => [
    if (message.role == GaiaMessageRole.user &&
        (message.text.isNotEmpty ||
            message.parts.any((part) => part is GaiaQuotePart)))
      GaiaMenuItem(
        label: 'Edit & resend',
        icon: Icons.edit_outlined,
        onPressed: () => onEdit(message),
      ),
    // Not a reply still streaming, which no fork copies (§3).
    if (message.status != GaiaMessageStatus.streaming)
      GaiaMenuItem(
        label: 'Fork from here',
        icon: Icons.call_split,
        onPressed: () => unawaited(controller.forkChat(message)),
      ),
    // Not where nothing would be dropped, or what's dropped is still coming
    // (GAIA_REWIND_HLD.md §3).
    if (controller.canRewind(message))
      GaiaMenuItem(
        label: 'Rewind to here',
        icon: Icons.history,
        onPressed: () => unawaited(controller.rewindChat(message)),
      ),
    // Not a reply still streaming, whose text can still change
    // (GAIA_CHAPTERS_HLD.md §6.1).
    if (controller.canPinChapter(message))
      GaiaMenuItem(
        label: 'Pin as chapter',
        icon: Icons.bookmark_add_outlined,
        onPressed: () => unawaited(controller.pinChapter(message)),
      ),
  ];

  /// Selectable, with the message's actions in its right-click menu. Gaia's
  /// as Markdown (§9.5); the user's as they typed it.
  Widget _text(String text, {bool markdown = false}) => _MessageText(
    text: text,
    message: message.text,
    markdown: markdown,
    menu: _menu,
    onQuote: _onQuote,
  );

  /// Attach selection, for the quote hotkey.
  ValueChanged<String>? get _onQuote =>
      readOnly ? null : (selected) => onAttach(message, part: selected);

  /// "Forking…" while a fork from here waits on a prompt just sent. Rebuilt
  /// with the controller: that isn't on the message.
  Widget _forking(TextStyle? style) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => controller.forkingAt != message.id
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const GaiaSpinner(size: 14, label: 'Forking'),
                const SizedBox(width: 6),
                Text('Forking…', style: style),
              ],
            ),
          ),
  );

  /// Right-clicked off its text, as on the bubble's padding: the message's
  /// actions alone.
  Widget _menuArea(Widget child) => Builder(
    builder: (context) => GestureDetector(
      onSecondaryTapUp: (details) {
        final items = _menu();
        if (items.isNotEmpty) {
          showGaiaMenu(context, details.globalPosition, items);
        }
      },
      child: child,
    ),
  );

  /// Below each bubble, above its actions' bar.
  static const _bubbleMargin = 0.0;

  /// Between the orb and Gaia's text.
  static const _orbGap = 10.0;

  /// At least this between the orb and the chat's left edge.
  static const _orbMargin = 16.0;

  /// Gaia's: a little below, so her last line clears the faint bubble, which
  /// her actions' bar makes up for, sitting as far under her text as the
  /// user's do under their bubble.
  static const _replyPadding = EdgeInsets.fromLTRB(12, 8, 12, 4);

  static const _bubblePadding = EdgeInsets.symmetric(
    horizontal: 12,
    vertical: 8,
  );

  static String _detail(String? error) => error == null ? '' : ': $error';
}

/// "3:42 PM" today, "Yesterday", "Mon" within the week, "Sep 20" this year,
/// "Sep 20, 2025" before: when a message was sent, rounded to its day.
String gaiaWhenLabel(DateTime at, DateTime now) {
  final local = at.toLocal();
  final days = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(local.year, local.month, local.day)).inDays;
  if (days <= 0) return formatTime12Hour(local);
  if (days == 1) return 'Yesterday';
  if (days < 7) return DateFormat.E().format(local);
  if (local.year == now.year) return DateFormat.MMMd().format(local);
  return DateFormat.yMMMd().format(local);
}

/// A message, with a bar of faint icons under it while the cursor's anywhere
/// across its row, as in Claude's desktop app: Copy, then [actions]. The bar's
/// room is always kept, so nothing moves as it shows.
class _HoverActions extends StatefulWidget {
  const _HoverActions({
    required this.alignment,
    required this.inset,
    required this.copy,
    required this.actions,
    required this.controller,
    required this.child,
    this.above = _above,
    this.label,
    this.labelTip,
    this.at,
  });

  /// The bar's side: the message's own.
  final Alignment alignment;

  /// From the bar's side to its first icon's button.
  final double inset;

  /// The text Copy puts on the clipboard; no Copy when null or empty.
  final String? copy;

  /// Null for no bar.
  final List<GaiaMenuItem> Function()? actions;

  /// What [actions] depend on beyond the message, as whether a rewind's
  /// possible.
  final GaiaController controller;
  final Widget child;

  /// Between the message and the icons' hover boxes.
  final double above;

  /// Muted text after the icons, as which model wrote a reply, with
  /// [labelTip] (its account) on hover.
  final String? label;
  final String? labelTip;

  /// When the message was sent, as a muted "Yesterday" with the exact time
  /// on hover: past the icons on the left, before them on the right.
  final DateTime? at;

  /// Between the message and the icons' hover boxes, and below them, as in
  /// Claude's desktop app.
  static const _above = 4.0;
  static const _below = 8.0;

  /// From the time's or model's middle to the top of its tooltip: just under
  /// the text, not as far down as the icons' (sized for their 32px boxes).
  static const _tipOffset = 17.0;

  @override
  State<_HoverActions> createState() => _HoverActionsState();
}

class _HoverActionsState extends State<_HoverActions>
    with SingleTickerProviderStateMixin {
  var _hovered = false;

  /// Focus on the row or one of its icons, which shows the bar as hovering
  /// does, so Tab reaches its actions.
  var _focused = false;

  /// The bar's opacity; it's built only while not dismissed.
  late final _fade = AnimationController(
    vsync: this,
    duration: GaiaMotion.quick,
  )..addStatusListener((_) => setState(() {}));

  /// Copy's icon a tick for a moment after copying.
  var _copied = false;
  Timer? _copiedTimer;

  @override
  void didUpdateWidget(_HoverActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A reply that finishes streaming under the cursor fades its bar in.
    _sync();
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  void _hover(bool hovered) {
    _hovered = hovered;
    _sync();
  }

  void _focus(bool focused) {
    _focused = focused;
    _sync();
  }

  void _sync() {
    if ((_hovered || _focused) && widget.actions != null) {
      unawaited(_fade.forward());
    } else {
      unawaited(_fade.reverse());
    }
  }

  void _copy(String text) {
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    _copiedTimer?.cancel();
    setState(() => _copied = true);
    _copiedTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final actions = widget.actions;
    final shown = (_hovered || _focused) && actions != null;
    final muted = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final right = widget.alignment == Alignment.centerRight;
    final at = widget.at?.toLocal();
    final when = at == null
        ? null
        : Padding(
            padding: right
                ? const EdgeInsets.only(right: 6)
                : const EdgeInsets.only(left: 6),
            child: Tooltip(
              message: DateFormat.yMMMMEEEEd().add_jm().format(at),
              verticalOffset: _HoverActions._tipOffset,
              child: Text(gaiaWhenLabel(at, DateTime.now()), style: muted),
            ),
          );
    return Focus(
      onFocusChange: _focus,
      child: MouseRegion(
        opaque: false,
        hitTestBehavior: HitTestBehavior.translucent,
        onEnter: (_) => _hover(true),
        onExit: (_) => _hover(false),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            widget.child,
            SizedBox(height: widget.above),
            SizedBox(
              height: kGaiaActionIconExtent,
              child: _fade.isDismissed || actions == null
                  ? null
                  : IgnorePointer(
                      ignoring: !shown,
                      child: FadeTransition(
                        opacity: _fade,
                        child: Align(
                          alignment: widget.alignment,
                          child: Padding(
                            padding: widget.alignment == Alignment.centerRight
                                ? EdgeInsets.only(right: widget.inset)
                                : EdgeInsets.only(left: widget.inset),
                            // Rebuilt with the controller: what's offered isn't
                            // all on the message.
                            child: ListenableBuilder(
                              listenable: widget.controller,
                              builder: (context, _) => Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (right && when != null) when,
                                  if (widget.copy case final text?
                                      when text.isNotEmpty)
                                    GaiaButton(
                                      tooltip: _copied ? 'Copied' : 'Copy',
                                      icon: _copied ? Icons.check : Icons.copy,
                                      size: kGaiaActionIconExtent,
                                      iconSize: 16,
                                      onPressed: () => _copy(text),
                                    ),
                                  for (final action in actions())
                                    GaiaButton(
                                      tooltip: action.label,
                                      icon: action.icon!,
                                      size: kGaiaActionIconExtent,
                                      iconSize: 16,
                                      onPressed: action.onPressed,
                                    ),
                                  if (widget.label case final label?)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 6),
                                      child: switch (widget.labelTip) {
                                        final tip? => Tooltip(
                                          message: tip,
                                          verticalOffset:
                                              _HoverActions._tipOffset,
                                          child: Text(label, style: muted),
                                        ),
                                        null => Text(label, style: muted),
                                      },
                                    ),
                                  if (!right &&
                                      when != null &&
                                      widget.label != null)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 6),
                                      child: Text('·', style: muted),
                                    ),
                                  if (!right && when != null) when,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: _HoverActions._below),
          ],
        ),
      ),
    );
  }
}

/// A message's text, selectable, with [menu] after its own buttons in its
/// right-click menu.
class _MessageText extends StatefulWidget {
  const _MessageText({
    required this.text,
    required this.message,
    required this.markdown,
    required this.menu,
    required this.onQuote,
    this.checks = const {},
    this.onCheck,
  });

  final String text;

  /// The whole message's text, which [text] can be a part of.
  final String message;
  final bool markdown;

  /// As on [GaiaMarkdown].
  final Set<int> checks;
  final ValueChanged<int>? onCheck;

  /// Built only when the menu is: it scans the text for code.
  final List<GaiaMenuItem> Function(GaiaMarkdownTarget target) menu;

  /// Attaches what's selected in it; null where nothing can be.
  final ValueChanged<String>? onQuote;

  @override
  State<_MessageText> createState() => _MessageTextState();
}

class _MessageTextState extends State<_MessageText> {
  /// The same function every build: a different one makes the text build
  /// its open menu afresh, replaying its entrance, as a streaming reply
  /// rebuilds it.
  Widget _contextMenu(BuildContext context, EditableTextState state) {
    final TextEditingValue(:selection, :text) = state.textEditingValue;
    final selected = selection.isValid ? selection.textInside(text) : '';
    return gaiaTextMenu(
      context,
      state,
      extra: widget.menu(
        GaiaMarkdownTarget(selected: selected.trim().isEmpty ? null : selected),
      ),
    );
  }

  Widget _selectionMenu(
    BuildContext context,
    SelectableRegionState state,
    GaiaMarkdownTarget target,
  ) {
    final inMessage = target.inMessage(widget.message);
    return gaiaSelectionMenu(
      context,
      state,
      first: [
        for (final action in inMessage.actions)
          GaiaMenuItem(
            label: action.label,
            icon: action.icon,
            onPressed: action.onPressed,
          ),
      ],
      extra: widget.menu(inMessage),
    );
  }

  @override
  Widget build(BuildContext context) => widget.markdown
      ? GaiaMarkdown(
          text: widget.text,
          contextMenuBuilder: _selectionMenu,
          checks: widget.checks,
          onCheck: widget.onCheck,
        )
      : SelectableText(
          widget.text,
          contextMenuBuilder: _contextMenu,
          // The desktop default runs a line's highlight on to the text's edge.
          selectionWidthStyle: ui.BoxWidthStyle.tight,
        );
}

/// Where the composer pastes from; a test's stand-in has no platform to read.
@visibleForTesting
MediaClipboard gaiaClipboard = const MediaClipboard();

class _Composer extends StatefulWidget {
  const _Composer({required this.controller});

  final GaiaController controller;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  TextEditingController get _text => widget.controller.draft;

  /// The palette's keys are the field's own: they come to it before
  /// anything above it, Vim included, sees them.
  late final _focus = FocusNode(onKeyEvent: _paletteKey);
  late final StreamSubscription<void> _summoned;
  late final StreamSubscription<void> _quoteAsked;
  late final StreamSubscription<void> _usageOpened;
  late final StreamSubscription<void> _statsOpened;
  final _vanish = GlobalKey<GaiaVanishState>();
  final _imagesVanish = GlobalKey<GaiaVanishState>();
  final _contextVanish = GlobalKey<GaiaVanishState>();

  /// The side questions over the field, which Up and Down move along.
  final _btwDock = GlobalKey<GaiaBtwDockState>();

  /// The `/` palette's highlighted row, and whether Esc closed it for the
  /// draft as it stands.
  var _highlight = 0;
  String? _paletteClosedFor;

  /// A browse of what was sent (GAIA_HISTORY_HLD.md §4): the entry in view,
  /// the text it put in the draft, and the chat it started on. Null [_browseAt]
  /// while there's none.
  int? _browseAt;
  String? _browseText;
  String? _browseChat;

  /// Each chat's latest `/temp` toast (null: the new chat's), the one whose
  /// click undoes it.
  final _tempToasts = <String?, Object>{};

  /// A `/word` no command has, turned away once for the draft as it stood
  /// then (GAIA_NATIVE_COMMANDS.md §7): sent again unchanged, it goes.
  ({String word, String? suggestion})? _unknown;
  String? _unknownFor;

  /// A `/word` none of Gaia's own name, held while the CLI's commands are
  /// still being read: sent now, a CLI command would go as text.
  var _reading = false;

  /// The palette hovers over the chat from the overlay, above the
  /// composer, rather than pushing the chat up.
  final _portal = OverlayPortalController();

  /// The side questions float over the chat too, on the field's top edge.
  final _btwPortal = OverlayPortalController();
  final _fieldMark = GlobalKey();
  final _link = LayerLink();

  /// The field's top edge, where the palette sits in the side questions'
  /// place while they're open.
  final _fieldLink = LayerLink();

  @override
  void initState() {
    super.initState();
    _text.addListener(_onDraft);
    _summoned = widget.controller.summoned.listen((_) => _focus.requestFocus());
    _quoteAsked = widget.controller.quoteAsks.listen((_) => _quoteSelected());
    _usageOpened = widget.controller.usageOpens.listen((_) {
      if (mounted) unawaited(_showGaiaUsage(context, widget.controller));
    });
    _statsOpened = widget.controller.statsOpens.listen((_) {
      if (mounted) unawaited(showGaiaStats(context, widget.controller));
    });
    widget.controller.focused.addListener(_onWindowFocus);
    _composers[widget.controller] = this;
  }

  /// A key typed with the focus elsewhere in Gaia (see [_typeToComposer]):
  /// [character] goes in the draft where its caret was, or at the end, and
  /// the composer takes the focus for the rest. Vim is in Insert, as a field
  /// it left is reset to.
  void typeIn(String character) {
    final value = _text.value;
    final at = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _text.value = TextEditingValue(
      text: value.text.replaceRange(at.start, at.end, character),
      selection: TextSelection.collapsed(offset: at.start + character.length),
    );
    _focus.requestFocus();
  }

  /// Ctrl+V with the focus elsewhere in Gaia: [_paste], into the composer,
  /// which takes the focus. Text goes at its caret, or at the end when it
  /// has none yet.
  void pasteIn() {
    if (!_text.selection.isValid) {
      _text.selection = TextSelection.collapsed(offset: _text.text.length);
    }
    _focus.requestFocus();
    unawaited(_paste());
  }

  /// The quote hotkey over Gaia: what's selected in a message is attached,
  /// and the composer takes the focus. The text selected in is the one
  /// focused: losing the focus clears its selection.
  void _quoteSelected() {
    final at = FocusManager.instance.primaryFocus?.context;
    final onQuote = at?.findAncestorWidgetOfExactType<_MessageText>()?.onQuote;
    if (at == null || onQuote == null) return;
    final value = at
        .findAncestorStateOfType<EditableTextState>()
        ?.textEditingValue;
    final selected = value == null
        ? GaiaMarkdown.selectedAt(at)
        : value.selection.isValid
        ? value.selection.textInside(value.text)
        : null;
    if (selected == null || selected.trim().isEmpty) return;
    // A card standing in for the composer has nowhere for the quote to show:
    // nothing is attached, and the limit card takes the focus for its keys.
    if (_showing == 'composer') onQuote(selected);
    widget.controller.focusComposer();
  }

  /// Gaia can come up for a card without the focus, and with no summon to
  /// give the composer it: clicked into, the window has nothing focused,
  /// and the send keybind and an option's digit go nowhere. Not over a
  /// field the click put the focus in.
  void _onWindowFocus() {
    final primary = FocusManager.instance.primaryFocus;
    if (widget.controller.focused.value &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        (primary == null || primary is FocusScopeNode)) {
      _focus.requestFocus();
    }
  }

  void _onDraft() {
    // Emptied, or another chat's draft in view: the browse is over (§4.5).
    if (_browseAt != null &&
        (_text.text.isEmpty ||
            widget.controller.currentChatId != _browseChat)) {
      _endBrowse();
    }
    unawaited(_takeCommands());
    // Typing that changes nothing [build] reads from the draft rebuilds
    // nothing here: the field redraws itself, and a rebuild of all of the
    // composer on each key of a held one cost frames.
    final stale =
        _highlight != 0 ||
        _reading ||
        (_text.text.isEmpty && _paletteClosedFor != null) ||
        (_unknownFor != null && _text.text != _unknownFor);
    if (!stale && _draftKey() == _builtDraftKey) return;
    // The palette follows the draft, and the unknown command's line goes
    // once it changes. An emptied draft forgets an Esc, so `/` opens it again.
    setState(() {
      _highlight = 0;
      if (_text.text.isEmpty) _paletteClosedFor = null;
      if (_text.text != _unknownFor) _unknown = _unknownFor = null;
      _reading = false;
    });
  }

  /// [_draftKey] as of the last build.
  Object? _builtDraftKey;

  /// All [build] reads from the draft's text: the palette's rows, whether
  /// it's empty, and whether it's one that sends mid-reply rather than
  /// showing the stop.
  Object _draftKey() {
    final text = _text.text;
    return (
      palette: [for (final item in _palette) item.name].join('\n'),
      projects: _projectRows?.map((project) => project?.id).join('\n'),
      empty: text.isEmpty,
      draftEmpty: widget.controller.draftIsEmpty,
      // Each paste's card shows while its token is in the text. By the paste
      // itself, not its label: each entry Up brings back numbers its own
      // from 1.
      pastes: [
        for (final paste in widget.controller.shownPastes)
          '${paste.label}:${identityHashCode(paste)}',
      ].join(','),
      sendsMidReply:
          gaiaBtwText(text) != null ||
          gaiaQueueText(text) != null ||
          gaiaRememberText(text) != null ||
          gaiaBuiltinIn(text) == GaiaBuiltin.temp,
    );
  }

  /// A draft image clicked: the annotation editor (§9.4).
  Future<void> _edit(GaiaDraftImage image) async {
    final controller = widget.controller;
    final grew = await controller.enlargeForEditor();
    if (!mounted) return;
    final edits = await showGaiaImageEditor(
      context,
      path: image.path,
      label: image.label,
      edits: image.edits,
    );
    if (grew) await controller.restoreSmall();
    if (edits != null) await controller.editDraftImage(image.label, edits);
    _focus.requestFocus();
  }

  /// Ctrl+V: an image on the clipboard joins the draft (§9.3), unless it
  /// comes with text, which pastes as usual.
  Future<void> _paste() async {
    final clipboard = gaiaClipboard;
    final offer = await clipboard.peek();
    if (!mounted) return;
    switch (routeMediaPaste(
      hasImage: offer.hasImage,
      hasText: offer.hasText,
      intoTextField: true,
    )) {
      case MediaPasteRoute.attach || MediaPasteRoute.both:
        final bytes = (await clipboard.read()).imageBytes;
        if (bytes != null) await widget.controller.attachImage(bytes);
      case MediaPasteRoute.text:
        if (_focus.context case final field? when field.mounted) {
          Actions.maybeInvoke(
            field,
            const PasteTextIntent(SelectionChangedCause.keyboard),
          );
        }
      case MediaPasteRoute.ignore:
        break;
    }
  }

  /// Ctrl+V in Vim's Normal mode, which keeps the key and pastes the text
  /// itself: the image [_paste] would have attached, by the same rule.
  Future<void> _pasteImage() async {
    final clipboard = gaiaClipboard;
    final offer = await clipboard.peek();
    if (!offer.hasImage || offer.hasText || !mounted) return;
    final bytes = (await clipboard.read()).imageBytes;
    if (bytes != null) await widget.controller.attachImage(bytes);
  }

  /// The palette's rows for the draft; empty when it isn't showing. A
  /// user's command only for a whole draft: it takes the rest as arguments.
  List<GaiaPaletteItem> get _palette {
    final token = gaiaPaletteToken(_text.value);
    if (token == null || _text.text == _paletteClosedFor) return const [];
    return filterGaiaPalette(
      [
        for (final item in _paletteItems(widget.controller.nativeCommands))
          if (token.whole || (item.command == null && item.native == null))
            item,
      ],
      token.query,
      recent: widget.controller.commandUses.recent,
    );
  }

  /// `/project`'s rows while the draft starts with it (GAIA_PROJECTS_HLD.md
  /// §7.5), null for Remove from project; null when it doesn't, or Esc closed
  /// them.
  List<GaiaProject?>? get _projectRows {
    final pick = gaiaProjectPick(_text.text);
    if (pick == null || _text.text == _paletteClosedFor) return null;
    return _projectRowsFor(pick.query);
  }

  /// [_projectRows] for [query], shut or not.
  List<GaiaProject?> _projectRowsFor(String query) {
    final controller = widget.controller;
    return gaiaProjectRows(
      gaiaProjectsListed(controller.chats, controller.projects),
      _chatProject,
      query,
    );
  }

  /// The chat's project, or the one a new chat's first send goes in.
  String? get _chatProject {
    final controller = widget.controller;
    return controller
        .project(
          controller.currentChatId == null
              ? controller.newChatProject
              : controller.currentChat?.projectId,
        )
        ?.id;
  }

  /// A `/project` row picked (GAIA_PROJECTS_HLD.md §7.5): the chat moves to
  /// [to], or out of its project for null, as the header's crumb moves it,
  /// and its line leaves the draft. A toast offers it back.
  void _pickProject(GaiaProject? to) {
    final controller = widget.controller;
    final pick = gaiaProjectPick(_text.text);
    if (pick == null) return;
    final asTyped = _text.text.substring(0, pick.end).trim();
    final rest = _text.text.substring(pick.end);
    _text.value = TextEditingValue(
      text: rest,
      selection: TextSelection.collapsed(offset: rest.length),
    );
    final chatId = controller.currentChatId;
    final from = controller.project(_chatProject);
    void move(String? projectId) => chatId == null
        ? controller.pickNewChatProject(projectId)
        : unawaited(controller.moveChat(chatId, projectId));
    move(to?.id);
    _used(GaiaBuiltin.project.name);
    _record(asTyped);
    showGaiaToast(
      context,
      mark: GaiaToastMark.done,
      title: to == null ? 'Removed from ${from?.name}' : 'Moved to ${to.name}',
      body: 'Click to undo',
      onTap: () {
        // A new chat sent since is in [to] now, as a chat.
        if (chatId == null && controller.currentChatId != null) return;
        // Only while it's still where this put it: not over a later move,
        // nor for a chat since deleted.
        if (chatId == null) {
          if (controller.newChatProject != to?.id) return;
        } else {
          final chat = controller.chats
              .where((chat) => chat.id == chatId)
              .firstOrNull;
          if (chat == null || chat.projectId != to?.id) return;
        }
        move(from?.id);
      },
    );
    _focus.requestFocus();
  }

  /// `/project` opened (GAIA_PROJECTS_HLD.md §7.5): its line starts the
  /// draft, over whatever else the draft held.
  void _openProjects() {
    const line = '/project ';
    // One already starting the draft gives way to this one.
    final pick = gaiaProjectPick(_text.text);
    final draft = pick == null ? _text.text : _text.text.substring(pick.end);
    final rest = draft.trim().isEmpty ? '' : '\n$draft';
    _text.value = TextEditingValue(
      text: '$line$rest',
      selection: const TextSelection.collapsed(offset: line.length),
    );
  }

  /// Every row the palette can show, the CLI's own [natives] among them.
  List<GaiaPaletteItem> _paletteItems(List<GaiaNativeCommand>? natives) =>
      gaiaPaletteItems(
        widget.controller.commands,
        accounts: widget.controller.accounts,
        natives: natives ?? const [],
      );

  /// A command used, for the palette's order: by its row's name, so an
  /// alias counts as its built-in.
  void _used(String word) {
    for (final item in _paletteItems(widget.controller.nativeCommands)) {
      if (item.name == word || (item.builtin?.names.contains(word) ?? false)) {
        return widget.controller.commandUses.use(item.name);
      }
    }
  }

  /// The unknown command's suggestion in place of its `/word`.
  void _useSuggestion() {
    final unknown = _unknown;
    final suggestion = unknown?.suggestion;
    if (unknown == null || suggestion == null) return;
    final text = _text.text.trimLeft().replaceFirst(
      '/${unknown.word}',
      '/$suggestion',
    );
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: suggestion.length + 1),
    );
  }

  /// The palette's `/word` taken out of the draft, with a space beside it.
  void _cutToken() {
    final token = gaiaPaletteToken(_text.value);
    if (token == null) return;
    final text = _text.text;
    final start = token.start;
    var end = token.end;
    // Ending the draft, the space before stays: more is typed after it.
    if (end < text.length && text[end] == ' ') end++;
    _text.value = TextEditingValue(
      text: text.replaceRange(start, end, ''),
      selection: TextSelection.collapsed(offset: start),
    );
  }

  /// A palette row picked (§9.2): a built-in runs, a tier or an account
  /// switches, a standalone command sends, and any other command, or `/remember`, waits
  /// for its arguments. A CLI's command that takes none sends too, as does
  /// `/compact`, unless [complete] (Tab) asks only for its name.
  Future<void> _pick(GaiaPaletteItem item, {bool complete = false}) async {
    final controller = widget.controller;
    // A use counts once it runs: those that only fill the draft count as
    // [_submit] sends them.
    if (item.builtin
        case GaiaBuiltin.remember || GaiaBuiltin.queue || GaiaBuiltin.btw) {
      // What else the draft held becomes what's remembered, queued, or asked
      // beside the chat. `/btw` with nothing else, no quote chip either,
      // opens the panel.
      _cutToken();
      // Picked again over a draft it already starts, it comes off.
      final draft = _text.text.trimLeft();
      final prefix = '/${item.builtin!.name}';
      if (draft == prefix || draft.startsWith('$prefix ')) {
        final rest = draft.substring(prefix.length).trimLeft();
        _text.value = TextEditingValue(
          text: rest,
          selection: TextSelection.collapsed(offset: rest.length),
        );
        return;
      }
      if (item.builtin == GaiaBuiltin.btw &&
          _text.text.trim().isEmpty &&
          controller.draftQuotes.isEmpty) {
        _used(item.name);
        _record('/${item.name}');
        await _runBuiltin(GaiaBuiltin.btw);
        _focus.requestFocus();
        return;
      }
      final text = '/${item.builtin!.name} ${_text.text.trimLeft()}';
      _text.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    } else if (item.builtin == GaiaBuiltin.project) {
      // Its projects show over the line it starts; what else the draft held
      // waits under it.
      _cutToken();
      _openProjects();
    } else if (item.builtin case final builtin?) {
      _cutToken();
      if (await _runBuiltin(builtin)) {
        _used(item.name);
        _record('/${item.name}');
      }
    } else if (item.tier case final tier?) {
      _cutToken();
      if (await switchGaiaTier(context, controller, tier)) {
        _used(item.name);
        _record('/${item.name}');
      }
    } else if (item.account case final account?) {
      _cutToken();
      if (await switchGaiaAccount(
        context,
        controller,
        account.adapter,
        account,
      )) {
        _used(item.name);
        _record('/${item.name}');
      }
    } else if (item.native case final native?) {
      // Its arguments, if any, go after it (GAIA_NATIVE_COMMANDS.md §5).
      // One that takes none sends, closed over as a standalone command is,
      // and so does `/compact`, whose instructions are rarely wanted.
      final send =
          !complete &&
          (native.argumentHint.isEmpty || native.name == 'compact');
      final text = send ? '/${native.name}' : '/${native.name} ';
      if (send) _paletteClosedFor = text;
      _text.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      if (send) await _submitPicked();
    } else if (item.command case final command?) {
      // Closed over a standalone command left unsent mid-reply, so it
      // waits like any other draft.
      if (command.standalone) _paletteClosedFor = '/${command.name}';
      _text.value = TextEditingValue(
        text: command.standalone ? '/${command.name}' : '/${command.name} ',
        selection: TextSelection.collapsed(
          offset: command.name.length + (command.standalone ? 1 : 2),
        ),
      );
      // Straight to sending: the palette still matches `/name`, and
      // through [_send] it picked the row again instead (BUG-316).
      if (command.standalone) await _submitPicked();
    }
    _focus.requestFocus();
  }

  /// [_submit] for a row [_pick] just put in the draft: changing the draft set
  /// off its own check for commands, which would have the send turned away.
  /// Mid-reply it waits in the draft: [_submit] there is the stop button's.
  Future<void> _submitPicked() async {
    while (_takingCommands) {
      await Future<void>.delayed(Duration.zero);
    }
    if (mounted && !widget.controller.currentRunning) await _submit();
  }

  /// While the palette shows: Enter picks from it, whatever sends, as does
  /// Tab; Up and Down move along it, and Esc closes it for the draft as it
  /// stands. Otherwise the keys go to list editing ([_listKey]).
  KeyEventResult _paletteKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    // An entry recalled and untouched steps first: a recalled `/new` would
    // have the palette's highlight move instead (GAIA_HISTORY_HLD.md §4.4).
    if (_browseAt != null && _text.text == _browseText) {
      if (_historyArrow(event) case final by?) {
        _step(by);
        return KeyEventResult.handled;
      }
    }
    if (_palette.isEmpty && (_projectRows?.isEmpty ?? true)) {
      // Tab takes the unknown command's suggestion.
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.tab &&
          _unknown?.suggestion != null &&
          !HardwareKeyboard.instance.isShiftPressed &&
          !HardwareKeyboard.instance.isControlPressed &&
          !HardwareKeyboard.instance.isAltPressed) {
        _useSuggestion();
        return KeyEventResult.handled;
      }
      // Tab moves on to a user command's next argument, after a `|`.
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.tab &&
          !HardwareKeyboard.instance.isShiftPressed &&
          !HardwareKeyboard.instance.isControlPressed &&
          !HardwareKeyboard.instance.isAltPressed &&
          !HardwareKeyboard.instance.isMetaPressed) {
        if (gaiaNextArgument(_text.value, widget.controller.commands)
            case final next?) {
          _text.value = next;
          return KeyEventResult.handled;
        }
      }
      return _listKey(node, event);
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed ||
        keyboard.isMetaPressed) {
      // Shift+Tab stays in the composer too.
      return event.logicalKey == LogicalKeyboardKey.tab &&
              keyboard.isShiftPressed &&
              !keyboard.isControlPressed &&
              !keyboard.isAltPressed &&
              !keyboard.isMetaPressed
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    final palette = _palette;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        unawaited(_send());
      case LogicalKeyboardKey.tab:
        unawaited(
          palette.isEmpty
              ? _send()
              : _pick(
                  palette[_highlight.clamp(0, palette.length - 1)],
                  complete: true,
                ),
        );
      case LogicalKeyboardKey.arrowDown:
        _move(1);
      case LogicalKeyboardKey.arrowUp:
        _move(-1);
      case LogicalKeyboardKey.escape:
        setState(() => _paletteClosedFor = _text.text);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Without the palette: Tab and Shift+Tab indent and outdent a list line,
  /// unless a snippet wants Tab, and Backspace just past a marker takes it
  /// away, as in Voyager's notes.
  KeyEventResult _listKey(FocusNode node, KeyEvent event) {
    // The side questions' Alt keys while they're open, and Esc closes them
    // once Vim has no use for it: from Insert, it goes to Normal first.
    final dock = _btwDock.currentState;
    if (dock != null &&
        (dock.shortcut(event) ||
            (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape &&
                VimTextScope.escapeIsSpare(node.context) &&
                dock.close()))) {
      return KeyEventResult.handled;
    }
    // Esc in an Ask Gaia chat (GAIA_SETTINGS_HLD.md §7.1), once Vim has no
    // use for it, gives the review's keys back, the chat left showing.
    if (widget.controller.asking != null &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        VimTextScope.escapeIsSpare(node.context)) {
      if (widget.controller.review case final review?) {
        review.backToDeck();
      } else {
        widget.controller.closeAsk(dismiss: true);
      }
      return KeyEventResult.handled;
    }
    // Up and Down move along them too, unless the draft runs over lines,
    // wrapped or not, for the caret to move between.
    if (event is! KeyUpEvent &&
        (event.logicalKey == LogicalKeyboardKey.arrowUp ||
            event.logicalKey == LogicalKeyboardKey.arrowDown) &&
        !HardwareKeyboard.instance.isShiftPressed &&
        !HardwareKeyboard.instance.isControlPressed &&
        !HardwareKeyboard.instance.isAltPressed &&
        !HardwareKeyboard.instance.isMetaPressed &&
        !_draftRunsOver() &&
        (dock?.move(event.logicalKey == LogicalKeyboardKey.arrowUp ? -1 : 1) ??
            false)) {
      return KeyEventResult.handled;
    }
    // What was sent: Up from an empty draft starts a browse, and an edited
    // entry steps from its top or bottom line, the caret moving until then.
    if (_historyArrow(event) case final by?
        when _browseAt == null
            ? by < 0 && _text.text.isEmpty
            : _caretOnEdge(by)) {
      _step(by);
      return KeyEventResult.handled;
    }
    // A held Tab's repeats too, or focus traversal takes them.
    if (event is! KeyDownEvent &&
        !(event is KeyRepeatEvent &&
            event.logicalKey == LogicalKeyboardKey.tab)) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    // Tab never leaves the composer: off a list line it does nothing.
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      if (VimTextScope.snippetWantsTab(node.context)) {
        return KeyEventResult.ignored;
      }
      handleListTab(controller: _text, outdent: keyboard.isShiftPressed);
      return KeyEventResult.handled;
    }
    final handled = switch (event.logicalKey) {
      LogicalKeyboardKey.backspace => handleListBackspace(controller: _text),
      _ => false,
    };
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  /// -1 for Up and 1 for Down, unmodified, while history can have them: not
  /// with the side questions open, whose keys they are (§4.4). Null otherwise.
  int? _historyArrow(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyUpEvent ||
        widget.controller.btwPanelOpen ||
        keyboard.isShiftPressed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return null;
    }
    return switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => null,
    };
  }

  /// Whether the caret is on the draft's first visual line, for [by] -1, or
  /// its last, for 1; wrapped lines count.
  bool _caretOnEdge(int by) {
    final editable = _focus.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.renderEditable;
    if (editable == null || !_text.selection.isValid) return true;
    final edge = TextPosition(offset: by < 0 ? 0 : editable.plainText.length);
    return editable.getLocalRectForCaret(_text.selection.extent).top ==
        editable.getLocalRectForCaret(edge).top;
  }

  /// One entry older for [by] -1, or newer for 1, as it was recorded, the
  /// caret at its end. Past the newest, the empty draft, and the browse ends;
  /// at the oldest, nothing (§4.2).
  void _step(int by) {
    final entries = widget.controller.history.entries;
    final at = (_browseAt ?? entries.length) + by;
    if (at < 0) return;
    if (at >= entries.length) {
      _endBrowse();
      _text.clear();
      widget.controller.draftUndo.reset();
      return;
    }
    final text = entries[at].text;
    // First: the text names them.
    widget.controller.draftPastes
      ..clear()
      ..addAll(entries[at].pastes);
    _browseAt = at;
    _browseText = text;
    _browseChat = widget.controller.currentChatId;
    // Its palette stays shut while it's untouched, and Enter sends it as
    // typed (§4.4).
    _paletteClosedFor = text;
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    // The same text as the entry before tells no one: its pastes' cards
    // still have to change.
    if (_draftKey() != _builtDraftKey) setState(() {});
    // Undo goes back to the entry as recalled, not through those passed.
    widget.controller.draftUndo.reset();
  }

  void _endBrowse() {
    // The recalled entry's shut palette goes with it: typed again by hand,
    // the text opens it.
    if (_browseText != null && _paletteClosedFor == _browseText) {
      _paletteClosedFor = null;
    }
    _browseAt = _browseText = _browseChat = null;
  }

  /// [text] sent: it goes in the history, with the long [pastes] it names,
  /// and any browse ends (§3, §4.5).
  void _record(String text, [List<GaiaPastePart> pastes = const []]) {
    widget.controller.history.add(text, pastes: pastes);
    _endBrowse();
  }

  /// Whether the draft takes more than one line on screen, a long one
  /// wrapped as much as one broken.
  bool _draftRunsOver() {
    final editable = _focus.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.renderEditable;
    if (editable == null) return false;
    final end = TextPosition(offset: editable.plainText.length);
    return editable.getLocalRectForCaret(const TextPosition(offset: 0)).top !=
        editable.getLocalRectForCaret(end).top;
  }

  /// From the field's top up to the chat's, under its header, less a
  /// margin: what the side questions may fill. Read at layout, with both
  /// laid out.
  double _roomOverField() {
    final field = _fieldMark.currentContext?.findRenderObject() as RenderBox?;
    final chat = context.findAncestorRenderObjectOfType<RenderFlex>();
    if (field == null || chat == null || !field.attached) {
      return double.infinity;
    }
    // The composer's place in the chat's column; the one before it, the
    // messages, starts where the chat does.
    RenderObject? composer = context.findRenderObject();
    while (composer != null && composer.parent != chat) {
      composer = composer.parent;
    }
    final above = composer == null
        ? null
        : chat.childBefore(composer as RenderBox);
    if (above == null) return double.infinity;
    return field.localToGlobal(Offset.zero).dy -
        above.localToGlobal(Offset.zero).dy -
        12;
  }

  void _move(int by) {
    final rows = _palette.isNotEmpty
        ? _palette.length
        : _projectRows?.length ?? 0;
    if (rows == 0) return;
    setState(() => _highlight = (_highlight + by) % rows);
  }

  @override
  void dispose() {
    _text.removeListener(_onDraft);
    unawaited(_summoned.cancel());
    unawaited(_quoteAsked.cancel());
    unawaited(_usageOpened.cancel());
    unawaited(_statsOpened.cancel());
    widget.controller.focused.removeListener(_onWindowFocus);
    if (_composers[widget.controller] == this) {
      _composers[widget.controller] = null;
    }
    _focus.dispose();
    super.dispose();
  }

  /// An inline `/quick`, `/standard` or `/deep` (§7.3), once completed: taken
  /// out of the draft whether or not the switch is confirmed. False when
  /// the user turned the switch down.
  Future<bool> _takeTierCommand({bool atEnd = false}) async {
    final command = findGaiaTierCommand(_text.value, atEnd: atEnd);
    if (command == null) return true;
    _text.value = command.value;
    if (!await switchGaiaTier(context, widget.controller, command.tier)) {
      return false;
    }
    _used(command.tier.command.substring(1));
    return true;
  }

  /// Aliases turned down, while the draft still holds them: the word was just
  /// a word, so it isn't asked about again.
  final _declinedAliases = <GaiaAccount>{};

  /// An account's alias, once completed. It may be a path's `/tmp` rather than
  /// the alias, so it always asks, and comes out only on a yes (§9.2). One
  /// already current is left as written.
  Future<bool> _takeAccountCommand({bool atEnd = false}) async {
    final controller = widget.controller;
    _declinedAliases.removeWhere(
      (account) => !_text.text.contains('/${account.alias}'),
    );
    final command = findGaiaAccountCommand(_text.value, [
      for (final account in controller.accounts)
        if (!_declinedAliases.contains(account) &&
            account != controller.currentAccount(account.adapter))
          account,
    ], atEnd: atEnd);
    if (command == null) return true;
    final account = command.account;
    final confirmed = await switchGaiaAccount(
      context,
      controller,
      account.adapter,
      account,
      ask: true,
    );
    if (confirmed) {
      _text.value = command.value;
      _used(account.alias);
    } else {
      _declinedAliases.add(account);
    }
    return confirmed;
  }

  /// A built-in from the composer. `/control-auto` shows Auto's notice the
  /// first time on this device, as the hand's menu does. False when it was
  /// turned down.
  Future<bool> _runBuiltin(GaiaBuiltin builtin) async {
    final controller = widget.controller;
    // `/btw` again, with the side questions open, closes them: at once, as
    // the palette it was picked from goes.
    if (builtin == GaiaBuiltin.btw &&
        (_btwDock.currentState?.close(animate: false) ?? false)) {
      return true;
    }
    if (builtin == GaiaBuiltin.project) {
      _openProjects();
      return true;
    }
    if (builtin == GaiaBuiltin.temp) {
      await _temp();
      return true;
    }
    if (builtin != GaiaBuiltin.controlAuto) {
      await controller.runBuiltin(builtin);
      return true;
    }
    await _chooseAuto(context, controller);
    if (controller.hand != GaiaHand.auto) return false;
    controller.noteHand();
    return true;
  }

  /// `/temp` (GAIA_TEMP_HLD.md §3.1): a click on its toast undoes it,
  /// bringing back the suggested memories it threw out.
  Future<void> _temp() async {
    final controller = widget.controller;
    final chatId = controller.currentChat?.id;
    final viewed = controller.currentChatId;
    final List<String>? thrown;
    try {
      thrown = await controller.toggleTemporary();
    } on GaiaPipeException catch (error) {
      if (!mounted) return;
      showGaiaToast(
        context,
        mark: GaiaToastMark.error,
        title: 'Temporary chat not changed',
        body: '$error',
      );
      return;
    }
    if (!mounted) return;
    // Only the latest /temp's toast for the chat undoes: not one from
    // before a later /temp.
    final toast = _tempToasts[chatId] = Object();
    final shownAt = DateTime.now();
    final note = controller.temporaryNote(thrown);
    showGaiaToast(
      context,
      mark: GaiaToastMark.done,
      title: note.title,
      body: thrown == null ? note.body : '${note.body} Click to undo.',
      onTap: thrown == null
          ? null
          : () {
              if (!identical(_tempToasts[chatId], toast)) return;
              final current = controller.currentChat;
              if (chatId != null) {
                // Only while it's still temporary.
                if (controller.chats.any(
                  (c) => c.id == chatId && c.temporary,
                )) {
                  controller
                      .setTemporary(chatId, false, restore: thrown!)
                      .ignore();
                }
              } else if (current == null) {
                if (controller.currentChatId == viewed &&
                    controller.draftTemporary) {
                  unawaited(controller.toggleTemporary());
                }
              } else if (current.temporary &&
                  !current.createdAt.isBefore(shownAt)) {
                // The chat the new chat's first send made since.
                controller.setTemporary(current.id, false).ignore();
              }
            },
    );
  }

  /// One of [gaiaInlineBuiltins], once completed: taken out of the draft
  /// whether or not it's confirmed, as a tier command is. False when the
  /// user turned Auto down.
  Future<bool> _takeInlineBuiltin({bool atEnd = false}) async {
    final command = findGaiaInlineBuiltin(_text.value, atEnd: atEnd);
    if (command == null) return true;
    _text.value = command.value;
    if (!await _runBuiltin(command.builtin)) return false;
    _used(command.builtin.name);
    return true;
  }

  /// Taking the draft's commands: each cut re-enters [_onDraft].
  var _takingCommands = false;

  /// Every command in the draft, one at a time, so their dialogs don't stack.
  /// False when the user turned one down, or some are already being taken.
  Future<bool> _takeCommands({bool atEnd = false}) async {
    if (_takingCommands) return false;
    _takingCommands = true;
    try {
      while (true) {
        final before = _text.text;
        if (!await _takeTierCommand(atEnd: atEnd) || !mounted) return false;
        if (!await _takeAccountCommand(atEnd: atEnd) || !mounted) return false;
        if (!await _takeInlineBuiltin(atEnd: atEnd) || !mounted) return false;
        if (_text.text == before) return true;
      }
    } finally {
      _takingCommands = false;
    }
  }

  /// A command ending the message switches before it's sent; turned down,
  /// the message stays in the composer.
  Future<void> _send() async {
    final palette = _palette;
    if (palette.isNotEmpty) {
      return _pick(palette[_highlight.clamp(0, palette.length - 1)]);
    }
    // Never sent to the agent: with no row to pick, nothing happens.
    if (gaiaProjectPick(_text.text) case final pick?) {
      // A recalled entry, its rows shut, still picks as typed
      // (GAIA_HISTORY_HLD.md §4.4).
      final rows = _text.text == _browseText
          ? _projectRowsFor(pick.query)
          : _projectRows ?? const [];
      if (rows.isNotEmpty) {
        _pickProject(rows[_highlight.clamp(0, rows.length - 1)]);
      }
      return;
    }
    return _submit();
  }

  /// [_send] without the palette.
  Future<void> _submit() async {
    // For the history, as Enter found it: inline commands come out below
    // (GAIA_HISTORY_HLD.md §3). Its pastes with it, for Up to bring back as
    // cards again.
    final asTyped = _text.text;
    final pastes = widget.controller.shownPastes;
    // Counted once it runs, as [gaiaNativeIn] and [expandGaiaCommand] read
    // it; a built-in by its own name below.
    final typed = RegExp(
      r'^/([\w-]+)(?:\s|$)',
    ).firstMatch(_text.text.trimLeft())?.group(1);
    // `/this` with the question after it: the same as picking it first.
    if (gaiaThisRest(_text.text) case final rest?) {
      final typed = _text.value;
      _text.text = rest;
      if (!await widget.controller.attachThis()) {
        _text.value = typed;
        return;
      }
      // Changing the draft set off its own check for commands, which would
      // have this send's turned away.
      while (_takingCommands) {
        await Future<void>.delayed(Duration.zero);
      }
      if (!mounted) return;
    }
    // `/stash` with the draft after it: the same as picking it first.
    if (gaiaStashRest(_text.text) case final rest?) {
      final typed = _text.value;
      _text.text = rest;
      if (await _runBuiltin(GaiaBuiltin.stash)) _used(GaiaBuiltin.stash.name);
      // Not stashed, as while its images sync: back as it was typed.
      if (mounted && _text.text.isNotEmpty) {
        _text.value = typed;
      } else if (_text.text.isEmpty) {
        _record(asTyped, pastes);
      }
      return;
    }
    // A built-in runs even mid-reply: /stop is for exactly then.
    if (gaiaBuiltinIn(_text.text) case final builtin?) {
      _text.clear();
      // Recorded even turned down, for Up to bring back.
      if (await _runBuiltin(builtin)) _used(builtin.name);
      _record(asTyped, pastes);
      return;
    }
    // So is /remember (§11), which never goes to the agent.
    if (gaiaRememberText(_text.text) case final memory?) {
      _text.clear();
      _used(GaiaBuiltin.remember.name);
      _record(asTyped, pastes);
      return widget.controller.remember(widget.controller.takePastes(memory));
    }
    // And /queue (§13), which waits its turn.
    if (gaiaQueueText(_text.text) case final queued?) {
      _text.clear();
      _used(GaiaBuiltin.queue.name);
      _record(asTyped, pastes);
      return widget.controller.enqueue(widget.controller.takePastes(queued));
    }
    // And /btw (GAIA_BTW_HLD.md §3): a side question, never queued, and
    // never the stop a send is mid-reply. The draft's attachments stay.
    if (gaiaBtwText(_text.text) case final question?) {
      _text.clear();
      _used(GaiaBuiltin.btw.name);
      _record(asTyped, pastes);
      return widget.controller.askBtw(widget.controller.takePastes(question));
    }
    // A `/word` no command has stays, once, rather than going to the agent
    // as text (GAIA_NATIVE_COMMANDS.md §7). Not while the CLI's own are still
    // being read, which would turn theirs away too.
    final natives = _text.text.trimLeft().startsWith('/')
        ? widget.controller.nativeCommands
        : null;
    if (!widget.controller.currentRunning &&
        natives != null &&
        _text.text != _unknownFor) {
      if (gaiaUnknownCommand(_text.text, _paletteItems(natives))
          case final unknown?) {
        setState(() {
          _unknown = unknown;
          _unknownFor = _text.text;
        });
        return;
      }
    }
    if (!widget.controller.currentRunning &&
        _text.text.trimLeft().startsWith('/') &&
        natives == null &&
        gaiaUnknownCommand(_text.text, _paletteItems(null)) != null) {
      setState(() => _reading = true);
      return;
    }
    if (await _submitCard(widget.controller)) return;
    final controller = widget.controller;
    // Mid-reply, send is the stop button's, as the button is; the draft
    // waits, commands and all.
    if (controller.currentRunning) {
      return controller.stop(controller.currentChatId!);
    }
    if (!await _takeCommands(atEnd: true) || !mounted) return;
    final attached =
        controller.draftImages.isNotEmpty ||
        controller.draftFiles.isNotEmpty ||
        controller.shownPastes.isNotEmpty;
    if (controller.draftIsEmpty) return;
    if (!controller.readyToSend()) return;
    // After: it may take tokens out.
    final text = _text.text;
    // A CLI command leaves the window in the draft for the next message.
    final native =
        natives != null &&
        gaiaNativeIn(text, [
              for (final item in _paletteItems(natives)) ?item.native,
            ]) !=
            null;
    GaiaVanishState.vanishTogether([
      if (attached) _imagesVanish.currentState!,
      if (controller.hasDraftContext && !native) _contextVanish.currentState!,
      _vanish.currentState!,
    ]);
    _text.clear();
    // Its undo steps hold the text just sent, whose images have gone with it.
    controller.draftUndo.reset();
    if (typed != null) _used(typed);
    _record(asTyped, pastes);
    controller.send(
      text,
      images: controller.takeDraftImages(),
      files: controller.takeDraftFiles(),
      pastes: controller.takeDraftPastes(text),
    );
  }

  /// The +: files or a folder join the draft (§9.3).
  Future<void> _attach({required bool folder}) async {
    final paths = folder
        ? [?await pickFolder(title: 'Add a folder')]
        : [
            for (final file
                in (await FilePicker.platform.pickFiles(
                      allowMultiple: true,
                    ))?.files ??
                    const <PlatformFile>[])
              ?file.path,
          ];
    await widget.controller.attachPaths(paths, folder: folder);
    if (mounted) _focus.requestFocus();
  }

  /// What showed last: the composer, or which card stood in for it.
  String? _showing;

  @override
  Widget build(BuildContext context) {
    _builtDraftKey = _draftKey();
    final controller = widget.controller;
    final showing = controller.draining != null
        ? 'draining'
        : controller.aborted
        ? 'aborted'
        : controller.limitCard != null
        ? 'limit'
        : 'composer';
    // Not as the window first opens: only as one stands in for another.
    final swapped = _showing != null && _showing != showing;
    _showing = showing;
    // The chat over it gives way smoothly as its height changes: the chips
    // over the field coming or going, the box growing, or a card standing
    // in for it. Unclipped, so what's in it is where it'll be at once; it's
    // the room it takes that eases.
    return AnimatedSize(
      duration: GaiaMotion.quick,
      curve: GaiaMotion.curve,
      alignment: Alignment.bottomCenter,
      clipBehavior: Clip.none,
      child: TweenAnimationBuilder<double>(
        key: ValueKey(showing),
        tween: Tween(begin: swapped ? 0 : 1, end: 1),
        duration: GaiaMotion.quick,
        curve: GaiaMotion.curve,
        builder: (context, shown, child) =>
            Opacity(opacity: shown, child: child),
        child: _composerOrCard(context),
      ),
    );
  }

  Widget _composerOrCard(BuildContext context) {
    final controller = widget.controller;
    if (controller.draining != null) {
      return _Draining(controller: controller);
    }
    if (controller.aborted) {
      return _Aborted(controller: controller);
    }
    if (controller.limitCard case final limit?) {
      return LayoutBuilder(
        builder: (context, constraints) {
          // In line with the composer it stands in for.
          final side = max(12.0, (constraints.maxWidth - _column) / 2 - 12);
          return Padding(
            padding: EdgeInsets.fromLTRB(side, 8, side, 8),
            child: _LimitDecision(
              // Each preview starts afresh, with its checkbox ticked.
              key: ValueKey(controller.limitPreview?.label),
              controller: controller,
              card: limit,
              onDone: () => WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _focus.requestFocus();
              }),
            ),
          );
        },
      );
    }
    // Here, not once in initState: the ones above take the portal out of the
    // tree, and it comes back hidden.
    if (!_portal.isShowing) _portal.show();
    if (!_btwPortal.isShowing) _btwPortal.show();
    final running = controller.currentRunning;
    final palette = _palette;
    // The palette's rows: its commands, or `/project`'s projects
    // (GAIA_PROJECTS_HLD.md §7.5).
    final rows = [
      for (final item in palette)
        GaiaMenuItem(
          label: '/${item.name}',
          detail: item.description,
          onPressed: () => _pick(item),
        ),
      if (palette.isEmpty)
        for (final project in _projectRows ?? const <GaiaProject?>[])
          project == null
              ? GaiaMenuItem(
                  label: 'Remove from project',
                  icon: Icons.folder_off_outlined,
                  onPressed: () => _pickProject(null),
                )
              : GaiaMenuItem(
                  label: 'Move to ',
                  accented: project.name,
                  icon: Icons.folder_outlined,
                  onPressed: () => _pickProject(project),
                ),
    ];
    final send = _sendCombo(controller);
    // Lifting, the side questions sit on the field's box itself, inside the
    // room its glow takes; sliding, as they were, on that room's edge.
    final dockInset = controller.debug.liftMotion == GaiaLiftMotion.lift
        ? kGaiaFieldGlow
        : 0.0;
    final card = controller.openCard;
    // A question's options by number, while there's nothing typed to put
    // the digit in. Every digit, so a miss does nothing rather than typing
    // itself and taking the rest away.
    final pickable =
        card != null && card.options.isNotEmpty && _text.text.isEmpty
        ? _digits.length
        : 0;
    // Plain Enter answers a question with its picks, while there's nothing
    // typed for it to break the line of.
    final enterAnswers =
        card != null &&
        controller.cardPicks(card.id).isNotEmpty &&
        _text.text.isEmpty;
    final composer = LayoutBuilder(
      builder: (context, constraints) {
        // A little wider than the messages' column, as in Claude's apps.
        final side = max(12.0, (constraints.maxWidth - _column) / 2 - 12);
        return Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 8),
          child: CallbackShortcuts(
            bindings: {
              send.activator: _send,
              GaiaFixedKey.paste.activator: _paste,
              // Queues the draft for later rather than sending it (§13).
              GaiaFixedKey.queue.activator: () {
                final text = _text.text.trim();
                if (text.isEmpty) return;
                // A /project pick is the composer's, never the agent's.
                if (gaiaProjectPick(_text.text) != null ||
                    gaiaBuiltinIn(text) == GaiaBuiltin.project) {
                  return;
                }
                _text.clear();
                unawaited(controller.enqueue(text));
              },
              for (var i = 0; i < pickable; i++)
                SingleActivator(_digits[i]): () =>
                    controller.pickCardOption(card!, i),
              if (enterAnswers) ...{
                const SingleActivator(LogicalKeyboardKey.enter): () =>
                    _answerQuestion(controller, card),
                const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
                    _answerQuestion(controller, card),
              },
            },
            // The side questions while open (GAIA_BTW_HLD.md §8.1), floating
            // over the chat on the field's top edge, as wide as it. Under
            // the palette, which is the nearer portal.
            child: OverlayPortal.overlayChildLayoutBuilder(
              controller: _btwPortal,
              // At layout, when where the field and chat are is known. Placed
              // by hand, not by a follower layer: a tooltip in it can't find
              // its place on screen through one.
              overlayChildBuilder: (context, info) {
                final field =
                    _fieldMark.currentContext?.findRenderObject() as RenderBox?;
                final overlay = Overlay.of(context).context.findRenderObject();
                if (field == null || !field.attached) {
                  return const SizedBox.shrink();
                }
                final at = field.localToGlobal(Offset.zero, ancestor: overlay);
                return Stack(
                  children: [
                    Positioned(
                      left: at.dx + dockInset,
                      bottom: info.overlaySize.height - at.dy - dockInset,
                      // The composer's full width, so nothing under it peeks
                      // out at the sides.
                      width: constraints.maxWidth - 2 * side - 2 * dockInset,
                      // Hidden while the palette shows, which would sit under
                      // it, and back as it was once the palette goes.
                      child: Visibility(
                        visible: rows.isEmpty,
                        maintainState: true,
                        child: Material(
                          type: MaterialType.transparency,
                          child: GaiaBtwDock(
                            key: _btwDock,
                            controller: controller,
                            maxHeight: _roomOverField(),
                            covered: rows.isNotEmpty,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
              child: OverlayPortal(
                controller: _portal,
                overlayChildBuilder: (context) => rows.isEmpty
                    ? const SizedBox.shrink()
                    : Align(
                        alignment: Alignment.topLeft,
                        // Over the chips, or, standing in for the side
                        // questions, just where they were, over them too.
                        child: CompositedTransformFollower(
                          link: controller.btwPanelOpen ? _fieldLink : _link,
                          showWhenUnlinked: false,
                          targetAnchor: Alignment.topLeft,
                          followerAnchor: Alignment.bottomLeft,
                          offset: controller.btwPanelOpen
                              ? Offset(dockInset, dockInset)
                              : Offset.zero,
                          child: TapRegion(
                            groupId: gaiaBtwTapGroup,
                            child: Padding(
                              padding: EdgeInsets.only(
                                bottom: controller.btwPanelOpen ? 0 : 8,
                              ),
                              // A row clicked keeps the composer's focus.
                              child: TextFieldTapRegion(
                                child: GaiaPalette(
                                  width:
                                      constraints.maxWidth -
                                      2 * side -
                                      (controller.btwPanelOpen
                                          ? 2 * dockInset
                                          : 0),
                                  // Already open over the side questions it
                                  // takes the place of.
                                  animate: !controller.btwPanelOpen,
                                  lifts:
                                      controller.debug.liftMotion ==
                                      GaiaLiftMotion.lift,
                                  highlight: _highlight.clamp(
                                    0,
                                    rows.length - 1,
                                  ),
                                  items: rows,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                child: CompositedTransformTarget(
                  link: _link,
                  // Clicks here keep the side questions open.
                  child: TapRegion(
                    groupId: gaiaBtwTapGroup,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // The chat's queue and drain mode (§13); clicking it
                        // loads the next prompt to review. Beside it, its side
                        // questions (GAIA_BTW_HLD.md §8.2).
                        if ((
                              controller
                                  .queueFor(controller.currentChatId)
                                  .length,
                              controller
                                  .btwsFor(controller.currentChatId)
                                  .length,
                            )
                            case (final queued, final btws)
                            when queued > 0 ||
                                btws > 0 ||
                                (controller.currentChat?.drain ?? false))
                          Padding(
                            // In line with the side questions, so no chip
                            // peeks out beside them.
                            padding: EdgeInsets.only(
                              bottom: 8,
                              left: dockInset,
                            ),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  if (queued > 0 ||
                                      (controller.currentChat?.drain ?? false))
                                    _ContextChip(
                                      label: [
                                        if (queued == 1)
                                          '1 queued'
                                        else if (queued > 1)
                                          '$queued queued',
                                        if (controller.currentChat?.drain ??
                                            false)
                                          'drain on',
                                      ].join(' · '),
                                      icon: Icons.queue,
                                      onRemove: queued == 0
                                          ? null
                                          : () => controller.popQueue(
                                              send: false,
                                            ),
                                    ),
                                  // Under the side questions while they're open,
                                  // so the field doesn't move as they do.
                                  if (btws > 0)
                                    GaiaBtwChip(controller: controller),
                                ],
                              ),
                            ),
                          ),
                        // The box's top edge, which the side questions sit on.
                        // What's above it floats over the chat.
                        CompositedTransformTarget(
                          link: _fieldLink,
                          child: GaiaFieldLine(key: _fieldMark),
                        ),
                        // In a short chat its attachments scroll, rather than push
                        // it out of it.
                        Flexible(
                          child: GaiaFieldBox(
                            child: GaiaComposerBox(
                              focusNode: _focus,
                              hold: controller.clickPending,
                              // Sent, all of it dissolves with the text, and the
                              // box closes behind them.
                              draft: [
                                GaiaVanish(
                                  key: _imagesVanish,
                                  refilled:
                                      controller.draftImages.isNotEmpty ||
                                      controller.arrivingImages.isNotEmpty ||
                                      controller.draftFiles.isNotEmpty ||
                                      controller.shownPastes.isNotEmpty,
                                  builder: (context, _) => GaiaDraftRow(
                                    spacing: 8,
                                    children: [
                                      for (final image
                                          in controller.draftImages)
                                        GaiaImageThumb(
                                          // The preview's path too: the thumbnail
                                          // reads its path only once.
                                          key: ValueKey(
                                            image.preview ?? image.path,
                                          ),
                                          path: image.preview ?? image.path,
                                          label: image.label,
                                          height: 56,
                                          onTap: () => _edit(image),
                                          onRemove: () => controller
                                              .removeDraftImage(image.label),
                                        ),
                                      // Synced from another device and still
                                      // on their way: a placeholder until here.
                                      for (final image
                                          in controller.arrivingImages)
                                        GaiaImageThumb(
                                          key: ValueKey(image.mediaId),
                                          label: image.label,
                                          height: 56,
                                          uploading: true,
                                          busyLabel: 'Syncing',
                                          onRemove: () => controller
                                              .removeDraftImage(image.label),
                                        ),
                                      for (final file in controller.draftFiles)
                                        GaiaFileCard(
                                          file: file,
                                          height: 56,
                                          onRemove: () =>
                                              controller.removeDraftFile(file),
                                        ),
                                      for (final paste
                                          in controller.shownPastes)
                                        GaiaPasteCard(
                                          key: ValueKey(paste),
                                          paste: paste,
                                          height: 56,
                                          onRemove: () => controller
                                              .removeDraftPaste(paste.label),
                                        ),
                                    ],
                                  ),
                                ),
                                GaiaVanish(
                                  key: _contextVanish,
                                  refilled: controller.hasDraftContext,
                                  builder: (context, _) => GaiaDraftRow(
                                    spacing: 6,
                                    children: [
                                      if (controller.windowContext
                                          case final window?)
                                        _ContextChip(
                                          label: window.label,
                                          onRemove:
                                              controller.dropWindowContext,
                                        ),
                                      if (controller.draftControl
                                          case final control?)
                                        _ContextChip(
                                          label: control.label,
                                          icon: Icons.ads_click,
                                          onRemove: controller.dropDraftControl,
                                        ),
                                      // An Ask Gaia chat's memory, which its first
                                      // message carries (GAIA_SETTINGS_HLD.md §7.1).
                                      if (controller.draftAbout
                                          case final about?)
                                        _ContextChip(
                                          label: about.label,
                                          icon: Icons.bookmark_outline,
                                        ),
                                      // A click takes it off, so hovering
                                      // is what shows the whole quote.
                                      for (final quote
                                          in controller.draftQuotes)
                                        Tooltip(
                                          message: _quotePreview(quote.text),
                                          constraints: const BoxConstraints(
                                            maxWidth: 480,
                                          ),
                                          child: _ContextChip(
                                            label: quote.label,
                                            icon: Icons.format_quote,
                                            onRemove: () => controller
                                                .removeDraftQuote(quote),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                              field: GaiaVanish(
                                key: _vanish,
                                controller: _text,
                                builder: (context, vanishing) => GaiaTextField(
                                  controller: _text,
                                  focusNode: _focus,
                                  edge: false,
                                  autofocus: true,
                                  minLines: vanishing ? null : 1,
                                  maxLines: vanishing ? null : 8,
                                  expands: vanishing,
                                  textAlignVertical: vanishing
                                      ? TextAlignVertical.top
                                      : null,
                                  hintText: vanishing
                                      ? null
                                      : switch (card?.kind) {
                                          GaiaCardKind.question =>
                                            'Type an answer',
                                          GaiaCardKind.permission =>
                                            'Send to allow, or say why not',
                                          GaiaCardKind.proposal
                                              when card!.proposal?.delete ??
                                                  false =>
                                            'Send to delete, or say what to change',
                                          GaiaCardKind.proposal =>
                                            'Send to save, or say what to change',
                                          GaiaCardKind.control =>
                                            'Send to run, or say why not',
                                          null => 'Message Gaia',
                                        },
                                  onPaste: _paste,
                                  // What a user command's arguments still
                                  // take, as `$1 | $2`.
                                  ghost: (value) => gaiaCommandHint(
                                    value,
                                    controller.commands,
                                  ),
                                  undoController: controller.draftUndo,
                                  lists: true,
                                  // A typed edit that takes an image's token
                                  // out takes the image too.
                                  inputFormatters: [
                                    TextInputFormatter.withFunction((
                                      before,
                                      after,
                                    ) {
                                      controller.imageTokensEdited(
                                        before.text,
                                        after.text,
                                      );
                                      return after;
                                    }),
                                  ],
                                  onAddWord: (word) =>
                                      unawaited(controller.addWord(word)),
                                  // The tier picker's notch, opening rightwards from the
                                  // field's left edge.
                                  leading: Padding(
                                    // Level with the send button.
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 3,
                                    ),
                                    child: GaiaNotch(
                                      opensRight: true,
                                      bare: true,
                                      items: [
                                        GaiaNotchItem<bool?>(
                                          trigger: (color) => Icon(
                                            Icons.add,
                                            size: 16,
                                            color: color,
                                          ),
                                          options: [
                                            GaiaNotchOption(
                                              value: false,
                                              label: 'Add files',
                                              icon: (color, {required lit}) =>
                                                  Icon(
                                                    Icons.description_outlined,
                                                    size: 16,
                                                    color: color,
                                                  ),
                                            ),
                                            GaiaNotchOption(
                                              value: true,
                                              label: 'Add folder',
                                              icon: (color, {required lit}) =>
                                                  Icon(
                                                    Icons.folder_outlined,
                                                    size: 16,
                                                    color: color,
                                                  ),
                                            ),
                                          ],
                                          value: null,
                                          onChanged: (folder) =>
                                              _attach(folder: folder!),
                                        ),
                                      ],
                                    ),
                                  ),
                                  // Mid-reply it's the reply's stop, except for what
                                  // [_submit] takes before that stop: a side question
                                  // (GAIA_BTW_HLD.md §3), /queue (§13) and /remember
                                  // (§11) send as Enter does.
                                  trailing: AnimatedSwitcher(
                                    duration:
                                        MediaQuery.disableAnimationsOf(context)
                                        ? Duration.zero
                                        : GaiaMotion.quick,
                                    transitionBuilder: (child, animation) =>
                                        FadeTransition(
                                          opacity: animation,
                                          child: ScaleTransition(
                                            scale: Tween(
                                              begin: 0.6,
                                              end: 1.0,
                                            ).animate(animation),
                                            child: child,
                                          ),
                                        ),
                                    child:
                                        running &&
                                            gaiaBtwText(_text.text) == null &&
                                            gaiaQueueText(_text.text) == null &&
                                            gaiaRememberText(_text.text) ==
                                                null &&
                                            // And /temp (GAIA_TEMP_HLD.md §3.4).
                                            gaiaBuiltinIn(_text.text) !=
                                                GaiaBuiltin.temp
                                        ? GaiaActionIcon(
                                            key: const ValueKey('stop'),
                                            label: 'Stop',
                                            icon: Icons.stop,
                                            tooltip: false,
                                            fill: false,
                                            litColor: Theme.of(
                                              context,
                                            ).colorScheme.error,
                                            // Dimmed at rest, so hover shows.
                                            restColor: Theme.of(context)
                                                .colorScheme
                                                .error
                                                .withValues(alpha: 0.6),
                                            onPressed: () => controller.stop(
                                              controller.currentChatId!,
                                            ),
                                          )
                                        : GaiaActionIcon(
                                            key: const ValueKey('send'),
                                            label: 'Send',
                                            icon: Icons.arrow_upward,
                                            tooltip: false,
                                            fill: false,
                                            // The ring's light, lit.
                                            litColor: HSLColor.fromColor(
                                              Theme.of(
                                                context,
                                              ).colorScheme.primary,
                                            ).withSaturation(1).toColor(),
                                            // A card answers to an empty send.
                                            onPressed:
                                                controller.draftIsEmpty &&
                                                    card == null
                                                ? null
                                                : _send,
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        _ComposerStatus(
                          controller: controller,
                          // In the status line, not a line of its own, so the
                          // composer keeps its height and the chat stays put.
                          notice: switch (_unknown) {
                            (:final word, suggestion: null) =>
                              'Unknown command /${_clipCommand(word)}. Send again '
                                  'to send as typed.',
                            (:final word, :final suggestion?) =>
                              'Unknown command /${_clipCommand(word)}. Tab for '
                                  '/${_clipCommand(suggestion)}, or send again to '
                                  'send as typed.',
                            null
                                when _reading &&
                                    controller.nativeCommands == null =>
                              "Reading ${kGaiaClis[controller.agentFor(controller.nextTier)?.adapter]?.name ?? 'the CLI'}'s "
                                  'commands. Send again in a moment.',
                            _ => null,
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    // `/routine`'s card, above the composer of the chat it was typed in
    // (GAIA_ROUTINES_HLD.md §7.1).
    final routine = controller.routineLaunch;
    final routineCard =
        routine != null && routine.chatId == controller.currentChatId;
    // One shape with the card or without it, so the composer stays where it
    // is as the card comes and goes. Rebuilt, its portals would be shown
    // and hidden by controllers the old ones' dispose has detached, and
    // the palette would never show again.
    return MediaPasteOwnerScope(
      pasteImage: _pasteImage,
      // At most part of the chat's height, scrolling inside past it
      // (BUG-480).
      child: LayoutBuilder(
        builder: (context, constraints) {
          final side = max(12.0, (constraints.maxWidth - _column) / 2 - 12);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (routineCard)
                Padding(
                  padding: EdgeInsets.fromLTRB(side, 8, side, 0),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: max(160, constraints.maxHeight * 0.4),
                    ),
                    child: GaiaRoutineCard(controller: controller),
                  ),
                ),
              Flexible(key: const ValueKey('composer'), child: composer),
            ],
          );
        },
      ),
    );
  }
}

/// In place of the composer while the next message's account is out (§6.5):
/// what the user has configured instead, for them to pick. It carries what a
/// switch costs, so no §7.5 dialog follows. The send keybind takes the first
/// option, Esc dismisses it.
class _LimitDecision extends StatefulWidget {
  const _LimitDecision({
    super.key,
    required this.controller,
    required this.card,
    required this.onDone,
  });

  final GaiaController controller;
  final GaiaLimitCard card;

  /// It's gone: the composer takes the focus back.
  final VoidCallback onDone;

  @override
  State<_LimitDecision> createState() => _LimitDecisionState();
}

class _LimitDecisionState extends State<_LimitDecision> {
  final _focus = FocusNode(debugLabel: 'gaia limit card');
  late final StreamSubscription<void> _summoned;
  var _resend = true;

  @override
  void initState() {
    super.initState();
    _summoned = widget.controller.summoned.listen((_) => _focus.requestFocus());
    widget.controller.focused.addListener(_onWindowFocus);
  }

  /// A limit can be hit with the user in another app. Coming back without a
  /// summon, nothing else gives the card the focus its keys need.
  void _onWindowFocus() {
    if (widget.controller.focused.value) _focus.requestFocus();
  }

  @override
  void dispose() {
    unawaited(_summoned.cancel());
    widget.controller.focused.removeListener(_onWindowFocus);
    _focus.dispose();
    super.dispose();
  }

  void _accept(void Function() choose) {
    if (widget.controller.limitPreview != null) return _dismiss();
    final resend = widget.card.resend && _resend;
    choose();
    if (resend) unawaited(widget.controller.resendInterrupted());
    widget.onDone();
  }

  void _dismiss() {
    widget.controller.dismissLimitCard();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final card = widget.card;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final name = card.named
        ? '${card.agent.label} (${card.account.label})'
        : card.agent.label;
    final cli = kGaiaClis[card.agent.adapter]?.name ?? card.agent.adapter;
    final send = _sendCombo(controller);
    final preview = controller.limitPreview;
    final reply = preview?.reply ?? controller.accountSwitchNeedsConfirm;
    final tokens = preview == null
        ? controller.contextTokens
        : preview.contextTokens;

    final options = <({String label, VoidCallback pick})>[
      for (final account in card.accounts)
        (
          label: 'Switch to ${account.label}',
          pick: () => _accept(
            () => controller.switchAccount(card.agent.adapter, account),
          ),
        ),
      for (final tier in card.tiers)
        (
          label: switch (preview?.tierAgents[tier] ??
              controller.agentFor(tier)) {
            final agent? => '${tier.label} (${agent.label})',
            null => tier.label,
          },
          pick: () => _accept(() => controller.pickTier(tier)),
        ),
    ];
    String resetLine(({GaiaAccount account, DateTime? at}) reset) =>
        switch (reset.at) {
          null =>
            "It isn't known when "
                '${card.named ? reset.account.label : name} resets.',
          final at =>
            '${card.named ? '${reset.account.label} resets' : 'Resets'} at '
                '${gaiaResetTime(at)}.',
        };
    // With no account left to switch to, each that's out has a line of its own.
    final listed = card.named && card.accounts.isEmpty;
    // Otherwise the line is the account that's out here: its reset is what
    // decides between waiting and switching.
    final own = listed
        ? null
        : card.resets
              .where(
                (reset) =>
                    reset.account == card.account &&
                    (options.isEmpty || reset.at != null),
              )
              .firstOrNull;
    final detail = [
      if (own != null) resetLine(own),
      if (options.isNotEmpty) ...[
        if (reply)
          'The prompt cache is lost, so the next message re-reads '
              'the whole context and uses extra tokens.',
        if (card.accounts.isNotEmpty)
          'Your other chats on ${card.account.label} move too, on '
              'their next message.',
        if (card.tiers.isNotEmpty && reply)
          "Only a transcript carries over. $cli's tool history "
              "doesn't.",
      ],
    ].join(' ');
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _dismiss,
        if (options.isNotEmpty) send.activator: options.first.pick,
      },
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                options.isEmpty ? 'Usage has run out' : '$name is out of usage',
                style: theme.textTheme.titleSmall,
              ),
              if (listed && card.resets.isNotEmpty) ...[
                const SizedBox(height: 4),
                for (final reset in card.resets)
                  Text(resetLine(reset), style: muted),
              ],
              if (detail.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(detail, style: muted),
              ],
              if (options.isNotEmpty && reply && tokens != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Current context: ${(tokens / 1000).round()}k tokens.',
                  style: muted,
                ),
              ],
              if (card.resend && options.isNotEmpty) ...[
                const SizedBox(height: 4),
                InkWell(
                  borderRadius: BorderRadius.circular(GaiaRadius.chip),
                  onTap: () => setState(() => _resend = !_resend),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IgnorePointer(
                          child: GaiaCheckbox(
                            value: _resend,
                            onChanged: (_) {},
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Resend my last message',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final option in options)
                    GaiaButton(label: option.label, onPressed: option.pick),
                  GaiaButton(
                    label: 'Dismiss',
                    color: theme.colorScheme.error,
                    onPressed: _dismiss,
                  ),
                  if (options.isNotEmpty)
                    Text('$send takes the first', style: muted),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The window the next message says it was asked from (§15.4), or a
/// message attached to it (§9.3), which the user can take off it.
class _ContextChip extends StatelessWidget {
  const _ContextChip({
    required this.label,
    this.icon = Icons.web_asset,
    this.onRemove,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final style = theme.textTheme.labelSmall?.copyWith(color: accent);
    final chip = Container(
      constraints: const BoxConstraints(maxWidth: 420),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        // Solid, as it floats over the chat's text.
        color: Color.alphaBlend(
          accent.withValues(alpha: 0.15),
          theme.scaffoldBackgroundColor,
        ),
        borderRadius: BorderRadius.circular(GaiaRadius.chip),
        boxShadow: const [kGaiaChipShadow],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: accent),
          const SizedBox(width: 4),
          Flexible(
            child: Text(label, style: style, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
    if (onRemove == null) return chip;
    // Clicking it removes it.
    return InkWell(
      borderRadius: BorderRadius.circular(GaiaRadius.chip),
      onTap: onRemove,
      child: chip,
    );
  }
}

/// A draft quote's hover: more of it than its chip shows, a few lines at
/// most, trailing off where it's cut.
String _quotePreview(String text) {
  final lines = text.split('\n').where((line) => line.trim().isNotEmpty);
  var shown = lines.take(4).join('\n');
  final cut = lines.length > 4 || shown.length > 240;
  if (shown.length > 240) shown = shown.substring(0, 240);
  return cut ? '${shown.trimRight()}…' : shown;
}

/// 84000 as "84k", a whole million as "1M".
String _tokensK(int tokens) => tokens >= 1000000 && tokens % 1000000 == 0
    ? '${tokens ~/ 1000000}M'
    : '${(tokens / 1000).round()}k';

/// A long `/word` trails off, so the rest of the status line's notice shows.
String _clipCommand(String word) =>
    word.length > 16 ? '${word.substring(0, 16)}...' : word;

/// Under the composer: the current chat's context, the next message's
/// account usage, and the tier picker. Hovering the context shows how much
/// of the model's window it fills.
class _ComposerStatus extends StatelessWidget {
  const _ComposerStatus({required this.controller, this.notice});

  final GaiaController controller;

  /// The draft's unknown or held `/word` (GAIA_NATIVE_COMMANDS.md §7), in
  /// place of the context count until the draft changes.
  final String? notice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = controller.contextTokens;
    final adapter = controller.agentFor(controller.nextTier)?.adapter;
    final accounts = adapter == null
        ? const <GaiaAccount>[]
        : controller.accountsFor(adapter);
    final current = adapter == null ? null : controller.currentAccount(adapter);
    VoidCallback? switchTo(GaiaAccount account) => account == current
        ? null
        : () => switchGaiaAccount(context, controller, adapter!, account);
    final low = controller.lowUsage;
    // A debug preview's made-up accounts aren't the rings' real ones, so it
    // turns the current ring rose but offers none of them.
    final ringLow = controller.limitPreview == null ? low : null;
    final lowTip = low == null
        ? null
        : ringLow?.switchTo == null
        ? low.text
        : '${low.text} Click ${ringLow!.switchTo!.label}\'s ring to switch to it.';
    final contextCount = Tooltip(
      enableTapToDismiss: false,
      message: tokens == null
          ? ''
          : switch (controller.contextWindow) {
              final window? when window > 0 =>
                '${_tokensK(tokens)} of ${_tokensK(window)} tokens '
                    '(${(tokens * 100 / window).round()}%)',
              _ => '',
            },
      child: GaiaContextCount(
        tokens == null ? '' : '${_tokensK(tokens)} context',
        key: ValueKey(controller.currentChatId),
        look: controller.debug.countFlash,
      ),
    );
    // The tier picker's account goes before the context count does (§6.5):
    // the rings switch accounts too.
    final accountItem = _TierPicker.accountItem(context, controller);
    Widget row(GlobalKey slot, bool account) => Row(
      children: [
        const SizedBox(width: 4),
        Expanded(
          child: Align(
            key: slot,
            alignment: Alignment.centerLeft,
            child: notice != null
                // Clicking the notice, the low warning or the context count
                // does nothing, so a click leaves its tooltip open while the
                // pointer is still over it.
                ? Tooltip(
                    message: notice!,
                    enableTapToDismiss: false,
                    child: Row(
                      children: [
                        const Icon(
                          Icons.help_outline,
                          size: 14,
                          color: kGaiaStatusRose,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            notice!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: kGaiaStatusRose,
                              fontSize:
                                  (theme.textTheme.bodySmall?.fontSize ?? 12) -
                                  1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : controller.seeScreenWarning
                // Goes at the next send. Meanwhile the low ring's tooltip
                // carries the low warning (§6.5).
                ? LayoutBuilder(
                    builder: (context, box) {
                      const warning =
                          'Agent tools could leak or obey screen text.';
                      final style = theme.textTheme.bodySmall?.copyWith(
                        color: kGaiaStatusRose,
                      );
                      // The tooltip only when the ellipsis hides some of it.
                      final painter = TextPainter(
                        text: TextSpan(text: warning, style: style),
                        maxLines: 1,
                        textDirection: Directionality.of(context),
                        textScaler: MediaQuery.textScalerOf(context),
                      )..layout(maxWidth: box.maxWidth);
                      final cut = painter.didExceedMaxLines;
                      painter.dispose();
                      return Tooltip(
                        message: cut ? warning : '',
                        enableTapToDismiss: false,
                        child: Text(
                          warning,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: style,
                        ),
                      );
                    },
                  )
                : low != null
                // The warning, then the context count when both fit whole;
                // a small window keeps the warning alone.
                ? LayoutBuilder(
                    builder: (context, box) {
                      double width(String text) {
                        final painter = TextPainter(
                          text: TextSpan(
                            text: text,
                            style: theme.textTheme.bodySmall,
                          ),
                          textDirection: Directionality.of(context),
                          textScaler: MediaQuery.textScalerOf(context),
                        )..layout();
                        final width = painter.width;
                        painter.dispose();
                        return width;
                      }

                      // Each Text below measured on its own, as each is laid
                      // out on its own, so the sum matches the Row's.
                      final both =
                          tokens != null &&
                          20 +
                                  width(low.short) +
                                  width('  ·  ') +
                                  width('${_tokensK(tokens)} context') <=
                              box.maxWidth;
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Tooltip(
                              enableTapToDismiss: false,
                              message: lowTip,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.warning_amber,
                                    size: 14,
                                    color: kGaiaStatusRose,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      low.short,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(color: kGaiaStatusRose),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (both) ...[
                            Text(
                              '  ·  ',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            contextCount,
                          ],
                        ],
                      );
                    },
                  )
                : contextCount,
          ),
        ),
        const SizedBox(width: 4),
        // Per chat, on this device (§15.6): off by default. Clicking one leaves
        // the caret in the composer.
        TextFieldTapRegion(
          child: Tooltip(
            message: controller.canSeeScreen
                ? 'Can see screen: on. An agent with its CLI\'s shell or web tools '
                      'could send screen text elsewhere, or be steered by it.'
                : 'Can see screen: off',
            child: GaiaButton(
              icon: controller.canSeeScreen
                  ? Icons.visibility
                  : Icons.visibility_off_outlined,
              size: 14 + 2 * _UsageRing.margin,
              iconSize: 14,
              color: controller.canSeeScreen ? theme.colorScheme.primary : null,
              onPressed: controller.toggleSeeScreen,
            ),
          ),
        ),
        // Off, Ask or Auto (GAIA_AUTONOMY_HLD.md §4): a menu rather than a
        // cycle, so one stray click can't reach Auto.
        TextFieldTapRegion(
          child: Tooltip(
            message: switch (controller.hand) {
              GaiaHand.off => 'Can control: off',
              GaiaHand.ask =>
                'Can control: Ask. Gaia asks before each step list, and the '
                    'border shows while this is on. Esc stops a run.',
              GaiaHand.auto =>
                'Can control: Auto. Gaia acts, runs commands and edits files '
                    'with no cards. Esc stops a run.',
            },
            child: Builder(
              builder: (button) => GaiaButton(
                glyph: _HandIcon(hand: controller.hand),
                size: 14 + 2 * _UsageRing.margin,
                iconSize: 14,
                color: controller.hand == GaiaHand.off
                    ? null
                    : theme.colorScheme.primary,
                // At the button, not the pointer, so Enter and Space open
                // it too.
                onPressed: () {
                  final box = button.findRenderObject()! as RenderBox;
                  _showHandMenu(
                    context,
                    controller,
                    box.localToGlobal(box.size.center(Offset.zero)),
                  );
                },
              ),
            ),
          ),
        ),
        const SizedBox(width: 8 - 2 * _UsageRing.margin),
        // One per account, its own in order; dulled unless the next message
        // runs on it, and clicking a dulled one switches to it (§6.2). Each
        // has [_UsageRing.margin] to click in, within the gap they'd otherwise
        // leave, so the row's spacing is 8 between them.
        for (final account in accounts) ...[
          if (controller.usageUntracked(adapter!, account)
              case final untracked?)
            if (account == current)
              Padding(
                padding: const EdgeInsets.all(_UsageRing.margin),
                child: Tooltip(
                  message: untracked,
                  child: Text(
                    'Usage untracked',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              _UsageRing(
                dull: true,
                offered: ringLow?.switchTo == account,
                label: account.label,
                message: untracked,
                onTap: switchTo(account),
              )
          else if (controller.usage[account.key] case final usage?)
            _UsageRing(
              usage: usage,
              dull: account != current,
              low: low != null && account == current,
              offered: ringLow?.switchTo == account,
              label: accounts.length > 1 ? account.label : null,
              // Says why it's rose, and stays when the screen warning hides
              // the status line's.
              message: low != null && account == current ? lowTip : null,
              onTap: switchTo(account),
            )
          else if (account != current)
            _UsageRing(
              dull: true,
              offered: ringLow?.switchTo == account,
              label: account.label,
              message: 'Not read yet',
              onTap: switchTo(account),
            ),
          const SizedBox(width: 8 - 2 * _UsageRing.margin),
        ],
        const SizedBox(width: _UsageRing.margin),
        // The notch opens up and to the left, so it ends the row.
        _TierPicker(controller: controller, account: account),
      ],
    );
    return _AccountFit(
      account: accountItem == null
          ? 0
          : gaiaNotchItemWidth(context, accountItem),
      reserve: tokens == null
          ? 0
          : _textWidth(
              context,
              '${_tokensK(tokens)} context',
              theme.textTheme.bodySmall,
            ),
      builder: row,
    );
  }
}

double _textWidth(BuildContext context, String text, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// The status line [builder] makes, with the tier picker's account item
/// only while the line has room for it and still [reserve] for itself:
/// judged by the width its slot (the line's text, before the buttons) had
/// at the last layout, so it goes or comes back as the line is laid out,
/// not a frame after it overflows. [account] is the item's width.
class _AccountFit extends StatefulWidget {
  const _AccountFit({
    required this.account,
    required this.reserve,
    required this.builder,
  });

  final double account;
  final double reserve;
  final Widget Function(GlobalKey slot, bool account) builder;

  @override
  State<_AccountFit> createState() => _AccountFitState();
}

class _AccountFitState extends State<_AccountFit> {
  final _slot = GlobalKey();
  var _account = true;
  double? _width;

  RenderBox? get _slotBox => switch (_slot.currentContext?.findRenderObject()) {
    final RenderBox box when box.hasSize => box,
    _ => null,
  };

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if ((_width, _slotBox) case (final width?, final slot?)) {
        // The slot's width without the item, at this width.
        final room =
            slot.size.width +
            box.maxWidth -
            width +
            (_account ? widget.account : 0);
        _account = room - widget.account > widget.reserve;
      }
      _width = box.maxWidth;
      // Something else in the line grown meanwhile, as a ring coming in,
      // shows only once it's laid out: looked at again then.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_account) return;
        if (_slotBox case final slot? when slot.size.width <= widget.reserve) {
          setState(() {});
        }
      });
      return widget.builder(_slot, _account);
    },
  );
}

/// An account's five-hour usage as a ring filling clockwise from the top,
/// with a bar for every window in its tooltip.
///
/// [dull] for an account the next message doesn't run on, and [onTap] switches
/// to it, as the tier picker's account item does (§6.5). [label] names the
/// account when there are several; [message] stands in for numbers it doesn't
/// have, or says why a [low] one is rose. [low] fills it rose; [offered] dulls
/// it less, as the one to switch to.
class _UsageRing extends StatelessWidget {
  const _UsageRing({
    this.usage,
    this.dull = false,
    this.low = false,
    this.offered = false,
    this.label,
    this.message,
    this.onTap,
  });

  /// Around the ring on every side, for a target bigger than its 14 px.
  static const margin = 3.0;

  final GaiaUsage? usage;
  final bool dull;
  final bool low;
  final bool offered;
  final String? label;
  final String? message;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final usage = this.usage;
    final ring = CustomPaint(
      size: const Size.square(14),
      painter: _RingPainter(
        // A plan with no 5-hour window has only its weekly one to show.
        used: (usage?.fiveHour ?? usage?.weekly)?.usedNow ?? 0,
        track: Colors.white.withValues(alpha: 0.15),
        fill: low ? kGaiaStatusRose : Theme.of(context).colorScheme.primary,
      ),
    );
    return Tooltip(
      richMessage: WidgetSpan(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (label case final label?) ...[
              Text(label, style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 10),
            ],
            if (message case final message?) ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text(message),
              ),
              if (usage != null) const SizedBox(height: 10),
            ],
            if (usage != null)
              for (final (index, bar) in gaiaUsageBars(usage).indexed) ...[
                if (index > 0) const SizedBox(height: 10),
                bar,
              ],
          ],
        ),
      ),
      padding: const EdgeInsets.all(10),
      child: InkWell(
        customBorder: _chipShape,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(margin),
          child: dull
              ? Opacity(opacity: offered ? 0.75 : 0.4, child: ring)
              : ring,
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.used,
    required this.track,
    required this.fill,
    this.stroke = 2.0,
  });

  final double used;
  final Color track;
  final Color fill;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas
      ..drawOval(rect, paint..color = track)
      ..drawArc(
        rect,
        -pi / 2,
        2 * pi * used.clamp(0.0, 1.0),
        false,
        paint
          ..color = fill
          ..strokeCap = StrokeCap.round,
      );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.used != used ||
      old.track != track ||
      old.fill != fill ||
      old.stroke != stroke;
}

/// The tier the next message goes to (§7.2) and its agent, a notch that
/// opens onto all three; before it, once its adapter has several, the account
/// (§6.5), whose options open above the tiers' from either. In a new chat,
/// Auto leaves the tier to the router: its glyph runs through the tiers
/// until the router answers, then settles into the tier picked as the
/// notch's ring flashes.
class _TierPicker extends StatelessWidget {
  const _TierPicker({required this.controller, this.account = true});

  final GaiaController controller;

  /// Whether the [accountItem] shows, when there is one.
  final bool account;

  /// The next message's account, picked from those of its agent: null with
  /// only one.
  static GaiaNotchItem<GaiaAccount>? accountItem(
    BuildContext context,
    GaiaController controller,
  ) {
    final adapter = controller.agentFor(controller.nextTier)?.adapter;
    if (adapter == null) return null;
    final accounts = controller.accountsFor(adapter);
    if (accounts.length < 2) return null;
    return GaiaNotchItem<GaiaAccount>(
      options: [
        for (final account in accounts)
          GaiaNotchOption(
            value: account,
            label: account.label,
            detail: switch (controller.usage[account.key]?.fiveHour) {
              final window? => '${(window.usedNow * 100).round()}% used',
              null => null,
            },
          ),
      ],
      value: controller.currentAccount(adapter),
      onChanged: (account) =>
          switchGaiaAccount(context, controller, adapter, account),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auto = controller.routable && controller.pickedTier == null;
    final routing = auto && controller.routing;
    return GaiaRouteFlash(
      routing: routing,
      chatId: controller.currentChatId,
      picked: controller.pickedTier != null,
      child: GaiaNotch(
        items: [
          if (account) ?accountItem(context, controller),
          gaiaTierItem(
            autoOffered: controller.routable,
            tier: auto ? null : controller.nextTier,
            routing: routing,
            agent: (tier) => controller.agentFor(tier)?.label,
            lastReply: controller.lastReplyTier,
            onChanged: (tier) => tier == null
                ? controller.pickTier(null)
                : switchGaiaTier(context, controller, tier),
          ),
        ],
      ),
    );
  }
}

/// Switches the current chat's next message to [tier]: silently before
/// its first reply, after the user's yes once there is one (§7.5). The
/// dialog says what the switch costs: the prompt cache, and across vendors
/// everything but a transcript. The send keybind confirms; Esc keeps the tier,
/// and the result is false.
Future<bool> switchGaiaTier(
  BuildContext context,
  GaiaController controller,
  GaiaTier tier,
) async {
  if (!controller.switchNeedsConfirm(tier)) {
    controller.pickTier(tier);
    return true;
  }
  final from = controller.nextTier;
  final fromAgent = controller.agentFor(from);
  final toAgent = controller.agentFor(tier);
  String name(GaiaTier tier, GaiaAgent? agent) =>
      agent == null ? tier.label : '${tier.label} (${agent.label})';
  String cli(GaiaAgent? agent) =>
      kGaiaClis[agent?.adapter]?.name ?? agent?.adapter ?? 'the other agent';
  final crossVendor =
      fromAgent != null &&
      toAgent != null &&
      fromAgent.adapter != toAgent.adapter;
  final confirmed = await _confirmSwitch(
    context,
    controller,
    title:
        'Switch from ${name(from, fromAgent)} to '
        '${name(tier, toAgent)}?',
    note: crossVendor
        ? 'Only a transcript carries over to ${cli(toAgent)}. '
              "${cli(fromAgent)}'s tool history doesn't."
        : null,
  );
  if (confirmed != true) return false;
  controller.pickTier(tier);
  return true;
}

/// Switches [adapter]'s next messages to [account], for every chat: silently
/// with no reply here to lose the cache of, after the user's yes otherwise,
/// as [switchGaiaTier] (§6.5), or always with [ask]. Never by itself: not on a
/// low account. An adapter this chat's next message isn't on costs this chat
/// nothing, and the dialog says so. False when the user turned the switch down.
Future<bool> switchGaiaAccount(
  BuildContext context,
  GaiaController controller,
  String adapter,
  GaiaAccount account, {
  bool ask = false,
}) async {
  final from = controller.currentAccount(adapter);
  if (from == account) return true;
  final reply = controller.accountSwitchNeedsConfirm;
  if (ask || reply) {
    final next = controller.agentFor(controller.nextTier)?.adapter;
    final elsewhere = next != null && next != adapter;
    String cli(String adapter) => kGaiaClis[adapter]?.name ?? adapter;
    final confirmed = await _confirmSwitch(
      context,
      controller,
      title: elsewhere
          ? 'Switch ${cli(adapter)} from ${from.label} to ${account.label}?'
          : 'Switch from ${from.label} to ${account.label}?',
      note: [
        if (elsewhere) "This chat's next message stays on ${cli(next)}.",
        'Your other chats on ${from.label} move too, on their next message.',
      ].join(' '),
      losesCache: reply && !elsewhere,
    );
    if (confirmed != true) return false;
  }
  controller.switchAccount(adapter, account);
  return true;
}

/// What a switch costs (§7.5), with [note] for what's particular to it. The
/// send keybind confirms; Esc doesn't.
Future<bool?> _confirmSwitch(
  BuildContext context,
  GaiaController controller, {
  required String title,
  String? note,
  bool losesCache = true,
}) {
  final tokens = controller.contextTokens;
  final send = _sendCombo(controller);
  return showGaiaDialog<bool>(
    context: context,
    builder: (context) => CallbackShortcuts(
      bindings: {send.activator: () => Navigator.of(context).pop(true)},
      child: Focus(
        autofocus: true,
        child: GaiaDialog(
          title: Text(title),
          content: Text(
            [
              if (losesCache) ...[
                'The prompt cache is lost, so the next message re-reads the '
                    'whole context and uses extra tokens.',
                if (tokens != null)
                  'Current context: ${(tokens / 1000).round()}k tokens.',
              ],
              ?note,
              'Press $send to switch.',
            ].join('\n\n'),
          ),
          actions: [
            GaiaButton(
              label: 'Cancel',
              onPressed: () => Navigator.of(context).pop(false),
              color: Theme.of(context).colorScheme.error,
            ),
            GaiaButton(
              label: 'Switch',
              onPressed: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      ),
    ),
  );
}

/// An open card takes the draft (§10, §10.1): a question's answer, a
/// permission's "why not", or a proposal's correction. Sent empty, a
/// permission is allowed and a proposal saved as its editor has it. False
/// with no card open.
Future<bool> _submitCard(GaiaController controller) async {
  final card = controller.openCard;
  // A revision card waits on nothing: only an empty draft applies it.
  if (card == null) {
    return controller.draftIsEmpty && controller.applyOpenRevision();
  }
  final draft = controller.draft;
  // Long pastes whole, as a send has them.
  final text = controller.expandPastes(draft.text);
  switch (card.kind) {
    case GaiaCardKind.question:
      await _answerQuestion(controller, card);
    case GaiaCardKind.permission:
      if (text.trim().isEmpty) {
        controller.allowCard(card);
      } else {
        controller.rejectCard(card, message: text);
        controller.history.add(
          draft.text,
          pastes: controller.takeDraftPastes(draft.text),
        );
        draft.clear();
      }
    case GaiaCardKind.proposal:
      if (text.trim().isEmpty) {
        controller.acceptProposal(card);
      } else {
        controller.rejectCard(card, message: text);
        controller.history.add(
          draft.text,
          pastes: controller.takeDraftPastes(draft.text),
        );
        draft.clear();
      }
    case GaiaCardKind.control:
      if (text.trim().isEmpty) {
        controller.approveControl(card, once: gaiaControlCanRunAll(card));
      } else {
        controller.rejectCard(card, message: text);
        controller.history.add(
          draft.text,
          pastes: controller.takeDraftPastes(draft.text),
        );
        draft.clear();
      }
  }
  return true;
}

/// Answers question [card] with its picks and the draft, which it takes.
Future<void> _answerQuestion(
  GaiaController controller,
  GaiaCardPart card,
) async {
  final draft = controller.draft;
  final typed = draft.text;
  // Long pastes whole, as a send has them.
  final text = controller.expandPastes(typed);
  if (await controller.answerCard(card, text: text)) {
    controller.history.add(typed, pastes: controller.takeDraftPastes(typed));
    draft.clear();
  }
}

/// A question's option clicked: a multi-select card's is picked or
/// unpicked, and a single-select card's answers it at once, with the draft.
/// Its digit only picks it, a typo being easier than a misclick.
void _clickOption(GaiaController controller, GaiaCardPart card, int index) {
  if (card.multiSelect) {
    controller.pickCardOption(card, index);
    return;
  }
  // Picked already, by its digit or an answer turned away mid-reply: not
  // unpicked, but answered.
  if (!controller.cardPicks(card.id).contains(index)) {
    controller.pickCardOption(card, index);
  }
  unawaited(_answerQuestion(controller, card));
}

/// The composer's keys for an open card, wherever in the window the focus
/// is (a button, a card's own field, or nothing): the send keybind answers
/// it, and a question's digits pick its options while the draft is empty.
/// Not the digits in a text box, which types them; the composer has its
/// own, which come first.
KeyEventResult _cardKey(GaiaController controller, KeyEvent event) {
  final card = controller.openCard;
  if (card == null || event is KeyUpEvent) return KeyEventResult.ignored;
  final keyboard = HardwareKeyboard.instance;
  final inText = _inTextField();
  // A card's own field, not the sidebar's search or a rename.
  final inCard =
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<GaiaCardView>() !=
      null;
  final modified =
      keyboard.isControlPressed ||
      keyboard.isAltPressed ||
      keyboard.isMetaPressed;
  // A send keybind of plain Enter is a card field's newline.
  if (((modified && inCard) || !inText) &&
      _sendCombo(controller).activator.accepts(event, keyboard)) {
    // Held down, once: not on a card that opens meanwhile.
    if (event is KeyDownEvent) unawaited(_submitCard(controller));
    return KeyEventResult.handled;
  }
  final digit = _digits.indexOf(event.logicalKey);
  if (digit < 0 ||
      card.options.isEmpty ||
      controller.draft.text.isNotEmpty ||
      modified ||
      keyboard.isShiftPressed ||
      inText) {
    return KeyEventResult.ignored;
  }
  // A miss does nothing, as in the composer.
  if (event is KeyDownEvent) controller.pickCardOption(card, digit);
  return KeyEventResult.handled;
}

/// The composer on screen for each controller, for [_typeToComposer]; none
/// while a usage limit or Voyager quitting stands in for it.
final _composers = Expando<_ComposerState>();

/// Type to focus, as in other chat apps: a character typed with the focus
/// elsewhere in Gaia, on the chat, a button or nothing, goes in the
/// composer, which takes the focus. Not with Ctrl, Alt or the Windows key
/// (AltGr, which is Ctrl+Alt, types), nor Space on a button, which presses
/// it; keys a focused control takes never come here.
KeyEventResult _typeToComposer(GaiaController controller, KeyEvent event) {
  final character = event.character;
  final composer = _composers[controller];
  if (event is! KeyDownEvent || composer == null || _inTextField()) {
    return KeyEventResult.ignored;
  }
  final keyboard = HardwareKeyboard.instance;
  final control = keyboard.isControlPressed;
  final alt = keyboard.isAltPressed;
  // Ctrl+V pastes there too: text at its caret, or an image attached.
  if (event.logicalKey == LogicalKeyboardKey.keyV &&
      control &&
      !alt &&
      !keyboard.isShiftPressed &&
      !keyboard.isMetaPressed) {
    composer.pasteIn();
    return KeyEventResult.handled;
  }
  if (character == null ||
      character.isEmpty ||
      character.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f)) {
    return KeyEventResult.ignored;
  }
  if (keyboard.isMetaPressed ||
      (control != alt) ||
      (character == ' ' &&
          FocusManager.instance.primaryFocus is! FocusScopeNode)) {
    return KeyEventResult.ignored;
  }
  composer.typeIn(character);
  return KeyEventResult.handled;
}

/// The focus is in a box the user types in: not read-only text, such as a
/// card's, selected in the chat.
bool _inTextField() {
  final editable = FocusManager.instance.primaryFocus?.context
      ?.findAncestorStateOfType<EditableTextState>();
  return editable != null && !editable.widget.readOnly;
}

/// The focus is in the side questions' dock, whose keys it keeps; a click
/// outside it lets go.
bool _inBtwDock() =>
    FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<GaiaBtwDock>() !=
    null;

/// 1 to 9, which pick a question card's options.
const _digits = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7,
  LogicalKeyboardKey.digit8,
  LogicalKeyboardKey.digit9,
  // Never an option (ask_user takes at most 9), but beside 9 to miss onto.
  LogicalKeyboardKey.digit0,
];

/// The hand's menu (GAIA_AUTONOMY_HLD.md §4). The first Auto on this device
/// shows its notice.
void _showHandMenu(
  BuildContext context,
  GaiaController controller,
  Offset position,
) {
  final hand = controller.hand;
  String? current(GaiaHand item) => item == hand ? 'On' : null;
  showGaiaMenu(context, position, [
    GaiaMenuItem(
      label: 'Off',
      icon: Icons.pan_tool_alt_outlined,
      detail: 'No input',
      shortcut: current(GaiaHand.off),
      onPressed: () => unawaited(controller.setHand(GaiaHand.off)),
    ),
    GaiaMenuItem(
      label: 'Ask',
      icon: Icons.pan_tool_alt,
      detail: 'A card before each step list',
      shortcut: current(GaiaHand.ask),
      onPressed: () => unawaited(controller.setHand(GaiaHand.ask)),
    ),
    GaiaMenuItem(
      label: 'Auto',
      icon: Icons.bolt,
      detail: 'No cards, commands too',
      shortcut: current(GaiaHand.auto),
      onPressed: () => unawaited(_chooseAuto(context, controller)),
    ),
  ]);
}

/// `/usage`: every window of the next message's accounts, a row each led by
/// a ring like the composer's. With several accounts, the one the next message
/// runs on is named in the accent and marked Current.
Future<void> _showGaiaUsage(BuildContext context, GaiaController controller) {
  return showGaiaDialog<void>(
    context: context,
    // Rebuilt as usage reads land, which may be after it opens.
    builder: (context) => ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final adapter = controller.agentFor(controller.nextTier)?.adapter;
        final accounts = adapter == null
            ? const <GaiaAccount>[]
            : controller.accountsFor(adapter);
        final current = adapter == null
            ? null
            : controller.currentAccount(adapter);
        final theme = Theme.of(context);
        final muted = theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        );
        Widget row(String name, GaiaUsageWindow? window) => Row(
          children: [
            CustomPaint(
              size: const Size.square(20),
              painter: _RingPainter(
                used: window?.usedNow ?? 0,
                track: Colors.white.withValues(alpha: 0.15),
                fill: theme.colorScheme.primary,
                stroke: 2.5,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(child: Text(name, style: theme.textTheme.bodyLarge)),
            Text(gaiaUsageDetail(window), style: muted),
            SizedBox(
              width: 56,
              child: Text(
                window == null ? '–' : '${(window.usedNow * 100).round()}%',
                textAlign: TextAlign.right,
                style: theme.textTheme.bodyLarge,
              ),
            ),
          ],
        );
        return GaiaDialog(
          maxWidth: 480,
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Usage', style: theme.textTheme.titleLarge),
                  if (accounts.isEmpty) ...[
                    const SizedBox(height: 20),
                    Text('No agent for this tier.', style: muted),
                  ],
                  for (final account in accounts) ...[
                    const SizedBox(height: 20),
                    if (accounts.length > 1) ...[
                      Text(
                        account == current
                            ? '${account.label}  ·  Current'
                            : account.label,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: account == current
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (controller.usageUntracked(adapter!, account)
                        case final untracked?)
                      Text(untracked, style: muted)
                    else if (controller.usage[account.key] case final usage?)
                      for (final (i, (name, window)) in gaiaUsageWindows(
                        usage,
                      ).indexed) ...[
                        if (i > 0) const SizedBox(height: 12),
                        row(name, window),
                      ]
                    else
                      Text('Not read yet', style: muted),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// Auto, once the user has read its notice on this device (§4).
Future<void> _chooseAuto(
  BuildContext context,
  GaiaController controller,
) async {
  if (await controller.autoConsented()) {
    return controller.setHand(GaiaHand.auto);
  }
  if (!context.mounted) return;
  final send = _sendCombo(controller);
  final confirmed = await showGaiaDialog<bool>(
    context: context,
    builder: (context) => CallbackShortcuts(
      bindings: {send.activator: () => Navigator.of(context).pop(true)},
      child: Focus(
        autofocus: true,
        child: GaiaDialog(
          title: const Text('Let Gaia act without asking?'),
          content: const Text(
            'In Auto, Gaia clicks, types, runs shell commands and edits files '
            'in this chat with no cards to approve. You are responsible for '
            'what it does.\n\n'
            'Text it reads, on a page or in an email, can steer it. Use Auto '
            'for tasks you chose, and Ask for anything strangers wrote.\n\n'
            'Gaia may work in a window behind the ones you use, where you '
            "can't see it. Its activity card lists each step.\n\n"
            'The Stop button stops a run. So does Esc while Gaia or its '
            'window is in front, or a key you press in that window.',
          ),
          actions: [
            GaiaButton(
              label: 'Cancel',
              onPressed: () => Navigator.of(context).pop(false),
              color: Theme.of(context).colorScheme.error,
            ),
            GaiaButton(
              label: 'Turn on Auto ($send)',
              onPressed: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      ),
    ),
  );
  if (confirmed == true) {
    await controller.setHand(GaiaHand.auto, consented: true);
  }
}

/// The hand's icon: outlined for Off, filled for Ask, filled with a small
/// four-point star by it for Auto (§4).
class _HandIcon extends StatelessWidget {
  const _HandIcon({required this.hand});

  final GaiaHand hand;

  /// In its button's colour, from the [IconTheme].
  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color!;
    const outlined = Icon(Icons.pan_tool_alt_outlined, size: 14);
    // The filled glyph's edge sits inside the outlined one's, so filled is
    // the outline with its inside filled in, keeping the hand's size.
    final Widget icon = hand == GaiaHand.off
        ? outlined
        : const Stack(children: [outlined, Icon(Icons.pan_tool_alt, size: 14)]);
    if (hand != GaiaHand.auto) return icon;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        icon,
        Positioned(
          right: -3,
          top: -3,
          child: CustomPaint(
            size: const Size.square(7),
            painter: _StarPainter(color),
          ),
        ),
      ],
    );
  }
}

/// A four-point star with concave sides, like a glint.
class _StarPainter extends CustomPainter {
  const _StarPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final path = Path()..moveTo(c.dx, c.dy - r);
    var from = (0, -1);
    for (final (dx, dy) in [(1, 0), (0, 1), (-1, 0), (0, -1)]) {
      // Pulled in towards the middle, not all the way, so the arms keep
      // some width at this size.
      path.quadraticBezierTo(
        c.dx + (from.$1 + dx) * r * 0.12,
        c.dy + (from.$2 + dy) * r * 0.12,
        c.dx + dx * r,
        c.dy + dy * r,
      );
      from = (dx, dy);
    }
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_StarPainter old) => old.color != color;
}

/// The send keybind (§9.1), Ctrl+Enter by default, which is also its
/// default when unbound: Enter and Shift+Enter are newlines.
GaiaCombo _sendCombo(GaiaController controller) =>
    parseGaiaCombo(gaiaComboFor(GaiaKeybind.send, controller.keybinds)) ??
    parseGaiaCombo(GaiaKeybind.send.defaultCombo)!;

/// Edit & resend: [message] into the composer, once the user says to
/// replace what's in it, with the send keybind or the button, and the
/// focus there to edit it.
Future<void> _editMessage(
  BuildContext context,
  GaiaController controller,
  GaiaMessage message,
) async {
  if (!controller.draftIsEmpty) {
    final send = _sendCombo(controller);
    final confirmed = await showGaiaDialog<bool>(
      context: context,
      builder: (context) => CallbackShortcuts(
        bindings: {send.activator: () => Navigator.of(context).pop(true)},
        child: Focus(
          autofocus: true,
          child: GaiaDialog(
            title: const Text('Replace the draft?'),
            content: Text(
              "What's in the composer now, and what's attached to it, is "
              'lost.\n\nPress $send to replace.',
            ),
            actions: [
              GaiaButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(false),
                color: Theme.of(context).colorScheme.error,
              ),
              GaiaButton(
                label: 'Replace',
                onPressed: () => Navigator.of(context).pop(true),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true) return;
  }
  controller.editMessage(message);
  controller.focusComposer();
}

/// In place of the composer while Voyager waits to quit or update (§3.2):
/// wait for the runs, or cancel them and keep what they wrote.
class _Draining extends StatelessWidget {
  const _Draining({required this.controller});

  final GaiaController controller;

  @override
  Widget build(BuildContext context) {
    final count = controller.draining!;
    final runs = count == 1 ? '1 run' : '$count runs';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              controller.drainWaiting
                  ? 'Voyager will quit once $runs finish${count == 1 ? 'es' : ''}'
                  : 'Gaia has $runs in progress',
            ),
          ),
          if (!controller.drainWaiting) ...[
            GaiaButton(label: 'Wait', onPressed: controller.waitForDrain),
            const SizedBox(width: 8),
          ],
          GaiaButton(
            label: 'Cancel',
            onPressed: controller.cancelDrain,
            color: Theme.of(context).colorScheme.error,
          ),
        ],
      ),
    );
  }
}

/// In place of the composer while Abort is engaged (§15.7). Re-arming is
/// deliberate: confirmed with the send keybind.
class _Aborted extends StatelessWidget {
  const _Aborted({required this.controller});

  final GaiaController controller;

  Future<void> _confirm(BuildContext context) async {
    final send = _sendCombo(controller);
    final confirmed = await showGaiaDialog<bool>(
      context: context,
      builder: (context) => CallbackShortcuts(
        bindings: {send.activator: () => Navigator.of(context).pop(true)},
        child: Focus(
          autofocus: true,
          child: GaiaDialog(
            title: const Text('Re-arm Gaia?'),
            content: Text('Chats and runs work again. Press $send to confirm.'),
            actions: [
              GaiaButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(false),
                color: Theme.of(context).colorScheme.error,
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed == true) await controller.rearm();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Row(
        children: [
          Icon(Icons.block, size: 18, color: theme.colorScheme.error),
          const SizedBox(width: 8),
          const Expanded(child: Text('Gaia is aborted')),
          GaiaButton(label: 'Re-arm', onPressed: () => _confirm(context)),
        ],
      ),
    );
  }
}

/// Gaia's reply, its parts one under another as a start-aligned [Column],
/// over a backdrop that hugs each part rather than the widest: a card
/// narrower than her text has stars beside it. The backdrop reaches
/// [padding] past the parts, into the bubble's padding, and runs unbroken
/// from one part to the next, so the reply still reads as one.
class _PartsBackdrop extends Column {
  const _PartsBackdrop({
    required this.color,
    required this.padding,
    required super.children,
  }) : super(crossAxisAlignment: CrossAxisAlignment.start);

  final Color color;
  final EdgeInsets padding;

  @override
  RenderFlex createRenderObject(BuildContext context) =>
      _RenderPartsBackdrop(color: color, padding: padding)
        ..textDirection = getEffectiveTextDirection(context);

  @override
  void updateRenderObject(BuildContext context, RenderFlex renderObject) {
    super.updateRenderObject(context, renderObject);
    (renderObject as _RenderPartsBackdrop)
      ..color = color
      ..padding = padding;
  }
}

class _RenderPartsBackdrop extends RenderFlex {
  _RenderPartsBackdrop({required this._color, required this._padding})
    : super(
        direction: Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.start,
      );

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  EdgeInsets _padding;
  set padding(EdgeInsets value) {
    if (value == _padding) return;
    _padding = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final rows = <Rect>[];
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as FlexParentData;
      if (!child.size.isEmpty) rows.add(data.offset & child.size);
      child = data.nextSibling;
    }
    if (rows.isNotEmpty) {
      // Each part's rounded rectangle, run a radius into its neighbours so
      // no rounding of theirs leaves a notch where they meet. One path, so
      // where they overlap is painted once and no darker.
      const radius = Radius.circular(GaiaRadius.panel);
      final path = Path();
      for (final (i, row) in rows.indexed) {
        final top = i == 0 ? row.top - _padding.top : row.top - radius.y;
        final bottom = i == rows.length - 1
            ? row.bottom + _padding.bottom
            : row.bottom + radius.y;
        path.addRRect(
          RRect.fromLTRBR(
            row.left - _padding.left,
            top,
            row.right + _padding.right,
            bottom,
            radius,
          ),
        );
      }
      context.canvas.drawPath(path.shift(offset), Paint()..color = _color);
    }
    super.paint(context, offset);
  }
}
