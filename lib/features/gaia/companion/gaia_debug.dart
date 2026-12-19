import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:voyager/core/dev/fps_monitor_controller.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/adapters/gaia_agent_runner.dart';
import 'package:voyager/features/gaia/companion/gaia_comet.dart';
import 'package:voyager/features/gaia/companion/gaia_compacting.dart';
import 'package:voyager/features/gaia/companion/gaia_context_count.dart';
import 'package:voyager/features/gaia/companion/gaia_moon.dart';
import 'package:voyager/features/gaia/companion/gaia_sky.dart';
import 'package:voyager/features/gaia/tools/gaia_mcp.dart';
import 'package:voyager/features/gaia/tools/gaia_proposals.dart';
import 'package:voyager/features/gaia/usage/gaia_stats_model.dart';
import 'package:voyager/features/gaia/usage/gaia_tokens.dart';
import 'package:voyager/features/gaia/usage/gaia_usage.dart';
import 'package:voyager/features/gaia/usage/gaia_usage_limits.dart';

/// The starfield steps the debug menu offers, in logical pixels.
const kGaiaDebugStarSteps = [0.5, 0.75, 1.0];

/// The sky's resting frame rates the debug menu offers; 0, every frame.
const kGaiaDebugSkyRestRates = [30, 60, 0];

/// The streaming speeds the debug menu offers, in characters a second.
const kGaiaDebugStreamSpeeds = [25, 50, 100, 200, 400, 800, 1600, 6400];

/// How the side questions' dock, the `/` palette, Gaia's dialogs and its
/// search come and go.
enum GaiaLiftMotion {
  /// At its size, the dock flush on the field: it rises a few pixels as it
  /// fades in.
  lift,

  /// The originals: the dock and palette drawers sliding up out of the
  /// field's edge, the palette's rows one by one; dialogs fading; search
  /// growing out of its middle.
  slide,
}

/// [GaiaDebug.liftMotion], for what opens with no controller at hand, as a
/// dialog does.
var gaiaLiftMotion = GaiaLiftMotion.lift;

/// The Gaia debug menu's toggles. Local to this desktop and never synced:
/// kept in a JSON [file] beside Gaia's other files. Null in tests, which
/// keep nothing.
class GaiaDebug extends ChangeNotifier {
  GaiaDebug({this.file});

  final File? file;

  /// A message that is a script's command (`/msg1`) gets [gaiaDebugScripts]'
  /// reply, played through the real reply path, instead of a CLI run.
  var scriptedReplies = false;

  /// Every other message gets [gaiaDummyScript]'s reply too, and nothing
  /// reaches a provider: not the agent, nor the utility model's router or
  /// titles.
  var dummyMode = false;

  /// How long a scripted reply waits before its first word: the time a real
  /// one spends thinking.
  var replyDelay = const Duration(milliseconds: 1500);

  /// How long each of a sent message's images waits before it's attached,
  /// to see the message's images uploading.
  var attachDelay = Duration.zero;

  /// One of [kGaiaDebugStreamSpeeds].
  var streamSpeed = 400;

  var showFps = false;

  /// [fps] runs hidden, and the counter pops up, to stay until closed, the
  /// first time a reading falls below [fpsAlertThreshold].
  var fpsAlert = false;

  var fpsAlertThreshold = 60;

  /// The alert's counter is up. Not kept: closed on every start.
  var fpsAlertShown = false;

  /// The alert has popped up since it was turned on, so closing it sticks.
  var _fpsAlertFired = false;

  /// Every animation at a tenth of its speed ([timeDilation]).
  var slowAnimations = false;

  /// Gaia's window shows in screenshots and screen shares, which it's
  /// otherwise excluded from (GAIA_HLD.md §3.2).
  var allowScreenshots = false;

  /// Memory recall's stage 2: the utility model picks from stage 1's
  /// candidates (GAIA_MEMORY_TOPICS_HLD.md §4.3). On by default (§18.4).
  /// Saved as `recallPickOff`: files from when it was off by default have
  /// `recallPick: false` from any other toggle's save, which isn't a choice.
  var recallPick = true;

  /// The sky debug panel shows over Gaia's chat.
  var skyPanel = false;

  /// The animation debug panel shows over Gaia's chat.
  var animPanel = false;

  /// How the side questions' dock, the `/` palette, dialogs and search
  /// come and go.
  var liftMotion = GaiaLiftMotion.lift;

  /// Degrees a minute the empty chat's sky turns.
  var skyRotation = 45.0;

  /// One of [kGaiaDebugStarSteps]: how far the starfield's farthest stars
  /// may move in one step while only turning. Larger steps less often, so
  /// fewer frames.
  var starStep = 1.0;

  /// One of [kGaiaDebugSkyRestRates]: the sky's frames a second while
  /// nothing on it moves quickly.
  var skyRestRate = 60;

  /// The sky's stars per million square logical pixels.
  var skyStars = 300.0;

  /// How deeply its stars shimmer, 0 to 1.
  var skyTwinkle = 0.7;

  /// Stars a second that sparkle into a four-pointed glint, in a large
  /// window; fewer in a smaller one.
  var skySparkles = 5.0;

  /// Logical pixels a second the pen tracing a constellation moves.
  var skyTraceSpeed = 150.0;

  /// Once traced, a constellation's figure is sketched over it.
  var skyFigures = false;

  /// Ctrl+click places stars in the starfield behind a chat, to move about.
  var placeStars = false;

  /// The average seconds from one meteor or satellite to the next.
  var skyEventInterval = 10.0;

  /// The aurora's strength, 0 to 1.
  var skyAurora = 0.8;

  /// How the aurora goes as the sky leaves.
  var skyAuroraExit = GaiaAuroraExit.ebb;

  /// How fast the aurora's curtains wax and wane against one another; 0,
  /// each holds steady.
  var skyAuroraDrift = 2.0;

  /// The rare aurora every time, rather than one sky in [kGaiaRareAurora].
  var skyRareAurora = false;

  /// The rare aurora's colours; null, rolled by their shares.
  GaiaRareAurora? skyRareColours;

  /// The meteor shower: as the calendar has one, or held at a strength.
  var skyShower = GaiaSkyShower.calendar;

  /// The moon: as it really is, at [skyMoonPhase] and [skyMoonHour], or none.
  var skyMoon = GaiaSkyMoon.real;

  /// With [skyMoon] set: its phase, 0 new, 0.5 full, back to 1; and the
  /// local hour, 0 to 24.
  var skyMoonPhase = 0.5;
  var skyMoonHour = 0.0;

  /// How the header's moon is drawn.
  var skyMoonModel = GaiaMoonModel.cratered;

  /// Where the moon's phase shows.
  var skyMoonPlace = GaiaMoonPlace.sidebar;

  /// How a satellite crossing the sky looks.
  var skySatellite = GaiaSatellite.trail;

  /// How the line under a reply looks while its session compacts.
  var compactLook = GaiaCompactLook.stardustAlone;

  /// How [GaiaCompactLook.stardustAlone] hands over to what replaces it.
  var compactEnding = GaiaCompactEnding.comet;

  /// How the context count under the composer marks a change.
  var countFlash = GaiaCountFlash.aurora;

  /// How the sky's comets look.
  var skyComet = GaiaCometLook.greatV3;

  /// The head on the sky's comets.
  var skyCometHead = GaiaCometHead.shellsStarburst;

  /// How the sky leaves once a prompt is sent.
  var skyExit = GaiaSkyExit.blinkOut;

  /// Blinking out, each star simply fades, without a last glint, and the
  /// starfield behind without brightening.
  var skyPlainBlink = true;

  /// Seconds its exit lasts.
  var skyExitTime = 1.0;

  /// Where the debug menu was scrolled to when it last closed.
  var menuScroll = 0.0;

  /// The debug menu's sections closed by their heading, by title.
  var closedSections = <String>{};

  /// Bumped by the sky panel's Play exit, which plays the exit in place.
  /// Not kept.
  var skyExitTest = 0;

  /// Bumped by the sky panel's Shower burst, which sends a burst of a
  /// shower's meteors across. Not kept.
  var skyBurstTest = 0;

  /// Bumped by the sky panel's Send satellite, which sends the chosen
  /// satellite across. Not kept.
  var skySatelliteTest = 0;

  /// Bumped by the sky panel's Send comet, which sends a comet up. Not
  /// kept.
  var skyCometTest = 0;

  /// The step the sky panel's tour is at ([GaiaController.playSkyTour]),
  /// or null when none is running. Not kept.
  String? skyTour;

  /// [dummyMode] as kept while the sky tour has it on, so a save meanwhile
  /// doesn't keep the tour's. Not kept.
  bool? dummyKept;

  /// Runs while [showFps] or [fpsAlert] is on.
  late final fps = FpsMonitorController()..addListener(_checkFps);

  Future<void> load() async {
    final file = this.file;
    if (file == null || !await file.exists()) return;
    try {
      // Read whole before any of it is kept: a bad value leaves all defaults.
      final json = jsonDecode(await file.readAsString()) as Map;
      final delayMs =
          (json['replyDelayMs'] as int?) ?? replyDelay.inMilliseconds;
      final attachMs = (json['attachDelayMs'] as int?) ?? 0;
      final alertThreshold =
          ((json['fpsAlertThreshold'] as int?) ?? fpsAlertThreshold).clamp(
            10,
            240,
          );
      scriptedReplies = json['scriptedReplies'] == true;
      dummyMode = json['dummyMode'] == true;
      replyDelay = Duration(milliseconds: delayMs);
      attachDelay = Duration(milliseconds: attachMs);
      if (json['streamSpeed'] case final int speed
          when kGaiaDebugStreamSpeeds.contains(speed)) {
        streamSpeed = speed;
      }
      showFps = json['showFps'] == true;
      fpsAlert = json['fpsAlert'] == true;
      fpsAlertThreshold = alertThreshold;
      slowAnimations = json['slowAnimations'] == true;
      allowScreenshots = json['allowScreenshots'] == true;
      recallPick = json['recallPickOff'] != true;
      skyPanel = json['skyPanel'] == true;
      animPanel = json['animPanel'] == true;
      liftMotion =
          GaiaLiftMotion.values.asNameMap()[json['liftMotion']] ?? liftMotion;
      // Within the sky panel's sliders: a time of 0 or less never ends.
      double number(String key, double value, double min, double max) =>
          ((json[key] as num?)?.toDouble() ?? value).clamp(min, max);
      skyRotation = number('skyRotation', skyRotation, 0, 60);
      if (json['starStep'] case final num step
          when kGaiaDebugStarSteps.contains(step.toDouble())) {
        starStep = step.toDouble();
      }
      if (json['skyRestRate'] case final int rate
          when kGaiaDebugSkyRestRates.contains(rate)) {
        skyRestRate = rate;
      }
      skyStars = number('skyStars', skyStars, 0, 1200);
      skyTwinkle = number('skyTwinkle', skyTwinkle, 0, 1);
      skySparkles = number('skySparkles', skySparkles, 0, 20);
      skyTraceSpeed = number('skyTraceSpeed', skyTraceSpeed, 20, 300);
      skyFigures = json['skyFigures'] == true;
      placeStars = json['placeStars'] == true;
      skyEventInterval = number('skyEventInterval', skyEventInterval, 3, 60);
      skyAurora = number('skyAurora', skyAurora, 0, 1);
      skySatellite =
          GaiaSatellite.values.asNameMap()[json['skySatellite']] ??
          skySatellite;
      compactLook =
          GaiaCompactLook.values.asNameMap()[json['compactLook']] ??
          compactLook;
      compactEnding =
          GaiaCompactEnding.values.asNameMap()[json['compactEnding']] ??
          compactEnding;
      countFlash =
          GaiaCountFlash.values.asNameMap()[json['countFlash']] ?? countFlash;
      skyComet = GaiaCometLook.values.asNameMap()[json['skyComet']] ?? skyComet;
      skyCometHead =
          GaiaCometHead.values.asNameMap()[json['skyCometHead']] ??
          skyCometHead;
      skyAuroraExit =
          GaiaAuroraExit.values.asNameMap()[json['skyAuroraExit']] ??
          skyAuroraExit;
      skyAuroraDrift = number('skyAuroraDrift', skyAuroraDrift, 0, 20);
      skyRareAurora = json['skyRareAurora'] == true;
      skyRareColours = GaiaRareAurora.values
          .asNameMap()[json['skyRareColours']];
      skyShower =
          GaiaSkyShower.values.asNameMap()[json['skyShower']] ?? skyShower;
      skyMoon = GaiaSkyMoon.values.asNameMap()[json['skyMoon']] ?? skyMoon;
      skyMoonPhase = number('skyMoonPhase', skyMoonPhase, 0, 1);
      skyMoonHour = number('skyMoonHour', skyMoonHour, 0, 24);
      skyMoonModel =
          GaiaMoonModel.values.asNameMap()[json['skyMoonModel']] ??
          skyMoonModel;
      skyMoonPlace =
          GaiaMoonPlace.values.asNameMap()[json['skyMoonPlace']] ??
          skyMoonPlace;
      skyExit = GaiaSkyExit.values.asNameMap()[json['skyExit']] ?? skyExit;
      skyPlainBlink = json['skyPlainBlink'] != false;
      skyExitTime = number('skyExitTime', skyExitTime, 0.3, 4);
      menuScroll = number('menuScroll', menuScroll, 0, double.infinity);
      closedSections = {...?(json['closedSections'] as List?)?.cast<String>()};
    } catch (error) {
      debugPrint('[gaia] debug settings unreadable, using defaults: $error');
    }
    _apply();
    notifyListeners();
  }

  // Each completes once saved.

  Future<void> setScriptedReplies(bool value) =>
      _set(() => scriptedReplies = value);

  Future<void> setDummyMode(bool value) => _set(() => dummyMode = value);

  /// Not [save]d mid-drag: the slider saves once it's let go.
  Future<void> setReplyDelay(Duration value, {bool save = true}) =>
      _set(() => replyDelay = value, save: save);

  Future<void> setAttachDelay(Duration value, {bool save = true}) =>
      _set(() => attachDelay = value, save: save);

  Future<void> setStreamSpeed(int value, {bool save = true}) =>
      _set(() => streamSpeed = value, save: save);

  Future<void> setShowFps(bool value) => _set(() => showFps = value);

  Future<void> setFpsAlert(bool value) => _set(() {
    fpsAlert = value;
    fpsAlertShown = false;
    _fpsAlertFired = false;
  });

  Future<void> setFpsAlertThreshold(int value, {bool save = true}) =>
      _set(() => fpsAlertThreshold = value, save: save);

  void closeFpsAlert() {
    fpsAlertShown = false;
    notifyListeners();
  }

  void _checkFps() {
    final current = fps.currentFps;
    // The counter shown already says it, and nothing is kept for later.
    if (!fpsAlert || showFps || _fpsAlertFired || current == null) return;
    if (current >= fpsAlertThreshold) return;
    _fpsAlertFired = fpsAlertShown = true;
    notifyListeners();
  }

  Future<void> setSlowAnimations(bool value) =>
      _set(() => slowAnimations = value);

  Future<void> setAllowScreenshots(bool value) =>
      _set(() => allowScreenshots = value);

  Future<void> setRecallPick(bool value) => _set(() => recallPick = value);

  Future<void> setSkyPanel(bool value) => _set(() => skyPanel = value);

  Future<void> setAnimPanel(bool value) => _set(() => animPanel = value);

  Future<void> setLiftMotion(GaiaLiftMotion value) =>
      _set(() => liftMotion = value);

  Future<void> setSkyRotation(double value, {bool save = true}) =>
      _set(() => skyRotation = value, save: save);

  Future<void> setStarStep(double value) => _set(() => starStep = value);

  Future<void> setSkyRestRate(int value) => _set(() => skyRestRate = value);

  Future<void> setSkyStars(double value, {bool save = true}) =>
      _set(() => skyStars = value, save: save);

  Future<void> setSkyTwinkle(double value, {bool save = true}) =>
      _set(() => skyTwinkle = value, save: save);

  Future<void> setSkySparkles(double value, {bool save = true}) =>
      _set(() => skySparkles = value, save: save);

  Future<void> setSkyTraceSpeed(double value, {bool save = true}) =>
      _set(() => skyTraceSpeed = value, save: save);

  Future<void> setSkyFigures(bool value) => _set(() => skyFigures = value);

  Future<void> setPlaceStars(bool value) => _set(() => placeStars = value);

  Future<void> setSkyEventInterval(double value, {bool save = true}) =>
      _set(() => skyEventInterval = value, save: save);

  Future<void> setSkyAurora(double value, {bool save = true}) =>
      _set(() => skyAurora = value, save: save);

  Future<void> setSkyAuroraExit(GaiaAuroraExit value) =>
      _set(() => skyAuroraExit = value);

  Future<void> setSkyAuroraDrift(double value, {bool save = true}) =>
      _set(() => skyAuroraDrift = value, save: save);

  Future<void> setSkyRareAurora(bool value) =>
      _set(() => skyRareAurora = value);

  Future<void> setSkyRareColours(GaiaRareAurora? value) =>
      _set(() => skyRareColours = value);

  Future<void> setSkyShower(GaiaSkyShower value) =>
      _set(() => skyShower = value);

  Future<void> setSkyMoon(GaiaSkyMoon value) => _set(() => skyMoon = value);

  Future<void> setSkyMoonPhase(double value, {bool save = true}) =>
      _set(() => skyMoonPhase = value, save: save);

  Future<void> setSkyMoonHour(double value, {bool save = true}) =>
      _set(() => skyMoonHour = value, save: save);

  Future<void> setSkyMoonModel(GaiaMoonModel value) =>
      _set(() => skyMoonModel = value);

  Future<void> setSkyMoonPlace(GaiaMoonPlace value) =>
      _set(() => skyMoonPlace = value);

  Future<void> setSkySatellite(GaiaSatellite value) =>
      _set(() => skySatellite = value);

  Future<void> setCompactLook(GaiaCompactLook value) =>
      _set(() => compactLook = value);

  /// Stardust alone, ending as [value].
  Future<void> setCompactEnding(GaiaCompactEnding value) => _set(() {
    compactLook = GaiaCompactLook.stardustAlone;
    compactEnding = value;
  });

  Future<void> setCountFlash(GaiaCountFlash value) =>
      _set(() => countFlash = value);

  Future<void> setSkyComet(GaiaCometLook value) => _set(() => skyComet = value);

  Future<void> setSkyCometHead(GaiaCometHead value) =>
      _set(() => skyCometHead = value);

  Future<void> setSkyExit(GaiaSkyExit value) => _set(() => skyExit = value);

  Future<void> setSkyPlainBlink(bool value) =>
      _set(() => skyPlainBlink = value);

  Future<void> setSkyExitTime(double value, {bool save = true}) =>
      _set(() => skyExitTime = value, save: save);

  /// Opens the debug menu's [title] section if closed, else closes it.
  Future<void> toggleSection(String title) => _set(() {
    if (!closedSections.remove(title)) closedSections.add(title);
  });

  /// Saves [menuScroll], which the open menu keeps up to date unannounced.
  Future<void> saveMenuScroll() => _saved = _saved.then((_) => _save());

  void testSkyExit() {
    skyExitTest++;
    notifyListeners();
  }

  void testSkyBurst() {
    skyBurstTest++;
    notifyListeners();
  }

  void testSkySatellite() {
    skySatelliteTest++;
    notifyListeners();
  }

  void testSkyComet() {
    skyCometTest++;
    notifyListeners();
  }

  /// Every setting in the sky panel back to its default.
  Future<void> resetSky() {
    final defaults = GaiaDebug();
    return _set(() {
      skyRotation = defaults.skyRotation;
      starStep = defaults.starStep;
      skyRestRate = defaults.skyRestRate;
      skyStars = defaults.skyStars;
      skyTwinkle = defaults.skyTwinkle;
      skySparkles = defaults.skySparkles;
      skyTraceSpeed = defaults.skyTraceSpeed;
      skyEventInterval = defaults.skyEventInterval;
      skyShower = defaults.skyShower;
      skyMoon = defaults.skyMoon;
      skyMoonPhase = defaults.skyMoonPhase;
      skyMoonHour = defaults.skyMoonHour;
      skyMoonModel = defaults.skyMoonModel;
      skyMoonPlace = defaults.skyMoonPlace;
      skyAurora = defaults.skyAurora;
      skyAuroraDrift = defaults.skyAuroraDrift;
      skyRareAurora = defaults.skyRareAurora;
      skyRareColours = defaults.skyRareColours;
      skyAuroraExit = defaults.skyAuroraExit;
      skySatellite = defaults.skySatellite;
      skyComet = defaults.skyComet;
      skyCometHead = defaults.skyCometHead;
      skyExitTime = defaults.skyExitTime;
      skyExit = defaults.skyExit;
      skyPlainBlink = defaults.skyPlainBlink;
    });
  }

  void setSkyTour(String? step) {
    skyTour = step;
    notifyListeners();
  }

  /// The script [prompt] calls for, while [scriptedReplies] is on, else
  /// [gaiaDummyScript] while [dummyMode] is.
  GaiaDebugScript? scriptFor(String prompt) {
    final script = scriptedReplies
        ? gaiaDebugScripts[prompt.trim().toLowerCase()]
        : null;
    return script ?? (dummyMode ? gaiaDummyScript : null);
  }

  Future<void> _set(void Function() change, {bool save = true}) {
    change();
    _apply();
    notifyListeners();
    if (!save) return _saved;
    // In turn, so an older write never lands after a newer one.
    return _saved = _saved.then((_) => _save());
  }

  var _saved = Future<void>.value();

  void _apply() {
    timeDilation = slowAnimations ? 10 : 1;
    gaiaLiftMotion = liftMotion;
    if (showFps || fpsAlert) {
      fps.start();
    } else {
      fps.stop();
    }
  }

  Future<void> _save() async {
    final file = this.file;
    if (file == null) return;
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'scriptedReplies': scriptedReplies,
          'dummyMode': dummyKept ?? dummyMode,
          'replyDelayMs': replyDelay.inMilliseconds,
          'attachDelayMs': attachDelay.inMilliseconds,
          'streamSpeed': streamSpeed,
          'showFps': showFps,
          'fpsAlert': fpsAlert,
          'fpsAlertThreshold': fpsAlertThreshold,
          'slowAnimations': slowAnimations,
          'allowScreenshots': allowScreenshots,
          'recallPickOff': !recallPick,
          'skyPanel': skyPanel,
          'animPanel': animPanel,
          'liftMotion': liftMotion.name,
          'skyRotation': skyRotation,
          'starStep': starStep,
          'skyRestRate': skyRestRate,
          'skyStars': skyStars,
          'skyTwinkle': skyTwinkle,
          'skySparkles': skySparkles,
          'skyTraceSpeed': skyTraceSpeed,
          'skyFigures': skyFigures,
          'placeStars': placeStars,
          'skyEventInterval': skyEventInterval,
          'skyAurora': skyAurora,
          'skySatellite': skySatellite.name,
          'compactLook': compactLook.name,
          'compactEnding': compactEnding.name,
          'countFlash': countFlash.name,
          'skyComet': skyComet.name,
          'skyCometHead': skyCometHead.name,
          'skyAuroraExit': skyAuroraExit.name,
          'skyAuroraDrift': skyAuroraDrift,
          'skyRareAurora': skyRareAurora,
          'skyRareColours': skyRareColours?.name,
          'skyShower': skyShower.name,
          'skyMoon': skyMoon.name,
          'skyMoonPhase': skyMoonPhase,
          'skyMoonHour': skyMoonHour,
          'skyMoonModel': skyMoonModel.name,
          'skyMoonPlace': skyMoonPlace.name,
          'skyExit': skyExit.name,
          'skyPlainBlink': skyPlainBlink,
          'skyExitTime': skyExitTime,
          'menuScroll': menuScroll,
          'closedSections': closedSections.toList(),
        }),
      );
    } catch (error) {
      debugPrint('[gaia] debug settings not saved: $error');
    }
  }

  @override
  void dispose() {
    fps.dispose();
    super.dispose();
  }
}

/// One case of the low warning or the exhausted card (GAIA_HLD.md §6.5), made
/// up for the debug menu to show in the live composer. What the card would
/// otherwise read from the open chat comes with it, so each looks the same in
/// any chat.
class GaiaLimitPreview {
  const GaiaLimitPreview(
    this.label, {
    this.low,
    this.card,
    this.reply = false,
    this.contextTokens,
    this.tierAgents = const {},
  });

  /// Unique across the cases: it says which is showing.
  final String label;
  final GaiaLowUsage? low;
  final GaiaLimitCard? card;

  /// Whether the chat has a reply, whose prompt cache a switch would lose.
  final bool reply;
  final int? contextTokens;

  /// The agents of [card]'s tiers.
  final Map<GaiaTier, GaiaAgent> tierAgents;
}

/// Every case of the banner and the card, by group, with resets counted from
/// now.
Map<String, List<GaiaLimitPreview>> gaiaLimitPreviews() {
  const a = GaiaAccount(
    id: 'preview-a',
    label: 'Account A',
    adapter: kGaiaClaudeCodeAdapter,
    dir: '',
  );
  const b = GaiaAccount(
    id: 'preview-b',
    label: 'Account B',
    adapter: kGaiaClaudeCodeAdapter,
    dir: '',
  );
  const c = GaiaAccount(
    id: 'preview-c',
    label: 'Account C',
    adapter: kGaiaClaudeCodeAdapter,
    dir: '',
  );
  const sonnet = GaiaAgent(
    id: 'preview-sonnet',
    label: 'Sonnet 5.5',
    adapter: kGaiaClaudeCodeAdapter,
    model: 'sonnet',
  );
  const sol = GaiaAgent(
    id: 'preview-sol',
    label: 'Codex Sol',
    adapter: kGaiaCodexAdapter,
    model: 'sol',
  );
  const mini = GaiaAgent(
    id: 'preview-mini',
    label: 'Codex Mini',
    adapter: kGaiaCodexAdapter,
    model: 'mini',
  );
  final now = DateTime.now();
  final soon = now.add(const Duration(hours: 2));
  final later = now.add(const Duration(hours: 4));

  GaiaLimitPreview low(
    String label, {
    required String name,
    required GaiaUsageKind kind,
    required double used,
    DateTime? resetsAt,
    String? model,
    GaiaAccount? switchTo,
  }) {
    final window = GaiaUsageWindow(
      kind: kind,
      used: used,
      observedAt: now,
      resetsAt: resetsAt,
      model: model,
    );
    return GaiaLimitPreview(
      label,
      low: GaiaLowUsage(
        adapter: kGaiaClaudeCodeAdapter,
        switchTo: switchTo,
        text: gaiaLowText(name, window),
        short: gaiaLowShort(window),
      ),
    );
  }

  GaiaLimitPreview card(
    String label, {
    bool named = true,
    List<GaiaAccount> accounts = const [],
    List<GaiaTier> tiers = const [],
    List<({GaiaAccount account, DateTime? at})> resets = const [],
    bool resend = false,
    bool reply = false,
    int? contextTokens,
  }) => GaiaLimitPreview(
    label,
    reply: reply,
    contextTokens: contextTokens,
    tierAgents: const {GaiaTier.quick: mini, GaiaTier.deep: sol},
    card: GaiaLimitCard(
      agent: sonnet,
      account: a,
      named: named,
      accounts: accounts,
      tiers: tiers,
      resets: resets,
      resend: resend,
    ),
  );

  return {
    'Low warning': [
      low(
        'Low: one account',
        name: 'Sonnet 5.5',
        kind: GaiaUsageKind.session,
        used: 0.93,
        resetsAt: soon,
      ),
      low(
        'Low: another account free',
        name: 'Sonnet 5.5 (Account A)',
        kind: GaiaUsageKind.session,
        used: 0.93,
        resetsAt: soon,
        switchTo: b,
      ),
      low(
        'Low: every account low',
        name: 'Sonnet 5.5 (Account A)',
        kind: GaiaUsageKind.weekly,
        used: 0.97,
        resetsAt: now.add(const Duration(days: 3)),
      ),
      low(
        'Low: per-model weekly',
        name: 'Sonnet 5.5 (Account A)',
        kind: GaiaUsageKind.weeklyModel,
        model: 'Sonnet',
        used: 0.97,
        resetsAt: now.add(const Duration(days: 3)),
        switchTo: b,
      ),
      low(
        'Low: no reset known',
        name: 'Sonnet 5.5',
        kind: GaiaUsageKind.weekly,
        used: 0.97,
      ),
    ],
    'Exhausted, case 1: another account': [
      card(
        '1: one account, interrupted',
        accounts: const [b],
        resets: [(account: a, at: soon)],
        resend: true,
        reply: true,
        contextTokens: 84000,
      ),
      card(
        '1: several accounts',
        accounts: const [b, c],
        resets: [(account: a, at: soon)],
        resend: true,
        reply: true,
        contextTokens: 84000,
      ),
      card(
        '1: nothing interrupted',
        accounts: const [b],
        resets: [(account: a, at: soon)],
        reply: true,
        contextTokens: 84000,
      ),
      card(
        '1: context unknown',
        accounts: const [b],
        resets: [(account: a, at: soon)],
        reply: true,
      ),
      card('1: new chat, no reset known', accounts: const [b]),
    ],
    'Exhausted, case 2: another provider': [
      card(
        '2: one tier, interrupted',
        named: false,
        tiers: const [GaiaTier.deep],
        resets: [(account: a, at: soon)],
        resend: true,
        reply: true,
        contextTokens: 84000,
      ),
      card(
        '2: two tiers',
        named: false,
        tiers: const [GaiaTier.quick, GaiaTier.deep],
        resets: [(account: a, at: soon)],
        reply: true,
        contextTokens: 84000,
      ),
      card(
        '2: every account out',
        tiers: const [GaiaTier.deep],
        resets: [(account: b, at: soon), (account: a, at: later)],
        reply: true,
        contextTokens: 84000,
      ),
      card(
        '2: new chat, no reset known',
        named: false,
        tiers: const [GaiaTier.deep],
      ),
    ],
    'Exhausted, case 3: run out': [
      card('3: one account', named: false, resets: [(account: a, at: soon)]),
      card(
        '3: several accounts',
        resets: [
          (account: b, at: soon),
          (account: a, at: later),
          (account: c, at: now.add(const Duration(days: 3))),
        ],
      ),
      card(
        '3: several accounts, one reset unknown',
        resets: [
          (account: b, at: soon),
          (account: a, at: later),
          (account: c, at: null),
        ],
      ),
      card(
        '3: one account, no reset known',
        named: false,
        resets: [(account: a, at: null)],
      ),
      card(
        '3: several accounts, no reset known',
        resets: [(account: a, at: null), (account: b, at: null)],
      ),
    ],
  };
}

/// Made-up lifetime stats and tokens for the debug menu to open the stats
/// dialog with (GAIA_STATS_HLD.md §5), by label. Tokens are counted for the
/// default Claude and Codex accounts, and for one that's gone.
Map<String, ({GaiaStats? stats, List<GaiaTokenRow>? tokens})>
gaiaStatsPreviews() {
  final now = DateTime.now();
  Set<String> days(int n) => {
    for (var i = 0; i < n; i++)
      gaiaStatsDay(now.subtract(Duration(days: i * 2))),
  };
  GaiaSeen seen(int count, int daysAgo) => GaiaSeen(
    count: count,
    first: now.subtract(Duration(days: daysAgo)),
  );
  GaiaTokenRow row(String account, String source, String model, int total) =>
      GaiaTokenRow(
        account: account,
        source: source,
        model: model,
        count: GaiaTokenCount(
          input: total ~/ 10,
          output: total ~/ 20,
          cacheRead: total * 7 ~/ 10,
          cacheWrite: total - total ~/ 10 - total ~/ 20 - total * 7 ~/ 10,
        ),
      );
  const claude = kGaiaClaudeCodeAdapter;
  const codex = kGaiaCodexAdapter;
  const gone = '$kGaiaClaudeCodeAdapter/preview-removed';
  List<GaiaTokenRow> tokens(int scale, {required bool accounts}) => [
    row(claude, 'quick', 'haiku', 40000 * scale),
    row(claude, 'standard', 'sonnet', 900000 * scale),
    row(claude, 'deep', 'opus', 600000 * scale),
    row(claude, '${kGaiaTokensUtility}router', 'haiku', 30000 * scale),
    row(claude, '${kGaiaTokensUtility}titles', 'haiku', 8000 * scale),
    if (accounts) ...[
      row(claude, 'deep', 'fable', 1200000 * scale),
      row(claude, '${kGaiaTokensUtility}memory', 'haiku', 50000 * scale),
      row(claude, kGaiaTokensOther, 'sonnet', 20000 * scale),
      row(codex, 'quick', 'mini', 70000 * scale),
      row(codex, 'deep', 'sol', 800000 * scale),
      row(gone, 'standard', 'sonnet', 300000 * scale),
    ],
  ];

  return {
    'Not read yet': (stats: null, tokens: null),
    'Empty': (stats: const GaiaStats(), tokens: const []),
    'Half unlocked': (
      stats: GaiaStats(
        satellites: {'hubble': seen(2, 9), 'dish': seen(5, 20)},
        auroras: {'twilight': seen(1, 4), 'crimson': seen(3, 18)},
        meteors: 148,
        comets: 1,
        chats: 31,
        prompts: 164,
        days: days(12),
      ),
      tokens: tokens(1, accounts: false),
    ),
    'Fully populated': (
      stats: GaiaStats(
        satellites: {
          'iss': seen(1, 30),
          'hubble': seen(4, 160),
          'array': seen(9, 190),
          'dish': seen(17, 205),
        },
        auroras: {
          'gold': seen(1, 12),
          'mauve': seen(3, 95),
          'twilight': seen(6, 150),
          'crimson': seen(11, 210),
        },
        meteors: 9620,
        comets: 7,
        chats: 1380,
        prompts: 9240,
        days: days(214),
      ),
      tokens: tokens(10, accounts: true),
    ),
    // Phase 1's accepted gap (§8.1): seen before the first snapshot.
    'Seen, no first date': (
      stats: const GaiaStats(
        satellites: {'iss': GaiaSeen(count: 1), 'array': GaiaSeen(count: 2)},
        auroras: {'gold': GaiaSeen(count: 1)},
        meteors: 3,
        chats: 1,
        prompts: 1,
        days: {},
      ),
      tokens: const [],
    ),
    'Huge numbers': (
      stats: GaiaStats(
        satellites: {
          for (final look in ['iss', 'hubble', 'array', 'dish'])
            look: seen(123456, 3650),
        },
        auroras: {
          for (final colours in ['gold', 'mauve', 'twilight', 'crimson'])
            colours: seen(123456, 3650),
        },
        meteors: 98765432,
        comets: 123456,
        chats: 1234567,
        prompts: 12345678,
        days: days(3650),
      ),
      tokens: tokens(2000, accounts: true),
    ),
  };
}

/// A canned reply: what it shows off, and the steps it plays.
class GaiaDebugScript {
  const GaiaDebugScript(this.description, this.steps);

  final String description;
  final List<GaiaDebugStep> steps;
}

sealed class GaiaDebugStep {
  const GaiaDebugStep();
}

/// A text block, streamed at the menu's speed.
class GaiaDebugText extends GaiaDebugStep {
  const GaiaDebugText(this.text);

  final String text;
}

/// A tool call, which takes [duration]. [detail] is what it was called with,
/// clipped as a real one is; with [detailAfter], it comes that long after
/// the call shows, as Claude Code's streamed input does.
class GaiaDebugTool extends GaiaDebugStep {
  const GaiaDebugTool(
    this.name, [
    this.duration = const Duration(seconds: 1),
    this.detail,
    this.detailAfter,
    this.failure,
  ]);

  final String name;
  final Duration duration;
  final String? detail;
  final Duration? detailAfter;

  /// Why it failed: told with the call, or with [detailAfter], once it has
  /// run, as Claude Code's tool result is.
  final String? failure;
}

/// Subagents the agent starts at once, as `Agent` calls: each plays its
/// steps in turn, side by side with the others, and the turn goes on once
/// all have finished.
class GaiaDebugSubagents extends GaiaDebugStep {
  const GaiaDebugSubagents(this.agents);

  final List<GaiaDebugSubagent> agents;
}

/// One subagent: its `Agent` call's [description], then its tool calls,
/// each a tool, what it was called with, and how long it runs. [failure]
/// fails its call once it's done.
class GaiaDebugSubagent {
  const GaiaDebugSubagent(this.description, this.steps, {this.failure});

  final String description;
  final List<(String, String?, Duration)> steps;
  final String? failure;
}

/// A permission card, raised as the CLI raises one; the tool runs once
/// allowed.
class GaiaDebugPermission extends GaiaDebugStep {
  const GaiaDebugPermission(this.tool, this.input, [this.description = '']);

  final String tool;
  final Map<String, Object?> input;
  final String description;
}

/// A question card, raised as `ask_user` raises one; [arguments] are its.
class GaiaDebugQuestion extends GaiaDebugStep {
  const GaiaDebugQuestion(this.arguments);

  final Map<String, Object?> arguments;
}

/// Proposal cards, raised as `propose_*` calls raise them, through the main
/// instance's executor: accepted, each is really written. More than one
/// are raised together, as Codex's parallel calls are.
class GaiaDebugProposals extends GaiaDebugStep {
  const GaiaDebugProposals(this.proposals);

  final List<GaiaDebugProposal> proposals;
}

/// One `propose_*` call. Its [arguments] are worked out from today when it
/// plays. A change to an existing row names the [read] that finds one: the
/// first row it lists that doesn't repeat goes in as `id`.
class GaiaDebugProposal {
  const GaiaDebugProposal(this.tool, this.arguments, {this.read});

  final String tool;
  final Map<String, Object?> Function(DateTime today) arguments;
  final String? read;
}

class GaiaDebugPause extends GaiaDebugStep {
  const GaiaDebugPause(this.duration);

  final Duration duration;
}

/// A failed model call the CLI tries again: [attempt] of [maxRetries],
/// after [delay]. [status] as [GaiaRetrying.status].
class GaiaDebugRetry extends GaiaDebugStep {
  const GaiaDebugRetry(
    this.attempt,
    this.maxRetries,
    this.delay, {
    this.status,
  });

  final int attempt;
  final int maxRetries;
  final Duration delay;
  final int? status;
}

/// The CLI compacts the session's context for [duration].
class GaiaDebugCompact extends GaiaDebugStep {
  const GaiaDebugCompact(this.duration);

  final Duration duration;
}

/// The stream cut off mid-message: its last text block is thrown away, as
/// the CLI's `abandoned_blocks` throws it away, and a new message starts.
class GaiaDebugCut extends GaiaDebugStep {
  const GaiaDebugCut();
}

/// Ends the turn as the CLI reports a failure: an error result.
class GaiaDebugError extends GaiaDebugStep {
  const GaiaDebugError(this.message);

  final String message;
}

/// Ends the turn as a CLI that died does.
class GaiaDebugCrash extends GaiaDebugStep {
  const GaiaDebugCrash();
}

/// Never ends the turn: only Stop or Abort does.
class GaiaDebugHang extends GaiaDebugStep {
  const GaiaDebugHang();
}

/// Plays [GaiaDebugScript]s as an agent runner runs turns: the same
/// events, a [GaiaTurnResult] at the end, and an error when stopped or
/// killed. No process, no tokens. Its cards go through the turn's [tools],
/// as a real run's do.
class GaiaScriptedRunner {
  final _active = <String, Completer<GaiaTurnResult>>{};

  Future<GaiaTurnResult> send({
    required String chatId,
    required GaiaDebugScript script,
    required Duration replyDelay,
    required int streamSpeed,
    required void Function(GaiaAgentEvent event) onEvent,
    required GaiaTurnTools tools,
  }) async {
    final turn = _active[chatId] = Completer<GaiaTurnResult>();
    unawaited(_play(turn, script, replyDelay, streamSpeed, onEvent, tools));
    try {
      return await turn.future;
    } finally {
      if (_active[chatId] == turn) _active.remove(chatId);
    }
  }

  static const _tick = Duration(milliseconds: 30);

  /// Ids for calls whose detail comes later.
  var _calls = 0;

  Future<void> _play(
    Completer<GaiaTurnResult> turn,
    GaiaDebugScript script,
    Duration replyDelay,
    int streamSpeed,
    void Function(GaiaAgentEvent event) onEvent,
    GaiaTurnTools tools,
  ) async {
    // False once the turn was stopped, or ended.
    Future<bool> wait(Duration duration) async {
      await Future<void>.delayed(duration);
      return !turn.isCompleted;
    }

    if (!await wait(replyDelay)) return;
    final reply = StringBuffer();
    // Text blocks' places in the message, for a [GaiaDebugCut].
    var block = 0;
    var cut = 0;
    for (final step in script.steps) {
      switch (step) {
        case GaiaDebugText(:final text):
          cut = reply.length;
          onEvent(GaiaTextStart(block: block++));
          // What's due by the clock, so a speed below one character a tick
          // isn't rounded up to one.
          final clock = Stopwatch()..start();
          var sent = 0;
          while (sent < text.length) {
            if (!await wait(_tick)) return;
            final due = (streamSpeed * clock.elapsedMicroseconds / 1e6)
                .floor()
                .clamp(0, text.length);
            if (due <= sent) continue;
            final chunk = text.substring(sent, due);
            sent = due;
            reply.write(chunk);
            onEvent(GaiaTextDelta(chunk));
          }
        case GaiaDebugTool(
          :final name,
          :final duration,
          :final detail,
          :final detailAfter,
          :final failure,
        ):
          final clipped = gaiaClipDetail(detail);
          if (detailAfter == null) {
            onEvent(GaiaToolUse(name, detail: clipped, failure: failure));
            if (!await wait(duration)) return;
          } else {
            final id = 'debug-${_calls++}';
            onEvent(GaiaToolUse(name, id: id));
            if (!await wait(detailAfter)) return;
            if (clipped != null) onEvent(GaiaToolDetails({id: clipped}));
            if (!await wait(duration)) return;
            if (failure != null) onEvent(GaiaToolFailures({id: failure}));
          }
        case GaiaDebugSubagents(:final agents):
          final ids = [for (final _ in agents) 'debug-${_calls++}'];
          for (final id in ids) {
            onEvent(GaiaToolUse('Agent', id: id));
          }
          if (!await wait(const Duration(milliseconds: 300))) return;
          onEvent(
            GaiaToolDetails({
              for (final (i, agent) in agents.indexed)
                ids[i]: agent.description,
            }),
          );
          // Every subagent's steps and end, by when each comes.
          final timeline = <(Duration, GaiaAgentEvent)>[];
          for (final (i, agent) in agents.indexed) {
            var at = const Duration(milliseconds: 600);
            for (final (tool, detail, duration) in agent.steps) {
              timeline.add((
                at,
                GaiaSubagentStep(ids[i], tool, detail: gaiaClipDetail(detail)),
              ));
              at += duration;
            }
            timeline.add((
              at,
              GaiaToolFailures({ids[i]: ?agent.failure}, finished: {ids[i]}),
            ));
          }
          timeline.sort((a, b) => a.$1.compareTo(b.$1));
          var now = Duration.zero;
          for (final (at, event) in timeline) {
            if (!await wait(at - now)) return;
            now = at;
            onEvent(event);
          }
        case GaiaDebugPermission(:final tool, :final input, :final description):
          final permission = await tools.permit(
            tool: tool,
            input: input,
            description: description,
          );
          if (turn.isCompleted) return;
          if (permission.allow) {
            onEvent(
              GaiaToolUse(
                tool,
                detail: gaiaToolDetail(input, const ['command', 'file_path']),
              ),
            );
            if (!await wait(const Duration(seconds: 1))) return;
          }
        case GaiaDebugQuestion(:final arguments):
          await tools.call('ask_user', arguments);
          if (turn.isCompleted) return;
        case GaiaDebugProposals(:final proposals):
          final results = await Future.wait(
            proposals.map((proposal) => _propose(proposal, tools)),
          );
          if (turn.isCompleted) return;
          // What the agent would be told, so a refusal shows why.
          final told = results.join('\n\n');
          cut = reply.length;
          onEvent(GaiaTextStart(block: block++));
          reply.write(told);
          onEvent(GaiaTextDelta(told));
        case GaiaDebugPause(:final duration):
          if (!await wait(duration)) return;
        case GaiaDebugRetry(
          :final attempt,
          :final maxRetries,
          :final delay,
          :final status,
        ):
          onEvent(
            GaiaRetrying(
              attempt: attempt,
              maxRetries: maxRetries,
              status: status,
              delay: delay,
            ),
          );
          if (!await wait(delay)) return;
        case GaiaDebugCompact(:final duration):
          onEvent(const GaiaCompacting(active: true));
          if (!await wait(duration)) return;
          onEvent(const GaiaCompacting(active: false));
          onEvent(const GaiaCompacted(preTokens: 367847, postTokens: 38733));
        case GaiaDebugCut():
          if (block > 0) onEvent(GaiaBlocksAbandoned(block - 1));
          final kept = reply.toString().substring(0, cut);
          reply
            ..clear()
            ..write(kept);
          onEvent(const GaiaMessageStart());
          block = 0;
        case GaiaDebugError(:final message):
          turn.complete(
            GaiaTurnResult(sessionId: '', isError: true, text: message),
          );
          return;
        case GaiaDebugCrash():
          turn.completeError(GaiaRunException('Claude Code exited (code 1)'));
          return;
        case GaiaDebugHang():
          return;
      }
    }
    turn.complete(
      GaiaTurnResult(sessionId: '', isError: false, text: reply.toString()),
    );
  }

  /// Plays [proposal]'s call, finding its row first when it changes one,
  /// and gives back what the agent would have been told.
  static Future<String> _propose(
    GaiaDebugProposal proposal,
    GaiaTurnTools tools,
  ) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final arguments = proposal.arguments(today);
    if (proposal.read case final read?) {
      // Events still to come, entries already written; tasks need no days.
      final listed = await tools.call(read, switch (read) {
        'voyager_calendar' => {'from': _on(today, 0), 'to': _on(today, 30)},
        'voyager_journal' => {'from': _on(today, -30), 'to': _on(today, 0)},
        _ => {},
      });
      final id = listed.text
          .split('\n')
          // Not a ticked task's.
          .where((line) => !line.trimLeft().startsWith('- [x]'))
          .map((line) {
            // Each row's details end with its id, `(…, id <id>)`, which an
            // event's notes can follow.
            final row = RegExp(
              r'\((?:([^()]*), )?id ([\w-]+)\)',
            ).firstMatch(line);
            if (row == null) return null;
            final details = (row.group(1) ?? '').split(', ');
            return details.contains('repeats') || details.contains('done')
                ? null
                : row.group(2);
          })
          .nonNulls
          .firstOrNull;
      if (id == null) {
        return 'Nothing for ${proposal.tool} to change: $read lists no row '
            "that doesn't repeat. Add one in Voyager first.";
      }
      arguments['id'] = id;
    }
    return (await tools.call(proposal.tool, arguments)).text;
  }

  bool isRunning(String chatId) => _active.containsKey(chatId);

  void stop(String chatId) => _fail(_active.remove(chatId));

  void killAll() {
    final active = [..._active.values];
    _active.clear();
    active.forEach(_fail);
  }

  static void _fail(Completer<GaiaTurnResult>? turn) {
    if (turn == null || turn.isCompleted) return;
    turn.completeError(GaiaRunException('Claude Code exited (code 1)'));
  }
}

/// Dummy mode's reply, to every message.
const gaiaDummyScript = GaiaDebugScript('Dummy mode', [
  GaiaDebugText(
    'Dummy reply: dummy mode is on, so this never reached a provider.',
  ),
]);

/// The scripts, by command.
final Map<String, GaiaDebugScript> gaiaDebugScripts = {
  '/help': GaiaDebugScript('Lists these commands', [
    GaiaDebugText(
      'Scripted replies, for testing Gaia without a Claude Code run:\n\n'
      '${[
        for (final MapEntry(:key, :value) in {..._scripts, ..._toolScripts, ..._proposalScripts}.entries) '- `$key`: ${value.description}',
      ].join('\n')}',
    ),
  ]),
  ..._scripts,
  ..._toolScripts,
  ..._proposalScripts,
};

const _toolStep = Duration(milliseconds: 400);

/// Every way a tool call's detail shows in the "Used …" chip, one chip per
/// case, each named by the text above it.
final _toolScripts = {
  '/tools': GaiaDebugScript('Tool call details: every case, one chip each', [
    const GaiaDebugText('**Short command** (Bash):'),
    const GaiaDebugTool('Bash', _toolStep, 'git status'),
    const GaiaDebugText('**Multi-line command** (a heredoc):'),
    const GaiaDebugTool(
      'Bash',
      _toolStep,
      "cat > notes.md <<'EOF'\n# Notes\n- first\n- second\nEOF\nwc -l notes.md",
    ),
    const GaiaDebugText('**Long single line**, wrapping but under the cap:'),
    GaiaDebugTool(
      'Bash',
      _toolStep,
      'flutter test ${[for (var i = 1; i <= 15; i++) 'test/feature_${i}_test.dart'].join(' ')}',
    ),
    GaiaDebugText(
      '**Clipped command**, over $kGaiaToolDetailMax characters, ending in …:',
    ),
    GaiaDebugTool(
      'Bash',
      _toolStep,
      'python -c "print(${List.filled(400, "'gaia'").join(' + ')})"',
    ),
    const GaiaDebugText('**Search query** (WebSearch):'),
    const GaiaDebugTool(
      'WebSearch',
      _toolStep,
      'flutter SelectableText inside SelectionArea',
    ),
    const GaiaDebugText('**URL** (WebFetch):'),
    const GaiaDebugTool(
      'WebFetch',
      _toolStep,
      'https://api.flutter.dev/flutter/material/SelectableText-class.html',
    ),
    const GaiaDebugText('**File paths** (Read, then Edit):'),
    const GaiaDebugTool(
      'Read',
      _toolStep,
      r'C:\Users\Juno\Code\Voyager\lib\features\gaia\companion\gaia_app.dart',
    ),
    const GaiaDebugTool(
      'Edit',
      _toolStep,
      r'C:\Users\Juno\Code\Voyager\lib\features\gaia\companion\gaia_activity_chip.dart',
    ),
    const GaiaDebugText('**Search pattern** (Grep):'),
    const GaiaDebugTool('Grep', _toolStep, r'class \w+Chip'),
    const GaiaDebugText(
      '**JSON fallback**: a tool with no known field shows its whole input:',
    ),
    const GaiaDebugTool(
      'voyager_calendar',
      _toolStep,
      '{"from":"2026-11-06","to":"2026-11-13","include":["events","tasks"]}',
    ),
    const GaiaDebugText(
      '**Codex**: a shell command without its wrapper, and an edit to '
      'several files:',
    ),
    const GaiaDebugTool(
      'Shell',
      _toolStep,
      'Get-ChildItem -Recurse -Filter *.dart',
    ),
    const GaiaDebugTool(
      'Edit',
      _toolStep,
      'lib/main.dart\nlib/app.dart\ntest/app_test.dart',
    ),
    const GaiaDebugText(
      '**Repeated calls in one chip**: three Bash calls, labelled ×3:',
    ),
    const GaiaDebugTool('Bash', _toolStep, 'flutter pub get'),
    const GaiaDebugTool('Bash', _toolStep, 'flutter analyze'),
    const GaiaDebugTool('Bash', _toolStep, 'flutter test'),
    const GaiaDebugText(
      '**Mixed**: one call with a detail, one without (as a message saved '
      'before details existed, mid-chip):',
    ),
    const GaiaDebugTool('Glob', _toolStep),
    const GaiaDebugTool('Read', _toolStep, 'pubspec.yaml'),
    const GaiaDebugText(
      '**No details at all**: nothing to open, no ▾ (an older message):',
    ),
    const GaiaDebugTool('TodoWrite', _toolStep),
    const GaiaDebugText(
      '**Failed command**: "1 failed" beside the label, and its reason:',
    ),
    const GaiaDebugTool(
      'Bash',
      _toolStep,
      'flutter test test/missing_test.dart',
      null,
      'Exit code 1',
    ),
    const GaiaDebugText(
      '**Some failed, some not**: two of four, one declined (Codex), one an '
      'MCP error long enough to clip:',
    ),
    const GaiaDebugTool('Shell', _toolStep, 'git fetch origin'),
    const GaiaDebugTool(
      'Shell',
      _toolStep,
      'Remove-Item -Recurse build',
      null,
      'Declined',
    ),
    const GaiaDebugTool('Read', _toolStep, 'README.md'),
    GaiaDebugTool(
      'MCP',
      _toolStep,
      'docs/search {"q":"SelectionArea"}',
      null,
      gaiaToolFailure(
        'Connection to the docs server was refused after three attempts, '
        'each timing out at 30 seconds; check that it is running and that '
        'its port is not blocked by a firewall',
      ),
    ),
    const GaiaDebugText('**Failed, nothing else known**: no detail, only why:'),
    const GaiaDebugTool('ask_user', _toolStep, null, null, 'Failed'),
    const GaiaDebugText(
      '**Mid-stream failure (Claude Code)**: the call shows at once, its '
      'command after 1 s, and it fails 2 s after that:',
    ),
    const GaiaDebugTool(
      'Bash',
      Duration(seconds: 2),
      'flutter build windows',
      Duration(seconds: 1),
      'Exit code 1',
    ),
    const GaiaDebugText(
      '**Mid-stream (Claude Code)**: open the next chip now. The call shows '
      'at once, its command comes 3 s later, and the call runs 3 s more:',
    ),
    const GaiaDebugTool(
      'Bash',
      Duration(seconds: 3),
      'dart run build_runner build --delete-conflicting-outputs',
      Duration(seconds: 3),
    ),
    const GaiaDebugText('Done: every case above.'),
  ]),
};

/// [today], [days] on, as a proposal takes it: a day, or a time on it.
String _on(DateTime today, int days, [int? hour, int minute = 0]) =>
    gaiaFormatWhen(
      DateTime(today.year, today.month, today.day + days, hour ?? 0, minute),
      hasTime: hour != null,
    );

GaiaDebugProposal _newTask(String title) => GaiaDebugProposal(
  'propose_todo',
  (today) => {
    'title': title,
    'notes': 'Proposed from the Gaia debug menu.',
    'due': _on(today, 1, 9, 30),
    'starred': true,
  },
);

GaiaDebugProposal _newEvent(String title) => GaiaDebugProposal(
  'propose_calendar_event',
  (today) => {
    'title': title,
    'start': _on(today, 1, 15),
    'end': _on(today, 1, 16, 30),
    'notes': 'Proposed from the Gaia debug menu.',
  },
);

GaiaDebugProposal _newEntry(String title) => GaiaDebugProposal(
  'propose_journal_entry',
  (today) => {
    'title': title,
    'body':
        'Proposed from the Gaia debug menu.\n\n'
        'A second paragraph, so the editor has a few lines to show. #gaia',
    'mood': 8,
  },
);

/// Proposal cards, each raised through the main instance: accepted, they
/// really write, so try them on the qa profile.
final _proposalScripts = {
  '/propose1': GaiaDebugScript('Proposal: a new task, every field filled', [
    const GaiaDebugText("Here's the task:"),
    GaiaDebugProposals([_newTask('Water the plants')]),
  ]),
  '/propose2': GaiaDebugScript('Proposal: a new timed event, with notes', [
    const GaiaDebugText("Here's the event:"),
    GaiaDebugProposals([_newEvent('Dentist')]),
  ]),
  '/propose3': GaiaDebugScript('Proposal: a new all-day event over 3 days', [
    const GaiaDebugText("Here's the trip:"),
    GaiaDebugProposals([
      GaiaDebugProposal(
        'propose_calendar_event',
        (today) => {
          'title': 'Trip to the coast',
          'start': _on(today, 7),
          'end': _on(today, 9),
        },
      ),
    ]),
  ]),
  '/propose4': GaiaDebugScript('Proposal: a new journal entry, with a mood', [
    const GaiaDebugText("Here's the entry:"),
    GaiaDebugProposals([_newEntry('A good day')]),
  ]),
  '/propose5': GaiaDebugScript(
    'Proposal: a change to your first task, with "was" values',
    [
      const GaiaDebugText('Changing a task:'),
      GaiaDebugProposals([
        GaiaDebugProposal(
          'propose_todo',
          (today) => {
            'title': 'Renamed by Gaia debug',
            'notes': 'Changed from the Gaia debug menu.',
            'due': _on(today, 3, 17),
            'starred': true,
          },
          read: 'voyager_todos',
        ),
      ]),
    ],
  ),
  '/propose6': GaiaDebugScript(
    'Proposal: a change to your next event, with "was" values',
    [
      const GaiaDebugText('Moving an event:'),
      GaiaDebugProposals([
        GaiaDebugProposal(
          'propose_calendar_event',
          (today) => {
            'title': 'Moved by Gaia debug',
            'start': _on(today, 2, 10),
            'notes': 'Changed from the Gaia debug menu.',
          },
          read: 'voyager_calendar',
        ),
      ]),
    ],
  ),
  '/propose7': GaiaDebugScript(
    'Proposal: a change to a recent journal entry, with "was" values',
    [
      const GaiaDebugText('Rewriting an entry:'),
      GaiaDebugProposals([
        GaiaDebugProposal(
          'propose_journal_entry',
          (today) => {
            'title': 'Rewritten by Gaia debug',
            'body': 'The whole entry, replaced from the Gaia debug menu.',
            'mood': 3,
          },
          read: 'voyager_journal',
        ),
      ]),
    ],
  ),
  '/propose8': GaiaDebugScript(
    'Proposals: a task, an event and an entry at once (Save all)',
    [
      const GaiaDebugText('Three at once:'),
      GaiaDebugProposals([
        _newTask('Book the hotel'),
        _newEvent('Call with the hotel'),
        _newEntry('Planning the trip'),
      ]),
    ],
  ),
  '/propose9': GaiaDebugScript(
    "Proposal: a change to your Inbox's first quick reminder",
    [
      const GaiaDebugText('Rewording a reminder:'),
      GaiaDebugProposals([
        GaiaDebugProposal(
          'propose_reminder',
          (today) => {
            'text': 'Reworded by Gaia debug: the sidebar flickers on resize',
          },
          read: 'voyager_reminders',
        ),
      ]),
    ],
  ),
  '/propose10': GaiaDebugScript(
    "Proposal: deleting your Inbox's first quick reminder",
    [
      const GaiaDebugText('Deleting a reminder:'),
      GaiaDebugProposals([
        GaiaDebugProposal(
          'propose_reminder',
          (today) => {'delete': true},
          read: 'voyager_reminders',
        ),
      ]),
    ],
  ),
};

const _scripts = {
  '/msg1': GaiaDebugScript(
    'Markdown: headings, emphasis, lists, quotes, a table',
    [GaiaDebugText(_markdown)],
  ),
  '/msg2': GaiaDebugScript('LaTeX: inline and display maths', [
    GaiaDebugText(_latex),
  ]),
  '/msg3': GaiaDebugScript('Code blocks in several languages, and long lines', [
    GaiaDebugText(_code),
  ]),
  '/msg4': GaiaDebugScript('Tool calls between text blocks, with pauses', [
    GaiaDebugText("I'll look at the project first."),
    GaiaDebugTool('Glob'),
    GaiaDebugTool('Read'),
    GaiaDebugTool('Read'),
    GaiaDebugTool('Grep', Duration(milliseconds: 600)),
    GaiaDebugText(
      'Found it: the timer is never cancelled in `dispose`. Running the '
      'tests before changing anything.',
    ),
    GaiaDebugTool('Bash', Duration(seconds: 3)),
    GaiaDebugPause(Duration(seconds: 1)),
    GaiaDebugTool('Edit'),
    GaiaDebugTool('Bash', Duration(seconds: 2)),
    GaiaDebugTool('Bash', Duration(seconds: 2)),
    GaiaDebugText(
      'Fixed. `dispose` now cancels the timer, and all 48 tests pass.',
    ),
  ]),
  '/msg5': GaiaDebugScript('A long reply, for scrolling', [
    GaiaDebugText(_long),
  ]),
  '/msg6': GaiaDebugScript('Ends on a question ("Gaia has a question")', [
    GaiaDebugText(
      'I can do this two ways:\n\n'
      '1. **Patch the parser** so it skips empty lines. Small, but it leaves '
      'the format loose.\n'
      '2. **Tighten the format** and migrate the old files. More work, and '
      'stricter from then on.\n\n'
      'Which would you rather I do?',
    ),
  ]),
  '/msg7': GaiaDebugScript('Edge cases: emoji, CJK, RTL, unbroken text', [
    GaiaDebugText(_edges),
  ]),
  '/msg8': GaiaDebugScript(
    'Every kind of formatting at once, nested and mixed',
    [GaiaDebugText(_everything)],
  ),
  '/msg9': GaiaDebugScript(
    'Themed formatting: accent headings, code and maths tints',
    [GaiaDebugText(_themed)],
  ),
  '/card1': GaiaDebugScript('A permission and a question, between text', [
    GaiaDebugText("I'll check the tests before touching anything."),
    GaiaDebugPermission('Bash', {
      'command': 'flutter test test/gaia_debug_test.dart',
    }, 'Run the Gaia debug tests'),
    GaiaDebugText('They pass. Now, how should I name the new setting?'),
    GaiaDebugQuestion({
      'question': 'What should the setting be called?',
      'options': [
        {'label': 'replyDelay', 'description': 'Matches the existing name'},
        {'label': 'thinkingTime', 'description': 'Says what it stands for'},
      ],
      'recommended': 'replyDelay',
    }),
    GaiaDebugText('Done.'),
  ]),
  '/card2': GaiaDebugScript('Permissions for each kind of call', [
    GaiaDebugText('A few calls in a row, each needing permission.'),
    GaiaDebugPermission('Edit', {
      'file_path': r'C:\Users\Juno\Code\Voyager\lib\main.dart',
      'old_string': 'runApp(const App());',
      'new_string': 'runApp(const ProviderScope(child: App()));',
    }),
    GaiaDebugPermission('Write', {
      'file_path': r'C:\Users\Juno\Code\Voyager\docs\notes.md',
      'content': '# Notes\n\nA new file.',
    }),
    GaiaDebugPermission('WebFetch', {
      'url': 'https://pub.dev/packages/flutter_riverpod',
      'prompt': 'What is the latest version?',
    }, 'Fetch the package page'),
    // No command, path or URL: the card shows the whole input.
    GaiaDebugPermission('mcp__github__create_issue', {
      'owner': 'juno',
      'repo': 'voyager',
      'title': 'Gaia: cards overflow on narrow floaters',
      'labels': ['bug', 'gaia'],
    }, 'Open an issue on GitHub'),
    GaiaDebugText('That was all of them.'),
  ]),
  '/card3': GaiaDebugScript(
    'A permission with a long command and description',
    [
      GaiaDebugPermission(
        'Bash',
        {
          'command':
              'cd C:/Users/Juno/Code/Voyager && git stash && '
              'flutter pub get && dart run build_runner build '
              '--delete-conflicting-outputs && flutter test '
              '--reporter expanded test/gaia_debug_test.dart '
              'test/gaia_card_view_test.dart test/gaia_controller_test.dart '
              '&& git stash pop\n'
              'for f in lib/features/gaia/**/*.dart; do\n'
              '  dart format "\$f"\n'
              'done\n'
              'echo "formatted"\n'
              'git status --short\n'
              'git diff --stat\n'
              'git log --oneline -5\n'
              'echo done',
        },
        'Stash the working tree, regenerate code, run the three Gaia test '
            'files, restore the stash, then format every Gaia file and show '
            'what changed, so we know the tree is clean before committing',
      ),
      GaiaDebugText('That one is long on purpose.'),
    ],
  ),
  '/card4': GaiaDebugScript('A bare permission: no description or input', [
    GaiaDebugPermission('TodoWrite', {}),
    GaiaDebugPermission('Bash', {'command': 'ls'}),
    GaiaDebugText('Two small ones.'),
  ]),
  '/card5': GaiaDebugScript('A question with nine options and a recommended', [
    GaiaDebugQuestion({
      'question': 'Which state management should the new feature use?',
      'options': [
        {'label': 'Riverpod', 'description': 'What the rest of the app uses'},
        {'label': 'Provider', 'description': 'Simpler, but older'},
        {'label': 'Bloc', 'description': 'Events and states, more ceremony'},
        {'label': 'ValueNotifier', 'description': ''},
        {'label': 'setState', 'description': 'Fine for a single screen'},
        {'label': 'MobX', 'description': 'Observables and codegen'},
        {'label': 'Redux', 'description': 'One store for everything'},
        {'label': 'GetX', 'description': ''},
        {
          'label': 'Something else',
          'description':
              'A long description that has to wrap onto a second line, to '
              'see how an option grows when it does',
        },
      ],
      'recommended': 'Riverpod',
    }),
    GaiaDebugText('Noted.'),
  ]),
  '/card6': GaiaDebugScript('A multi-select question', [
    GaiaDebugQuestion({
      'question': 'Which platforms should the release include?',
      'options': [
        {'label': 'Windows', 'description': ''},
        {'label': 'macOS', 'description': 'Needs notarising'},
        {'label': 'Linux', 'description': ''},
        {'label': 'Android', 'description': ''},
        {'label': 'iOS', 'description': 'Needs a TestFlight build'},
      ],
      'multi_select': true,
    }),
    GaiaDebugText('Got it.'),
  ]),
  '/card7': GaiaDebugScript('A free-text question, long, with no options', [
    GaiaDebugQuestion({
      'question':
          "I couldn't find where the sync conflict comes from. It happens "
          'only on the second device, after the first goes offline and '
          'comes back. What were you doing when you last saw it, and which '
          'note was it on?',
    }),
    GaiaDebugText('Thanks, that helps.'),
  ]),
  '/card8': GaiaDebugScript('Two questions, then a permission, back to back', [
    GaiaDebugQuestion({
      'question': 'Commit the fix?',
      'options': [
        {'label': 'Yes', 'description': ''},
        {'label': 'No', 'description': ''},
      ],
    }),
    GaiaDebugQuestion({
      'question': 'Push it too?',
      'options': [
        {'label': 'Yes', 'description': ''},
        {'label': 'No', 'description': ''},
      ],
    }),
    GaiaDebugPermission('Bash', {
      'command': 'git commit -am "Fix the timer" && git push',
    }, 'Commit and push'),
    GaiaDebugText('Pushed.'),
  ]),
  '/away': GaiaDebugScript(
    'Five seconds, then a question: go to another app to see Gaia come up',
    [
      GaiaDebugText('Give me five seconds.'),
      GaiaDebugPause(Duration(seconds: 5)),
      GaiaDebugQuestion({
        'question': 'Did I come up in front without taking your keys?',
        'options': [
          {'label': 'Yes', 'description': 'In front, and my typing stayed put'},
          {'label': 'No', 'description': 'Something went wrong'},
        ],
      }),
      GaiaDebugText('Thanks.'),
    ],
  ),
  '/slow': GaiaDebugScript('Ten seconds of thinking, then a short reply', [
    GaiaDebugPause(Duration(seconds: 10)),
    GaiaDebugText('Sorry for the wait. Here is the answer: 42.'),
  ]),
  '/error': GaiaDebugScript('An error Claude Code reports as its result', [
    GaiaDebugText('Let me check that'),
    GaiaDebugError(
      'There\'s an issue with the selected model (claude-opus-5-5). It may '
      'not exist or you may not have access to it.',
    ),
  ]),
  '/crash': GaiaDebugScript('Claude Code dies mid-reply', [
    GaiaDebugText('Starting on it. First I will read the config and then'),
    GaiaDebugCrash(),
  ]),
  '/stall': GaiaDebugScript(
    'Text that goes quiet for 15 seconds partway, then picks up',
    [
      GaiaDebugText("It's not niche. You've used this move in other sections:"),
      GaiaDebugPause(Duration(seconds: 15)),
      GaiaDebugText('The MGF of a linear function is the first of them.'),
    ],
  ),
  '/retry': GaiaDebugScript(
    'Connection lost while thinking: three retries, then the reply',
    [
      GaiaDebugPause(Duration(seconds: 1)),
      GaiaDebugRetry(1, 10, Duration(seconds: 1)),
      GaiaDebugRetry(2, 10, Duration(seconds: 2)),
      GaiaDebugRetry(3, 10, Duration(seconds: 3)),
      GaiaDebugText('Back again. The answer is 42.'),
    ],
  ),
  '/retry2': GaiaDebugScript(
    'Overloaded (529) twice, then the reply after a tool call',
    [
      GaiaDebugText("I'll check the logs."),
      GaiaDebugTool('Bash', Duration(seconds: 1)),
      GaiaDebugRetry(1, 10, Duration(seconds: 2), status: 529),
      GaiaDebugRetry(2, 10, Duration(seconds: 3), status: 529),
      GaiaDebugText('Nothing unusual in them.'),
    ],
  ),
  '/subagent': GaiaDebugScript(
    'A subagent: its live line on the Agent chip as it searches and reads, '
    'then the answer',
    [
      GaiaDebugText("I'll have a subagent look through the release notes."),
      GaiaDebugSubagents([
        GaiaDebugSubagent('Find what changed in Flutter 3.40', [
          ('WebSearch', 'flutter 3.40 release notes', Duration(seconds: 2)),
          (
            'WebFetch',
            'https://docs.flutter.dev/release/release-notes/release-notes-3.40.0',
            Duration(seconds: 3),
          ),
          (
            'WebFetch',
            'https://docs.flutter.dev/release/breaking-changes',
            Duration(seconds: 2),
          ),
          ('Grep', 'TextField|EditableText', Duration(milliseconds: 1500)),
          ('Read', r'C:\Code\app\pubspec.yaml', Duration(seconds: 1)),
        ]),
      ]),
      GaiaDebugText(
        'Two changes touch you: `TextField` drops its old `selectionControls` '
        'path, and the minimum Dart is now 3.12. Your pubspec already allows '
        'it, so only the text field needs a look.',
      ),
    ],
  ),
  '/subagents': GaiaDebugScript(
    'Three subagents at once: one finishes early, one fails, one runs on',
    [
      GaiaDebugText("I'll split this three ways."),
      GaiaDebugSubagents([
        GaiaDebugSubagent('Check the sync tests', [
          ('Glob', 'test/**/sync_*_test.dart', Duration(seconds: 1)),
          ('Read', 'test/sync_merge_test.dart', Duration(milliseconds: 1500)),
        ]),
        GaiaDebugSubagent('Look up the Firestore quota', [
          (
            'WebSearch',
            'firestore write quota per second',
            Duration(seconds: 2),
          ),
          (
            'WebFetch',
            'https://firebase.google.com/docs/firestore/quotas',
            Duration(seconds: 2),
          ),
        ], failure: 'Request timed out'),
        GaiaDebugSubagent('Trace where uploads retry', [
          ('Grep', 'retryUpload', Duration(seconds: 2)),
          ('Read', 'lib/data/storage/rest_storage.dart', Duration(seconds: 2)),
          (
            'Bash',
            'git log --oneline -5 -- lib/data/storage',
            Duration(seconds: 2),
          ),
          ('Read', 'lib/data/storage/upload_queue.dart', Duration(seconds: 2)),
        ]),
      ]),
      GaiaDebugText(
        'The sync tests cover merges but not retries, and uploads retry in '
        '`UploadQueue` with no cap. The quota lookup timed out.',
      ),
    ],
  ),
  '/compacting': GaiaDebugScript(
    "/compact: the compacting bar, then the compaction's chip on its own",
    [GaiaDebugCompact(Duration(seconds: 5))],
  ),
  '/compacting2': GaiaDebugScript(
    'Auto-compacted mid-reply: the compacting bar between tool calls',
    [
      GaiaDebugText("I'll read the rest of the module."),
      GaiaDebugTool('Read', Duration(milliseconds: 600)),
      GaiaDebugCompact(Duration(seconds: 5)),
      GaiaDebugTool('Read', Duration(milliseconds: 600)),
      GaiaDebugText('The leak is the timer in `dispose`.'),
    ],
  ),
  '/cut': GaiaDebugScript(
    'Cut off mid-reply: the partial text fades, retries, then the reply '
    'again',
    [
      GaiaDebugText('Here is the plan.'),
      GaiaDebugTool('Read', Duration(milliseconds: 600)),
      GaiaDebugText(
        'First, the timer is never cancelled in `dispose`, so every time the '
        'page closes it keeps',
      ),
      GaiaDebugPause(Duration(seconds: 1)),
      GaiaDebugCut(),
      GaiaDebugRetry(1, 10, Duration(seconds: 1)),
      GaiaDebugRetry(2, 10, Duration(seconds: 2)),
      GaiaDebugText(
        'First, the timer is never cancelled in `dispose`, so every time the '
        'page closes it keeps firing. Cancelling it there fixes the leak.',
      ),
    ],
  ),
  '/cutfade': GaiaDebugScript(
    'Cut off partway through a long reply: what came stays, faded, through '
    'the drop and two retries, until the new try writes it again',
    [
      GaiaDebugText('Let me check the slides first.'),
      GaiaDebugTool('Read', Duration(milliseconds: 600)),
      GaiaDebugText(
        'The essential laws fall into a few families.\n\n'
        '- **Identity and domination:** p ∧ T ≡ p, p ∨ F ≡ p, p ∨ T ≡ T and '
        'p ∧ F ≡ F.\n'
        '- **Idempotence and double negation:** p ∨ p ≡ p, p ∧ p ≡ p and '
        '¬¬p ≡ p.\n'
        '- **De Morgan:** ¬(p ∧ q) ≡ ¬p ∨ ¬q, and its dual',
      ),
      GaiaDebugPause(Duration(seconds: 1)),
      GaiaDebugCut(),
      GaiaDebugPause(Duration(seconds: 2)),
      GaiaDebugRetry(1, 10, Duration(seconds: 2)),
      GaiaDebugRetry(2, 10, Duration(seconds: 3)),
      GaiaDebugText(
        'The essential laws come in a few groups.\n\n'
        '- **Identity and domination:** p ∧ T ≡ p and p ∨ F ≡ p; p ∨ T ≡ T '
        'and p ∧ F ≡ F.\n'
        '- **Idempotence and double negation:** p ∨ p ≡ p, p ∧ p ≡ p, '
        '¬¬p ≡ p.\n'
        '- **De Morgan:** ¬(p ∧ q) ≡ ¬p ∨ ¬q and ¬(p ∨ q) ≡ ¬p ∧ ¬q.\n'
        '- **Absorption:** p ∨ (p ∧ q) ≡ p and p ∧ (p ∨ q) ≡ p.',
      ),
    ],
  ),
  '/cut2': GaiaDebugScript(
    'Cut off with no retry events, as the CLI asks again at once: the text '
    'fades, "Connection dropped, retrying", then the whole reply',
    [
      GaiaDebugText(
        'Your list covers the core, but a few more will likely come up. '
        'The derivatives of the geometric series give',
      ),
      GaiaDebugPause(Duration(seconds: 1)),
      GaiaDebugCut(),
      GaiaDebugPause(Duration(seconds: 4)),
      GaiaDebugText(
        'Your list covers the core, but a few more will likely come up. '
        'The derivatives of the geometric series give means and variances.',
      ),
    ],
  ),
  '/incomplete': GaiaDebugScript(
    'Cut off mid-reply with no retry: "the response may be incomplete"',
    [
      GaiaDebugText(
        'There are three things to change. First, the timer in `dispose`. '
        'Second, the',
      ),
      GaiaDebugError(
        'API Error: Connection lost mid-response. The response above may be '
        'incomplete.',
      ),
    ],
  ),
  '/gaveup': GaiaDebugScript('Connection lost for good: retries run out', [
    GaiaDebugPause(Duration(seconds: 1)),
    GaiaDebugRetry(8, 10, Duration(seconds: 2)),
    GaiaDebugRetry(9, 10, Duration(seconds: 2)),
    GaiaDebugRetry(10, 10, Duration(seconds: 2)),
    GaiaDebugError(
      "API Error: Can't reach the API server — check your internet or DNS "
      '(ENOTFOUND)',
    ),
  ]),
  '/hang': GaiaDebugScript('Streams a little, then never finishes (Stop it)', [
    GaiaDebugText('Working on it. This is going to take a while.'),
    GaiaDebugTool('Bash'),
    GaiaDebugHang(),
  ]),
};

const _themed = r'''# Heading 1: gold

## Heading 2: the text colour

### Heading 3: matte periwinkle

#### Heading 4: drifting to sky

##### Heading 5: teal, at body size

###### Heading 6: aurora green

## Inline tints

Inline code like `dispose()` and `flutter test` sits on a faint accent, and so does inline maths like $e^{i\pi} + 1 = 0$ or $\sum_{n=1}^{\infty} \frac{1}{n^2}$, while display maths stays plain:

$$
\int_0^1 x^2\,dx = \frac{1}{3}
$$

## Unchanged, for comparison

- **Bold lead-in:** stays the text colour, only heavier.
- *Italic* and ***bold italic*** stay the text colour too.
- A [link](https://example.com) is still the only accent-coloured body text, so it still reads as clickable.

### A heading with `code` and $x^2$ in it

> #### A heading in a quote
>
> Quoted text keeps its muted colour; a heading in it still takes its level's colour.''';

const _markdown = r'''# A heading

Some **bold**, some *italic*, some ***both***, some ~~struck~~ text, and some `inline code`. A [link](https://example.com) too.

## Lists

- A bullet
- Another, with a nested list:
  - Nested one
  - Nested two
- A last one

1. First
2. Second
3. Third

- [x] A done task
- [ ] One still to do

### A quote

> Quoted text, which can run over several lines when it's long enough to wrap in a floater.
>
> A second paragraph in the quote.

## A table

| Command | What it does | Speed |
|---|---|---:|
| `/msg1` | Markdown | Fast |
| `/msg2` | LaTeX | Fast |
| `/slow` | Waits | 10 s |

---

A closing paragraph after a rule.''';

const _latex =
    r'''Inline maths sits in a sentence, like $e^{i\pi} + 1 = 0$ or \(a^2 + b^2 = c^2\), and should line up with the text around it.

Display maths gets its own line:

$$
\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}
$$

\[
\sum_{n=1}^{\infty} \frac{1}{n^2} = \frac{\pi^2}{6}
\]

A matrix, and an aligned derivation:

$$
A = \begin{pmatrix} 1 & 2 & 3 \\ 4 & 5 & 6 \\ 7 & 8 & 9 \end{pmatrix}
$$

$$
\begin{aligned}
(x + 1)^2 &= (x + 1)(x + 1) \\
&= x^2 + 2x + 1
\end{aligned}
$$

Cases: $f(x) = \begin{cases} x & x \ge 0 \\ -x & x < 0 \end{cases}$, and a price that isn't maths: it costs $5 or $10.''';

const _code = r'''Here's the fix in Dart:

```dart
class Debouncer {
  Debouncer(this.delay);

  final Duration delay;
  Timer? _timer;

  void call(void Function() action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void dispose() => _timer?.cancel();
}
```

The same idea in Python:

```python
import threading

def debounce(delay):
    def wrap(fn):
        timer = None
        def call(*args):
            nonlocal timer
            if timer: timer.cancel()
            timer = threading.Timer(delay, fn, args)
            timer.start()
        return call
    return wrap
```

A shell command with a very long line that won't fit:

```powershell
Get-ChildItem -Path C:\Users\Juno\Code\Voyager\lib -Recurse -Filter *.dart | Where-Object { $_.Length -gt 50000 } | Sort-Object Length -Descending | Select-Object -First 10 FullName, Length
```

And a code block with no language:

```
plain text
  indented
```''';

const _long =
    '''This is a long reply, to check scrolling, the small floater's last-three-turns cut, and how a reply this size performs while it streams.

Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat.

Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum.

Sed ut perspiciatis unde omnis iste natus error sit voluptatem accusantium doloremque laudantium, totam rem aperiam, eaque ipsa quae ab illo inventore veritatis et quasi architecto beatae vitae dicta sunt explicabo.

Nemo enim ipsam voluptatem quia voluptas sit aspernatur aut odit aut fugit, sed quia consequuntur magni dolores eos qui ratione voluptatem sequi nesciunt.

Neque porro quisquam est, qui dolorem ipsum quia dolor sit amet, consectetur, adipisci velit, sed quia non numquam eius modi tempora incidunt ut labore et dolore magnam aliquam quaerat voluptatem.

Ut enim ad minima veniam, quis nostrum exercitationem ullam corporis suscipit laboriosam, nisi ut aliquid ex ea commodi consequatur? Quis autem vel eum iure reprehenderit qui in ea voluptate velit esse quam nihil molestiae consequatur.

At vero eos et accusamus et iusto odio dignissimos ducimus qui blanditiis praesentium voluptatum deleniti atque corrupti quos dolores et quas molestias excepturi sint occaecati cupiditate non provident.

Similique sunt in culpa qui officia deserunt mollitia animi, id est laborum et dolorum fuga. Et harum quidem rerum facilis est et expedita distinctio.

Nam libero tempore, cum soluta nobis est eligendi optio cumque nihil impedit quo minus id quod maxime placeat facere possimus, omnis voluptas assumenda est, omnis dolor repellendus.

Temporibus autem quibusdam et aut officiis debitis aut rerum necessitatibus saepe eveniet ut et voluptates repudiandae sint et molestiae non recusandae.

The end.''';

const _edges =
    '''Emoji: 🌍 🚀 👩🏽‍💻 🏳️‍🌈 ❤️‍🔥 (some are several code points joined)

CJK: 日本語のテキスト、中文文本，한국어 텍스트.

Right to left: שלום עולם, مرحبا بالعالم, mixed with English in one line.

An unbroken run: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa

A long URL: https://example.com/a/very/long/path/that/keeps/going/and/going/until/it/has/to/wrap/somewhere?query=string&with=parameters

Lines with trailing spaces
and blank lines between them:



Tabs:	one	two	three

Combining marks: e\u0301 a\u0308 n\u0303, and zero-width joiners: a\u200db.

Symbols: → ← ↑ ↓ ≤ ≥ ≠ ∞ ∑ √ π © ® ™ ° ± × ÷''';

const _everything = r'''# Heading 1
## Heading 2
### Heading 3
#### Heading 4
##### Heading 5
###### Heading 6

Setext heading 1
================

Setext heading 2
----------------

## Inline

Plain, **bold**, __bold too__, *italic*, _italic too_, ***bold italic***, **bold with *italic* inside**, *italic with **bold** inside*, ~~struck~~, ~~struck with **bold**~~, and **`code in bold`**.

Mid-word: un**believ**able, un*believ*able, and snake_case_names_that_stay_plain.

Code spans: `single`, ``with a ` backtick``, `  padded  `, `$5 is not maths`, `**not bold**`, and `https://example.com` as code.

Escapes that should show literally: \*not italic\*, \_not italic\_, \`not code\`, \# not a heading, \[not a link\](x), 1\. not a list, \$not maths\$, and a backslash \\ on its own.

HTML: <kbd>Ctrl</kbd>+<kbd>C</kbd>, H<sub>2</sub>O, x<sup>2</sup>, <u>underlined</u>, <mark>marked</mark>, and an entity or two: &copy; &amp; &lt;tag&gt; &nbsp;(non-breaking).

A hard break with two trailing spaces
and one with a backslash\
and a soft break
that should join this line.

## Links

An [inline link](https://example.com), one [with a title](https://example.com "The title"), a [reference link][ref], a [collapsed reference][], an autolink <https://example.com/auto>, a bare URL https://example.com/bare, and a bare www.example.com.

[ref]: https://example.com/ref
[collapsed reference]: https://example.com/collapsed

Links that should stay text: [mailto](mailto:someone@example.com), [javascript](javascript:alert(1)), [relative](docs/notes.md), and an email someone@example.com.

Link text with formatting: [**bold** and `code` link](https://example.com).

Paths: C:\Windows\System32\drivers\etc\hosts, the same with a line C:\Windows\System32\drivers\etc\hosts:1, with a slash C:/Windows/System32, in code `C:\Windows\System32\drivers\etc\hosts`, ending a sentence C:\Windows. And one that doesn't exist, so stays text: C:\nope\missing.txt.

An image, which shows its alt text: ![a mountain at dawn](https://example.com/mountain.png)

## Lists

- Bullet one
- Bullet two, long enough to wrap onto a second line in the floater so the hanging indent shows
  - Nested bullet
    - Third level
      - Fourth level, which cycles the markers
  - Back to the second level
- Bullet three
* A star bullet starts a new list
+ So does a plus

7. An ordered list starting at seven
8. Eight
9. Nine
10. Ten, where the marker gets wider

1) Parenthesis numbering
2) Second

1. A loose list item.

   With a second paragraph.

2. Another loose item, holding a code block:

   ```dart
   final nested = true;
   ```

3. And a quote:

   > Quoted inside a list.

- Ordered inside bullets:
  1. One
  2. Two
- Maths in a list: $x^2$

- [x] A done task
- [ ] A task to do, with **bold** and `code`
- [ ] A task with nested items:
  - [x] A nested done task
  - A nested plain bullet

## Quotes

> A quote with **bold**, `code` and a [link](https://example.com).
>
> > A nested quote.
> >
> > > Three deep.
>
> - A list in a quote
> - Second item
>
> ```python
> print("code in a quote")
> ```
>
> Maths in a quote: $\alpha + \beta$

## Tables

| Left | Centre | Right | Default |
|:-----|:------:|------:|---------|
| a | b | c | d |
| **bold** | *italic* | `code` | ~~struck~~ |
| [link](https://example.com) | $x^2$ | 1,234.56 | A cell long enough that it has to wrap, past the column's widest width |
| escaped \| pipe | | empty before | |
| short row |

| Only a header |
|---|

| One | Two | Three | Four | Five | Six | Seven | Eight | Nine | Ten |
|---|---|---|---|---|---|---|---|---|---|
| a wide | table | that | should | scroll | sideways | rather | than | squash | itself |

## Code

```dart
void main() => print('fenced with a language');
```

~~~js
console.log('fenced with tildes');
~~~

````markdown
A fence holding a fence:
```
inner
```
````

    An indented code block,
    four spaces in.

```
No language, and a very long line that should scroll sideways rather than wrap: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
```

```unknownlang
A language the highlighter doesn't know.
```

## Maths

Inline $a^2 + b^2 = c^2$, inline with parens \(E = mc^2\), Greek $\alpha, \beta, \gamma, \Omega$, fractions $\frac{1}{2}$ and $\tfrac{a}{b}$, roots $\sqrt[3]{x}$, subscripts $x_{i,j}^{2}$, and text in maths $\text{speed} = \frac{d}{t}$.

Maths next to punctuation: ($x$), $y$., "$z$", and **bold $w$ inside**.

Not maths: $5 and $10, a lone $, US$20, and `$code$`.

$$
\int_0^1 x^2\,dx = \frac{1}{3}
$$

\[
\lim_{n \to \infty} \left(1 + \frac{1}{n}\right)^n = e
\]

$$\sum_{k=0}^{n} \binom{n}{k} = 2^n$$

$$
\begin{bmatrix} a & b \\ c & d \end{bmatrix}
\begin{bmatrix} x \\ y \end{bmatrix}
=
\begin{bmatrix} ax + by \\ cx + dy \end{bmatrix}
$$

$$
\begin{aligned}
\nabla \cdot \mathbf{E} &= \frac{\rho}{\varepsilon_0} \\
\nabla \times \mathbf{B} &= \mu_0 \mathbf{J} + \mu_0 \varepsilon_0 \frac{\partial \mathbf{E}}{\partial t}
\end{aligned}
$$

A long display equation, to see whether it scrolls or overflows:

$$
f(x) = a_0 + a_1 x + a_2 x^2 + a_3 x^3 + a_4 x^4 + a_5 x^5 + a_6 x^6 + a_7 x^7 + a_8 x^8 + a_9 x^9 + a_{10} x^{10} + a_{11} x^{11}
$$

Broken maths, which shouldn't break the reply: $\frac{1}{$ and $$\begin{matrix} a & b$$.

## Footnotes and the rest

A sentence with a footnote.[^1] And another.[^note]

[^1]: The first footnote.
[^note]: A named footnote, with **bold**.

Text and symbols mixed: 🌍 **bold 🚀**, `code 日本語`, *italic שלום*, and $\pi \approx 3.14$ 🎉.

***

___

The end, after two more rules.''';
