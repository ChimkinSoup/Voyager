import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:path/path.dart' as p;
import 'package:super_clipboard/super_clipboard.dart'
    show DataWriterItem, Formats, SystemClipboard;
import 'package:uuid/uuid.dart';
import 'package:voyager/core/sync/connectivity_status.dart';
import 'package:voyager/core/text/merge_aware_undo.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/features/gaia/adapters/claude_code/claude_code_runner.dart'
    show claudeConfigRoot;
import 'package:voyager/features/gaia/adapters/claude_code/claude_code_setup.dart';
import 'package:voyager/features/gaia/adapters/codex/codex_runner.dart'
    as codex;
import 'package:voyager/features/gaia/adapters/codex/codex_setup.dart';
import 'package:voyager/features/gaia/adapters/gaia_clis.dart';
import 'package:voyager/features/gaia/adapters/gaia_agent_runner.dart';
import 'package:flutter/services.dart';
import 'package:voyager/features/gaia/companion/gaia_attachments.dart';
import 'package:voyager/features/gaia/companion/gaia_chat_tools.dart';
import 'package:voyager/features/gaia/companion/gaia_command_history.dart';
import 'package:voyager/features/gaia/companion/gaia_command_uses.dart';
import 'package:voyager/features/gaia/companion/gaia_commands.dart';
import 'package:voyager/features/gaia/companion/gaia_debug.dart';
import 'package:voyager/features/gaia/companion/gaia_greetings.dart';
import 'package:voyager/features/gaia/companion/gaia_handoff.dart';
import 'package:voyager/features/gaia/companion/gaia_image_render.dart';
import 'package:voyager/features/gaia/companion/gaia_memory_review.dart';
import 'package:voyager/features/gaia/companion/gaia_ocr.dart';
import 'package:voyager/features/gaia/companion/gaia_routine_runner.dart';
import 'package:voyager/features/gaia/companion/gaia_routines.dart';
import 'package:voyager/features/gaia/companion/gaia_settings_panel.dart';
import 'package:voyager/features/gaia/companion/gaia_sidebar.dart';
import 'package:voyager/features/gaia/companion/gaia_sky.dart';
import 'package:voyager/features/gaia/companion/gaia_zoom.dart';
import 'package:voyager/features/gaia/companion/gaia_tool_results.dart';
import 'package:voyager/features/gaia/companion/gaia_window.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/domain/models/media_models.dart';
import 'package:voyager/features/gaia/gaia_keybinds.dart';
import 'package:voyager/features/gaia/gaia_pipe.dart';
import 'package:win32/win32.dart' show AllowSetForegroundWindow;
import 'package:voyager/features/gaia/gaia_text_settings.dart';
import 'package:voyager/features/gaia/host/gaia_actions.dart';
import 'package:voyager/features/gaia/host/gaia_memories.dart';
import 'package:voyager/features/gaia/host/gaia_window_context.dart'
    show gaiaAddressUrl;
import 'package:voyager/features/gaia/remote/gaia_remote.dart';
import 'package:voyager/features/gaia/tools/gaia_mcp.dart';
import 'package:voyager/features/gaia/tools/gaia_proposals.dart';
import 'package:voyager/features/gaia/usage/gaia_stats_model.dart';
import 'package:voyager/features/gaia/usage/gaia_tokens.dart';
import 'package:voyager/features/gaia/usage/gaia_usage.dart';
import 'package:voyager/features/gaia/usage/gaia_usage_limits.dart';
import 'package:voyager/features/gaia/utility/gaia_utility.dart';

const _uuid = Uuid();

/// How often a streaming reply is written through to the main instance. The
/// companion's own view updates on every delta.
const _persistEvery = Duration(seconds: 1);

/// How long a handoff waits for its images' captions before it goes with
/// the files alone; the captions carry on, for the next one.
const _captionWait = Duration(seconds: 20);

/// How much of the reply before a message recall matches along with it
/// (GAIA_MEMORY_TOPICS_HLD.md §4.2).
const _recallContext = 1000;

/// The most text from a message's images recall reads (§33), and how long it
/// waits for OCR to read one.
const _imageTextLength = 2000;
const _imageTextWait = Duration(seconds: 2);

/// How long a chat this device ran sits idle before the memory curator
/// reads its new turns (§11).
const kGaiaCurateAfter = Duration(minutes: 10);

/// How far back, at start, the curator looks for chats whose wait a quit
/// cut short (§11): older turns are left unread.
const kGaiaCurateMissedWithin = Duration(days: 7);

/// How long a rewind waits for a reply still coming from another device
/// (GAIA_REWIND_HLD.md §5.1); one later stays hidden and isn't moved.
const kGaiaLateReplyWait = Duration(hours: 24);

/// How many messages' images are captioned at once: each is a CLI process.
const _captionsAtOnce = 3;

/// How soon a changed draft is saved (§9.3).
const _saveDraftsAfter = Duration(seconds: 1);

/// A finished run, as Gaia's own toast shows it.
typedef GaiaRunToast = ({
  String chatId,
  String title,
  String body,
  bool error,
  bool question,
});

/// A chat's draft while it's out of view.
typedef _Draft = ({
  TextEditingValue text,
  List<GaiaDraftImage> images,
  List<GaiaFilePart> files,
  List<GaiaPastePart> pastes,
  List<GaiaQuotePart> quotes,
});

/// An account's login as the Setup tab checks it (GAIA_SETTINGS_HLD.md
/// §4): logged in or not (null: unreadable), as whom, and for Codex whether
/// Gaia's home has its Windows sandbox set up (null: not asked).
typedef GaiaAccountCheck = ({
  bool? loggedIn,
  String? email,
  bool? sandboxReady,
});

/// A retry under a streaming reply, and when its attempt is due; null when
/// the backend didn't say.
typedef GaiaRetry = ({GaiaRetrying retry, DateTime? due});

/// A running subagent: the place in its reply of the activity part its
/// `Agent` call is in, and what it's doing.
typedef _SubagentRun = ({int part, GaiaSubagentStatus status});

/// The companion's state: chats read from and written to the main instance,
/// runs on each tier's agent, the window mode, Abort, and the drain before
/// an update (GAIA_HLD.md §3, §7, §14, §15.7).
class GaiaController extends ChangeNotifier {
  GaiaController({
    required this._pipe,
    required this._window,
    required this._runners,
    Map<String, Future<GaiaCliVersion?> Function()>? cliVersions,
    Future<GaiaAccountCheck> Function(GaiaAccount account)? checkAccount,
    this._exit = exit,
    GaiaDebug? debug,
    GaiaSidebar? sidebar,
    GaiaSettingsPanel? panel,
    GaiaZoomLevel? zoom,
    GaiaCommandUses? commandUses,
    GaiaCommandHistory? history,
    GaiaGreetings? greetings,
    this._utility,
    Future<String> Function()? clipboard,
    Future<void> Function(Uint8List png)? copyPng,
    String? draftDirectory,
    this._readImageText = gaiaReadImageText,
    this._toolResults,
    this._reach,
    this._usageSources = const {},
    @visibleForTesting this._usageEvery = const Duration(minutes: 10),
    @visibleForTesting this._runWorkedFor = const Duration(hours: 1),
    @visibleForTesting this._cardHold = kGaiaCardHold,
    @visibleForTesting this._curateAfter = kGaiaCurateAfter,
  }) : _checkAccount = checkAccount ?? _probeAccount,
       _clipboard = clipboard ?? _readClipboard,
       _copyPng = copyPng ?? _writeClipboardPng,
       _draftDirectory = draftDirectory ?? Directory.systemTemp.path,
       _cliVersions =
           cliVersions ??
           {
             for (final MapEntry(:key, :value) in kGaiaClis.entries)
               key: value.version,
           },
       debug = debug ?? GaiaDebug(),
       sidebar = sidebar ?? GaiaSidebar(),
       panel = panel ?? GaiaSettingsPanel(),
       zoom = zoom ?? GaiaZoomLevel(),
       commandUses = commandUses ?? GaiaCommandUses(),
       history = history ?? GaiaCommandHistory(),
       _greetings = greetings ?? GaiaGreetings() {
    _utility?.aborted = () => aborted;
    for (final runner in _runners.values) {
      if (runner is GaiaOwnTurns) (runner as GaiaOwnTurns).onOwnTurn = _ownTurn;
    }
  }

  final GaiaPipe _pipe;
  final GaiaWindow _window;

  /// One per adapter id (`kGaia…Adapter`).
  final Map<String, GaiaAgentRunner> _runners;

  /// The debug menu's toggles; scripted replies play on [_scripted].
  final GaiaDebug debug;
  final _scripted = GaiaScriptedRunner();

  /// The Gaia window's sidebar: open or not, and its width.
  final GaiaSidebar sidebar;

  /// The settings panel (GAIA_SETTINGS_HLD.md §2): open or not, and its tab.
  final GaiaSettingsPanel panel;

  /// How far the chat is zoomed, with Ctrl+Plus and Ctrl+Minus.
  final GaiaZoomLevel zoom;

  /// The palette's commands by when they were last used.
  final GaiaCommandUses commandUses;

  /// What the composer sent, for Up and Down (GAIA_HISTORY_HLD.md).
  final GaiaCommandHistory history;

  /// The router and chat titles (§5.1); null for none.
  final GaiaUtility? _utility;

  /// The clipboard's text, for `$CLIPBOARD` (§9.2).
  final Future<String> Function() _clipboard;

  static Future<String> _readClipboard() async =>
      (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';

  /// Puts a finished crop on the clipboard.
  final Future<void> Function(Uint8List png) _copyPng;

  static Future<void> _writeClipboardPng(Uint8List png) async => SystemClipboard
      .instance
      ?.write([DataWriterItem()..add(Formats.png(png))]);

  /// Where the draft's images wait until they're sent.
  final String _draftDirectory;

  /// The text in the image at a path, for recall
  /// (GAIA_MEMORY_TOPICS_HLD.md §33).
  final Future<String> Function(String path) _readImageText;

  /// [_readImageText], with none for an image that can't be read in time.
  Future<String> _imageText(String path) async {
    final elapsed = Stopwatch()..start();
    try {
      final text = await _readImageText(path).timeout(_imageTextWait);
      debugPrint(
        '[gaia] image text: ${text.length} characters in '
        '${elapsed.elapsedMilliseconds} ms',
      );
      return text;
    } catch (error) {
      debugPrint('[gaia] image text: $error');
      return '';
    }
  }

  /// What the `os_*` reads run here answered (§15.6); null keeps none.
  final GaiaToolResultStore? _toolResults;

  /// Whether this device kept call [callId]'s result in [chatId].
  bool hasToolResult(String chatId, String callId) =>
      _toolResults?.has(chatId, callId) ?? false;

  /// Call [callId]'s result in [chatId], as its tool answered it; null when
  /// it isn't kept here.
  Future<GaiaToolResult?> toolResult(String chatId, String callId) async =>
      _toolResults?.read(chatId, callId);

  /// Forgets the results of chats that can't come back: erased, or deleted
  /// longer ago than the trash keeps them, here or elsewhere. A chat in the
  /// trash keeps its own, for a restore.
  Future<void> _pruneToolResults() async {
    final store = _toolResults;
    if (store == null) return;
    try {
      final kept = (await _pipe.request('restorableChats'))! as List;
      // And those held here, which a run may not have saved yet.
      await store.prune({
        ...kept.cast<String>(),
        for (final chat in chats) chat.id,
        ..._running,
      });
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] tool results not pruned: $error');
    } on FileSystemException catch (error) {
      debugPrint('[gaia] tool results not pruned: $error');
    }
  }

  /// How long a card holds its tool call (§10.1).
  final Duration _cardHold;

  /// How long a chat sits idle before the memory curator reads it (§11).
  final Duration _curateAfter;

  /// The composer's text for the chat in view. Here rather than in the
  /// composer, so it outlives a mode change and a capture can add to it
  /// (§15.1).
  late final draft = GaiaDraftController(
    (text) => gaiaDraftCommand(
      text,
      commands: commands,
      accounts: accounts,
      natives: () => nativeCommands,
    ),
    collapse: _collapsePaste,
  );

  /// [draft]'s undo history. One controller holds every chat's draft, so each
  /// chat's history is swapped in with its draft, or undo would put the last
  /// chat's text in this one.
  late final draftUndo = MergeAwareUndoController(draft);

  /// The draft's images (§9.3), each named in [draft] by its `[image N]`.
  final draftImages = <GaiaDraftImage>[];

  /// Adds [bytes] to the draft as the next image, its token at the caret.
  Future<void> attachImage(Uint8List bytes) async {
    final file = File(p.join(_draftDirectory, '${_uuid.v4()}.img'));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    _attachFile(file.path);
  }

  /// The draft's files and folders (§9.3), shown above it but not named in
  /// it: the user calls one by its name.
  final draftFiles = <GaiaFilePart>[];

  /// The draft's long pastes, each named in [draft] by its
  /// `[pasted text N]`: as text, the field would lay all of it out again
  /// on every key. One whose token is deleted stays until the draft is
  /// sent, for undo to bring back.
  final draftPastes = <GaiaPastePart>[];

  /// [draftPastes] still named in the draft, as its cards show them.
  List<GaiaPastePart> get shownPastes {
    final text = draft.text;
    return [
      for (final paste in draftPastes)
        if (text.contains(gaiaPasteToken(paste.label))) paste,
    ];
  }

  /// [run], on its way into the draft, as a paste if it's too long to lay
  /// out: its token goes in its place. Null leaves it as text.
  String? _collapsePaste(String run) {
    if (!gaiaPasteTooLong(run)) return null;
    final label =
        [0, for (final paste in draftPastes) paste.label].reduce(max) + 1;
    draftPastes.add(GaiaPastePart(label: label, text: run));
    return gaiaPasteToken(label);
  }

  /// Takes paste [label]'s token out of the draft, as an edit undo can take
  /// back.
  void removeDraftPaste(int label) {
    final token = gaiaPasteToken(label);
    final text = draft.text;
    final at = text.indexOf(token);
    if (at < 0) return;
    draft.value = TextEditingValue(
      text: text.replaceRange(at, at + token.length, ''),
      selection: TextSelection.collapsed(offset: at),
    );
  }

  /// [text] from the composer with the draft's pastes back in it.
  String expandPastes(String text) => gaiaExpandPastes(text, draftPastes);

  /// The draft's pastes [text] names, for a send, which takes them with it.
  List<GaiaPastePart> takeDraftPastes(String text) {
    final taken = [
      for (final paste in draftPastes)
        if (text.contains(gaiaPasteToken(paste.label))) paste,
    ];
    draftPastes.clear();
    return taken;
  }

  /// [expandPastes] for what isn't sent as a message, as a side question
  /// is, which takes the pastes with the text.
  String takePastes(String text) {
    final expanded = expandPastes(text);
    draftPastes.clear();
    return expanded;
  }

  /// Picked from the composer's +: an image joins as an image, anything
  /// else, and every folder, by its path.
  Future<void> attachPaths(List<String> paths, {bool folder = false}) async {
    for (final path in paths) {
      if (!folder &&
          _imageExtensions.contains(p.extension(path).toLowerCase())) {
        try {
          await attachImage(await File(path).readAsBytes());
          continue;
        } on FileSystemException catch (error) {
          // Unreadable here: it goes by its path, like any other file.
          debugPrint('[gaia] attach: $path not read as an image: $error');
        }
      }
      // Picked twice, it's still one.
      if (draftFiles.any((file) => p.equals(file.path, path))) continue;
      draftFiles.add(GaiaFilePart(path: path, folder: folder));
    }
    notifyListeners();
  }

  /// What media ingest takes, less HEIC: Windows may not decode it, and a
  /// refused image fails the whole send. The rest go by path.
  static const _imageExtensions = {'.png', '.jpg', '.jpeg', '.webp'};

  /// [attachImage] for an image already in a file the draft can own.
  void _attachFile(String path, {bool capture = false}) {
    final label = _nextDraftLabel();
    draftImages.add(
      GaiaDraftImage(label: label, path: path, text: _imageText(path)),
    );
    _insertInDraft(gaiaImageToken(label));
    notifyListeners();
    unawaited(_ingest(path, capture: capture));
  }

  /// The label the next image in the draft in view gets.
  int _nextDraftLabel() => [
    gaiaNextImageLabel(messages),
    for (final image in draftImages) image.label + 1,
    for (final image in _unnamedImages) image.label + 1,
    for (final image in arrivingImages) image.label + 1,
    for (final image
        in _unfetched[_keyOf(currentChatId)] ?? const <GaiaDraftImageRecord>[])
      image.label + 1,
  ].reduce(max);

  /// The main instance takes the draft image at [path] in, so the kept
  /// draft can name it. Refused, it stays in this draft alone, and its
  /// send says why.
  Future<void> _ingest(String path, {required bool capture}) async {
    var upload = path;
    try {
      // A capture is a BMP, which the media module doesn't take.
      if (capture) upload = await gaiaUploadablePath(path);
      final mediaId =
          (await _pipe.request('ingestImage', {'path': upload}))! as String;
      _ingested(path, mediaId);
    } catch (error) {
      debugPrint('[gaia] draft image not kept: $error');
    } finally {
      if (upload != path) unawaited(_deleteQuietly(upload));
    }
  }

  /// The region capture being cropped on the overlay (§3.2): its file and
  /// its monitor's frame. Null when there's none.
  ({String path, GaiaFrame frame})? cropping;

  /// What the window was before the overlay, to go back to; null for
  /// hidden.
  GaiaMode? _beforeCrop;

  /// Up but behind other apps before the overlay: a cancel puts it back
  /// there rather than in front.
  var _cropBehind = false;

  /// Each capture that brings Gaia up with it, over which no dialog or menu
  /// is left open. Sync, so they're gone before the overlay's first frame.
  Stream<void> get captures => _captures.stream;
  final _captures = StreamController<void>.broadcast(sync: true);

  /// A capture from the main instance (§15.1): C crops it on the overlay,
  /// D attaches it whole. Either way Gaia ends up on screen with it in the
  /// draft.
  Future<void> _onCapture(Map<String, Object?> params) async {
    final path = params['path']! as String;
    final GaiaFrame frame = (
      left: params['left']! as int,
      top: params['top']! as int,
      width: params['width']! as int,
      height: params['height']! as int,
    );
    // C again over its own crop, on the same monitor: the crop stays.
    if (params['kind'] == 'region' && cropping?.frame == frame) {
      return _deleteQuietly(path);
    }
    _captures.add(null);
    // Over a crop's overlay, what the window was is still what was before it.
    final overCrop = cropping != null;
    _discardCrop();
    _dropPickUp();
    final shown = overCrop
        ? _beforeCrop
        : _enlargedForEditor
        ? GaiaMode.small
        : _window.shown;
    _enlargedForEditor = false;
    if (params['kind'] == 'screen') {
      _attachFile(await _intoDrafts(path), capture: true);
      return _show(shown ?? GaiaMode.small);
    }
    _beforeCrop = shown;
    if (!overCrop) _cropBehind = shown != null && !_window.foreground;
    cropping = (path: path, frame: frame);
    _pipe.notify('cropping', {'active': true});
    onScreen.value = true;
    await _window.show(GaiaMode.overlay, () {
      layout = GaiaMode.overlay;
      notifyListeners();
    }, frame: cropping!.frame);
  }

  /// The overlay's crop is done: [region], in the capture's pixels, joins
  /// the draft and goes on the clipboard; null cancels. The window goes back
  /// to how it was, and a crop begun from hidden opens the small floater
  /// with it.
  Future<void> finishCrop(Rect? region) async {
    final capture = cropping;
    if (capture == null) return;
    cropping = null;
    _pipe.notify('cropping', {'active': false});
    try {
      if (region != null) {
        // Off screen while it renders, not the chat stretched over the
        // monitor.
        _window.hide(between: true);
        final png = await gaiaRenderPng(capture.path, crop: region);
        await attachImage(png);
        await _copyCrop(png);
      }
    } finally {
      unawaited(_deleteQuietly(capture.path));
    }
    final back = _beforeCrop ?? (region == null ? null : GaiaMode.small);
    if (back != null) {
      await _show(back, behind: region == null && _cropBehind);
      return _showTidyToast();
    }
    _window.hide();
    onScreen.value = false;
    layout = GaiaMode.small;
    notifyListeners();
  }

  /// A clipboard that won't open (another process can hold it) costs the
  /// copy, not the crop: it's in the draft already.
  Future<void> _copyCrop(Uint8List png) async {
    try {
      await _copyPng(png);
    } on Exception catch (error) {
      debugPrint('[gaia] crop not copied: $error');
      _toasts.add((
        chatId: '',
        title: 'Image not copied',
        body: "It's in the draft, but not on the clipboard.",
        error: true,
        question: false,
      ));
    }
  }

  /// A crop left behind by another hotkey: its capture isn't wanted.
  void _discardCrop() {
    final capture = cropping;
    if (capture == null) return;
    cropping = null;
    _pipe.notify('cropping', {'active': false});
    unawaited(_deleteQuietly(capture.path));
  }

  /// [path] moved into the draft's own folder: the main instance sweeps
  /// its captures folder (§15.1).
  Future<String> _intoDrafts(String path) async {
    final target = p.join(_draftDirectory, '${_uuid.v4()}.img');
    await Directory(_draftDirectory).create(recursive: true);
    try {
      await File(path).rename(target);
    } on FileSystemException {
      // Another volume.
      await File(path).copy(target);
      unawaited(_deleteQuietly(path));
    }
    return target;
  }

  static Future<void> _deleteQuietly(String path) =>
      File(path).delete().then((_) {}, onError: (_) {});

  /// The small floater is too small to draw in: the annotation editor opens
  /// on the large one. True when it grew, for [restoreSmall] after.
  Future<bool> enlargeForEditor() async {
    if (_window.shown != GaiaMode.small) return false;
    _enlargedForEditor = true;
    await _show(GaiaMode.large);
    return true;
  }

  /// Unless a capture has taken the window since: it closed the editor,
  /// and goes back to the small floater itself.
  Future<void> restoreSmall() async {
    if (!_enlargedForEditor) return;
    _enlargedForEditor = false;
    await _show(GaiaMode.small);
  }

  /// Large only for the annotation editor, small underneath.
  var _enlargedForEditor = false;

  /// The annotation editor's [edits] (§9.4) for the draft's [label],
  /// rendered for its thumbnail.
  Future<void> editDraftImage(int label, GaiaImageEdits edits) async {
    final index = draftImages.indexWhere((image) => image.label == label);
    if (index < 0) return;
    final image = draftImages[index];
    String? preview;
    if (!edits.isEmpty) {
      // A new name each time, so the thumbnail isn't the cached old one.
      preview = p.join(_draftDirectory, '${_uuid.v4()}-preview.png');
      await File(
        preview,
      ).writeAsBytes(await gaiaRenderPng(image.path, edits: edits));
    }
    if (image.preview case final old?) unawaited(_deleteQuietly(old));
    // Removed while it rendered. By its file: an ingest or a kept draft
    // may have replaced its entry meanwhile.
    final at = draftImages.indexWhere((held) => held.path == image.path);
    if (at < 0) {
      if (preview != null) unawaited(_deleteQuietly(preview));
      return;
    }
    draftImages[at] = draftImages[at].copyWith(edits: edits, preview: preview);
    notifyListeners();
  }

  /// Draft images whose token was deleted from the text: off the strip and
  /// out of a send, but kept, file and all, for undo to bring back with
  /// the token. Gone for good on a send or a change of chat.
  final _unnamedImages = <GaiaDraftImage>[];

  /// A typed edit, from [before] to [after]: each draft image whose token
  /// it took out goes to [_unnamedImages]. Typed only: a draft emptied from
  /// code, as a `/btw` does, keeps its images.
  void imageTokensEdited(String before, String after) {
    final gone = [
      for (final image in draftImages)
        if (before.contains(gaiaImageToken(image.label)) &&
            !after.contains(gaiaImageToken(image.label)))
          image,
    ];
    if (gone.isEmpty) return;
    draftImages.removeWhere(gone.contains);
    _unnamedImages.addAll(gone);
    notifyListeners();
  }

  /// Brings back each of [_unnamedImages] whose token is in the draft
  /// again, as an undo puts it.
  void _followImageTokens() {
    if (_unnamedImages.isEmpty) return;
    final text = draft.text;
    final back = [
      for (final image in _unnamedImages)
        if (text.contains(gaiaImageToken(image.label))) image,
    ];
    if (back.isEmpty) return;
    _unnamedImages.removeWhere(back.contains);
    for (final image in back) {
      final at = draftImages.indexWhere((held) => held.label > image.label);
      draftImages.insert(at < 0 ? draftImages.length : at, image);
    }
    notifyListeners();
  }

  /// Deletes [_unnamedImages]' files, once undo can't bring them back.
  void _forgetUnnamedImages() {
    for (final image in _unnamedImages) {
      unawaited(_deleteQuietly(image.path));
      if (image.preview case final preview?) {
        unawaited(_deleteQuietly(preview));
      }
    }
    _unnamedImages.clear();
  }

  /// Takes [label] out of the draft, and its token with it.
  void removeDraftImage(int label) {
    for (final image in draftImages.where((image) => image.label == label)) {
      unawaited(_deleteQuietly(image.path));
      if (image.preview case final preview?) {
        unawaited(_deleteQuietly(preview));
      }
    }
    draftImages.removeWhere((image) => image.label == label);
    _arriving[_keyOf(currentChatId)]?.removeWhere(
      (image) => image.label == label,
    );
    if (_arriving[_keyOf(currentChatId)]?.isEmpty ?? false) {
      _arriving.remove(_keyOf(currentChatId));
    }
    final token = gaiaImageToken(label);
    final text = draft.text;
    final at = text.indexOf(token);
    if (at >= 0) {
      // A space the insert put beside it goes too: the one before, or at
      // the start, the one after.
      var start = at;
      var end = at + token.length;
      if (at > 0 && text[at - 1] == ' ') {
        start--;
      } else if (end < text.length && text[end] == ' ') {
        end++;
      }
      draft.value = TextEditingValue(
        text: text.replaceRange(start, end, ''),
        selection: TextSelection.collapsed(offset: start),
      );
    }
    // Its undo steps hold the token, of an image that's gone.
    draftUndo.reset();
    notifyListeners();
  }

  /// Hands the draft's images to a send, which owns them from then on.
  List<GaiaDraftImage> takeDraftImages() {
    _forgetUnnamedImages();
    final images = [...draftImages];
    draftImages.clear();
    notifyListeners();
    return images;
  }

  /// Takes [file] out of the draft.
  void removeDraftFile(GaiaFilePart file) {
    draftFiles.remove(file);
    notifyListeners();
  }

  /// [takeDraftImages] for the draft's files and folders.
  List<GaiaFilePart> takeDraftFiles() {
    final files = [...draftFiles];
    draftFiles.clear();
    notifyListeners();
    return files;
  }

  /// [text] at the draft's caret, or at its end when it has none, set off
  /// from the text on either side by a space.
  void _insertInDraft(String text) {
    final value = draft.value;
    final at = value.selection.isValid
        ? value.selection.end
        : value.text.length;
    final before = value.text.substring(0, at);
    final after = value.text.substring(at);
    var insert = before.isEmpty || before.trimRight() != before
        ? text
        : ' $text';
    if (after.trimLeft() == after) insert = '$insert ';
    draft.value = TextEditingValue(
      text: value.text.replaceRange(at, at, insert),
      selection: TextSelection.collapsed(offset: at + insert.length),
    );
  }

  /// The window Gaia was last summoned from (§15.4): a chip on the draft,
  /// which the next message takes with it unless the user removes it.
  GaiaContextPart? windowContext;

  void dropWindowContext() {
    windowContext = null;
    notifyListeners();
  }

  /// The window of the last summon, which `/window` puts back once removed
  /// or sent, or attaches when the setting leaves it off the draft.
  GaiaContextPart? _summonWindow;

  /// `/window`: the chip off the draft, or back on it.
  void toggleWindowContext() {
    if (windowContext != null) return dropWindowContext();
    if (_summonWindow == null) {
      return _note(
        'No window to attach',
        'Gaia was opened with no window in front, or from an app or site '
            'on the "Never read" list.',
      );
    }
    windowContext = _summonWindow;
    notifyListeners();
  }

  /// The control attached with `/this` (§15.5): a chip on the draft, which
  /// the next message takes with it.
  GaiaElementPart? draftControl;

  void dropDraftControl() {
    draftControl = null;
    notifyListeners();
  }

  /// What the last summon pointed at, kept for `/this`: the control and a
  /// crop around it, or why there's nothing to attach.
  GaiaElementPart? _pointed;
  String? _pointedCrop;
  String? _pointedRefused;

  /// Set while the main instance is cropping the last summon's control.
  Completer<void>? _pointedReading;

  void _dropPointed() {
    if (_pointedCrop case final crop?) unawaited(_deleteQuietly(crop));
    _pointed = null;
    _pointedCrop = null;
    _pointedRefused = null;
  }

  void _onPointed(Map<String, Object?> params) {
    _dropPointed();
    if (params['reading'] == true) {
      _pointedReading ??= Completer<void>();
      return;
    }
    _pointedReading?.complete();
    _pointedReading = null;
    _pointed = switch (params['control']) {
      final Map<Object?, Object?> json =>
        GaiaPart.fromJson(json.cast()) as GaiaElementPart,
      _ => null,
    };
    _pointedCrop = params['crop'] as String?;
    _pointedRefused = params['refused'] as String?;
  }

  /// `/this` (§15.5): the summon's control joins the draft as a chip, with
  /// its crop as an image. False, with a toast saying why, when it can't:
  /// aborted (§15.7), a sensitive field, an excluded or unknown app, or Voyager
  /// with its vault unlocked (§15.6), or nothing under the cursor. Used once:
  /// pointing again takes another summon.
  Future<bool> attachThis() async {
    if (_pointedReading case final reading?) {
      // A little past the main instance's own limits on the read and the crop,
      // 8 s each, in case it never says.
      await reading.future.timeout(
        const Duration(seconds: 18),
        onTimeout: () {},
      );
      _pointedReading = null;
    }
    if (aborted) {
      await _onRefused();
      return false;
    }
    final control = _pointed;
    if (control == null) {
      final (title, body) = switch (_pointedRefused) {
        'sensitive' => (
          "Can't attach that control",
          "It's a password, card or one-time code field.",
        ),
        'excluded' => (
          "Can't attach that control",
          "Its app or site is on Gaia's exclusion list.",
        ),
        'unknown' => (
          "Can't attach that control",
          "Gaia can't tell what app or site it's in, so can't check the "
              'exclusion list.',
        ),
        'vault' => (
          "Can't attach that control",
          "Voyager's secure vault is unlocked.",
        ),
        _ => (
          'Nothing to attach',
          'Point at a control, then summon Gaia with its hotkey.',
        ),
      };
      _note(title, body, error: true);
      return false;
    }
    final crop = _pointedCrop;
    _pointed = null;
    _pointedCrop = null;
    draftControl = control;
    notifyListeners();
    if (crop != null) {
      try {
        _attachFile(await _intoDrafts(crop), capture: true);
      } on FileSystemException catch (error) {
        // Swept with the other captures after an hour: the chip still says
        // what it was.
        debugPrint('[gaia] /this crop not attached: $error');
      }
    }
    return true;
  }

  /// Messages attached to the draft as context, chips on it like
  /// [windowContext]'s. Kept with their chat's draft, as its text is.
  final draftQuotes = <GaiaQuotePart>[];

  void attachMessage(GaiaMessage message, {String? part}) {
    final text = part ?? message.text;
    // Attached twice, it's still one.
    if (draftQuotes.any(
      (quote) => quote.role == message.role && quote.text == text,
    )) {
      return;
    }
    draftQuotes.add(GaiaQuotePart(role: message.role, text: text));
    notifyListeners();
  }

  void removeDraftQuote(GaiaQuotePart quote) {
    draftQuotes.remove(quote);
    notifyListeners();
  }

  /// Each chat's text, images, files and quotes while another chat is in
  /// view, by [_keyOf] its chat. The one in view is [draft], [draftImages],
  /// [draftFiles] and [draftQuotes]; the window goes with whichever chat is
  /// in view.
  final _drafts = <String, _Draft>{};

  /// Each chat's [draftUndo] history while another chat is in view, by
  /// [_keyOf] its chat. For this run of the app only.
  final _draftHistories = <String, SavedUndoHistory>{};

  /// Each chat's [pickedTier] while another chat is in view, by [_keyOf]
  /// its chat: kept with its draft.
  final _tierPicks = <String, GaiaTier>{};

  /// [key]'s tier pick, in view or put away.
  GaiaTier? _pickAt(String key) =>
      key == _keyOf(currentChatId) ? pickedTier : _tierPicks[key];

  /// [_pickAt]'s other half.
  void _setPickAt(String key, GaiaTier? tier) {
    if (key == _keyOf(currentChatId)) {
      pickedTier = tier;
    } else if (tier != null) {
      _tierPicks[key] = tier;
    } else {
      _tierPicks.remove(key);
    }
  }

  /// The pick of [chatId], gone from view with its text given back to the
  /// new chat, goes there too, unless that has its own. [sent] is one its
  /// send had already taken.
  void _pickToNewChat(String chatId, [GaiaTier? sent]) {
    final pick = _tierPicks.remove(chatId) ?? sent;
    _setPickAt(GaiaDraft.newChatId, _pickAt(GaiaDraft.newChatId) ?? pick);
  }

  /// New-chat lines (GAIA_GREETINGS_HLD.md §5), and the one each empty chat
  /// holds by [_keyOf] its chat. For this run of the app only.
  final GaiaGreetings _greetings;
  final _heldGreetings = <String, GaiaGreeting>{};

  /// What greetings call the user, trimmed; empty for none.
  var _userName = '';

  /// Whether [_userName] has come from the settings yet.
  var _nameKnown = false;

  /// The line chat [key] (`GaiaDraft.newChatId` for the new chat) opens on,
  /// drawn once and kept while it has no messages. None until the name is
  /// known, so a chat shown before the settings can still use it.
  String greetingFor(String key) => !_nameKnown
      ? ''
      : (_heldGreetings[key] ??= _greetings.draw(
          hasName: _userName.isNotEmpty,
        )).filled(_userName);

  /// [chatId]'s draft's key, here and in the main instance's store.
  static String _keyOf(String? chatId) => chatId ?? GaiaDraft.newChatId;

  /// Brings [chatId] into view with its own draft, the one in view put
  /// away for when its chat is back.
  void _viewChat(String? chatId) {
    if (chatId == currentChatId) return;
    // Its undo steps hold the tokens of the images forgotten here.
    final forgot = _unnamedImages.isNotEmpty;
    _forgetUnnamedImages();
    _sentFrom = null;
    // A search's message left unreached isn't scrolled to later.
    revealing = null;
    _newChatSeesScreen = false;
    _newChatCanControl = false;
    _newChatAuto = null;
    seeScreenWarning = false;
    if (!forgot) {
      _draftHistories[_keyOf(currentChatId)] = draftUndo.saveHistory();
    }
    if (pickedTier case final tier?) _tierPicks[_keyOf(currentChatId)] = tier;
    pickedTier = _tierPicks.remove(_keyOf(chatId));
    if (draft.text.isNotEmpty ||
        draftImages.isNotEmpty ||
        draftFiles.isNotEmpty ||
        draftQuotes.isNotEmpty) {
      _drafts[_keyOf(currentChatId)] = (
        text: draft.value.copyWith(composing: TextRange.empty),
        images: [...draftImages],
        files: [...draftFiles],
        pastes: [...draftPastes],
        quotes: [...draftQuotes],
      );
    } else if (currentChatId == null) {
      // An empty new chat keeps no project to come back to.
      newChatProject = null;
    }
    final next = _drafts.remove(_keyOf(chatId));
    draftImages
      ..clear()
      ..addAll(next?.images ?? const []);
    draftFiles
      ..clear()
      ..addAll(next?.files ?? const []);
    draftPastes
      ..clear()
      ..addAll(next?.pastes ?? const []);
    draftQuotes
      ..clear()
      ..addAll(next?.quotes ?? const []);
    currentChatId = chatId;
    draft.load(next?.text ?? TextEditingValue.empty);
    final history = _draftHistories.remove(_keyOf(chatId));
    history == null ? draftUndo.reset() : draftUndo.restoreHistory(history);
    // For its btw chip (GAIA_BTW_HLD.md §8.2).
    if (chatId != null) unawaited(_loadBtws(chatId));
  }

  /// [key]'s draft, in view or put away.
  _Draft _draftAt(String key) => key == _keyOf(currentChatId)
      ? (
          text: draft.value,
          images: draftImages,
          files: draftFiles,
          pastes: draftPastes,
          quotes: draftQuotes,
        )
      : _drafts[key] ??
            (
              text: TextEditingValue.empty,
              images: const [],
              files: const [],
              pastes: const [],
              quotes: const [],
            );

  /// [_draftAt]'s other half.
  void _setDraftAt(String key, _Draft to) {
    // Copied first: [to] may hold the lists in view.
    final images = [...to.images];
    final files = [...to.files];
    final pastes = [...to.pastes];
    final quotes = [...to.quotes];
    if (key == _keyOf(currentChatId)) {
      draftImages
        ..clear()
        ..addAll(images);
      draftFiles
        ..clear()
        ..addAll(files);
      draftPastes
        ..clear()
        ..addAll(pastes);
      draftQuotes
        ..clear()
        ..addAll(quotes);
      draft.load(to.text);
    } else if (to.text.text.isEmpty &&
        images.isEmpty &&
        files.isEmpty &&
        quotes.isEmpty) {
      _drafts.remove(key);
    } else {
      _drafts[key] = (
        text: to.text,
        images: images,
        files: files,
        pastes: pastes,
        quotes: quotes,
      );
    }
    notifyListeners();
  }

  /// [moving] after [into], its images numbered on from [label], and a
  /// file [into] already has not twice: `/new`, `/stash` and `/stash-pop`.
  static _Draft _joinDrafts(_Draft into, _Draft moving, int label) {
    final (relabeled, images) = gaiaRelabelDraft(
      moving.text.text,
      moving.images,
      label,
    );
    final (text, pastes) = gaiaRelabelPastes(
      relabeled,
      moving.pastes,
      after: into.pastes,
    );
    final joined = [
      if (into.text.text.trim().isNotEmpty) into.text.text.trimRight(),
      // The space it ends with stays: more is typed after it.
      if (text.trim().isNotEmpty) text.trimLeft(),
    ].join('\n\n');
    return (
      text: TextEditingValue(
        text: joined,
        selection: TextSelection.collapsed(offset: joined.length),
      ),
      images: [...into.images, ...images],
      files: [
        ...into.files,
        for (final file in moving.files)
          if (!into.files.any((held) => p.equals(held.path, file.path))) file,
      ],
      pastes: [...into.pastes, ...pastes],
      quotes: [
        ...into.quotes,
        for (final quote in moving.quotes)
          if (!into.quotes.any(
            (q) => q.role == quote.role && q.text == quote.text,
          ))
            quote,
      ],
    );
  }

  /// The drafts are kept by the main instance and synced (§9.3). Each
  /// draft's content as last saved or loaded, by key, so a save sends only
  /// what changed; and its `updatedAt`, so a draft that comes back with it
  /// is known as this one's own, or one already taken.
  final _savedDrafts = <String, String>{};
  final _draftStamps = <String, DateTime>{};

  /// Until the kept drafts are in, nothing is saved over them.
  var _draftsLoaded = false;

  /// Each draft's saves still on their way, by key, and the turn its last
  /// one landed on: a list asked for before then may hold what it replaced.
  final _draftsSaving = <String, int>{};
  final _draftSavedOn = <String, int>{};
  var _draftTurn = 0;

  /// A list's draft passed over for this one's save: the list is asked for
  /// again once the saves have landed, so another device's change in it,
  /// whose notice has come and gone, isn't lost.
  var _draftsRecheck = false;

  void _recheckDrafts() {
    if (!_draftsRecheck || _draftsSaving.isNotEmpty) return;
    _draftsRecheck = false;
    unawaited(_loadDrafts());
  }

  Timer? _saveSoon;

  /// A kept draft's images still on their way to this device, by key: its
  /// saves keep them until they're here.
  final _arriving = <String, List<GaiaDraftImageRecord>>{};

  /// A kept draft's images that never came to this device, by key: not
  /// shown, and their tokens taken out when it's sent, but kept in its
  /// saves, so the device that has them doesn't lose them.
  final _unfetched = <String, List<GaiaDraftImageRecord>>{};

  /// The draft in view's images still syncing from another device, which
  /// the composer shows as placeholders until they're here.
  List<GaiaDraftImageRecord> get arrivingImages =>
      _arriving[_keyOf(currentChatId)] ?? const [];

  /// Whether the draft in view can go now: not while any of its images are
  /// still syncing, which a toast says rather than sending without them.
  /// Ready, it loses the tokens of images that never came, and goes only
  /// if anything's left.
  bool readyToSend() {
    final waiting = arrivingImages;
    if (waiting.isEmpty) {
      for (final lost in _unfetched.remove(_keyOf(currentChatId)) ?? const []) {
        removeDraftImage(lost.label);
      }
      return !draftIsEmpty;
    }
    _toasts.add((
      chatId: '',
      title: 'Images still syncing',
      body:
          '${waiting.map((image) => gaiaImageToken(image.label)).join(', ')} '
          "${waiting.length == 1 ? "hasn't" : "haven't"} arrived from your "
          'other device yet.',
      error: false,
      question: false,
    ));
    return false;
  }

  /// At most a save a second: the controller notifies on every card and
  /// tool update of a streaming reply too, which would otherwise put it off
  /// for a whole reply.
  void _draftsChanged() {
    if (!_draftsLoaded) return;
    _saveSoon ??= Timer(_saveDraftsAfter, () => unawaited(_saveDrafts()));
  }

  /// [key]'s draft as the main instance keeps it, stamped [at].
  GaiaDraft _keptDraft(String key, DateTime at) {
    final held = _draftAt(key);
    final selection = held.text.selection;
    final images = [
      for (final image in held.images)
        if (image.mediaId case final mediaId?)
          GaiaDraftImageRecord(
            mediaId: mediaId,
            label: image.label,
            edits: image.edits.isEmpty ? null : image.edits.toJson(),
          ),
      ...?_arriving[key],
      ...?_unfetched[key],
    ]..sort((a, b) => a.label.compareTo(b.label));
    // An empty new chat's project isn't kept, as leaving it forgets it.
    final empty =
        held.text.text.isEmpty &&
        images.isEmpty &&
        held.files.isEmpty &&
        held.quotes.isEmpty;
    return GaiaDraft(
      id: key,
      text: held.text.text,
      // An empty composer's caret (a focused field has one at 0) is no
      // change: it would keep the stored draft from loading at start.
      caret: selection.isValid && held.text.text.isNotEmpty
          ? selection.extentOffset
          : -1,
      images: images,
      files: [...held.files],
      pastes: [
        for (final paste in held.pastes)
          if (held.text.text.contains(gaiaPasteToken(paste.label))) paste,
      ],
      quotes: [...held.quotes],
      projectId: key == GaiaDraft.newChatId && !empty ? newChatProject : null,
      temporary: key == GaiaDraft.newChatId && newChatTemporary,
      tier: _pickAt(key),
      createdAt: at,
      updatedAt: at,
    );
  }

  /// What [_savedDrafts] compares: [kept] less its stamps.
  static String _contentOf(GaiaDraft kept) => jsonEncode({
    'text': kept.text,
    'caret': kept.caret,
    'images': [for (final image in kept.images) image.toJson()],
    'files': [for (final file in kept.files) file.toJson()],
    'pastes': [for (final paste in kept.pastes) paste.toJson()],
    'quotes': [for (final quote in kept.quotes) quote.toJson()],
    'projectId': kept.projectId,
    'temporary': kept.temporary,
    'tier': kept.tier?.name,
  });

  static final _emptyContent = _contentOf(
    GaiaDraft(id: '', createdAt: DateTime.utc(0), updatedAt: DateTime.utc(0)),
  );

  /// Whether [key]'s draft has changed here since it was saved or loaded.
  bool _unsaved(String key) =>
      _contentOf(_keptDraft(key, DateTime.utc(0))) !=
      (_savedDrafts[key] ?? _emptyContent);

  Future<void> _saveDrafts() async {
    _saveSoon = null;
    final keys = {
      ..._drafts.keys,
      _keyOf(currentChatId),
      // Its project and /temp can change while another chat is in view.
      GaiaDraft.newChatId,
      ..._tierPicks.keys,
      ..._savedDrafts.keys,
      ..._arriving.keys,
      ..._unfetched.keys,
    };
    for (final key in keys) {
      if (!_unsaved(key)) continue;
      final kept = _keptDraft(key, utcNow());
      _savedDrafts[key] = _contentOf(kept);
      _draftStamps[key] = kept.updatedAt;
      _draftsSaving.update(key, (n) => n + 1, ifAbsent: () => 1);
      try {
        await _pipe.request('putDraft', {'draft': kept.toJson()});
      } on GaiaPipeException catch (error) {
        // Tried again with the next change.
        debugPrint('[gaia] draft not saved: $error');
        _savedDrafts.remove(key);
      } finally {
        if (_draftsSaving.update(key, (n) => n - 1) == 0) {
          _draftsSaving.remove(key);
        }
        _draftSavedOn[key] = ++_draftTurn;
        _recheckDrafts();
      }
    }
  }

  /// One load at a time, in order: an older list taken after a newer one
  /// would put the drafts back.
  Future<void> _draftsLoading = Future.value();

  Future<void> _loadDrafts() => _draftsLoading = _draftsLoading.then(
    (_) => _loadDraftsNow(),
    onError: (_) => _loadDraftsNow(),
  );

  /// The kept drafts, at start and whenever they change: one another
  /// device saved replaces this one's, unless this one's has changed since
  /// and is about to be saved over it.
  Future<void> _loadDraftsNow() async {
    try {
      final asked = _draftTurn;
      final list = (await _pipe.request('drafts'))! as List;
      for (final json in list) {
        var kept = GaiaDraft.fromJson((json as Map).cast<String, Object?>());
        final key = kept.id;
        if (_draftStamps[key] == kept.updatedAt || _unsaved(key)) continue;
        // Read before this one's save may have landed (as `/stash` saves
        // two at once): that save's own notice brings it.
        if (_draftsSaving.containsKey(key) ||
            (_draftSavedOn[key] ?? 0) > asked) {
          _draftsRecheck = true;
          continue;
        }
        if (kept.deletedAt != null) {
          // Its chat deleted elsewhere while in view: [_refresh] moves what's
          // here to a new chat.
          if (key == _keyOf(currentChatId) && !kept.isEmpty) continue;
          kept = GaiaDraft(
            id: key,
            createdAt: kept.createdAt,
            updatedAt: kept.updatedAt,
          );
        }
        _draftStamps[key] = kept.updatedAt;
        _applyDraft(kept);
        // As it stands here, its caret placed: taking it isn't a change.
        _savedDrafts[key] = _contentOf(_keptDraft(key, kept.updatedAt));
      }
      _recheckDrafts();
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] drafts not loaded: $error');
    } finally {
      // Saved over only where something's been typed here since.
      _draftsLoaded = true;
    }
  }

  /// [kept] in place of [kept.id]'s draft. Its images already here stay;
  /// the rest are fetched, and join it as they come.
  void _applyDraft(GaiaDraft kept) {
    final key = kept.id;
    final had = _draftAt(key);
    final images = <GaiaDraftImage>[];
    final arriving = <GaiaDraftImageRecord>[];
    final unfetched = <GaiaDraftImageRecord>[];
    for (final record in kept.images) {
      // Each of its own: the same bytes twice are one media id.
      final same = had.images
          .where(
            (image) =>
                !images.any((taken) => taken.path == image.path) &&
                image.mediaId == record.mediaId &&
                jsonEncode(image.edits.isEmpty ? null : image.edits.toJson()) ==
                    jsonEncode(record.edits),
          )
          .firstOrNull;
      if (same != null) {
        images.add(same.copyWith(label: record.label));
      } else if (_unfetched[key]?.any(
            (lost) => jsonEncode(lost.toJson()) == jsonEncode(record.toJson()),
          ) ??
          false) {
        // Not waited on again.
        unfetched.add(record);
      } else {
        arriving.add(record);
      }
    }
    if (unfetched.isEmpty) {
      _unfetched.remove(key);
    } else {
      _unfetched[key] = unfetched;
    }
    for (final image in had.images) {
      if (images.any((kept) => kept.path == image.path)) continue;
      // Not in any kept draft yet, still being ingested or refused: no
      // other device can have taken it out.
      if (image.mediaId == null) {
        images.add(image);
        continue;
      }
      unawaited(_deleteQuietly(image.path));
      if (image.preview case final preview?) {
        unawaited(_deleteQuietly(preview));
      }
    }
    if (arriving.isEmpty) {
      _arriving.remove(key);
    } else {
      _arriving[key] = arriving;
    }
    if (key == GaiaDraft.newChatId) {
      newChatProject = kept.projectId;
      newChatTemporary = kept.temporary;
    }
    _setPickAt(key, kept.tier);
    final text = kept.text;
    _setDraftAt(key, (
      text: TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(
          offset: kept.caret < 0 || kept.caret > text.length
              ? text.length
              : kept.caret,
        ),
      ),
      images: images,
      files: kept.files,
      pastes: kept.pastes,
      quotes: kept.quotes,
    ));
    for (final record in arriving) {
      unawaited(_fetchDraftImage(key, record));
    }
  }

  /// A kept draft's image, once it's on this device: copied into a file
  /// of the companion's own, as every draft image is, and into [key]'s
  /// draft. One that doesn't come is let go here, into [_unfetched].
  Future<void> _fetchDraftImage(String key, GaiaDraftImageRecord record) async {
    final token = gaiaImageToken(record.label);
    final hadToken = _draftAt(key).text.text.contains(token);
    String? path;
    try {
      path =
          await _pipe.request('draftImageFile', {'mediaId': record.mediaId})
              as String?;
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] draft image ${record.mediaId} not fetched: $error');
    }
    final waiting = _arriving[key];
    // Replaced by a newer draft meanwhile.
    if (waiting == null || !waiting.remove(record)) return;
    if (waiting.isEmpty) _arriving.remove(key);
    GaiaDraftImage? image;
    if (path != null) {
      final copy = p.join(_draftDirectory, '${_uuid.v4()}.img');
      await Directory(_draftDirectory).create(recursive: true);
      await File(path).copy(copy);
      final edits = GaiaImageEdits.fromJson(record.edits);
      String? preview;
      if (!edits.isEmpty) {
        preview = p.join(_draftDirectory, '${_uuid.v4()}-preview.png');
        await File(
          preview,
        ).writeAsBytes(await gaiaRenderPng(copy, edits: edits));
      }
      image = GaiaDraftImage(
        label: record.label,
        path: copy,
        edits: edits,
        preview: preview,
        mediaId: record.mediaId,
      );
    } else {
      (_unfetched[key] ??= []).add(record);
    }
    final held = _draftAt(key);
    // Its token deleted while it came: out of a send, as
    // [imageTokensEdited] leaves an image whose token went.
    if (image != null && hadToken && !held.text.text.contains(token)) {
      if (key == _keyOf(currentChatId)) {
        _unnamedImages.add(image);
      } else {
        unawaited(_deleteQuietly(image.path));
        if (image.preview case final preview?) {
          unawaited(_deleteQuietly(preview));
        }
      }
      return;
    }
    _setDraftAt(key, (
      text: held.text,
      images: [...held.images, ?image],
      files: held.files,
      pastes: held.pastes,
      quotes: held.quotes,
    ));
  }

  /// A draft image the main instance now holds, by its own [path]: named
  /// by its [mediaId] in the kept draft from now on.
  void _ingested(String path, String mediaId) {
    for (final images in [
      draftImages,
      _unnamedImages,
      for (final held in _drafts.values) held.images,
    ]) {
      final at = images.indexWhere((image) => image.path == path);
      if (at < 0) continue;
      images[at] = images[at].copyWith(mediaId: mediaId);
      return notifyListeners();
    }
  }

  /// Nothing typed or attached.
  bool get draftIsEmpty =>
      draft.text.trim().isEmpty &&
      draftImages.isEmpty &&
      draftFiles.isEmpty &&
      draftQuotes.isEmpty;

  /// Whether the draft carries a window, control, memory or quotes, the chips
  /// over its text.
  bool get hasDraftContext =>
      windowContext != null ||
      draftControl != null ||
      draftAbout != null ||
      draftQuotes.isNotEmpty;

  /// Edit & resend: [message]'s text, files, quotes and window in place of
  /// the draft's. Its images don't come back, so their tokens come out; an
  /// earlier message's it names stay.
  void editMessage(GaiaMessage message) {
    for (final image in draftImages) {
      unawaited(_deleteQuietly(image.path));
      if (image.preview case final preview?) {
        unawaited(_deleteQuietly(preview));
      }
    }
    draftImages.clear();
    draftPastes
      ..clear()
      ..addAll(message.parts.whereType<GaiaPastePart>());
    var text = message.shownText;
    for (final image in message.parts.whereType<GaiaImagePart>()) {
      final token = gaiaImageToken(image.label);
      text = text.replaceAll(' $token', '').replaceAll(token, '');
    }
    text = text.trim();
    draftFiles
      ..clear()
      ..addAll(message.parts.whereType<GaiaFilePart>());
    draftQuotes
      ..clear()
      ..addAll(message.parts.whereType<GaiaQuotePart>());
    windowContext = message.parts.whereType<GaiaContextPart>().firstOrNull;
    draftControl = message.parts.whereType<GaiaElementPart>().firstOrNull;
    draft.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    notifyListeners();
  }

  /// The text selected where Gaia was last summoned from, for `$SELECTION`
  /// (§9.2).
  var _summonSelection = '';

  /// Each sent image's local file, by media id, as the main instance says.
  final _imageFiles = <String, Future<String?>>{};

  /// A sent message's images still being attached, by the stand-in media
  /// id its message shows them under until they are.
  final uploadingImages = <String>{};

  /// The [_imageFiles] the main instance said aren't here, to ask again.
  final _missingImages = <String>{};

  /// Captions being written, by message id ([_caption]).
  final _captioning = <String, Future<void>>{};

  /// Images whose captioning failed, by media id: not tried again until
  /// Gaia restarts, so a broken utility model holds up one handoff, not
  /// every one.
  final _captionFailed = <String>{};

  /// The file holding a message's image; null while it isn't on this
  /// device. Asked once, and again after the next change the main instance
  /// reports, which may be the download that brought it.
  Future<String?> imageFile(String mediaId) =>
      _imageFiles[mediaId] ??= () async {
        try {
          final path =
              await _pipe.request('mediaFile', {'mediaId': mediaId}) as String?;
          if (path == null) _missingImages.add(mediaId);
          return path;
        } on GaiaPipeException {
          _missingImages.add(mediaId);
          return null;
        }
      }();

  /// Runs that finished in another chat while Gaia was on screen, for its
  /// own toast.
  Stream<GaiaRunToast> get toasts => _toasts.stream;
  final _toasts = StreamController<GaiaRunToast>.broadcast();

  /// A toast with an Undo button: `/remember`'s "Updated"
  /// (GAIA_MEMORY_TOPICS_HLD.md §27.3).
  Stream<({GaiaRunToast toast, Future<void> Function() undo})> get undoToasts =>
      _undoToasts.stream;
  final _undoToasts =
      StreamController<
        ({GaiaRunToast toast, Future<void> Function() undo})
      >.broadcast();

  /// A scheduled weekly sweep's toast (GAIA_MEMORY_TOPICS_HLD.md §27.4),
  /// held until Gaia is next on screen, so it isn't missed while hidden.
  Stream<GaiaRunToast> get tidyToasts => _tidyToasts.stream;
  final _tidyToasts = StreamController<GaiaRunToast>.broadcast();
  GaiaRunToast? _tidyToast;

  void _showTidyToast() {
    final toast = _tidyToast;
    if (toast == null || !onScreen.value || cropping != null) return;
    _tidyToast = null;
    _tidyToasts.add(toast);
  }

  /// A side question's toast (§14), which opens it when clicked.
  Stream<({GaiaRunToast toast, String btwId})> get btwToasts =>
      _btwToasts.stream;
  final _btwToasts =
      StreamController<({GaiaRunToast toast, String btwId})>.broadcast();

  /// A toast Gaia showed, into Voyager's notification history.
  void toastShown(String title, String body) =>
      _pipe.notify('toasted', {'title': title, 'body': body});

  /// Gaia opened by [onHotkey], or [focusComposer]: the composer takes the
  /// focus, to type straight away.
  Stream<void> get summoned => _summoned.stream;
  final _summoned = StreamController<void>.broadcast();

  /// A click somewhere in Gaia: the composer takes the focus back.
  void focusComposer() => _summoned.add(null);

  /// A click in Gaia that may yet give the composer the focus back: until
  /// it does, or doesn't, the composer's edge stays lit through the focus
  /// the click took from it.
  final clickPending = ValueNotifier(false);

  /// Each CLI's `--version` by adapter, and how the companion ends:
  /// parameters for tests.
  final Map<String, Future<GaiaCliVersion?> Function()> _cliVersions;
  final void Function(int code) _exit;

  var aborted = false;
  var chats = <GaiaChat>[];

  /// Live projects (GAIA_PROJECTS_HLD.md §1), oldest first.
  var projects = <GaiaProject>[];

  /// The live project [id] names; null for none, or one that's gone.
  GaiaProject? project(String? id) =>
      projects.firstWhereOrNull((project) => project.id == id);

  /// The project a new chat goes in, from its header's crumb
  /// (GAIA_PROJECTS_HLD.md §3.2); null for none. Kept with the new chat's
  /// draft, so another chat and back keeps it, until the first send.
  String? newChatProject;

  /// Whether a new chat is made temporary by its first send, after `/temp`
  /// in it (GAIA_TEMP_HLD.md §3.2). Kept with the new chat's draft, as
  /// [newChatProject] is.
  var newChatTemporary = false;

  /// The Ask Gaia chats with nothing sent in them that `/temp` was used in,
  /// by id: the new chat's [newChatTemporary] isn't theirs.
  final _askTemporary = <String>{};

  /// Whether the chat in view, with nothing sent in it yet, is made
  /// temporary by its first send.
  bool get draftTemporary => draftAbout == null
      ? newChatTemporary
      : _askTemporary.contains(currentChatId);

  /// Voyager's accent, as ARGB: the theme follows it.
  final accent = ValueNotifier(0xFF7C9EFF);

  /// The composer's share of Voyager's settings: Vim, autocorrect,
  /// snippets and the dictionary (§9.5).
  final textSettings = ValueNotifier(GaiaTextSettings.off);

  /// On screen and in front, from the window's focus and blur; the
  /// starfield drifts only then.
  final focused = ValueNotifier(false);

  /// [focused], less while the settings panel covers the chat in the Gaia
  /// window: the stars and sky behind it would only paint unseen frames
  /// (GAIA_SETTINGS_HLD.md §10.1).
  late final ValueListenable<bool> skyActive = () {
    final active = ValueNotifier(false);
    void update() => active.value =
        focused.value && !(panel.open && layout == GaiaMode.window);
    focused.addListener(update);
    panel.addListener(update);
    addListener(update);
    update();
    return active;
  }();

  /// Whether the window is shown at all, in any mode. Off, every ticker
  /// is muted: a hidden window's tree stays alive, and the buttons' glow
  /// rings would otherwise keep asking for frames at the display's rate.
  final onScreen = ValueNotifier(false);

  /// Bumped, instead of notifying, as a reply's text streams in: only the
  /// messages show it, and rebuilding the sidebar and composer for every
  /// chunk made streaming stutter.
  final streamed = ValueNotifier(0);

  /// How far the chat's messages are scrolled under its [header] and under
  /// the [composer], over the length of the fades there: 0 with none under it, up to 1.
  /// The fades over those edges show that much, so at rest nothing fades.
  final scrolledUnder = ValueNotifier((header: 0.0, composer: 0.0));

  /// The main instance's device, whose native sessions this companion runs.
  var _deviceId = '';
  String get deviceId => _deviceId;

  /// Whether a run that finishes while Gaia is hidden raises a toast (§14).
  var _notifyOnDone = true;

  /// The configured agents and which tier points at which (§7.1).
  var agents = kGaiaDefaultAgents;
  var tiers = kGaiaDefaultTiers;

  /// The tier a new chat starts on (§7.2): the default, else the last used.
  var lastTier = GaiaTier.standard;
  GaiaTier? defaultTier;

  /// The tier picked for the next message, over the chat's own (§7.2).
  GaiaTier? pickedTier;

  /// New chats sent from here whose first tier the router may still pick,
  /// from their send until it answers or is skipped.
  final _routing = <String>{};

  /// Chats whose title the utility model is writing, so a first reply that
  /// finishes before the title from its message arrives doesn't ask again.
  final _titling = <String>{};

  /// The first reply of a chat in [_titling], for a retry from it should the
  /// title from its message not come.
  final _titleReplies = <String, String>{};

  /// Whether the router picks the next message's tier when none is picked
  /// (§7.2): a new chat's first, until the router has answered.
  bool get routable =>
      (_utility?.autoRoute ?? false) &&
      !debug.dummyMode &&
      (currentChatId == null || _routing.contains(currentChatId));

  /// Whether the current chat is sent and waiting on the router for its tier.
  bool get routing => _routing.contains(currentChatId);

  /// The user's slash commands (§9.2).
  var commands = const <GaiaCommand>[];

  /// Each CLI account's own `/` commands (GAIA_NATIVE_COMMANDS.md §3), by
  /// adapter and account; null while they're being read.
  final _natives = <String, List<GaiaNativeCommand>?>{};

  /// The `/` commands the next message's CLI runs itself; null while they're
  /// being read, empty for a CLI without any.
  List<GaiaNativeCommand>? get nativeCommands {
    final agent = agentFor(nextTier);
    if (agent == null) return const [];
    final runner = _runners[agent.adapter];
    if (runner is! GaiaNativeCommander) return const [];
    final commander = runner as GaiaNativeCommander;
    final account = currentAccount(agent.adapter);
    final key = '${agent.adapter}/${account.key}';
    if (_natives.containsKey(key)) return _natives[key];
    _natives[key] = null;
    unawaited(
      commander
          .nativeCommands(account)
          .catchError((Object error) {
            debugPrint('[gaia] CLI commands not read: $error');
            return const <GaiaNativeCommand>[];
          })
          .then((natives) {
            _natives[key] = natives;
            // Asked again in a while, if the CLI couldn't say.
            if (natives.isEmpty) {
              Timer(const Duration(minutes: 1), () => _natives.remove(key));
            }
            notifyListeners();
          }),
    );
    return null;
  }

  /// Rebound keys (§9.1), by `GaiaKeybind` name.
  var keybinds = const <String, String>{};

  /// Null for a new chat not yet sent.
  String? currentChatId;
  final _messages = <String, List<GaiaMessage>>{};

  /// How each routine item's turn ended, by chat, for [_sendItem]: the
  /// chat's messages may be dropped from [_messages] by then (BUG-442).
  final _itemEnded = <String, ({GaiaMessageStatus status, String? error})>{};

  /// What the content is laid out for; [GaiaWindow.show] says when it
  /// changes.
  var layout = GaiaMode.small;

  /// Each CLI's version by adapter, once read; null when not installed.
  var cliVersions = <String, GaiaCliVersion?>{};
  var cliChecked = false;

  /// Adapters whose CLI printed output Gaia couldn't parse since its version
  /// was last read: the header's untested-CLI chip shows only for these, as
  /// an untested version that parses is no cause for it.
  var unreadableClis = <String>{};

  /// Connects to a host, or throws: [connectivity]'s probe. Null, as in
  /// tests, for no probing at all.
  final Future<void> Function(String host)? _reach;

  /// Whether the next tier's CLI can reach its API, for the header's
  /// offline icon. Probed by the companion itself: the main instance's own
  /// check asks after Firestore, and pauses while Voyager is in the
  /// background, which is where it is whenever Gaia is up.
  ConnectivityStatusController? get connectivity => _connectivity;
  ConnectivityStatusController? _connectivity;
  String? _probedHost;

  /// Starts [connectivity] over whenever the next tier's CLI talks to
  /// another host, so one host's answer never shows under another CLI's
  /// name. Paced by [onScreen]: the companion's app lifecycle doesn't say
  /// whether a window or floater is showing.
  void _followProbedHost() {
    final reach = _reach;
    if (reach == null) return;
    final host = kGaiaClis[agentFor(nextTier)?.adapter]?.apiHost;
    if (host == _probedHost) return;
    _probedHost = host;
    _connectivity?.dispose();
    _connectivity = host == null
        ? null
        : ConnectivityStatusController(
            probe: () => reach(host),
            visible: onScreen,
          );
  }

  /// Runs still going while an update or quit waits on them (§3.2); null
  /// when nothing is draining.
  int? draining;

  /// The user chose to wait for [draining]'s runs rather than cancel them.
  var drainWaiting = false;

  /// The drain's Cancel stopped the runs: their replies are `interrupted`.
  var _drainCancelled = false;

  final _stopping = <String>{};

  /// Each running chat's tools for its turn.
  final _turnTools = <String, GaiaChatTools>{};

  /// A send still attaching its images, picking its tier or taking its
  /// lease, by chat: no run to stop yet, so a stop takes the send back.
  final _cancelSend = <String, void Function()>{};
  final _running = <String>{};

  /// Each running chat's session, as its turn named it: what a side
  /// question asked mid-reply forks inside the reply (GAIA_BTW_HLD.md §5.1).
  final _liveSessions = <String, String>{};

  /// A stopped message still being taken back from its session (§9.6), by
  /// chat: run once the chat has stopped, and a send to it waits for it.
  final _takingBack = <String, Future<void>>{};

  /// Chats sent to while [_takingBack]: the stopped message isn't put back
  /// in the draft then.
  final _takeBackSuperseded = <String>{};
  final _lastPersist = <String, DateTime>{};

  /// Replies whose backend is retrying a failed model call, by message id,
  /// or side questions by theirs, with when the next attempt is due: shown
  /// under the reply until the next event comes. Not saved.
  final _retrying = <String, GaiaRetry>{};

  GaiaRetry? retryingOf(String messageId) => _retrying[messageId];

  /// Keeps [event] as [id]'s retry, or ends the one it had; true when that
  /// changed.
  bool _noteRetry(String id, GaiaAgentEvent event) {
    if (event is! GaiaRetrying) return _retrying.remove(id) != null;
    _retrying[id] = (
      retry: event,
      due: switch (event.delay) {
        final delay? => DateTime.now().add(delay),
        null => null,
      },
    );
    return true;
  }

  /// Replies and side questions whose text has had nothing new for
  /// [_waitAfter], by id, with when the last of it came: a model call that
  /// goes quiet partway says nothing until it picks up again. Not saved.
  final _waiting = <String, DateTime>{};
  final _waitTimers = <String, Timer>{};
  static const _waitAfter = Duration(seconds: 4);

  DateTime? waitingSince(String id) => _waiting[id];

  /// Times [id]'s wait afresh, its text having just changed, or ends it when
  /// it isn't [writing]. [changed] redraws it.
  void _noteWriting(
    String id, {
    required bool writing,
    required void Function() changed,
  }) {
    _waitTimers.remove(id)?.cancel();
    if (_waiting.remove(id) != null) changed();
    if (!writing) return;
    final at = DateTime.now();
    _waitTimers[id] = Timer(_waitAfter, () {
      _waitTimers.remove(id);
      _waiting[id] = at;
      changed();
    });
  }

  void _endWait(String id) {
    _waitTimers.remove(id)?.cancel();
    _waiting.remove(id);
  }

  /// Replies whose backend is compacting the session's context, by message
  /// id: shown under the reply until what follows the compaction shows, or
  /// the turn ends, so the line is replaced where it stood rather than
  /// leaving a gap. Not saved.
  /// With how many parts the reply had when the compaction started: the
  /// index of the part that takes its place.
  final _compacting = <String, int>{};

  bool compacting(String messageId) => _compacting.containsKey(messageId);

  /// Subagents running in a reply, by message id, then by their `Agent`
  /// call's id: the place in the reply of the activity part that call is
  /// in, and what the subagent is doing. Shown on that part's chip until
  /// the call's result comes. Not saved.
  final _subagents = <String, Map<String, _SubagentRun>>{};

  /// The subagents running from calls in [messageId]'s part [part].
  List<GaiaSubagentStatus> subagentsIn(String messageId, int part) => [
    for (final run in _subagents[messageId]?.values ?? const <_SubagentRun>[])
      if (run.part == part) run.status,
  ];

  /// Applies [event] to [messageId]'s running subagents: a step of one, a
  /// call's description, or results that end them. True when they changed.
  bool _subagentEvent(String messageId, GaiaAgentEvent event) {
    final runs = _subagents[messageId];
    if (runs == null) return false;
    switch (event) {
      case GaiaSubagentStep(:final parent, :final tool, :final detail):
        final run = runs[parent];
        if (run == null) return false;
        runs[parent] = (
          part: run.part,
          status: (task: run.status.task, tool: tool, detail: detail),
        );
        return true;
      case GaiaToolDetails(:final details):
        var changed = false;
        for (final MapEntry(key: id, value: task) in details.entries) {
          final run = runs[id];
          if (run == null) continue;
          runs[id] = (
            part: run.part,
            status: (
              task: task,
              tool: run.status.tool,
              detail: run.status.detail,
            ),
          );
          changed = true;
        }
        return changed;
      case GaiaToolFailures(:final finished):
        final before = runs.length;
        runs.removeWhere((id, _) => finished.contains(id));
        return runs.length != before;
      default:
        return false;
    }
  }

  /// For a reply whose compaction just ended, the index of the part that
  /// took its place, for its arrival to play as it first shows
  /// ([GaiaCompactArrival]). Kept a moment, not saved.
  final _compactArrivals = <String, int>{};

  int? compactArrival(String messageId) => _compactArrivals[messageId];

  void _compactEnded(String messageId, int at) {
    _compactArrivals[messageId] = at;
    Timer(const Duration(seconds: 1), () => _compactArrivals.remove(messageId));
  }

  /// Replies whose streamed text the backend took back as it asks again
  /// ([GaiaBlocksAbandoned]), with that text: shown faded under the reply,
  /// with a note, until the new try shows something. Not saved.
  final _cutOff = <String, String>{};

  bool cutOff(String messageId) => _cutOff.containsKey(messageId);

  /// The text [cutOff] took back, still readable while the backend retries.
  String? cutOffText(String messageId) => _cutOff[messageId];

  /// Each running turn's context so far ([GaiaContextUpdate]), by chat id:
  /// shown until the turn's reply says its own. Not saved.
  final _liveContext = <String, GaiaContextUpdate>{};

  /// Chats this device ran a turn in, each curated once it's been idle for
  /// [kGaiaCurateAfter] (§11).
  final _curateSoon = <String, Timer>{};

  GaiaChat? get currentChat =>
      chats.where((chat) => chat.id == currentChatId).firstOrNull;

  List<GaiaMessage> get messages =>
      currentChatId == null ? const [] : _messages[currentChatId] ?? const [];

  /// Whether [messages] is the current chat's, not empty while it loads.
  bool get messagesLoaded =>
      currentChatId == null || _messages.containsKey(currentChatId);

  /// The chat in view whose first prompt was sent from it, until another
  /// is viewed: opening a chat that holds only a prompt isn't a send.
  String? _sentFrom;

  /// A prompt was just sent from the empty chat in view, its only message.
  bool get justSent =>
      _sentFrom != null &&
      _sentFrom == currentChatId &&
      messages.length == 1 &&
      messages.first.role == GaiaMessageRole.user;

  /// The prompts run here that weren't sent from this window: the queue's,
  /// going by themselves, and a paired device's.
  final _sentAway = <String>{};

  /// Whether the prompt [messageId] ran here without being sent from here.
  bool sentAway(String messageId) => _sentAway.contains(messageId);

  bool isRunning(String chatId) => _running.contains(chatId);

  bool get currentRunning =>
      currentChatId != null && _running.contains(currentChatId);

  /// The cards tool calls are waiting on, in every chat (§10).
  final cards = GaiaCards();

  /// The options picked on each open question card, by card id.
  final _cardPicks = <String, Set<int>>{};

  /// The card the composer answers (§10.1): an open card on the current
  /// chat's latest reply that a tool call is waiting on, or an open
  /// question whose wait ran out, which is answered as the next message.
  /// Null for none.
  GaiaCardPart? get openCard {
    final last = messages.lastOrNull;
    if (last == null || last.role != GaiaMessageRole.assistant) return null;
    return last.parts.reversed
        .whereType<GaiaCardPart>()
        .where(
          (card) =>
              card.isOpen &&
              (cards.isWaiting(card.id) || card.kind == GaiaCardKind.question),
        )
        .firstOrNull;
  }

  Set<int> cardPicks(String cardId) => _cardPicks[cardId] ?? const {};

  /// Picks option [index] of question [card], or unpicks it: one of several
  /// on a multi-select card, the only one otherwise.
  void pickCardOption(GaiaCardPart card, int index) {
    if (!card.isOpen || index < 0 || index >= card.options.length) return;
    final picks = _cardPicks[card.id] ??= {};
    if (picks.contains(index)) {
      picks.remove(index);
    } else {
      if (!card.multiSelect) picks.clear();
      picks.add(index);
    }
    notifyListeners();
  }

  /// Answers question [card] with its picked options and [text]. Its tool
  /// call gets them; one no longer waiting gets them as the next message,
  /// and the card is marked answered. False when there's nothing to send.
  ///
  /// [remoteChat] is the card's chat when the phone answers it (§12.2):
  /// a late answer goes there, not to the chat in view.
  Future<bool> answerCard(
    GaiaCardPart card, {
    String text = '',
    String? remoteChat,
  }) async {
    final selected = [
      for (final index in cardPicks(card.id).toList()..sort())
        card.options[index].label,
    ];
    if (selected.isEmpty && text.trim().isEmpty) return false;
    final answer = {'selected': selected, 'text': text.trim()};
    if (cards.decide(card.id, GaiaCardState.accepted, answer)) {
      _cardPicks.remove(card.id);
      notifyListeners();
      return true;
    }
    // What send would give back: the card stays open, its picks kept.
    if (aborted ||
        draining != null ||
        (remoteChat == null ? currentRunning : _running.contains(remoteChat))) {
      return false;
    }
    _cardPicks.remove(card.id);
    await _decideStored(card.decided(GaiaCardState.accepted, answer));
    final reply = [
      'Re: ${card.question}',
      if (selected.isNotEmpty) selected.join(', '),
      if (text.trim().isNotEmpty) text.trim(),
    ].join('\n');
    if (remoteChat == null) {
      await send(reply);
      return true;
    }
    // The phone's command settles once the reply is under way, not when it
    // ends. Not sent, it isn't answered: the card opens again.
    var queued = false;
    final why = await _sendRemote(
      reply,
      chatId: remoteChat,
      onQueued: () => queued = true,
    );
    if (why == null || queued) return true;
    await _decideStored(card);
    throw GaiaPipeException(why);
  }

  /// Turns [card] down: a question dismissed, a permission denied with
  /// [message] saying why, if the user said, or a proposal turned down with
  /// [message] as the correction the agent re-proposes with (§10).
  void rejectCard(GaiaCardPart card, {String message = ''}) {
    _cardPicks.remove(card.id);
    final answer = {if (message.trim().isNotEmpty) 'message': message.trim()};
    // A question whose wait ran out has no call to tell: just its message.
    if (!cards.decide(card.id, GaiaCardState.rejected, answer) &&
        card.kind == GaiaCardKind.question) {
      unawaited(_decideStored(card.decided(GaiaCardState.rejected, answer)));
    }
    notifyListeners();
  }

  /// Allows the call permission [card] asks about.
  void allowCard(GaiaCardPart card) {
    cards.decide(card.id, GaiaCardState.accepted);
    notifyListeners();
  }

  /// Approves control [card]'s steps (§15.6): all that are left with [once],
  /// otherwise its next one. Gaia is in front to do it, and passes that on, so
  /// the main instance can bring the target window up.
  void approveControl(GaiaCardPart card, {required bool once}) {
    AllowSetForegroundWindow(_anyProcess);
    cards.decide(card.id, GaiaCardState.accepted, {'once': once});
    notifyListeners();
  }

  /// `ASFW_ANY`, which the win32 package has no name for.
  static const _anyProcess = 0xFFFFFFFF;

  /// The user's edits to each open proposal card's fields, by card id.
  final _proposalEdits = <String, Map<String, Object?>>{};

  /// What proposal [card]'s editor holds: the proposed fields, as the user
  /// has edited them.
  Map<String, Object?> proposalFields(GaiaCardPart card) =>
      _proposalEdits[card.id] ?? card.proposal!.fields;

  /// Sets field [key] of proposal [card]'s editor to [value].
  void editProposal(GaiaCardPart card, String key, Object? value) {
    if (!card.isOpen || !cards.isWaiting(card.id)) return;
    // A text field's listener fires on caret moves too.
    if (proposalFields(card)[key] == value) return;
    _proposalEdits[card.id] = {...proposalFields(card), key: value};
    notifyListeners();
  }

  /// Accepts proposal [card] with what its editor holds, issuing the
  /// approval token its commit needs (§10). False when the fields can't be
  /// committed as they are, or nothing waits on it. [asProposed] leaves out
  /// the edits made here, which the phone never showed (GA-005).
  bool acceptProposal(GaiaCardPart card, {bool asProposed = false}) {
    final fields = asProposed ? card.proposal!.fields : proposalFields(card);
    if (gaiaProposalProblem(card.proposal!, fields) != null) return false;
    if (!cards.decide(card.id, GaiaCardState.accepted, {
      'fields': fields,
      'token': gaiaApprovalToken(),
    })) {
      return false;
    }
    _proposalEdits.remove(card.id);
    notifyListeners();
    return true;
  }

  /// The proposal cards on the current chat's latest reply still waiting
  /// on the user, in the order they came: several in one turn stack (§10).
  List<GaiaCardPart> get openProposals {
    final last = messages.lastOrNull;
    if (last == null || last.role != GaiaMessageRole.assistant) return const [];
    return [
      for (final card in last.parts.whereType<GaiaCardPart>())
        if (card.kind == GaiaCardKind.proposal &&
            card.isOpen &&
            cards.isWaiting(card.id))
          card,
    ];
  }

  /// Accepts every open proposal that can be committed as it stands; the
  /// rest stay open. How many were accepted.
  int acceptAllProposals() {
    var accepted = 0;
    for (final card in openProposals) {
      if (acceptProposal(card)) accepted++;
    }
    return accepted;
  }

  /// The user's edits to each open memory card's text, by memory id.
  final _memoryEdits = <String, String>{};

  /// Each open memory card's topics as the main instance last said, by
  /// memory id, and the user's edits to them: its topics, and whether the
  /// new topic offered is taken (true) or dropped (false)
  /// (GAIA_MEMORY_TOPICS_HLD.md §3.2).
  final _filings = <String, GaiaMemoryFiling>{};
  final _filingAsked = <String>{};
  final _topicEdits = <String, List<GaiaTopicLine>>{};
  final _newTopicEdits = <String, bool>{};

  /// What memory card [memory] shows of its topics, with the user's edits;
  /// null until the main instance has said, which this asks it.
  ({List<GaiaTopicLine> topics, String? suggested, bool? newTopic})?
  memoryFiling(GaiaMemoryPart memory) {
    final id = memory.memoryId;
    final filing = _filings[id];
    if (filing == null) {
      if (memory.isOpen && _filingAsked.add(id)) {
        unawaited(_askFiling(id));
      }
      return null;
    }
    return (
      topics: _topicEdits[id] ?? filing.topics,
      suggested: filing.suggested,
      newTopic: _newTopicEdits[id],
    );
  }

  Future<void> _askFiling(String memoryId) async {
    try {
      final filing = await _pipe.request('memoryFiling', {
        'memoryId': memoryId,
      });
      if (filing == null) return;
      _filings[memoryId] = gaiaMemoryFilingFromJson(filing);
      notifyListeners();
    } on GaiaPipeException catch (error) {
      // Not asked again: the card rebuilds with every controller change,
      // and a refusal (no memory store) usually lasts.
      debugPrint('[gaia] memory card topics: $error');
    }
  }

  /// Every memory topic, for a memory card's topic menu (§3.2); empty when
  /// the main instance can't say.
  Future<List<GaiaTopicLine>> memoryTopics() async {
    try {
      return gaiaTopicLinesFromJson(await _pipe.request('memoryTopics'));
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] memory topics: $error');
      return const [];
    }
  }

  /// Memory card [memory]'s topics edited to [topics] before Remember.
  void editMemoryTopics(GaiaMemoryPart memory, List<GaiaTopicLine> topics) {
    if (!memory.isOpen) return;
    _topicEdits[memory.memoryId] = topics;
    notifyListeners();
  }

  /// The new topic offered on memory card [memory] taken ([take] true),
  /// dropped (false), or left for later (null) as it's remembered.
  void takeNewTopic(GaiaMemoryPart memory, bool? take) {
    if (!memory.isOpen) return;
    take == null
        ? _newTopicEdits.remove(memory.memoryId)
        : _newTopicEdits[memory.memoryId] = take;
    notifyListeners();
  }

  /// Where the utility model would file each of [memories], for the Gaia
  /// page's Sort these (GAIA_MEMORY_TOPICS_HLD.md §6): placements by memory
  /// id, applied only once the user accepts them; null when it couldn't
  /// say.
  Future<Map<String, Object?>?> _sort(
    List<({String id, String text})> memories,
  ) async {
    final utility = _utility;
    if (utility == null || memories.isEmpty) return null;
    final placements = await utility.placeMany(
      memories,
      gaiaTopicLinesFromJson(await _pipe.request('memoryTopics')),
      pending: await _pendingTopics(),
    );
    return placements == null
        ? null
        : {
            for (final MapEntry(:key, :value) in placements.entries)
              key: gaiaPlacementToJson(value),
          };
  }

  /// The new topics offered and not made yet, Sort these' own with them,
  /// for the utility model to offer again (GAIA_MEMORY_TOPICS_HLD.md §5).
  Future<List<GaiaSuggestedTopic>> _pendingTopics() async => [
    for (final offer
        in await _pipe.request('pendingTopics', {
                  'also': [
                    for (final placement in memorySorted.values)
                      if (placement.suggested case final offer?)
                        gaiaSuggestedTopicToJson(offer),
                  ],
                })
                as List? ??
            const [])
      ?gaiaSuggestedTopicFromJson(offer),
  ];

  /// Memory [memoryId], saying [text], filed by the utility model
  /// (GAIA_MEMORY_TOPICS_HLD.md §5): `/remember`, `memory_propose` with no
  /// topics named, and the Gaia page's Suggest. True once it's in a topic
  /// or offered one, false when it's placed with neither, null when it
  /// couldn't be placed. A [proposal] the user decided first is left as
  /// they filed it.
  Future<bool?> _place(
    String memoryId,
    String text, {
    bool proposal = false,
  }) async {
    final utility = _utility;
    if (utility == null) return null;
    try {
      final placement = await utility.place(
        text,
        gaiaTopicLinesFromJson(await _pipe.request('memoryTopics')),
        pending: await _pendingTopics(),
      );
      if (placement == null) return null;
      return await _placed(memoryId, placement, proposal: proposal);
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] memory placement: $error');
      return null;
    }
  }

  /// [placement] applied to memory [memoryId], as [_place] does; the save
  /// check's (GAIA_MEMORY_TOPICS_HLD.md §27.3) needs no call of its own.
  Future<bool?> _placed(
    String memoryId,
    GaiaPlacement placement, {
    bool proposal = false,
  }) async {
    try {
      final filing = await _pipe.request('placedMemory', {
        'memoryId': memoryId,
        'placement': gaiaPlacementToJson(placement),
        if (proposal) 'proposal': true,
      });
      if (filing == null) return null;
      final placed = gaiaMemoryFilingFromJson(filing);
      // A card showing it shows where it went.
      if (_filingAsked.contains(memoryId)) {
        // Topics edited on the card before it landed keep the ones it adds.
        if (_topicEdits[memoryId] case final edits?) {
          final before = {
            for (final topic in _filings[memoryId]?.topics ?? const [])
              topic.id,
          };
          _topicEdits[memoryId] = [
            ...edits,
            for (final topic in placed.topics)
              if (!before.contains(topic.id) &&
                  !edits.any((edit) => edit.id == topic.id))
                topic,
          ];
        }
        _filings[memoryId] = placed;
        notifyListeners();
      }
      return placed.topics.isNotEmpty || placed.suggested != null;
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] memory placement: $error');
      return null;
    }
  }

  /// The save check for new memory [text] (GAIA_MEMORY_TOPICS_HLD.md
  /// §27.3): the active memories nearest it, then one utility call saying
  /// whether it's new, said already, or an update, and with [place], where
  /// it's filed. Null with nothing near, or when the call failed: it's
  /// saved as it would be with no check. [byUser] for `/remember`.
  Future<GaiaSaveCheck?> _saveCheck(
    String text, {
    bool place = false,
    bool byUser = false,
  }) async {
    final utility = _utility;
    if (utility == null) return null;
    try {
      final near = [
        for (final memory
            in (await _pipe.request('memoryNear', {
                      'text': text,
                      if (byUser) 'byUser': true,
                    }))
                    as List? ??
                const [])
          if (memory case {'id': final String id, 'text': final String text})
            (id: id, text: text),
      ];
      if (near.isEmpty) return null;
      return await utility.check(
        text,
        near,
        topics: place
            ? gaiaTopicLinesFromJson(await _pipe.request('memoryTopics'))
            : null,
        pending: place ? await _pendingTopics() : const [],
      );
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] memory save check: $error');
      return null;
    }
  }

  /// "Update this?" accepted from the inbox (GAIA_MEMORY_TOPICS_HLD.md
  /// §27.3): proposal [id]'s text written into the memory it updates, and
  /// the proposal gone. Both as they were, to put back on Undo. Throws a
  /// [GaiaPipeException] saying why it couldn't.
  Future<List<GaiaMemory>> updateMemory(String id) async => [
    for (final memory
        in await writeMemories('updateMemory', {'memoryId': id}) as List)
      gaiaMemoryFromJson(memory! as Map),
  ];

  /// The memory cards whose answer is on its way to the host, by memory id.
  final _decidingMemories = <String>{};

  /// What memory card [memory]'s editor holds.
  String memoryText(GaiaMemoryPart memory) =>
      _memoryEdits[memory.memoryId] ?? memory.text;

  void editMemory(GaiaMemoryPart memory, String text) {
    if (!memory.isOpen || memoryText(memory) == text) return;
    _memoryEdits[memory.memoryId] = text;
  }

  /// Remembers memory card [memory] as its editor holds it ([accept]), or
  /// dismisses it; the main instance writes the outcome to its card in
  /// [message]'s chat: no tool call waits on it (§11). One the inbox decided
  /// first shows as it was decided there. True when this dismissed it, which
  /// [restoreMemory] undoes. With [pin], a remembered one is pinned too
  /// (GAIA_MEMORY_TOPICS_HLD.md §3.3).
  Future<bool> decideMemory(
    GaiaMessage message,
    GaiaMemoryPart memory, {
    required bool accept,
    bool pin = false,
  }) async {
    // A second press before the first is answered is dropped.
    if (!_decidingMemories.add(memory.memoryId)) return false;
    final Map<Object?, Object?> decided;
    try {
      decided =
          (await _pipe.request('decideMemory', {
                'memoryId': memory.memoryId,
                'chatId': message.chatId,
                'accept': accept,
                'text': memoryText(memory),
                if (pin) 'pin': true,
                if (_topicEdits[memory.memoryId] case final topics?)
                  'topicIds': [for (final topic in topics) topic.id],
                'newTopic': ?_newTopicEdits[memory.memoryId],
              }))!
              as Map;
    } on GaiaPipeException catch (error) {
      _toasts.add((
        chatId: '',
        title: "Couldn't save that memory",
        body: error.message,
        error: true,
        question: false,
      ));
      return false;
    } finally {
      _decidingMemories.remove(memory.memoryId);
    }
    _memoryEdits.remove(memory.memoryId);
    _topicEdits.remove(memory.memoryId);
    _newTopicEdits.remove(memory.memoryId);
    _filings.remove(memory.memoryId);
    _filingAsked.remove(memory.memoryId);
    if (decided['pinFailed'] case final String why) {
      _note('Remembered, not pinned', why, error: true);
    }
    final state = GaiaCardState.values.byName(decided['state']! as String);
    _showMemoryCard(message, memory, state, decided['text']! as String);
    return !accept && state == GaiaCardState.rejected;
  }

  /// "Update this?" from memory card [memory] (GAIA_MEMORY_TOPICS_HLD.md
  /// §27.3): its edit saved, then the memory it updates takes its text, and
  /// the card says so. How to undo it; null when it was refused, which a
  /// toast says (a pin over the budget, the memory gone).
  Future<Future<void> Function()?> updateMemoryCard(
    GaiaMessage message,
    GaiaMemoryPart memory,
  ) async {
    if (!_decidingMemories.add(memory.memoryId)) return null;
    final text = memoryText(memory).trim();
    final List<GaiaMemory> was;
    try {
      if (text != memory.text) {
        await _pipe.request('editMemory', {
          'memoryId': memory.memoryId,
          'text': text,
        });
      }
      was = await updateMemory(memory.memoryId);
    } on GaiaPipeException catch (error) {
      _note("Couldn't update that memory", error.message, error: true);
      return null;
    } finally {
      _decidingMemories.remove(memory.memoryId);
    }
    _memoryEdits.remove(memory.memoryId);
    _topicEdits.remove(memory.memoryId);
    _newTopicEdits.remove(memory.memoryId);
    _filings.remove(memory.memoryId);
    _filingAsked.remove(memory.memoryId);
    _showMemoryCard(
      message,
      memory,
      GaiaCardState.accepted,
      text,
      updated: true,
    );
    return () async {
      try {
        await revertMemories(memories: was);
      } on GaiaPipeException catch (error) {
        _note("Couldn't undo it", error.message, error: true);
        return;
      }
      _showMemoryCard(message, memory, GaiaCardState.open, text);
    };
  }

  /// Memory [id] shown in the settings panel's Memories tab, from the recall
  /// chip (GAIA_SETTINGS_HLD.md §2.1): in the Gaia window, from a floater.
  Future<void> openMemory(String id) async {
    revealMemoryId = id;
    // The list shows it, not a review in progress.
    closeAsk();
    review = null;
    // The list last read may be from before [id] was remembered: then the
    // tab waits for a fresh one to look for it in. One that has it shows
    // at once, and is read again behind it.
    if (memoryList?.memories.every((memory) => memory.id != id) ?? false) {
      memoryList = null;
    }
    await openPanel(tab: GaiaPanelTab.memories);
  }

  /// Revision card [revision] in [message] applied as [text] says, with the
  /// topic changes [topics] kept (all it offers when null), or dismissed
  /// (GAIA_SETTINGS_HLD.md §7.4, §7.5): the memory changed, and the card
  /// saying so. False, with a toast saying why, for one refused.
  Future<bool> decideRevision(
    GaiaMessage message,
    GaiaRevisionPart revision, {
    required bool accept,
    String? text,
    List<GaiaTopicChange>? topics,
  }) async {
    try {
      await reviseMemory(
        message,
        revision,
        accept: accept,
        text: text,
        topics: topics,
      );
    } on GaiaPipeException catch (error) {
      _note(
        accept ? 'Not applied' : 'Not dismissed',
        error.message,
        error: true,
      );
      return false;
    }
    _revisionEdits.remove(revision.id);
    return true;
  }

  /// [decideRevision]'s write, throwing a [GaiaPipeException] for one
  /// refused, for the review's R (§7.5). The topics it made, to delete on
  /// undo.
  Future<List<String>> reviseMemory(
    GaiaMessage message,
    GaiaRevisionPart revision, {
    required bool accept,
    String? text,
    List<GaiaTopicChange>? topics,
  }) async {
    final said = (text ?? revision.text).trim();
    final kept = topics ?? revision.topics;
    final answer =
        ((await _pipe.request('reviseMemory', {
              'chatId': message.chatId,
              'cardId': revision.id,
              'memoryId': revision.memoryId,
              'text': said,
              'topics': [for (final change in kept) change.toJson()],
              'accept': accept,
            })
            as Map?) ??
        const {});
    final skipped = (answer['skipped'] as List? ?? const []).cast<String>();
    if (skipped.isNotEmpty) {
      _note(
        'Partly applied',
        '${skipped.join(', ')} ${skipped.length == 1 ? 'is' : 'are'} gone '
            'since Gaia offered it; the rest was applied.',
        error: true,
      );
    }
    _showRevision(
      message,
      revision.decided(
        accept ? GaiaCardState.accepted : GaiaCardState.rejected,
        text: said,
        topics: accept
            ? [
                for (final change in kept)
                  if (!skipped.contains(change.path)) change,
              ]
            : null,
      ),
    );
    // The card above an Ask Gaia chat says it at once.
    if (accept && memoryList != null) await _loadMemories();
    return (answer['made'] as List? ?? const []).cast<String>();
  }

  /// Topic move card [move] in [message] applied or dismissed: the topic
  /// moved, and the card saying so. False, with a toast saying why, for one
  /// refused.
  Future<bool> decideTopicMove(
    GaiaMessage message,
    GaiaTopicMovePart move, {
    required bool accept,
  }) async {
    try {
      await _pipe.request('moveTopicCard', {
        'chatId': message.chatId,
        'cardId': move.id,
        'topicId': move.topicId,
        'parentId': move.parentId,
        'from': move.from,
        'accept': accept,
      });
    } on GaiaPipeException catch (error) {
      _note(accept ? 'Not moved' : 'Not dismissed', error.message, error: true);
      return false;
    }
    final decided = move.decided(
      accept ? GaiaCardState.accepted : GaiaCardState.rejected,
    );
    final shown = _shown(message);
    if (shown != null) {
      _replace(
        shown,
        shown.copyWith(
          parts: [
            for (final p in shown.parts)
              p is GaiaTopicMovePart && p.id == move.id ? decided : p,
          ],
          bumpVersion: false,
          touch: false,
        ),
      );
    }
    if (accept && memoryList != null) await _loadMemories();
    return true;
  }

  /// Revision card [revision] in [message] open again as offered: the
  /// review's undo of R (§7.5).
  Future<void> reopenRevision(
    GaiaMessage message,
    GaiaRevisionPart revision,
  ) async {
    await _pipe.request('reopenRevision', {
      'chatId': message.chatId,
      'cardId': revision.id,
      'text': revision.text,
      'topics': [for (final change in revision.topics) change.toJson()],
    });
    _showRevision(message, revision);
  }

  /// [revision] in place of the card of its id in [message] as shown.
  void _showRevision(GaiaMessage message, GaiaRevisionPart revision) {
    final shown = _shown(message);
    if (shown == null) return;
    _replace(
      shown,
      shown.copyWith(
        parts: [
          for (final p in shown.parts)
            p is GaiaRevisionPart && p.id == revision.id ? revision : p,
        ],
        bumpVersion: false,
        touch: false,
      ),
    );
  }

  /// The latest open revision card for memory [memoryId] in its Ask Gaia
  /// chat, with its message, for the review's R (§7.5); null for none.
  (GaiaMessage, GaiaRevisionPart)? openRevision(String memoryId) {
    final chatId = _askChats[memoryId];
    for (final message
        in (_messages[chatId] ?? const <GaiaMessage>[]).reversed) {
      for (final part in message.parts.reversed) {
        if (part is GaiaRevisionPart &&
            part.isOpen &&
            part.memoryId == memoryId) {
          return (message, part);
        }
      }
    }
    return null;
  }

  /// The user's edits to each open revision card, by card id: its text and
  /// the topic changes kept.
  final _revisionEdits = <String, (String, List<GaiaTopicChange>)>{};

  /// Sets what [revision]'s Apply would save, for [applyOpenRevision].
  void editRevision(
    GaiaRevisionPart revision,
    String text,
    List<GaiaTopicChange> topics,
  ) => _revisionEdits[revision.id] = (text, topics);

  /// Drops [revision]'s edits once its card is gone: a card built again
  /// starts from the offer, so the send keybind applies what it shows.
  void forgetRevisionEdit(GaiaRevisionPart revision) =>
      _revisionEdits.remove(revision.id);

  /// The send keybind with an empty draft in an Ask Gaia chat: its latest
  /// open revision card applied as its editor has it, as its Apply would.
  /// False with none, or when its Apply is off.
  bool applyOpenRevision() {
    final memoryId = asking;
    if (memoryId == null) return false;
    final (message, revision) = openRevision(memoryId) ?? (null, null);
    if (message == null || revision == null) return false;
    final (text, topics) =
        _revisionEdits[revision.id] ?? (revision.text, revision.topics);
    // GaiaRevisionCard's Apply: off with no text, or with every change of a
    // topics-only card left out.
    if (text.trim().isEmpty ||
        (revision.text == revision.was &&
            revision.topics.isNotEmpty &&
            topics.isEmpty)) {
      return false;
    }
    unawaited(
      decideRevision(
        message,
        revision,
        accept: true,
        text: text.trim(),
        topics: topics,
      ),
    );
    return true;
  }

  /// The memory whose Ask Gaia chat the settings panel shows
  /// (GAIA_SETTINGS_HLD.md §7), the current chat while it does; null when
  /// none is showing.
  String? asking;

  /// Each memory's Ask Gaia chat this run, by memory id (§7.1): one per
  /// memory, so "this" is always the card in front.
  final _askChats = <String, String>{};

  /// What each Ask Gaia chat is about, by its chat id: its first message
  /// carries it (§7.3).
  final _askRefs = <String, GaiaMemoryRefPart>{};

  /// The chat in view before Ask Gaia, back once it closes.
  String? _askReturn;

  /// [memory]'s Ask Gaia chat shown as the current chat, made for it if it
  /// has none yet: not saved until its first message is sent, then archived
  /// from the start (§7.2). The chat in view is back once it closes.
  void askAbout(GaiaMemory memory) {
    if (asking == memory.id) return;
    // The source chat's place: the chat to come back to is from before it.
    if (showingSource != null) closeAsk();
    if (asking == null) _askReturn = currentChatId;
    final chatId = _askChats[memory.id] ??= _uuid.v4();
    if (_chat(chatId) == null) {
      _askRefs[chatId] = _memoryRef(memory);
      _messages.putIfAbsent(chatId, () => []);
    }
    asking = memory.id;
    _viewChat(chatId);
    notifyListeners();
    if (!_messages.containsKey(chatId)) unawaited(_load(chatId));
    SchedulerBinding.instance.addPostFrameCallback((_) => focusComposer());
  }

  /// [memory] as an Ask Gaia chat's first message carries it (§7.3).
  GaiaMemoryRefPart _memoryRef(GaiaMemory memory) {
    final tree = GaiaTopicTree(memoryList?.topics ?? const []);
    return GaiaMemoryRefPart(
      memoryId: memory.id,
      text: memory.text,
      topics: [
        for (final id in memory.topicIds)
          if (tree.path(id) case final path when path.isNotEmpty)
            path.join(' › '),
      ],
      status: memory.status,
      pinned: memory.pinned,
    );
  }

  /// What a session joining Ask Gaia chat [chatId] is told the chat is
  /// about (§7.3), outside the transcript, where a one-line mention left the
  /// agent unsure what "this" was: the memory as it is now when the list
  /// has it, since a rewrite may have been applied. Null for another chat.
  GaiaMemoryRefPart? _joiningAbout(String chatId) {
    final ref = (_messages[chatId] ?? const <GaiaMessage>[])
        .expand((message) => message.parts)
        .whereType<GaiaMemoryRefPart>()
        .firstOrNull;
    if (ref == null) return null;
    final memory = memoryList?.memories.firstWhereOrNull(
      (memory) => memory.id == ref.memoryId,
    );
    return memory == null ? ref : _memoryRef(memory);
  }

  /// The chat a review card came from, shown read-only in the Ask Gaia
  /// chat's place (GAIA_SETTINGS_HLD.md §6.2), the current chat while it is;
  /// null when none is.
  String? showingSource;

  /// [memory]'s source chat shown as [showingSource], in place of any Ask
  /// Gaia chat, scrolled to where [memory] came from. The chat in view
  /// before either is back once it closes ([closeAsk]).
  Future<void> showSource(GaiaMemory memory) async {
    final chatId = memory.sourceChatId!;
    if (showingSource == chatId) return;
    closeAsk();
    _askReturn = currentChatId;
    showingSource = chatId;
    _viewChat(chatId);
    notifyListeners();
    if (!_messages.containsKey(chatId)) {
      try {
        await _load(chatId);
      } on GaiaPipeException catch (error) {
        debugPrint('[gaia] source chat not loaded: $error');
        if (showingSource == chatId) closeAsk();
        return;
      }
    }
    // Set after viewing it, which forgets any earlier one.
    if (showingSource != chatId) return;
    revealing = _sourceMessage(chatId, memory);
    notifyListeners();
  }

  /// The message in [chatId] that [memory] came from: the one with its memory
  /// card, or for one offered without a card (the curator, /remember), the
  /// last from before it was made.
  String? _sourceMessage(String chatId, GaiaMemory memory) {
    final messages = _messages[chatId] ?? const <GaiaMessage>[];
    return messages
            .lastWhereOrNull(
              (message) => message.parts.any(
                (part) => part is GaiaMemoryPart && part.memoryId == memory.id,
              ),
            )
            ?.id ??
        messages
            .lastWhereOrNull(
              (message) => !message.createdAt.isAfter(memory.createdAt),
            )
            ?.id;
  }

  /// The Ask Gaia chat or [showingSource] hidden, the chat that was in view
  /// back. [dismiss]ed (Esc in its composer), an Ask Gaia chat's card in the
  /// review doesn't bring it back.
  void closeAsk({bool dismiss = false}) {
    final memoryId = asking;
    if (memoryId == null && showingSource == null) return;
    asking = null;
    showingSource = null;
    _viewChat(_askReturn);
    _askReturn = null;
    if (dismiss && memoryId != null) review?.dismissAsk(memoryId);
    notifyListeners();
  }

  /// The memory the Ask Gaia chat in view is about, while nothing has been
  /// sent in it: the composer's chip.
  GaiaMemoryRefPart? get draftAbout =>
      currentChat == null ? _askRefs[currentChatId] : null;

  /// Memory card [memory], dismissed from its card, open again in [message]
  /// and the memory inbox. Nothing when it's been decided otherwise since.
  Future<void> restoreMemory(GaiaMessage message, GaiaMemoryPart memory) async {
    final Object? restored;
    try {
      restored = await _pipe.request('restoreMemory', {
        'memoryId': memory.memoryId,
        'chatId': message.chatId,
      });
    } on GaiaPipeException catch (error) {
      _note("Couldn't undo that", error.message, error: true);
      return;
    }
    if (restored case {'text': final String text}) {
      _showMemoryCard(message, memory, GaiaCardState.open, text);
    }
  }

  /// Memory card [memory] in [message] shown as [state] with [text], as the
  /// main instance stored it: a streaming reply's run keeps it so
  /// ([_keepChecks]), and its writes don't change what's stored.
  void _showMemoryCard(
    GaiaMessage message,
    GaiaMemoryPart memory,
    GaiaCardState state,
    String text, {
    bool updated = false,
  }) {
    final shown = _shown(message);
    if (shown == null) return;
    final part = memory.decided(state, text: text, updated: updated);
    _replace(
      shown,
      shown.copyWith(
        parts: [
          for (final p in shown.parts)
            p is GaiaMemoryPart && p.memoryId == memory.memoryId ? part : p,
        ],
        bumpVersion: false,
        touch: false,
      ),
    );
  }

  /// [card] decided with no tool call waiting: written to its message.
  Future<void> _decideStored(GaiaCardPart card) async {
    for (final list in _messages.values) {
      for (final message in list) {
        if (!message.parts.any((p) => p is GaiaCardPart && p.id == card.id)) {
          continue;
        }
        await _persist(
          _replace(
            message,
            message.copyWith(
              parts: [
                for (final part in message.parts)
                  part is GaiaCardPart && part.id == card.id ? card : part,
              ],
            ),
          ),
        );
        return;
      }
    }
  }

  Future<void> start() async {
    await _window.init();
    void applyCapturable() => _window.setCapturable(debug.allowScreenshots);
    applyCapturable();
    debug.addListener(applyCapturable);
    draft.addListener(_followImageTokens);
    draft.addListener(_draftsChanged);
    addListener(_draftsChanged);
    addListener(_followProbedHost);
    _followProbedHost();
    focused.addListener(() {
      if (!focused.value) _sendMeteors();
    });
    panel.addListener(_syncStatusWatch);
    onScreen.addListener(_syncStatusWatch);
    onScreen.addListener(_showTidyToast);
    _pipe
      ..onEvent = _onEvent
      ..onRequest = _onRequest
      ..onConnected = () {
        unawaited(_onConnected());
      }
      // The main instance is gone, let go of this companion, or never
      // answered: a companion never outlives it.
      ..onDisconnected = () {
        _scripted.killAll();
        unawaited(_killAll().whenComplete(() => _exit(0)));
      };
    if (!await _pipe.connect()) return _exit(0);
    unawaited(_checkCli());
  }

  Future<void> _onConnected() async {
    final hello = (await _pipe.request('hello'))! as Map;
    aborted = hello['aborted'] == true;
    accent.value = hello['accent']! as int;
    if (hello['text'] case final Map json) {
      textSettings.value = GaiaTextSettings.fromJson(json.cast());
    }
    _deviceId = hello['deviceId']! as String;
    if (hello['tokens'] case final List rows) {
      tokens.value = _tokenRows(rows);
    }
    if (hello['stats'] case final Map json) {
      stats.value = GaiaStats.fromJson(json);
    }
    inboxCount = hello['inbox'] as int? ?? 0;
    await _applySettings((hello['settings']! as Map).cast<String, Object?>());
    if (_usageSources.isNotEmpty) {
      _usageTimer ??= Timer.periodic(_usageEvery, (_) {
        _usageSources.keys.expand(accountsFor).forEach(_readUsage);
      });
    }
    await _refresh();
    unawaited(_pruneToolResults());
    await _loadDrafts();
    unawaited(_loadQueue());
    unawaited(_curateMissed());
    unawaited(loadRoutines());
    _syncStatusWatch();
  }

  Future<void> _checkCli() async {
    cliVersions = {
      for (final MapEntry(:key, :value) in _cliVersions.entries)
        key: await value(),
    };
    cliChecked = true;
    notifyListeners();
    _readMissingUsage();
  }

  /// [adapter]'s CLI version read again as a message runs on it, so one
  /// updated while Gaia runs shows the untested chip from then on. A read
  /// that finds nothing is ignored: an update swapping the file out says
  /// nothing of whether the CLI is there.
  Future<void> _recheckCli(String adapter) async {
    final read = _cliVersions[adapter];
    if (read == null || !cliChecked) return;
    final marked = unreadableClis;
    final version = await read();
    if (version == null || version == cliVersions[adapter]) return;
    cliVersions = {...cliVersions, adapter: version};
    // Only a mark from before the read: one set since is this version's.
    if (identical(unreadableClis, marked)) {
      unreadableClis = {...unreadableClis}..remove(adapter);
    }
    notifyListeners();
  }

  /// Each account's login by [GaiaAccount.key], as the Setup tab last
  /// checked it; absent until its check is back.
  final accountChecks = <String, GaiaAccountCheck>{};

  /// Whether the Setup tab's checks are running.
  var checkingSetup = false;
  final Future<GaiaAccountCheck> Function(GaiaAccount account) _checkAccount;

  static Future<GaiaAccountCheck> _probeAccount(GaiaAccount account) async {
    if (account.adapter == kGaiaCodexAdapter) {
      final setup = await probeCodex(account);
      return (
        loggedIn: setup.loggedIn,
        email: null,
        sandboxReady: setup.sandboxReady,
      );
    }
    final setup = await probeClaudeCode(configDir: account.dir);
    return (loggedIn: setup.loggedIn, email: setup.email, sandboxReady: null);
  }

  /// The Setup tab's checks (GAIA_SETTINGS_HLD.md §4), run here since the
  /// companion runs the CLIs: each CLI's version, then each account's
  /// login. A login found where the last usage read was signed out reads
  /// the usage again, which would otherwise stand until the next read.
  Future<void> checkSetup() async {
    if (checkingSetup) return;
    checkingSetup = true;
    notifyListeners();
    try {
      await _checkCli();
      await _checkAccounts((_) => true);
      // Accounts added while that ran, which _applySettings left to it.
      await _checkAccounts(
        (account) => !accountChecks.containsKey(account.key),
      );
    } finally {
      checkingSetup = false;
      notifyListeners();
    }
  }

  /// The logins of every installed CLI's accounts that [which] picks.
  Future<void> _checkAccounts(bool Function(GaiaAccount account) which) =>
      Future.wait([
        for (final adapter in _cliVersions.keys)
          if (cliVersions[adapter] != null)
            for (final account in accountsFor(adapter))
              if (which(account))
                _checkAccount(account).then((check) {
                  accountChecks[account.key] = check;
                  notifyListeners();
                  if (check.loggedIn == true &&
                      usageHealth[account.key] == GaiaUsageHealth.signedOut) {
                    unawaited(_readUsage(account));
                  }
                }),
      ]);

  /// Sets up Codex's Windows sandbox for [account]'s home in Gaia, which
  /// Windows asks the user to approve, then checks it again.
  Future<void> setUpCodexSandbox(GaiaAccount account) async {
    if (!settingUpSandbox.add(account.key)) return;
    notifyListeners();
    try {
      await codex.setUpCodexSandbox(
        codexHome: p.join(await codex.gaiaCodexHomesRoot(), account.id),
        loginHome: codex.codexLoginHome(account),
      );
      accountChecks[account.key] = await _checkAccount(account);
    } finally {
      settingUpSandbox.remove(account.key);
      notifyListeners();
    }
  }

  /// Accounts whose sandbox [setUpCodexSandbox] is setting up now.
  final settingUpSandbox = <String>{};

  Future<void> _applySettings(Map<String, Object?> settings) async {
    this.settings = settings;
    _notifyOnDone = settings['notifyOnDone'] != false;
    _utility?.apply(settings);
    agents = gaiaAgentsFromJson(settings['agents']);
    tiers = gaiaTiersFromJson(settings['tiers']);
    lastTier = gaiaTierFromName(settings['lastTier']) ?? GaiaTier.standard;
    defaultTier = gaiaTierFromName(settings['defaultTier']);
    commands = gaiaCommandsFromJson(settings['commands']);
    keybinds = gaiaKeybindsFromJson(settings['keybinds']);
    _claudeConfigDir = settings['claudeConfigDir'] as String? ?? '';
    accounts = gaiaAccountsFromJson(settings['accounts']);
    _currentAccounts = gaiaCurrentAccountsFromJson(settings['currentAccounts']);
    _userName = (settings['userName'] as String? ?? '').trim();
    _nameKnown = true;
    // A held line that needs a name can't show without one.
    if (_userName.isEmpty) {
      _heldGreetings.removeWhere((_, greeting) => greeting.named);
    }
    final dirs = {
      for (final adapter in const [kGaiaClaudeCodeAdapter, kGaiaCodexAdapter])
        for (final account in accountsFor(adapter)) account.key: account.dir,
    };
    // A login no longer here, or on another folder: unknown until it's read.
    for (final MapEntry(:key, :value) in _usageDirs.entries) {
      if (dirs[key] == value) continue;
      usage.remove(key);
      usageHealth.remove(key);
      _usageCheckedAt.remove(key);
      _runAuth.remove(key);
      _runWorkedAt.remove(key);
      _limitHits.remove(key);
      accountChecks.remove(key);
    }
    _usageDirs = dirs;
    _settingsApplied = true;
    // Swept on the device it was turned on on (§27.5).
    _keepSweeping(
      settings['tidyMemories'] == true &&
          settings['tidyMemoriesDevice'] == _deviceId,
    );
    // An account added, or moved to another folder, while the Setup tab
    // shows: its login is checked as it appears.
    if (panel.open && panel.tab == GaiaPanelTab.setup && !checkingSetup) {
      unawaited(
        _checkAccounts((account) => !accountChecks.containsKey(account.key)),
      );
    }
    notifyListeners();
    _readMissingUsage();
    for (final MapEntry(key: adapter, value: runner) in _runners.entries) {
      // None stored isn't a removal, as the last account can't be removed:
      // settings that lost the list mustn't cost every other account's login.
      if (runner case final GaiaAccountKeeper keeper
          when accounts.any((account) => account.adapter == adapter)) {
        unawaited(keeper.keepAccounts(accountsFor(adapter)));
      }
    }
    final instructions = settings['gaiaMd'] as String? ?? '';
    await Future.wait([
      for (final runner in _runners.values)
        runner.setInstructions(instructions),
    ]);
  }

  /// The synced settings as the main instance last sent them
  /// (`GaiaSettings.toJson`), for the settings panel's Settings tab.
  var settings = const <String, Object?>{};

  /// The settings panel's save (GAIA_SETTINGS_HLD.md §3.4): [changes], in
  /// `GaiaSettings.toJson`'s shape, made to what the main instance has
  /// stored. They come back as the `settings` event. Throws a
  /// [GaiaPipeException] when it couldn't save.
  Future<void> putSettings(Map<String, Object?> changes) async {
    await _pipe.request('putSettings', {'changes': changes});
    // The answer can beat the `settings` event, and a command's editor closes
    // on it: its row would show the old text until then.
    if (changes['commands'] case final edited?) {
      commands = gaiaCommandsFromJson(edited);
      notifyListeners();
    }
  }

  /// Voyager's own hotkeys by name, which a Gaia hotkey can't take.
  Future<Map<String, String>> voyagerHotkeys() async {
    try {
      return gaiaKeybindsFromJson(await _pipe.request('voyagerHotkeys'));
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] Voyager hotkeys not read: $error');
      return const {};
    }
  }

  /// Proposed memories waiting in the inbox, as the main instance counts
  /// them (GAIA_SETTINGS_HLD.md §5.5).
  var inboxCount = 0;

  /// The inbox count the header's chip shows from.
  int get memoryAlertAt => max(
    1,
    (settings['memoryAlertAt'] as num?)?.toInt() ?? kGaiaDefaultMemoryAlertAt,
  );

  /// Every adapter's stored accounts; read through [accountsFor].
  var accounts = const <GaiaAccount>[];
  var _currentAccounts = const <String, String>{};

  /// [adapter]'s accounts in order (§6.1).
  List<GaiaAccount> accountsFor(String adapter) =>
      gaiaAccountsFor(adapter, accounts, _claudeConfigDir);

  /// The account [adapter]'s next message runs on (§6.5).
  GaiaAccount currentAccount(String adapter) =>
      gaiaCurrentAccount(adapter, accounts, _currentAccounts, _claudeConfigDir);

  /// Debug (the chat menu's Copy transcript paths): [chat]'s title and id,
  /// and the file of each of its CLI sessions on this device, to hand to a
  /// Claude Code chat about it.
  Future<String> transcriptPaths(GaiaChat chat) async {
    final lines = ['Gaia chat "${chat.title}" (id ${chat.id})'];
    for (final MapEntry(:key, value: session) in chat.agentSessions.entries) {
      final [device, adapter, ...rest] = key.split('/');
      final accountId = rest.firstOrNull ?? kGaiaDefaultAccountId;
      final account = accountsFor(
        adapter,
      ).firstWhereOrNull((account) => account.id == accountId);
      String? path;
      String? failed;
      try {
        path = device == _deviceId && account != null
            ? await _transcriptPath(adapter, account, session.sessionId)
            : null;
      } on FileSystemException catch (error) {
        failed = error.message;
      }
      lines.add(
        '${key.substring(device.length + 1)}: '
        '${path ?? '${session.sessionId} (${failed == null ? 'no file on this device' : 'not found: $failed'})'}',
      );
    }
    return lines.join('\n');
  }

  /// Where [account] keeps [adapter]'s session [id]: Claude Code's
  /// `projects/<cwd slug>/<id>.jsonl`, or a Codex rollout ending in
  /// `-<id>.jsonl` under Gaia's own Codex home's `sessions`.
  Future<String?> _transcriptPath(
    String adapter,
    GaiaAccount account,
    String id,
  ) async {
    if (adapter == kGaiaCodexAdapter) {
      final sessions = Directory(
        p.join(await codex.gaiaCodexHomesRoot(), account.id, 'sessions'),
      );
      if (!await sessions.exists()) return null;
      await for (final entry in sessions.list(recursive: true)) {
        if (entry is File && entry.path.endsWith('-$id.jsonl')) {
          return entry.path;
        }
      }
      return null;
    }
    final projects = Directory(
      p.join(claudeConfigRoot(account.dir), 'projects'),
    );
    if (!await projects.exists()) return null;
    await for (final project in projects.list()) {
      final file = File(p.join(project.path, '$id.jsonl'));
      if (await file.exists()) return file.path;
    }
    return null;
  }

  /// Moves [adapter] to [account], for every chat: each resumes a copy of its
  /// session there on its next message (§6.5). A run already going finishes
  /// where it started.
  void switchAccount(String adapter, GaiaAccount account) {
    if (currentAccount(adapter) == account) return;
    _currentAccounts = {..._currentAccounts, adapter: account.id};
    notifyListeners();
    unawaited(
      _request('setCurrentAccount', {
        'adapter': adapter,
        'account': account.id,
      }),
    );
  }

  /// Whether switching accounts needs the user's yes: the current chat has a
  /// reply, whose prompt cache would be lost (§6.5).
  bool get accountSwitchNeedsConfirm =>
      messages.any((message) => message.role == GaiaMessageRole.assistant);

  /// Each account's usage by [GaiaAccount.key], as last read or as its last
  /// run said (§6.2).
  final usage = <String, GaiaUsage>{};

  /// How each account's last read ended (§6.4); none before the first.
  final usageHealth = <String, GaiaUsageHealth>{};

  /// Gaia's lifetime token count, every desktop's, as the main instance last
  /// sent it: null until read, and while signed out.
  final tokens = ValueNotifier<List<GaiaTokenRow>?>(null);

  /// Gaia's lifetime stats, every desktop's, as the main instance last sent
  /// them (GAIA_STATS_HLD.md §4): null until read, and while signed out.
  final stats = ValueNotifier<GaiaStats?>(null);

  /// Meteors seen since they were last sent, and the send waiting for more
  /// (§3.4).
  var _meteorsSeen = 0;
  Timer? _meteorsSend;

  /// The day a prompt was last noted on, so each is sent once.
  String? _dayNoted;
  final _usageCheckedAt = <String, DateTime>{};
  final _runAuth = <String, GaiaRunAuth>{};
  final _runWorkedAt = <String, DateTime>{};
  final Duration _runWorkedFor;
  final _usageReading = <String>{};
  final Map<String, GaiaUsageSource> _usageSources;
  final Duration _usageEvery;
  Timer? _usageTimer;

  /// Which accounts to read aren't known before the first settings.
  var _settingsApplied = false;
  var _claudeConfigDir = '';

  /// Each account's folder by [GaiaAccount.key], to tell when it changes.
  var _usageDirs = const <String, String>{};

  /// How long a failed read may leave the last numbers up before they're
  /// called offline: a blip, or the endpoint's own 429s, shouldn't take the
  /// ring away.
  static const _usageGrace = Duration(minutes: 30);

  /// What to say instead of the numbers of [account], by default [adapter]'s
  /// current one (§6.4); null while they're current.
  String? usageUntracked(String adapter, [GaiaAccount? account]) {
    final shown = account ?? currentAccount(adapter);
    final health = usageHealth[shown.key];
    if (health == null || health == GaiaUsageHealth.ok) return null;
    return gaiaUsageMessage(
      adapter,
      health,
      _usageCheckedAt[shown.key],
      account: accountsFor(adapter).length > 1 ? shown : null,
    );
  }

  /// Reads every account whose adapter has an agent and that has no reading
  /// yet.
  void _readMissingUsage() {
    for (final account in _usageSources.keys.expand(accountsFor)) {
      if (!usageHealth.containsKey(account.key)) {
        unawaited(_readUsage(account));
      }
    }
  }

  /// What [key]'s runs say of its login. One that worked says so only for a
  /// while: the login may have lapsed since (§6.4).
  GaiaRunAuth _runsSay(String key) {
    final runs = _runAuth[key] ?? GaiaRunAuth.unknown;
    final worked = _runWorkedAt[key];
    return runs == GaiaRunAuth.working &&
            worked != null &&
            DateTime.now().difference(worked) >= _runWorkedFor
        ? GaiaRunAuth.unknown
        : runs;
  }

  Future<void> _readUsage(GaiaAccount account) async {
    final adapter = account.adapter;
    final key = account.key;
    final source = _usageSources[adapter];
    if (source == null ||
        !_settingsApplied ||
        aborted ||
        !cliChecked ||
        cliVersions[adapter] == null ||
        agents.every((agent) => agent.adapter != adapter) ||
        !_usageReading.add(key)) {
      return;
    }
    GaiaUsageRead read;
    try {
      read = await source.read(runs: _runsSay(key), account: account);
    } catch (error) {
      // Nothing a source didn't foresee says anything of the account.
      debugPrint('[gaia] $adapter usage read failed: $error');
      read = const GaiaUsageRead(GaiaUsageHealth.offline);
    } finally {
      _usageReading.remove(key);
    }
    // On another folder by now, or removed: this says nothing of what's there.
    if (_usageDirs[key] != account.dir) {
      for (final now in accountsFor(adapter)) {
        if (now.key == key) return _readUsage(now);
      }
      return;
    }
    final now = DateTime.now();
    final checkedAt = _usageCheckedAt[key];
    if (read.usage case final fresh?) {
      usage[key] = fresh;
      usageHealth[key] = GaiaUsageHealth.ok;
      _usageCheckedAt[key] = now;
      if (_limitHits.containsKey(key) && _limitHits[key] == null) {
        _limitHits[key] = _soonestReset(key);
      }
    } else if (read.health == GaiaUsageHealth.offline &&
        usageHealth[key] == GaiaUsageHealth.ok &&
        checkedAt != null &&
        now.difference(checkedAt) < _usageGrace) {
      return;
    } else {
      usage.remove(key);
      usageHealth[key] = read.health;
    }
    _usageChanged();
  }

  void _usageChanged() {
    // A run's item wraps up at its routine's plan line (GAIA_ROUTINES_HLD.md
    // §8.8.2).
    unawaited(routineRunner.planChanged());
    _limitDismissed.removeWhere((key) => !_limitReached(key));
    _watchResets();
    notifyListeners();
    if (!_pipe.connected) return;
    _pipe.notify('usage', {
      for (final key in {...usage.keys, ...usageHealth.keys})
        key: GaiaAccountUsage(
          health: usageHealth[key],
          usage: usage[key],
          checkedAt: _usageCheckedAt[key],
        ).toJson(),
    });
  }

  /// Accounts a run failed on with the provider's limit error (§6.5), until
  /// the time given, the account's soonest reset. With none known, the first
  /// read that gives one sets it; until then, or a run on it working, it's out.
  final _limitHits = <String, DateTime?>{};

  /// Accounts whose decision card was dismissed, until a limit is hit again or
  /// they recover.
  final _limitDismissed = <String>{};
  Timer? _resetTimer;

  bool _hitLimit(String key) {
    if (!_limitHits.containsKey(key)) return false;
    final until = _limitHits[key];
    return until == null || DateTime.now().isBefore(until);
  }

  /// Whether anything still says account [key] is out, for any model.
  bool _limitReached(String key) =>
      _hitLimit(key) ||
      (usage[key]?.windows.any((window) => window.usedNow >= 1) ?? false);

  DateTime? _soonestReset(String key) {
    final now = DateTime.now();
    return usage[key]?.windows
        .map((window) => window.resetsAt)
        .nonNulls
        .where((at) => at.isAfter(now))
        .minOrNull;
  }

  void _recordLimitHit(GaiaAccount account) {
    _limitHits[account.key] = _soonestReset(account.key);
    _limitDismissed.remove(account.key);
    _watchResets();
  }

  /// Wakes at the next reset of a used-up window or limit hit, so a card
  /// goes when it does rather than at the next poll.
  void _watchResets() {
    _resetTimer?.cancel();
    final now = DateTime.now();
    final next = [
      ..._limitHits.values.nonNulls,
      for (final known in usage.values)
        for (final window in known.windows)
          if (window.used >= 1) ?window.resetsAt,
    ].where((at) => at.isAfter(now)).minOrNull;
    if (next == null) return;
    _resetTimer = Timer(next.difference(now), _usageChanged);
  }

  /// [account]'s numbers while they can be believed (§6.4).
  GaiaUsage? _trackedUsage(GaiaAccount account) =>
      usageUntracked(account.adapter, account) == null
      ? usage[account.key]
      : null;

  /// Whether [account] can't run [model] (§6.5).
  bool _exhausted(GaiaAccount account, String model) {
    if (_hitLimit(account.key)) return true;
    final known = _trackedUsage(account);
    return known != null && gaiaFullWindows(known, model).isNotEmpty;
  }

  bool _low(GaiaAccount account, String model) {
    final known = _trackedUsage(account);
    return known != null && gaiaLowWindow(known, model) != null;
  }

  /// [from]'s adapter's other accounts that could run [model], those known to
  /// have headroom first, then those with no numbers, then the low. A signed
  /// out one couldn't run anything.
  List<GaiaAccount> _withHeadroom(GaiaAccount from, String model) {
    int rank(GaiaAccount account) => _low(account, model)
        ? 2
        : _trackedUsage(account) == null
        ? 1
        : 0;
    return [
      for (final account in accountsFor(from.adapter))
        if (account != from &&
            !_exhausted(account, model) &&
            usageHealth[account.key] != GaiaUsageHealth.signedOut)
          account,
    ]..sort((a, b) => rank(a) - rank(b));
  }

  /// The debug menu's made-up banner or card, in place of the real ones until
  /// it's closed. Never saved, and nothing it offers is acted on.
  GaiaLimitPreview? limitPreview;

  /// Where Gaia's client area starts on screen, in physical pixels.
  ({int x, int y}) get windowOrigin => _window.clientOrigin;

  void previewLimit(GaiaLimitPreview? preview) {
    limitPreview = preview;
    notifyListeners();
  }

  /// The warning in the status line, when the next message's account is low
  /// but not out (§6.5).
  GaiaLowUsage? get lowUsage {
    if (limitPreview case final preview?) return preview.low;
    final agent = agentFor(nextTier);
    if (agent == null) return null;
    final account = currentAccount(agent.adapter);
    final known = _trackedUsage(account);
    if (known == null || _exhausted(account, agent.model)) return null;
    final window = gaiaLowWindow(known, agent.model);
    if (window == null) return null;
    final name = accountsFor(agent.adapter).length > 1
        ? '${agent.label} (${account.label})'
        : agent.label;
    return GaiaLowUsage(
      adapter: agent.adapter,
      text: gaiaLowText(name, window),
      short: gaiaLowShort(window),
      switchTo: _withHeadroom(
        account,
        agent.model,
      ).where((other) => !_low(other, agent.model)).firstOrNull,
    );
  }

  /// The decision card in place of the composer, when the next message's
  /// account is out (§6.5). Never mid-run: that run finishes on its account.
  GaiaLimitCard? get limitCard {
    if (limitPreview case final preview?) return preview.card;
    final agent = agentFor(nextTier);
    if (agent == null || currentRunning) return null;
    final account = currentAccount(agent.adapter);
    if (_limitDismissed.contains(account.key) ||
        !_exhausted(account, agent.model)) {
      return null;
    }
    final accounts = _withHeadroom(account, agent.model);
    final tiers = accounts.isNotEmpty
        ? const <GaiaTier>[]
        : [
            for (final tier in GaiaTier.values)
              if (agentFor(tier) case final other?
                  when other.adapter != agent.adapter &&
                      _runners.containsKey(other.adapter) &&
                      cliVersions[other.adapter] != null &&
                      usageHealth[currentAccount(other.adapter).key] !=
                          GaiaUsageHealth.signedOut &&
                      !_exhausted(currentAccount(other.adapter), other.model))
                tier,
          ];
    final resets = <({GaiaAccount account, DateTime? at})>[
      for (final each in accountsFor(agent.adapter))
        if (_exhausted(each, agent.model))
          (account: each, at: _resetOf(each, agent.model)),
    ];
    int unknownLast(DateTime? a, DateTime? b) =>
        a == null ? (b == null ? 0 : 1) : (b == null ? -1 : a.compareTo(b));
    resets.sort((a, b) => unknownLast(a.at, b.at));
    return GaiaLimitCard(
      agent: agent,
      account: account,
      named: accountsFor(agent.adapter).length > 1,
      accounts: accounts,
      tiers: tiers,
      resets: resets,
      resend: _interruptedQuestion != null,
    );
  }

  /// When [account] can run [model] again, if it's out and that's known: once
  /// every used-up window has reset.
  DateTime? _resetOf(GaiaAccount account, String model) {
    final full = switch (_trackedUsage(account)) {
      final known? => gaiaFullWindows(known, model),
      null => const <GaiaUsageWindow>[],
    };
    return full.map((window) => window.resetsAt).nonNulls.maxOrNull ??
        (_hitLimit(account.key) ? _limitHits[account.key] : null);
  }

  void dismissLimitCard() {
    if (limitPreview != null) return previewLimit(null);
    final agent = agentFor(nextTier);
    if (agent == null) return;
    _limitDismissed.add(currentAccount(agent.adapter).key);
    notifyListeners();
  }

  /// The prompt of the run that failed, when that's the current chat's last
  /// reply; [limited] for one a limit stopped, otherwise any other error.
  GaiaMessage? _failedQuestion({required bool limited}) {
    final list = messages;
    if (list.length < 2) return null;
    final reply = list.last;
    final question = list[list.length - 2];
    return reply.role == GaiaMessageRole.assistant &&
            reply.status == GaiaMessageStatus.error &&
            gaiaRunLimited(reply.error ?? '') == limited &&
            question.role == GaiaMessageRole.user
        ? question
        : null;
  }

  GaiaMessage? get _interruptedQuestion => _failedQuestion(limited: true);

  /// Whether [reply] is the current chat's last reply, failed with an error
  /// other than a limit's, so its prompt can be sent again ([retryFailed]).
  bool canRetry(GaiaMessage reply) =>
      messages.lastOrNull?.id == reply.id &&
      _failedQuestion(limited: false) != null;

  /// Sends the prompt the interrupted run was answering again, as it went
  /// (§6.5), leaving the draft alone.
  Future<void> resendInterrupted() => _resend(_interruptedQuestion);

  /// An error reply's Retry: its prompt sent again, as [resendInterrupted]
  /// sends a limit-stopped one.
  Future<void> retryFailed() => _resend(_failedQuestion(limited: false));

  /// Whether [_resend] is copying a prompt's images: the question isn't in
  /// the chat yet, so a second press would find the reply still failed.
  var _resending = false;

  Future<void> _resend(GaiaMessage? question) async {
    // Running: a second press while the first's send has the chat, its
    // question not in it yet.
    if (question == null || _resending || currentRunning) return;
    final images = <GaiaDraftImage>[];
    _resending = true;
    try {
      for (final image in question.parts.whereType<GaiaImagePart>()) {
        final path = await imageFile(image.mediaId);
        if (path == null) {
          for (final copied in images) {
            unawaited(_deleteQuietly(copied.path));
          }
          return _note(
            "Couldn't send it again",
            'An image in it is not on this device.',
            error: true,
          );
        }
        // A send deletes its images' files once it's done.
        final copy = p.join(_draftDirectory, '${_uuid.v4()}.img');
        await Directory(_draftDirectory).create(recursive: true);
        await File(path).copy(copy);
        images.add(GaiaDraftImage(label: image.label, path: copy));
      }
    } finally {
      _resending = false;
    }
    await send(
      question.shownText,
      images: images,
      files: question.parts.whereType<GaiaFilePart>().toList(),
      pastes: question.parts.whereType<GaiaPastePart>().toList(),
      resent: (
        quotes: question.parts.whereType<GaiaQuotePart>().toList(),
        context: question.parts.whereType<GaiaContextPart>().firstOrNull,
        control: question.parts.whereType<GaiaElementPart>().firstOrNull,
      ),
    );
  }

  /// The current chat's last reply that said its context (§7.5).
  GaiaMessage? get _contextReply => messages.reversed
      .where((message) => message.contextTokens != null)
      .firstOrNull;

  /// The current chat's context: its running turn's so far, or else at
  /// [_contextReply].
  int? get contextTokens =>
      _liveContext[currentChatId]?.tokens ?? _contextReply?.contextTokens;

  /// The window [contextTokens] fills: its reply's model's, or the last
  /// reply's while a running turn's backend hasn't said.
  int? get contextWindow =>
      _liveContext[currentChatId]?.window ?? _contextReply?.contextWindow;

  /// Whether switching the current chat to [tier] needs the user's yes
  /// (§7.5): after the chat's first reply, a change to a tier or account
  /// other than the one that reply ran on, whose prompt cache would be lost.
  /// Back to that one costs nothing.
  bool switchNeedsConfirm(GaiaTier tier) {
    if (tier == nextTier) return false;
    final reply = messages.lastWhereOrNull(
      (message) => message.role == GaiaMessageRole.assistant,
    );
    if (reply == null) return false;
    if (tier != currentChat?.tier) return true;
    final adapter = agentFor(tier)?.adapter;
    return adapter != null &&
        currentAccount(adapter).id != (reply.account ?? kGaiaDefaultAccountId);
  }

  /// The tier the current chat's last reply ran on; null before one.
  GaiaTier? get lastReplyTier =>
      messages.any((message) => message.role == GaiaMessageRole.assistant)
      ? currentChat?.tier
      : null;

  /// The model that wrote [reply], and its account when there's more than
  /// one, for its hover bar; null for a message no model wrote.
  ({String model, String? account})? replyLabel(GaiaMessage reply) {
    final model = reply.model;
    if (model == null) return null;
    final adapter = reply.adapter;
    final name =
        agents
            .firstWhereOrNull(
              (agent) =>
                  agent.model == model &&
                  (adapter == null || agent.adapter == adapter),
            )
            ?.label ??
        model;
    if (adapter == null || accountsFor(adapter).length < 2) {
      return (model: name, account: null);
    }
    final id = reply.account ?? kGaiaDefaultAccountId;
    return (
      model: name,
      account: accountsFor(adapter).firstWhereOrNull((a) => a.id == id)?.label,
    );
  }

  /// The tier the next message in the current chat goes to (§7.2).
  GaiaTier get nextTier =>
      pickedTier ?? currentChat?.tier ?? defaultTier ?? lastTier;

  GaiaAgent? agentFor(GaiaTier tier) =>
      agents.where((agent) => agent.id == tiers[tier]).firstOrNull;

  /// The tier picker, for the next message: null leaves it to the router.
  void pickTier(GaiaTier? tier) {
    pickedTier = tier;
    notifyListeners();
  }

  Future<void> _killAll() =>
      Future.wait([for (final runner in _runners.values) runner.killAll()]);

  static List<GaiaTokenRow> _tokenRows(List rows) => [
    for (final row in rows) GaiaTokenRow.fromJson(row as Map),
  ];

  /// Counts what the sky saw (GAIA_STATS_HLD.md §3): a rare satellite,
  /// aurora or comet at once, meteors a minute at a time.
  void noteSighting(GaiaSighting sighting) {
    switch (sighting) {
      case (satellite: final GaiaSatellite satellite, aurora: _, comet: _):
        _pipe.notify('statsSeen', {'kind': 'satellite', 'id': satellite.name});
      case (satellite: _, aurora: final GaiaRareAurora aurora, comet: _):
        _pipe.notify('statsSeen', {'kind': 'aurora', 'id': aurora.name});
      case (satellite: _, aurora: _, comet: true):
        _pipe.notify('statsSeen', {'kind': 'comet'});
      default:
        _meteorsSeen++;
        _meteorsSend ??= Timer(const Duration(minutes: 1), _sendMeteors);
    }
  }

  /// Sends the meteors seen since last time: after a minute of them, or as
  /// the window blurs or hides.
  void _sendMeteors() {
    _meteorsSend?.cancel();
    _meteorsSend = null;
    if (_meteorsSeen == 0 || !_pipe.connected) return;
    _pipe.notify('statsSeen', {'kind': 'meteors', 'n': _meteorsSeen});
    _meteorsSeen = 0;
  }

  /// A prompt sent, counted if it was the user's [own]: today is a day
  /// active, sent once a day; and a chat started, if it was [isNew].
  void _noteSent({required bool isNew, required bool own}) {
    if (debug.dummyMode) return;
    if (isNew) _pipe.notify('statsSeen', {'kind': 'chat'});
    if (own) _pipe.notify('statsSeen', {'kind': 'prompt'});
    final day = gaiaStatsDay(DateTime.now());
    if (day == _dayNoted) return;
    _dayNoted = day;
    _pipe.notify('statsSeen', {'kind': 'day', 'day': day});
  }

  void _onEvent(String event, Map<String, Object?> params) {
    switch (event) {
      case 'summon':
        // Never sent from Gaia itself: whether it was hidden, behind, or
        // the pick-up pill, the user was last in the summoning app.
        _window.returnTo = params['returnTo']! as int;
      case 'routineResume':
        // The Resume hotkey (GAIA_ROUTINES_HLD.md §11.2).
        unawaited(resumeRoutine());
      case 'hotkey':
        unawaited(
          onHotkey(
            params['key']! as String,
            pressed: params['pressed'] == true,
            controlling: params['controlling'] == true,
          ),
        );
      case 'split':
        unawaited(
          _onSplit((
            left: params['left']! as int,
            top: params['top']! as int,
            width: params['width']! as int,
            height: params['height']! as int,
          )),
        );
      case 'capture':
        unawaited(_onCapture(params));
      case 'context':
        _summonWindow = switch (params['window']) {
          final Map<Object?, Object?> json =>
            GaiaPart.fromJson(json.cast()) as GaiaContextPart,
          _ => null,
        };
        // With the setting off it waits for `/window`.
        windowContext = params['attach'] != false ? _summonWindow : null;
        _summonSelection = params['selection'] as String? ?? '';
        notifyListeners();
      case 'pointed':
        _onPointed(params);
      case 'refused':
        unawaited(_onRefused());
      case 'recheckUsage':
        for (final account in _usageSources.keys.expand(accountsFor)) {
          if (account.key == params['key']) unawaited(_readUsage(account));
        }
      case 'selection':
        unawaited(
          _onSelection(params['text'] as String?, params['source'] as String?),
        );
      case 'quote':
        _quoteAsks.add(null);
      case 'pickUp':
        unawaited(_onPickUp(armed: params['armed'] == true));
      case 'openChat':
        unawaited(
          openChat(
            params['chatId']! as String,
            btwId: params['btwId'] as String?,
          ),
        );
      case 'openPanel':
        // A tab this build doesn't know (a newer host's) is skipped.
        final tab = GaiaPanelTab.values.asNameMap()[params['tab']];
        if (tab == null) break;
        // As the tab strip does: only the review shows an Ask Gaia chat.
        if (tab != panel.tab) closeAsk();
        unawaited(openWindow().then((_) => openPanel(tab: tab)));
      case 'tokens':
        tokens.value = switch (params['rows']) {
          final List rows => _tokenRows(rows),
          _ => null,
        };
      case 'stats':
        stats.value = switch (params['stats']) {
          final Map json => GaiaStats.fromJson(json),
          _ => null,
        };
      case 'accent':
        accent.value = params['argb']! as int;
      case 'text':
        textSettings.value = GaiaTextSettings.fromJson(params);
      case 'settings':
        unawaited(_applySettings(params));
      case 'inbox':
        inboxCount = params['count']! as int;
        notifyListeners();
      case 'status':
        if (!_watchingStatus) return;
        status = GaiaStatus.fromJson(params);
        notifyListeners();
      case 'changed':
        if (_refreshHeld != null) {
          _refreshHeld = true;
        } else {
          unawaited(_refresh().then((_) => _drainIdle()));
        }
        // The tab in view asks again; one out of view does when it shows
        // (GAIA_SETTINGS_HLD.md §3.1).
        if (panel.open && panel.tab == GaiaPanelTab.actions) {
          unawaited(_loadActions());
        }
      case 'memories':
        if (panel.open && panel.tab == GaiaPanelTab.memories) {
          unawaited(_loadMemories());
        }
      case 'chapters':
        _adoptChapters(params);
      case 'drafts':
        unawaited(_loadDrafts());
      case 'queue':
        unawaited(_loadQueue());
      // Written here, or synced from another device (GAIA_BTW_HLD.md §2).
      case 'btws':
        if (currentChatId case final chatId?) unawaited(_loadBtws(chatId));
      // Rearmed from the phone (§12.2).
      case 'rearmed':
        aborted = false;
        notifyListeners();
    }
  }

  Future<Object?> _onRequest(String method, Map<String, Object?> params) async {
    switch (method) {
      case 'abort':
        await _abort();
        return null;
      case 'stop':
        await stop(params['chatId']! as String, why: params['why'] as String?);
        return null;
      case 'drain':
        return _drain();
      case 'remote':
        return _onRemote(params);
      default:
        throw GaiaPipeException('unknown method $method');
    }
  }

  /// Each chat as last fetched, with the JSON it came from. A reply saving
  /// as it streams has the main instance send every chat again each
  /// second; one unchanged is given back as it was, so the sidebar's tile
  /// for it isn't built again.
  final _fetchedChats = <String, (String, GaiaChat)>{};

  GaiaChat _fetchedChat(Map<String, Object?> json) {
    final id = json['id']! as String;
    final encoded = jsonEncode(json);
    if (_fetchedChats[id] case (final was, final chat) when was == encoded) {
      return chat;
    }
    final chat = GaiaChat.fromJson(json);
    _fetchedChats[id] = (encoded, chat);
    return chat;
  }

  /// Chats and messages changed in the main instance: written here, synced
  /// from another device, or pinned, renamed or deleted on the Gaia page.
  /// A chat running here keeps the messages it is writing.
  Future<void> _refresh() async {
    // An image that wasn't here may be now. One still being asked about
    // isn't waited on.
    var changed = _missingImages.isNotEmpty;
    _missingImages
      ..forEach(_imageFiles.remove)
      ..clear();
    final list = (await _pipe.request('chats'))! as List;
    final projectList = await _pipe.request('projects') as List? ?? const [];
    final wereProjects = jsonEncode(projects);
    projects = [
      for (final json in projectList)
        GaiaProject.fromJson((json as Map).cast<String, Object?>()),
      // One being named isn't saved yet, so the main instance hasn't it.
      for (final p in projects)
        if (_unnamedProjects.contains(p.id)) p,
    ];
    if (jsonEncode(projects) != wereProjects) changed = true;
    final saved = [
      for (final chat in list)
        _fetchedChat((chat as Map).cast<String, Object?>()),
    ];
    final ids = {for (final chat in saved) chat.id};
    _fetchedChats.removeWhere((id, _) => !ids.contains(id));
    final was = chats;
    // A new chat isn't saved until its first message's images are attached.
    chats = [
      for (final chat in chats)
        if (_running.contains(chat.id) && !saved.any((c) => c.id == chat.id))
          chat,
      ...saved,
    ]..sort(gaiaChatListed);
    final current = currentChatId;
    // An Ask Gaia chat isn't saved until its first message is sent (§7.2).
    if (current != null &&
        !_running.contains(current) &&
        current != _askChats[asking] &&
        !chats.any((chat) => chat.id == current)) {
      _viewChat(null);
      // What was typed in it goes to a new chat, as a failed new chat's does.
      if (_drafts.remove(current) case final typed?) {
        _giveBack(
          null,
          typed.text.text,
          typed.images,
          typed.files,
          typed.pastes,
          typed.quotes,
        );
        _pickToNewChat(current);
      }
      changed = true;
    }
    _messages.removeWhere(
      (chatId, _) => !_running.contains(chatId) && chatId != currentChatId,
    );
    _draftHistories.removeWhere(
      (key, _) =>
          key != GaiaDraft.newChatId && !chats.any((chat) => chat.id == key),
    );
    // Not for a refresh that changed nothing shown, as each of a streaming
    // reply's saves brings: it would rebuild all of Gaia every second.
    if (changed ||
        chats.length != was.length ||
        chats.indexed.any((entry) => !identical(entry.$2, was[entry.$1]))) {
      notifyListeners();
    }
    final shown = currentChatId;
    if (shown != null && !_running.contains(shown)) await _load(shown);
    unawaited(_moveLateReplies());
  }

  /// What the window was before pick-up mode's pill (§15.3), to go back
  /// to; null for hidden.
  GaiaMode? _beforePickUp;
  var _pickingUp = false;

  /// Pick-up mode armed: Gaia hides behind its "selecting" pill while the
  /// user selects something. Disarmed by Esc, it goes back to how it was.
  Future<void> _onPickUp({required bool armed}) async {
    if (armed == _pickingUp) return;
    _pickingUp = armed;
    if (armed) {
      if (cropping != null) await finishCrop(null);
      _beforePickUp = _window.shown;
      return _show(GaiaMode.pickUp);
    }
    await _leavePickUp(selected: false);
  }

  /// The pill's own cancel: the main instance stops waiting for F.
  Future<void> cancelPickUp() async {
    if (!_pickingUp) return;
    _pickingUp = false;
    _pipe.notify('pickUpCancelled');
    await _leavePickUp(selected: false);
  }

  /// Another summon in pick-up mode, which the main instance ended: the
  /// pill goes, and the summon is taken from hidden.
  void _dropPickUp() {
    if (!_pickingUp) return;
    _pickingUp = false;
    _beforePickUp = null;
    _window.hide(between: true);
  }

  /// Out of the pill: back to how Gaia was, or with a selection to show,
  /// the small floater when it was hidden.
  Future<void> _leavePickUp({required bool selected}) async {
    final back = _beforePickUp ?? (selected ? GaiaMode.small : null);
    _beforePickUp = null;
    if (back != null) return _show(back);
    _window.hide();
    onScreen.value = false;
    layout = GaiaMode.small;
    notifyListeners();
  }

  /// E, or F's second press (§15.2, §15.3): [text], quoted with its
  /// [source], goes at the end of the draft, and Gaia comes up with it.
  Future<void> _onSelection(String? text, String? source) async {
    if (text != null) {
      final quote = gaiaQuoteSelection(text, source);
      final draftText = draft.text.trimRight();
      final joined = draftText.isEmpty ? quote : '$draftText\n\n$quote';
      draft.value = TextEditingValue(
        text: '$joined\n\n',
        selection: TextSelection.collapsed(offset: joined.length + 2),
      );
    } else {
      _toasts.add((
        chatId: '',
        title: 'Nothing selected',
        body: "Gaia couldn't find selected text there.",
        error: false,
        question: false,
      ));
    }
    if (_pickingUp) {
      _pickingUp = false;
      return _leavePickUp(selected: true);
    }
    if (cropping != null) await finishCrop(null);
    await _show(_window.shown ?? GaiaMode.small);
  }

  /// A capture hotkey while aborted (§15.7): Gaia comes up saying so.
  Future<void> _onRefused() async {
    _toasts.add((
      chatId: '',
      title: 'Gaia is aborted',
      body: 'Re-arm it to use this.',
      error: true,
      question: false,
    ));
    if (_window.shown == null) await _show(GaiaMode.small);
  }

  /// The hotkey table in §15.1. [pressed] is the hotkey itself, not the
  /// tray or a button opening the window. [controlling] while an Auto turn
  /// holds the screen.
  Future<void> onHotkey(
    String key, {
    bool pressed = false,
    bool controlling = false,
  }) async {
    // Mid-crop, any of them cancels it.
    if (cropping != null) return finishCrop(null);
    _dropPickUp();
    final shown = _window.shown;
    // Mid-turn, a floater's hotkey hides it whether in front or not, for the
    // user to watch Gaia work, and brings it back without the focus, which
    // would pause the turn (§5.2).
    final floater = switch (key) {
      'small' => GaiaMode.small,
      'large' => GaiaMode.large,
      _ => null,
    };
    if (controlling && floater != null) {
      if (shown == floater) return dismiss();
      await _openWaitingChat();
      return _show(floater, activate: false);
    }
    // Pressed again, each closes, but only when in front: up without the
    // focus, as a floater raised for a card is, or behind another app, it's
    // brought to the front instead. Before going to a waiting chat, so
    // closing leaves the chat as it was.
    final closes =
        _window.foreground &&
        ((key == 'small' && shown == GaiaMode.small) ||
            (key == 'large' && shown == GaiaMode.large) ||
            (pressed &&
                shown == GaiaMode.window &&
                (key == 'window' ||
                    (key == 'fullScreen' && _window.fullScreen))));
    if (closes) return dismiss();
    await _openWaitingChat();
    switch (key) {
      case 'small':
        await _show(GaiaMode.small);
      case 'large':
        await _show(GaiaMode.large);
      case 'window':
        await openWindow();
      case 'fullScreen':
        await _show(GaiaMode.window, fullScreen: true);
    }
    _summoned.add(null);
  }

  /// Summoned with a card waiting on the user in another chat, Gaia goes to
  /// the chat of the one raised last, to answer it at once. Not away from a
  /// chat in view that's running: its toast and spinner point to the card.
  Future<void> _openWaitingChat() async {
    final waiting = cards.waitingChats;
    if (waiting.isEmpty || waiting.contains(currentChatId) || currentRunning) {
      return;
    }
    await selectChat(waiting.last);
  }

  /// The split hotkey: the host has moved the other window, and [half] is
  /// the Gaia window's.
  Future<void> _onSplit(GaiaFrame half) async {
    if (cropping != null) return finishCrop(null);
    _dropPickUp();
    await _show(GaiaMode.window, frame: half, fullScreen: false);
    _summoned.add(null);
  }

  /// Leaves full screen, for where the Gaia window was before it.
  Future<void> leaveFullScreen() => _show(GaiaMode.window, fullScreen: false);

  bool get fullScreen => _window.fullScreen;

  Future<void> openWindow() async {
    await _show(GaiaMode.window);
  }

  /// Opens the settings panel (GAIA_SETTINGS_HLD.md §2.1) at [tab], or the
  /// last tab shown; from a floater, in the Gaia window, since a floater is
  /// too small for it.
  Future<void> openPanel({GaiaPanelTab? tab}) async {
    if (layout != GaiaMode.window) await openWindow();
    if (tab != null) panel.setTab(tab);
    panel.setOpen(true);
    unawaited(_loadPanelTab());
  }

  /// Closes the settings panel: the chat that was open is back as it was,
  /// its composer given the focus once it's built again.
  void closePanel() {
    if (!panel.open) return;
    closeAsk();
    panel.setOpen(false);
    SchedulerBinding.instance.addPostFrameCallback((_) => focusComposer());
  }

  /// Ctrl+, and the gear.
  Future<void> togglePanel() async =>
      panel.open && layout == GaiaMode.window ? closePanel() : openPanel();

  /// The settings panel's tab strip: [tab] shown, fetched afresh.
  void showPanelTab(GaiaPanelTab tab) {
    // Only the review shows it; back on Memories, the review asks again.
    if (tab != panel.tab) closeAsk();
    panel.setTab(tab);
    unawaited(_loadPanelTab());
  }

  /// What the panel's tab in view shows, fetched as it shows
  /// (GAIA_SETTINGS_HLD.md §3.1). The Queue tab's is [queue], which the
  /// `queue` event keeps fresh already, and the Settings tab's is
  /// [settings], which the `settings` event does.
  Future<void> _loadPanelTab() async {
    if (!panel.open) return;
    switch (panel.tab) {
      case GaiaPanelTab.actions:
        await _loadActions();
      case GaiaPanelTab.queue:
        await _loadQueue();
      case GaiaPanelTab.setup:
        await checkSetup();
      case GaiaPanelTab.memories:
        await _loadMemories();
      case GaiaPanelTab.routines:
        await loadRoutines();
      default:
    }
  }

  /// The action log (GAIA_HLD.md §17) for the panel's Actions tab, newest
  /// first; null until it's first read.
  List<GaiaAction>? actions;

  Future<void> _loadActions() async {
    try {
      final listed = await _pipe.request('actions');
      if (listed is! List) return;
      final read = <GaiaAction>[];
      for (final row in listed.cast<Map<Object?, Object?>>()) {
        final message = GaiaMessage.fromJson(
          (row['message']! as Map).cast<String, Object?>(),
        );
        final card = message.parts.whereType<GaiaCardPart>().firstWhereOrNull(
          (card) => card.id == row['cardId'],
        );
        if (card == null) continue;
        read.add((
          chat: GaiaChat.fromJson(
            (row['chat']! as Map).cast<String, Object?>(),
          ),
          message: message,
          card: card,
        ));
      }
      actions = read;
      notifyListeners();
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] actions not read: $error');
    }
  }

  /// The Actions tab's Undo: takes back what [action] saved, in the main
  /// instance, which checks it can (GAIA_HLD.md §17). Throws a
  /// [GaiaPipeException] saying why it couldn't.
  Future<void> undoAction(GaiaAction action) async {
    await _pipe.request('undoAction', {
      'messageId': action.message.id,
      'cardId': action.card.id,
    });
    await _loadActions();
  }

  /// The Status tab's content (GAIA_SETTINGS_HLD.md §4), as the main
  /// instance last sent it; null until it's first read.
  GaiaStatus? status;

  /// Whether the main instance sends `status`: only while the Status tab
  /// shows, open in a window that's on screen (§3.3).
  var _watchingStatus = false;

  void _syncStatusWatch() {
    final showing =
        panel.open &&
        panel.tab == GaiaPanelTab.status &&
        onScreen.value &&
        _pipe.connected;
    if (showing == _watchingStatus) return;
    _watchingStatus = showing;
    // Out of view it goes stale: the tab shows nothing until it's read again.
    if (!showing) status = null;
    unawaited(_watchStatus(showing));
  }

  Future<void> _watchStatus(bool on) async {
    try {
      final answer = await _pipe.request('watchStatus', {'on': on});
      if (answer is Map && _watchingStatus) {
        status = GaiaStatus.fromJson(answer);
        notifyListeners();
      }
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] status not watched: $error');
      // So the next panel or screen change asks again.
      if (on) _watchingStatus = false;
    }
  }

  /// The Status tab's Pair, once the user has checked [device]'s code. The
  /// main instance refuses it if the device has asked again since, with a
  /// new key. These throw a [GaiaPipeException] saying why they couldn't.
  Future<void> pairDevice(GaiaDevice device) => _pipe.request('pairDevice', {
    'deviceId': device.deviceId,
    'publicKey': device.publicKey,
  });

  Future<void> revokeDevice(GaiaDevice device) =>
      _pipe.request('revokeDevice', {'deviceId': device.deviceId});

  /// A request turned down, or a revoked device cleared from the list. A
  /// decline is for the key the user saw, as a Pair is.
  Future<void> forgetDevice(GaiaDevice device) =>
      _pipe.request('forgetDevice', {
        'deviceId': device.deviceId,
        if (!device.revoked) 'publicKey': device.publicKey,
      });

  Future<void> setBeaconMode(bool on) =>
      _pipe.request('setBeaconMode', {'on': on});

  /// The Memories tab's content (GAIA_SETTINGS_HLD.md §5), as the main
  /// instance last sent it; null until it's first read.
  GaiaMemoryList? memoryList;

  /// A memory the Memories tab is to show, from a recall chip; it clears
  /// this once it has.
  String? revealMemoryId;

  /// The inbox chip asked for the inbox: the tab shows it and clears this.
  var revealInbox = false;

  /// The header's inbox chip (GAIA_SETTINGS_HLD.md §5.5): the Memories tab at
  /// its inbox, in the Gaia window.
  Future<void> openInbox() async {
    revealInbox = true;
    closeAsk();
    review = null;
    await openPanel(tab: GaiaPanelTab.memories);
  }

  Future<void> _loadMemories() async {
    try {
      final listed = await _pipe.request('memories');
      if (listed is! Map) return;
      memoryList = gaiaMemoryListFromJson(listed);
      _keepSorted();
      _takePlaces();
      notifyListeners();
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] memories not read: $error');
    }
  }

  /// One of the Memories tab's writes ([method], in `gaia_host.dart`), then
  /// the tab read again, so it shows the write without waiting for the
  /// `memories` event. A memory's or topic's new text shows at once, and goes
  /// back if it's refused. Throws a [GaiaPipeException] saying why it couldn't.
  Future<Object?> writeMemories(
    String method, [
    Map<String, Object?> params = const {},
  ]) async {
    final was = memoryList;
    final shown = was == null ? null : _withNewText(was, method, params);
    if (shown != null) {
      memoryList = shown;
      notifyListeners();
    }
    final Object? answer;
    try {
      answer = await _pipe.request(method, params);
    } on GaiaPipeException {
      if (shown != null) {
        // Only this text goes back: the list may hold another edit by now.
        final now = memoryList;
        if (now != null) {
          memoryList = _withOldText(now, was!, method, params);
          notifyListeners();
        }
        unawaited(_loadMemories());
      }
      rethrow;
    }
    await _loadMemories();
    return answer;
  }

  /// [list] with the text an `editMemory` or `renameTopic` of [params] gives
  /// it; null for any other [method].
  GaiaMemoryList? _withNewText(
    GaiaMemoryList list,
    String method,
    Map<String, Object?> params,
  ) {
    final json = gaiaMemoryListToJson(list);
    switch (method) {
      case 'editMemory':
        final tags = (params['tags'] as List?)?.cast<String>();
        json['memories'] = [
          for (final memory in list.memories)
            gaiaMemoryToJson(
              memory.id == params['memoryId']
                  ? memory.copyWith(
                      text: params['text']! as String,
                      tags: tags == null ? null : gaiaMemoryTags(tags),
                    )
                  : memory,
            ),
        ];
      case 'renameTopic' when params['name'] != '':
        json['topics'] = [
          for (final topic in list.topics)
            gaiaMemoryTopicToJson(
              topic.id == params['topicId']
                  ? topic.copyWith(name: params['name']! as String)
                  : topic,
            ),
        ];
      default:
        return null;
    }
    return gaiaMemoryListFromJson(json);
  }

  /// [list] with a refused write's [params] taken out: its memory or topic as
  /// [was] had it, unless it has changed again since.
  GaiaMemoryList _withOldText(
    GaiaMemoryList list,
    GaiaMemoryList was,
    String method,
    Map<String, Object?> params,
  ) {
    final json = gaiaMemoryListToJson(list);
    if (method == 'editMemory') {
      final old = was.memories.where((m) => m.id == params['memoryId']);
      json['memories'] = [
        for (final memory in list.memories)
          gaiaMemoryToJson(
            memory.id == params['memoryId'] && memory.text == params['text']
                ? old.firstOrNull ?? memory
                : memory,
          ),
      ];
    } else {
      final old = was.topics.where((t) => t.id == params['topicId']);
      json['topics'] = [
        for (final topic in list.topics)
          gaiaMemoryTopicToJson(
            topic.id == params['topicId'] && topic.name == params['name']
                ? old.firstOrNull ?? topic
                : topic,
          ),
      ];
    }
    return gaiaMemoryListFromJson(json);
  }

  /// Proposed memory [memory] remembered from the inbox, pinned too with
  /// [pin]; its card in its chat says so. An active one that already says it
  /// stands instead, which a toast says. A pin over the budget is refused in
  /// one, the memory still remembered. The id of the memory that stands.
  Future<String> rememberMemory(GaiaMemory memory, {bool pin = false}) async {
    final decided = await writeMemories('decideMemory', {
      'memoryId': memory.id,
      'accept': true,
      'text': memory.text,
      if (pin) 'pin': true,
    });
    if (decided case {
      'id': final String id,
      'text': final String text,
    } when id != memory.id) {
      _note('Already remembered', text);
    }
    if (decided case {'pinFailed': final String why}) {
      _note('Remembered, not pinned', why, error: true);
    }
    return switch (decided) {
      {'id': final String id} => id,
      _ => memory.id,
    };
  }

  /// The Memories tab's review in progress (GAIA_SETTINGS_HLD.md §6); null
  /// for the list.
  GaiaMemoryReview? review;

  void startReview(GaiaMemoryReview deck) {
    review = deck;
    notifyListeners();
  }

  void endReview() {
    if (review == null) return;
    closeAsk();
    review = null;
    notifyListeners();
  }

  /// A refusal in the review said in a toast, which outlives the tab.
  void noteRefusal(String title, String body) =>
      _note(title, body, error: true);

  /// [memories] and [topics] put back as they were, for the review's undo;
  /// with [trashed], only those ids come out of the trash.
  Future<void> revertMemories({
    List<GaiaMemory> memories = const [],
    List<GaiaMemoryTopic> topics = const [],
    Set<String>? trashed,
  }) => writeMemories('revertMemories', {
    'memories': [for (final memory in memories) gaiaMemoryToJson(memory)],
    'topics': [for (final topic in topics) gaiaMemoryTopicToJson(topic)],
    if (trashed != null) 'trashed': [...trashed],
  });

  /// The Memories tab's Suggest topics: [memory] filed by the utility model
  /// (GAIA_MEMORY_TOPICS_HLD.md §5). What it couldn't do, said; null when it
  /// went in a topic or was offered one.
  Future<String?> suggestTopics(GaiaMemory memory) async {
    final placed = await _place(memory.id, memory.text);
    await _loadMemories();
    return switch (placed) {
      true => null,
      false => 'No topic fits it yet.',
      null => "Gaia's utility model couldn't place it.",
    };
  }

  /// Sort these on Unsorted (GAIA_MEMORY_TOPICS_HLD.md §6): where the
  /// utility model would file each memory, by id, until it's accepted or
  /// skipped. Nothing moves before that.
  var memorySorted = const <String, GaiaPlacement>{};
  var memorySorting = false;
  String? memorySortError;

  /// The sort running, done when it ends; null when none is.
  Future<void>? memorySortRunning;

  /// [memories] not already suggested for, in batches of [kGaiaSortBatch],
  /// each batch's suggestions shown as it's answered. A failure stops it,
  /// saying why.
  Future<void> sortMemories(List<GaiaMemory> memories) async {
    if (memorySorting) return;
    final left = [
      for (final memory in memories)
        // One left unsorted isn't asked about again (§27.5).
        if (!memorySorted.containsKey(memory.id) &&
            !(memoryList?.leftUnsorted.contains(memory.id) ?? false))
          memory,
    ];
    memorySorting = true;
    memorySortError = null;
    final running = Completer<void>();
    memorySortRunning = running.future;
    notifyListeners();
    try {
      for (var at = 0; at < left.length; at += kGaiaSortBatch) {
        final Map<String, Object?>? placed;
        try {
          placed = await _sort([
            for (final memory in left.sublist(
              at,
              min(at + kGaiaSortBatch, left.length),
            ))
              (id: memory.id, text: memory.text),
          ]);
        } on GaiaPipeException catch (error) {
          memorySortError = error.message;
          break;
        }
        if (placed == null) {
          memorySortError = "Gaia's utility model couldn't sort them.";
          break;
        }
        memorySorted = {
          ...memorySorted,
          for (final MapEntry(:key, :value) in placed.entries)
            key: gaiaPlacementFromJson(value),
        };
        notifyListeners();
      }
    } finally {
      memorySorting = false;
      memorySortRunning = null;
      running.complete();
      notifyListeners();
    }
  }

  /// Memory [id]'s suggestion as [placement]; dropped once it places
  /// nothing, or with none: skipped, or accepted.
  void changeSorted(String id, [GaiaPlacement? placement]) {
    final sorted = {...memorySorted};
    if (placement == null ||
        (placement.topicIds.isEmpty && placement.suggested == null)) {
      sorted.remove(id);
    } else {
      sorted[id] = placement;
    }
    memorySorted = sorted;
    notifyListeners();
  }

  /// Sort these's suggestion for memory [id] accepted: filed in its topics
  /// with its tags, and its new topic, if any, made and filed in too.
  Future<void> acceptSorted(String id) async {
    final placement = memorySorted[id];
    if (placement == null) return;
    changeSorted(id);
    try {
      await _pipe.request('placedMemory', {
        'memoryId': id,
        'placement': gaiaPlacementToJson(placement),
      });
    } on GaiaPipeException {
      changeSorted(id, placement);
      rethrow;
    }
    if (placement.suggested != null) {
      await _pipe.request('acceptSuggestedTopic', {'memoryId': id});
    }
    await _loadMemories();
  }

  /// A memory filed some other way, or deleted, loses its suggestion, so
  /// none is left to show if it's ever Unsorted again.
  void _keepSorted() {
    final list = memoryList;
    if (list == null || memorySorted.isEmpty) return;
    final tree = GaiaTopicTree(list.topics);
    final unsorted = {
      for (final memory in list.memories)
        if (memory.topicIds.every((id) => tree.path(id).isEmpty)) memory.id,
    };
    memorySorted = {
      for (final MapEntry(:key, :value) in memorySorted.entries)
        if (unsorted.contains(key)) key: value,
    };
  }

  /// The sweep's stored placements (GAIA_MEMORY_TOPICS_HLD.md §27.4), shown
  /// as Sort these' own, each once: one dropped here isn't brought back.
  final _placesTaken = <String>{};

  void _takePlaces() {
    final list = memoryList;
    if (list == null) return;
    final fresh = <String, GaiaPlacement>{};
    for (final suggestion in list.suggestions) {
      if (suggestion.kind != GaiaSuggestionKind.place ||
          suggestion.placement == null ||
          !_placesTaken.add(suggestion.id)) {
        continue;
      }
      final id = suggestion.memoryIds.single;
      if (!memorySorted.containsKey(id)) fresh[id] = suggestion.placement!;
    }
    if (fresh.isNotEmpty) memorySorted = {...memorySorted, ...fresh};
  }

  /// Leave unsorted (§27.5): memory [id]'s suggestion dropped, and the
  /// choice remembered, so Sort these and the sweep don't ask again.
  Future<void> leaveUnsorted(String id) async {
    final placement = memorySorted[id];
    changeSorted(id);
    try {
      await writeMemories('leaveUnsorted', {'memoryId': id});
    } on GaiaPipeException {
      if (placement != null) changeSorted(id, placement);
      rethrow;
    }
  }

  /// [leaveUnsorted] undone: [placement], its suggestion, shown again.
  Future<void> undoLeaveUnsorted(String id, GaiaPlacement? placement) async {
    await writeMemories('undoLeaveUnsorted', {'memoryId': id});
    if (placement != null) changeSorted(id, placement);
  }

  /// The sweep's [suggestion] decided (§27.4): [accept]ed, with [text] for a
  /// merge's edited text, [keep]ing one of two that disagree, or neither,
  /// kept apart. Its undo: what it changed put back, and the suggestion
  /// with it. Throws a [GaiaPipeException] saying why it couldn't.
  Future<Future<void> Function()> decideSuggestion(
    GaiaMemorySuggestion suggestion, {
    bool accept = false,
    String? keep,
    String? text,
  }) async {
    final decided =
        await writeMemories('decideSuggestion', {
              'id': suggestion.id,
              if (accept) 'accept': true,
              'keep': ?keep,
              'text': ?text,
            })
            as Map;
    final memories = [
      for (final memory in decided['memories'] as List)
        gaiaMemoryFromJson(memory as Map),
    ];
    final topics = [
      for (final topic in decided['topics'] as List)
        gaiaMemoryTopicFromJson(topic as Map),
    ];
    return () async {
      if (memories.isNotEmpty || topics.isNotEmpty) {
        await _pipe.request('revertMemories', {
          'memories': [for (final memory in memories) gaiaMemoryToJson(memory)],
          'topics': [for (final topic in topics) gaiaMemoryTopicToJson(topic)],
          'trashed': decided['trashed'],
        });
      }
      await writeMemories('restoreSuggestion', {
        'suggestion': decided['suggestion'],
      });
    };
  }

  /// The weekly sweep running (GAIA_MEMORY_TOPICS_HLD.md §27.4); null when
  /// none is.
  Future<String?>? memorySweep;

  /// The weekly sweep, unless one is running: what it did, said, or null
  /// when it wasn't due or nothing had changed since the last. [force] is
  /// the debug menu's Sweep now, which doesn't wait for the week.
  Future<String?> sweepMemories({bool force = false}) =>
      memorySweep ??= _sweep(force).whenComplete(() => memorySweep = null);

  /// Ticks while Tidy memories weekly is on: the sweep is asked for once
  /// nothing has run here for [_curateAfter], the curator's wait (§27.4);
  /// the main instance says whether a week has passed.
  Timer? _sweepTimer;
  var _lastTurnAt = DateTime.now();

  /// When a sweep here last had a call fail: the idle ticks wait
  /// [_sweepRetryAfter] from it, so a call that keeps failing isn't paid
  /// for again every tick.
  DateTime? _sweepFailedAt;
  static const _sweepRetryAfter = Duration(hours: 24);

  void _keepSweeping(bool on) {
    if (!on) {
      _sweepTimer?.cancel();
      _sweepTimer = null;
      return;
    }
    _sweepTimer ??= Timer.periodic(_curateAfter, (_) {
      if (_running.isNotEmpty ||
          debug.dummyMode ||
          DateTime.now().difference(_lastTurnAt) < _curateAfter ||
          (_sweepFailedAt != null &&
              DateTime.now().difference(_sweepFailedAt!) < _sweepRetryAfter)) {
        return;
      }
      unawaited(sweepMemories());
    });
  }

  Future<String?> _sweep(bool force) async {
    final utility = _utility;
    if (utility == null) return "Gaia's utility model isn't set up.";
    final elapsed = Stopwatch()..start();
    // Set once a plan came back: a failed plan request isn't a failed sweep,
    // and is simply asked again next tick.
    var started = false;
    try {
      final planned = await _pipe.request('sweepPlan', {'force': force});
      if (planned is! Map) {
        // Asked each idle tick: said only for Sweep now.
        if (force) {
          debugPrint('[gaia] memory sweep: nothing changed since the last');
        }
        return null;
      }
      final plan = gaiaSweepPlanFromJson(planned);
      started = true;
      final at = plan.at.toIso8601String();
      final found = <GaiaSweepFound>[];
      var calls = 0;
      var failed = 0;
      // The topics go with the first call, or alone with no group.
      final groups = plan.groups.isEmpty
          ? const [<GaiaSweepLine>[]]
          : plan.groups;
      for (final (i, lines) in groups.indexed) {
        final topics = i == 0 && plan.topics.isNotEmpty ? plan.topics : null;
        if (lines.isEmpty && topics == null) continue;
        calls++;
        final got = await utility.sweep(lines, plan.at, topics: topics);
        if (got == null) {
          failed++;
        } else {
          found.addAll(got);
        }
      }
      final kept = found.isEmpty
          ? 0
          : await _pipe.request('sweepFound', {
                  'at': at,
                  'suggestions': [
                    for (final f in found)
                      {
                        'kind': f.kind.name,
                        'memoryIds': f.memoryIds,
                        'topicIds': f.topicIds,
                        'text': f.text,
                        'why': f.why,
                      },
                  ],
                })
                as int;
      // Unsorted memories placed after the groups, but none this sweep
      // offers to merge or says disagree: those wait for the next.
      final unsorted = [
        for (final memory
            in await _pipe.request('sweepUnsorted', {
                  'at': at,
                  'except': [
                    for (final f in found)
                      if (f.kind == GaiaSuggestionKind.same ||
                          f.kind == GaiaSuggestionKind.conflict)
                        ...f.memoryIds,
                  ],
                })
                as List)
          if (memory case {'id': final String id, 'text': final String text})
            (id: id, text: text),
      ];
      var placed = 0;
      if (unsorted.isNotEmpty) {
        final topics = gaiaTopicLinesFromJson(
          await _pipe.request('memoryTopics'),
        );
        for (var from = 0; from < unsorted.length; from += kGaiaSortBatch) {
          calls++;
          final placements = await utility.placeMany(
            unsorted.sublist(from, min(from + kGaiaSortBatch, unsorted.length)),
            topics,
            usage: 'memory sweep sort',
            // Asked each batch: the last batch's offers are standing now.
            pending: await _pendingTopics(),
          );
          if (placements == null) {
            failed++;
            continue;
          }
          if (placements.isEmpty) continue;
          placed +=
              await _pipe.request('sweepPlaced', {
                    'at': at,
                    'placements': {
                      for (final MapEntry(:key, :value) in placements.entries)
                        key: gaiaPlacementToJson(value),
                    },
                  })
                  as int;
        }
      }
      // A call that failed leaves the sweep due, so the next idle stretch
      // tries again; what was found stays, and isn't suggested twice.
      if (failed == 0) {
        await _pipe.request('sweepDone', {'at': at});
        _sweepFailedAt = null;
      } else {
        _sweepFailedAt = DateTime.now();
      }
      final said =
          '$kept suggested and $placed placed, from $calls calls '
          '(${plan.groups.length} groups) in '
          '${(elapsed.elapsedMilliseconds / 1000).toStringAsFixed(1)} s'
          '${failed == 0 ? '' : '; $failed failed, so it runs again in a day'}';
      debugPrint('[gaia] memory sweep: $said');
      if (!force) {
        final news = [
          if (kept > 0)
            '$kept ${kept == 1 ? 'suggestion' : 'suggestions'} in the inbox',
          if (placed > 0)
            '$placed unsorted ${placed == 1 ? 'memory' : 'memories'} '
                'with a suggested topic',
        ];
        _tidied(
          'Memories tidied',
          [
            news.isEmpty
                ? 'Nothing to suggest this time.'
                : '${news.join(', and ')}.',
            if (failed > 0) "Some calls failed, so it'll try again tomorrow.",
          ].join(' '),
          error: failed > 0,
        );
      }
      if (memoryList != null) await _loadMemories();
      return said;
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] memory sweep: $error');
      if (started) {
        _sweepFailedAt = DateTime.now();
        if (!force) _tidyFailed(error.message);
      }
      return error.message;
    } catch (error) {
      // Run from the idle timer unawaited: a bad answer is said, not thrown.
      debugPrint('[gaia] memory sweep failed: $error');
      if (started) {
        _sweepFailedAt = DateTime.now();
        if (!force) _tidyFailed('Something went wrong');
      }
      return 'The sweep failed: $error';
    }
  }

  /// A scheduled sweep's outcome, for its toast once Gaia is on screen.
  void _tidied(String title, String body, {required bool error}) {
    _tidyToast = (
      chatId: '',
      title: title,
      body: body,
      error: error,
      question: false,
    );
    _showTidyToast();
  }

  void _tidyFailed(String why) => _tidied(
    "Memory tidy didn't finish",
    "${why.endsWith('.') ? why : '$why.'} It'll try again tomorrow.",
    error: true,
  );

  /// A notification clicked, or a chat picked on the Gaia page.
  Future<void> openChat(String chatId, {String? btwId}) async {
    await openWindow();
    if (btwId != null) return revealBtw(chatId, btwId);
    await selectChat(chatId);
  }

  /// The user finished moving or resizing Gaia's window. Grabbing it brought
  /// Gaia in front, which paused an Auto turn's screen control (§5.2); moving
  /// it out of the way isn't looking at it, so the turn goes on.
  void moved() {
    if (_pipe.connected) {
      unawaited(_pipe.request('osResume', {}).catchError((_) => null));
    }
  }

  /// Escape or close: hides, a floater opened over the Gaia window included,
  /// since it took the window's place (§3.3). Runs carry on (§14).
  Future<void> dismiss() async {
    if (cropping != null) return finishCrop(null);
    if (_pickingUp) return cancelPickUp();
    // While a run is running, anything shown over its side panel goes back to
    // it: an item's chat it was opened for (BUG-484), or a floater summoned
    // to answer an item's question, by the hotkey or Esc too (BUG-538).
    if (routineRunner.run?.state == GaiaRunState.running &&
        _window.shown != null &&
        _window.shown != GaiaMode.panel) {
      return openRoutinePanel();
    }
    _window.hide();
    onScreen.value = false;
  }

  Future<void> _show(
    GaiaMode mode, {
    bool behind = false,
    GaiaFrame? frame,
    bool? fullScreen,
    bool activate = true,
  }) {
    if (currentChatId == null && !debug.dummyMode) {
      _utility?.warm(recall: debug.recallPick);
    }
    onScreen.value = true;
    // A floater is the chat again, so "open in full" comes back to it, not
    // to the panel. A plain hide and show keeps the panel.
    if (mode == GaiaMode.small || mode == GaiaMode.large) closePanel();
    return _window.show(
      mode,
      () {
        layout = mode;
        notifyListeners();
      },
      behind: behind,
      frame: frame,
      fullScreen: fullScreen,
      activate: activate,
    );
  }

  void newChat() {
    _viewChat(null);
    if (!debug.dummyMode) _utility?.warm(recall: debug.recallPick);
    notifyListeners();
  }

  /// The sky panel's tour of each way the chat changes, one after another:
  /// to a new chat; a first prompt sent from it, answered by
  /// [gaiaDummyScript] rather than a provider; back to a new chat; the
  /// tour's chat opened again, as from the sidebar; on to another chat.
  /// Then back to the chat it started from, the tour's chat deleted.
  Future<void> playSkyTour() async {
    if (debug.skyTour != null) return;
    final from = currentChatId;
    final dummy = debug.dummyMode;
    // Not saved, so a quit mid-tour leaves dummy mode as it was.
    debug
      ..dummyKept = dummy
      ..dummyMode = true;
    Future<void> pause(double seconds) =>
        Future<void>.delayed(Duration(milliseconds: (seconds * 1000).round()));
    Future<void> step(String name, FutureOr<void> Function() run) async {
      debug.setSkyTour(name);
      await run();
      await pause(3);
    }

    String? tour;
    try {
      await step('To a new chat', newChat);
      debug.setSkyTour('Sending a first prompt');
      unawaited(send('Sky tour: a first prompt'));
      for (var i = 0; i < 40 && currentChatId == null; i++) {
        await pause(0.05);
      }
      tour = currentChatId;
      if (tour == null) return;
      // Its reply streamed in, then a moment to see it.
      await pause(1);
      for (var i = 0; i < 300 && isRunning(tour); i++) {
        await pause(0.1);
      }
      await pause(1.5);
      await step('Filled chat to a new chat', newChat);
      await step('New chat to a filled one, as from the sidebar', () {
        return selectChat(tour!);
      });
      final other = chats.where((chat) => chat.id != tour).firstOrNull;
      if (other != null) {
        await step('Filled chat to another', () => selectChat(other.id));
      }
    } finally {
      debug
        ..dummyMode = dummy
        ..dummyKept = null;
      try {
        if (from == null || _chat(from) == null) {
          newChat();
        } else {
          await selectChat(from);
        }
      } finally {
        if (tour != null) {
          try {
            await deleteChat(tour);
          } on GaiaPipeException {
            // Said in the log; the chat stays, to delete by hand.
          }
        }
        debug.setSkyTour(null);
      }
    }
  }

  /// [newChat], the draft in view going with it: after the new chat's own
  /// draft, its images numbered on from that one's. Not while any of its
  /// images are still syncing, which a toast says.
  void moveDraftToNewChat() {
    final from = _keyOf(currentChatId);
    if (from == GaiaDraft.newChatId) return newChat();
    // Its tokens out for images that never came, a toast for ones coming.
    if (!readyToSend()) {
      if (arrivingImages.isEmpty) newChat();
      return;
    }
    final moving = (
      text: draft.value,
      images: [...draftImages],
      files: [...draftFiles],
      pastes: [...draftPastes],
      quotes: [...draftQuotes],
    );
    final tier = pickedTier;
    pickedTier = null;
    // Emptied, not deleted: the images are the new chat's now.
    draftImages.clear();
    draftFiles.clear();
    draftPastes.clear();
    draftQuotes.clear();
    draft.clear();
    newChat();
    if (tier != null) pickedTier = tier;
    // Its undo steps hold the text that just left, without its images.
    _draftHistories.remove(from);
    final to = _keyOf(currentChatId);
    _setDraftAt(to, _joinDrafts(_draftAt(to), moving, _nextDraftLabel()));
    draftUndo.reset();
  }

  /// `/stash`: the draft in view, images and files too, put aside after
  /// what's already stashed, for [popStash] in any chat. Kept and synced
  /// under [GaiaDraft.stashId] as any draft is. Not while any of its images
  /// are still syncing, which a toast says.
  void stashDraft() {
    if (!readyToSend() ||
        draft.text.trim().isEmpty &&
            draftImages.isEmpty &&
            draftFiles.isEmpty &&
            draftQuotes.isEmpty) {
      if (arrivingImages.isEmpty) {
        _note('Nothing to stash', 'Type something first.');
      }
      return;
    }
    const key = GaiaDraft.stashId;
    _setDraftAt(
      key,
      _joinDrafts(
        _draftAt(key),
        _draftAt(_keyOf(currentChatId)),
        _nextStashLabel(),
      ),
    );
    // Emptied, not deleted: the images are the stash's now.
    draftImages.clear();
    draftFiles.clear();
    draftPastes.clear();
    draftQuotes.clear();
    draft.clear();
    // Its undo steps hold the text that just left, without its images.
    draftUndo.reset();
    _note('Draft stashed', 'Bring it back in any chat with /stash-pop.');
    notifyListeners();
  }

  /// The label the next image stashed gets, on from the stash's own.
  int _nextStashLabel() => [
    1,
    for (final image in _draftAt(GaiaDraft.stashId).images) image.label + 1,
    for (final image in [
      ...?_arriving[GaiaDraft.stashId],
      ...?_unfetched[GaiaDraft.stashId],
    ])
      image.label + 1,
  ].reduce(max);

  /// `/stash-pop`: the stash after the draft in view, its images numbered
  /// on from the chat's, and the stash emptied. Not while any of its images
  /// are still syncing, which a toast says.
  void popStash() {
    const key = GaiaDraft.stashId;
    if (_arriving[key]?.isNotEmpty ?? false) {
      return _note(
        'Images still syncing',
        "The stash's images haven't arrived from your other device yet.",
      );
    }
    final stashed = _drafts.remove(key);
    // Ones that never came lose their tokens, which would name the chat's.
    var stashedText = stashed?.text.text ?? '';
    for (final lost in _unfetched.remove(key) ?? const []) {
      stashedText = stashedText.replaceAll(gaiaImageToken(lost.label), '');
    }
    if (stashed == null) {
      notifyListeners();
      return _note('Nothing stashed', 'Put a draft aside with /stash first.');
    }
    final to = _keyOf(currentChatId);
    _setDraftAt(
      to,
      _joinDrafts(_draftAt(to), (
        text: TextEditingValue(text: stashedText),
        images: stashed.images,
        files: stashed.files,
        pastes: stashed.pastes,
        quotes: stashed.quotes,
      ), _nextDraftLabel()),
    );
    // Undone, the text would go without its images.
    draftUndo.reset();
  }

  Future<void> selectChat(String chatId) async {
    revealing = null;
    // Picked from search, a toast or the Actions tab: shown, not left under
    // the settings panel.
    closePanel();
    _viewChat(chatId);
    notifyListeners();
    if (_messages.containsKey(chatId)) return;
    await _load(chatId);
  }

  /// Messages matching [query] in live chats, newest first (GAIA_HLD.md
  /// §17). Not a rewind's, which are never shown here.
  Future<List<GaiaSearchHit>> searchMessages(String query) async {
    final list =
        (await _pipe.request('searchMessages', {'query': query}))! as List;
    return [
      for (final json in list)
        if (GaiaSearchHit.fromJson((json as Map).cast<String, Object?>())
            case final hit when !(_chat(hit.chatId)?.rewound(hit.seq) ?? false))
          hit,
    ];
  }

  /// The message a search picked, which the chat scrolls to once it shows
  /// it; null once it has.
  String? revealing;

  /// Where each chat was left scrolled up to this run: the message across
  /// the list's top and how far it's scrolled above it, so coming back to
  /// the chat finds it there. None for a chat left at the bottom.
  final scrolledTo = <String, ({String id, double into})>{};

  /// [chatId] opened at [messageId].
  Future<void> revealMessage(String chatId, String messageId) {
    // Set after selecting, which forgets any earlier one, but before the
    // frame its notifying asks for.
    final selected = selectChat(chatId);
    revealing = messageId;
    return selected;
  }

  /// The user's own name for [chatId], which the utility model's title
  /// then leaves alone.
  Future<void> renameChat(String chatId, String title) async {
    final from = _chat(chatId)?.title;
    if (from == null || title.isEmpty || title == from) return;
    chats = [
      for (final c in chats) c.id == chatId ? c.copyWith(title: title) : c,
    ];
    notifyListeners();
    await _request('setTitle', {
      'chatId': chatId,
      'title': title,
      'from': from,
    });
  }

  /// [message] made the start of a chapter (GAIA_CHAPTERS_HLD.md §4): titled
  /// with its first line at once, then by the utility model, unless it was
  /// renamed or unpinned meanwhile. Not at a reply still streaming.
  Future<void> pinChapter(GaiaMessage message) async {
    final shown = _shown(message);
    if (shown == null || !canPinChapter(shown)) return;
    final from = gaiaFirstLineChapter(shown);
    await setChapter(shown, from);
    final user = shown.role == GaiaMessageRole.user;
    final partner = _messages[shown.chatId]
        ?.where(
          (m) => m.seq == shown.seq + (user ? 1 : -1) && m.role != shown.role,
        )
        .firstOrNull;
    final title = await _utility?.chapterTitle(
      shown,
      partner?.status == GaiaMessageStatus.streaming ? null : partner,
    );
    if (title == null) return;
    await setChapter(shown, title, from: from);
  }

  /// Whether "Pin as chapter" is offered on [message]: one with no chapter,
  /// and not a reply still streaming, whose text can still change.
  bool canPinChapter(GaiaMessage message) =>
      message.chapter == null &&
      !(message.role == GaiaMessageRole.assistant &&
          message.status == GaiaMessageStatus.streaming);

  /// [message]'s chapter renamed to [chapter], or unpinned for null
  /// (GAIA_CHAPTERS_HLD.md §3.1): shown at once, then stored. With [from],
  /// only over that title, so the utility model's never overwrites a
  /// rename. An empty title changes nothing.
  Future<void> setChapter(
    GaiaMessage message,
    String? chapter, {
    String? from,
  }) async {
    final shown = _shown(message);
    chapter = chapter?.trim();
    if (shown == null || chapter == '' || shown.chapter == chapter) return;
    if (from != null && shown.chapter != from) return;
    final before = shown.chapter;
    void show(GaiaMessage message, String? chapter) {
      final list = _messages[message.chatId]!;
      list[list.indexOf(message)] = message.copyWith(
        chapter: chapter,
        clearChapter: chapter == null,
        bumpVersion: false,
        touch: false,
      );
      notifyListeners();
    }

    show(shown, chapter);
    try {
      await _pipe.request('setChapter', {
        'messageId': shown.id,
        'chapter': chapter,
        'from': ?from,
      });
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] chapter not saved: $error');
      // Back as it was, unless changed again meanwhile.
      final now = _shown(message);
      if (now != null && now.chapter == chapter) show(now, before);
    }
  }

  /// A new chat with [at]'s chat's messages up to [at], which then goes its
  /// own way (GAIA_FORKING_HLD.md §2), opened. The copies get new ids but
  /// keep their seqs. Where the source's Claude Code session here has the
  /// copied turns, the fork's first send forks that session (§5); otherwise
  /// it hands the copied turns over (§6). Not at a reply still streaming,
  /// which no fork copies (§3).
  Future<void> forkChat(GaiaMessage at) async {
    // One at a time: finding the cut can wait seconds on a prompt just sent.
    if (_forking) return;
    _forking = true;
    try {
      await _forkChat(at);
    } finally {
      _forking = false;
      if (_forkingAt != null) {
        _forkingAt = null;
        notifyListeners();
      }
    }
  }

  bool _forking = false;

  /// The message a fork is being made at while it waits for a prompt just
  /// sent to reach the session (§5.2), which can take seconds; null
  /// otherwise.
  String? get forkingAt => _forkingAt;
  String? _forkingAt;

  /// Debug menu: the header's untested-CLI chip for the next message's CLI,
  /// as it reads after an update past the tested range breaks parsing, for
  /// eight seconds.
  void previewUntestedCli() {
    final adapter = agentFor(nextTier)?.adapter;
    final cli = kGaiaClis[adapter];
    if (adapter == null || cli == null || !cliChecked) return;
    final real = cliVersions[adapter];
    final wasUnreadable = unreadableClis.contains(adapter);
    final preview = cli.tested.$2;
    cliVersions = {...cliVersions, adapter: preview};
    unreadableClis = {...unreadableClis, adapter};
    notifyListeners();
    Timer(const Duration(seconds: 8), () {
      // Already put back by an earlier preview's timer.
      if (cliVersions[adapter] != preview) return;
      cliVersions = {...cliVersions, adapter: real};
      if (!wasUnreadable) unreadableClis = {...unreadableClis}..remove(adapter);
      notifyListeners();
    });
  }

  /// Debug menu: "Forking…" on the open chat's last message for a few
  /// seconds, as a fork waiting on a prompt just sent shows it.
  void previewForking() {
    final last = messages.lastOrNull;
    if (last == null || _forking) return;
    _forkingAt = last.id;
    notifyListeners();
    Timer(const Duration(seconds: 4), () {
      if (_forking || _forkingAt != last.id) return;
      _forkingAt = null;
      notifyListeners();
    });
  }

  /// Debug menu: made-up side questions on the open chat, one of each kind
  /// the panel shows (GAIA_BTW_HLD.md §8), in place of its own, and the
  /// panel opened. Held here only: never stored, synced or run. The newest
  /// streams in as a running one does; the others running here are held at
  /// one thing each that can hold one up. Any can be stopped, and one that
  /// failed or was stopped retried, which adds one that stays answering. They
  /// go when the chat's side questions are next read, or are cleared; none is
  /// forked.
  void previewBtws() {
    final chatId = currentChatId;
    if (chatId == null) return;
    _endBtwPreviews();
    final now = utcNow();
    var minutes = 0;
    GaiaBtw made(
      String question, {
      String answer = '',
      GaiaMessageStatus status = GaiaMessageStatus.complete,
      String? error,
      String? deviceId,
      String device = '',
    }) {
      final at = now.subtract(Duration(minutes: 70 - 5 * minutes++));
      return GaiaBtw(
        id: _uuid.v4(),
        chatId: chatId,
        question: question,
        answer: answer,
        status: status,
        error: error,
        anchorSeq: _messages[chatId]?.lastOrNull?.seq ?? -1,
        deviceId: deviceId ?? _deviceId,
        device: device,
        createdAt: at,
        updatedAt: at,
      );
    }

    final previews = [
      made(
        'What does the `--fork-session` flag do again?',
        answer:
            'It makes `--resume` write a **new session** instead of adding '
            "to the one it resumes. With `--resume-session-at`, the new "
            "session keeps only the entries up to that one:\n\n"
            '```\nclaude --resume <id> --fork-session \\\n'
            '  --resume-session-at <uuid>\n```\n\n'
            '- the source session is never touched\n'
            '- the fork gets a new id, named in its `init`',
      ),
      made(
        'Which file did it edit first?',
        answer: '`lib/features/gaia/companion/gaia_controller.dart`.',
        error:
            'This answer may know more of the chat than it was asked at: '
            "the chat's session may not have been cut where it was.",
      ),
      made(
        'How long will the build take?',
        status: GaiaMessageStatus.error,
        error: "You've hit your usage limit. It resets at 4pm.",
      ),
      made(
        'Summarise the plan so far',
        answer: 'So far the plan is to split the parser into',
        status: GaiaMessageStatus.cancelled,
      ),
      made(
        'Is the migration safe to run twice?',
        status: GaiaMessageStatus.streaming,
        deviceId: 'preview-elsewhere',
        device: 'Laptop',
      ),
    ];
    // Running here, each held at one thing that can hold it up.
    GaiaBtw held(String question, {String answer = ''}) {
      final btw = made(
        question,
        answer: answer,
        status: GaiaMessageStatus.streaming,
      );
      previews.add(btw);
      return _liveBtws[btw.id] = btw;
    }

    void retry(String question, {int? status, required Duration delay}) =>
        _noteRetry(
          held(question).id,
          GaiaRetrying(
            attempt: 3,
            maxRetries: 10,
            status: status,
            delay: delay,
          ),
        );

    held('Waiting for the first word');
    _quietBtws.add(held('No response for 20 seconds').id);
    _quietBtws.add(
      held(
        'No response partway through the answer',
        answer: 'The parser reads each line as it comes, and',
      ).id,
    );
    final waiting = held(
      'Nothing new for a few seconds, partway through the answer',
      answer: 'The parser reads each line as it comes, and',
    );
    _waiting[waiting.id] = DateTime.now().subtract(_waitAfter);
    _resentBtws.add(held('No response for 45 seconds, asked again').id);
    retry(
      'Connection lost, the next try counting down',
      delay: const Duration(minutes: 1),
    );
    retry('Connection lost, trying now', delay: Duration.zero);
    retry(
      'The API is overloaded',
      status: 529,
      delay: const Duration(minutes: 1),
    );
    _cutOff[held('Cut off partway, starting over').id] = '';
    // Just under the one streaming: its Retry is a key away.
    previews.add(
      made(
        'Failed after being asked again',
        status: GaiaMessageStatus.error,
        error: 'API Error: Unable to connect to API (ETIMEDOUT)',
      ),
    );
    var live = made(
      'What is it doing right now?',
      status: GaiaMessageStatus.streaming,
    );
    previews.add(live);
    _btwPreviews.addAll(previews.map((btw) => btw.id));
    _btws[chatId] = previews;
    _liveBtws[live.id] = live;
    notifyListeners();
    _btwOpens.add(live.id);
    // Word by word, as a reply streams, then done.
    final words =
        ('It is running the test suite for the side questions, after adding '
                'the native fork. Of the three files left, `gaia_btw_test.dart` '
                'is next; nothing has failed so far.')
            .split(' ');
    var shown = 0;
    _btwPreviewTimer = Timer.periodic(const Duration(milliseconds: 120), (
      timer,
    ) {
      if (!_liveBtws.containsKey(live.id)) return timer.cancel();
      if (++shown < words.length) {
        live = _liveBtws[live.id] = live.copyWith(
          answer: words.take(shown).join(' '),
        );
      } else {
        timer.cancel();
        _settleBtw(
          live.copyWith(
            answer: words.join(' '),
            status: GaiaMessageStatus.complete,
          ),
        );
        notifyListeners();
      }
      btwStreamed.value++;
    });
  }

  /// The side questions [previewBtws] made up, by id.
  final _btwPreviews = <String>{};
  Timer? _btwPreviewTimer;

  /// [previewBtws]' made-up side questions gone, the one streaming too.
  void _endBtwPreviews() {
    _btwPreviewTimer?.cancel();
    for (final id in _btwPreviews) {
      _liveBtws.remove(id);
      _clearBtwTrouble(id);
    }
    _btwPreviews.clear();
  }

  Future<void> _forkChat(GaiaMessage at) async {
    final source = _chat(at.chatId);
    final list = _messages[at.chatId];
    final point = list?.where((m) => m.id == at.id).firstOrNull;
    if (source == null ||
        point == null ||
        point.status == GaiaMessageStatus.streaming) {
      return;
    }
    final copied = [
      for (final message in list!)
        if (message.seq <= point.seq && !message.isDeleted) message,
    ];
    // Its stored ids come once they're attached.
    if (copied.any(
      (message) => message.parts.any(
        (part) =>
            part is GaiaImagePart && uploadingImages.contains(part.mediaId),
      ),
    )) {
      return _note(
        "Couldn't fork the chat",
        'Its images are still being attached. Try again in a moment.',
        error: true,
      );
    }
    final record = await _forkRecord(source, point, list);
    final now = utcNow();
    final forkId = _uuid.v4();
    final fork = GaiaChat(
      id: forkId,
      title: '${source.title} (fork)',
      createdAt: now,
      updatedAt: now,
      lastMessageAt: now,
      tier: source.tier,
      // The copies are the source's to curate, whether its curator has read
      // them yet or not: each fork reading them again saved their memories
      // once per fork (BUG-369).
      curatedSeq: point.seq,
      fork: record,
      forkOf: source.forkOf ?? source.id,
      projectId: source.projectId,
      // A temporary chat's fork is too (GAIA_TEMP_HLD.md §7).
      temporaryAt: source.temporaryAt,
    );
    final copies = _copiesInto(forkId, copied, now);
    try {
      await _pipe.request('forkChat', {
        'chat': fork.toJson(),
        'messages': [for (final message in copies) message.toJson()],
      });
    } on GaiaPipeException catch (error) {
      return _note("Couldn't fork the chat", error.message, error: true);
    }
    // A refresh while the main instance was still answering may have
    // listed it already.
    chats = [
      fork,
      for (final c in chats)
        if (c.id != forkId) c,
    ]..sort(gaiaChatListed);
    _messages[forkId] = copies;
    try {
      await _toolResults?.copy(at.chatId, forkId, gaiaKeptCallIds(copies));
    } on FileSystemException catch (error) {
      debugPrint('[gaia] tool results not copied: $error');
    }
    // Shown under its original, not folded away.
    if (sidebar.collapsed.contains(fork.forkOf)) {
      unawaited(sidebar.setCollapsed(fork.forkOf!, false));
    }
    await selectChat(forkId);
  }

  /// [messages] copied into [chatId] as a fork copies them: new ids, the
  /// same seqs.
  List<GaiaMessage> _copiesInto(
    String chatId,
    Iterable<GaiaMessage> messages,
    DateTime now,
  ) => [
    for (final message in messages)
      GaiaMessage.fromJson({
        ...message.toJson(),
        'id': _uuid.v4(),
        'chatId': chatId,
        'updatedAt': now.toIso8601String(),
        // So a fork of this fork finds it in a native session (§5.2).
        'origin': message.entryId,
        // Its own cards: answering one doesn't answer the source's.
        'parts': [
          for (final part in message.parts)
            part is GaiaCardPart
                ? {...part.toJson(), 'id': _uuid.v4()}
                : part.toJson(),
        ],
      }),
  ];

  /// Whether "Rewind to here" is offered at [message] (GAIA_REWIND_HLD.md
  /// §3): not at a reply still streaming, nor at a prompt whose reply is
  /// still to come or still streaming, nor at the chat's last message, which
  /// leaves nothing to rewind.
  bool canRewind(GaiaMessage message) {
    final list = _messages[message.chatId];
    if (list == null || message.status == GaiaMessageStatus.streaming) {
      return false;
    }
    final next = list.where((m) => m.seq > message.seq).firstOrNull;
    return next != null &&
        !(message.role == GaiaMessageRole.user &&
            next.status == GaiaMessageStatus.streaming);
  }

  /// Takes [at]'s chat back to [at] (GAIA_REWIND_HLD.md §4): the messages
  /// after it, or from it for a prompt, go to an auto-fork that keeps the
  /// chat's sessions, and the chat carries on without them, its next send
  /// forking its old session where it now ends (§2). A prompt rewound at goes
  /// back in an empty composer. A turn running here is stopped first, kept,
  /// and draining is paused. The chat stays open.
  Future<void> rewindChat(GaiaMessage at) async {
    // One at a time, and not while a fork is made: both read the sessions.
    if (_forking) return;
    _forking = true;
    try {
      await _rewindChat(at);
    } finally {
      _forking = false;
    }
  }

  /// Chats a rewind is stopping: the stopped message stays, for the
  /// auto-fork, rather than going back to the composer (§4 step 0).
  final _keepStopped = <String>{};

  /// Rewinds made here whose late replies are all moved, by auto-fork id
  /// (§5.1).
  final _settledRewinds = <String>{};

  Future<void> _rewindChat(GaiaMessage at) async {
    final chatId = at.chatId;
    if (!canRewind(at) || _chat(chatId) == null) return;
    // Before anything is stopped or paused, so a rewind that can't happen
    // leaves the chat as it was.
    if (_messages[chatId]!.any(
      (message) =>
          !message.isDeleted &&
          message.parts.any(
            (part) =>
                part is GaiaImagePart && uploadingImages.contains(part.mediaId),
          ),
    )) {
      return _note(
        "Couldn't rewind the chat",
        'Its images are still being attached. Try again in a moment.',
        error: true,
      );
    }
    // Nothing in the queue goes into the rewound chat by itself: it was
    // written for the turns being dropped (§4 step 0).
    if (_chat(chatId)!.drain) {
      chats = [
        for (final c in chats) c.id == chatId ? c.copyWith(drain: false) : c,
      ];
      notifyListeners();
      await _request('setDrain', {'chatId': chatId, 'drain': false});
    }
    // A send still starting goes back to the composer, as any stop takes it
    // back; one running is stopped and kept.
    if (_cancelSend.containsKey(chatId)) {
      await stop(chatId);
    } else if (_running.contains(chatId)) {
      _keepStopped.add(chatId);
      try {
        await stop(chatId);
        await _whenIdle(chatId);
      } finally {
        _keepStopped.remove(chatId);
      }
    }
    final source = _chat(chatId);
    final list = _messages[chatId];
    if (source == null || list == null || !list.any((m) => m.id == at.id)) {
      return;
    }
    // K, the last message the chat keeps (§4); null keeps none.
    final keep = at.role == GaiaMessageRole.user
        ? list.lastWhereOrNull((m) => m.seq < at.seq && !m.isDeleted)
        : at;
    final from = (keep?.seq ?? -1) + 1;
    final last = list.last;
    final rewind = GaiaRewind(
      from: from,
      // A prompt still to be answered elsewhere: its reply's seq too, so the
      // reply lands in the range (§5.1).
      to: last.role == GaiaMessageRole.user ? last.seq + 1 : last.seq,
      forkId: _uuid.v4(),
      by: _deviceId,
    );
    // A reply streaming on another device is moved once it ends (§5.1).
    final copied = [
      for (final message in list)
        if (!message.isDeleted && message.status != GaiaMessageStatus.streaming)
          message,
    ];
    final record = keep == null ? null : await _forkRecord(source, keep, list);
    final now = utcNow();
    final forkId = rewind.forkId;
    final fork = GaiaChat(
      id: forkId,
      title: '${source.title} (before rewind)',
      createdAt: now,
      updatedAt: now,
      // Among the forks by when its conversation last moved (§7).
      lastMessageAt: source.lastMessageAt,
      tier: source.tier,
      // The chat's curator has read what it has read (§9).
      curatedSeq: source.curatedSeq,
      // It's the chat as it was, so every session still matches it (§2).
      agentSessions: source.agentSessions,
      fork: source.fork,
      forkOf: source.forkOf ?? source.id,
      rewinds: source.rewinds,
      projectId: source.projectId,
      temporaryAt: source.temporaryAt,
    );
    final copies = _copiesInto(forkId, copied, now);
    final dropped = [
      for (final message in copied)
        if (message.seq >= from) message,
    ];
    try {
      await _pipe.request('rewindChat', {
        'chatId': chatId,
        'fork': fork.toJson(),
        'copies': [for (final message in copies) message.toJson()],
        'dropped': [for (final message in dropped) message.toJson()],
        'record': record?.toJson(),
        'rewind': rewind.toJson(),
      });
    } on GaiaPipeException catch (error) {
      return _note("Couldn't rewind the chat", error.message, error: true);
    }
    // The auto-fork already has the range's end: no reply is still to come.
    if (copied.lastOrNull?.seq == rewind.to) _settledRewinds.add(forkId);
    chats = [
      fork,
      for (final c in chats)
        // Listed already by a refresh while the rewind was saved.
        if (c.id != forkId)
          c.id == chatId
              ? c.copyWith(
                  agentSessions: const {},
                  fork: record,
                  clearFork: record == null,
                  rewinds: [...c.rewinds, rewind],
                )
              : c,
    ]..sort(gaiaChatListed);
    _messages[chatId] = [
      for (final message in list)
        if (message.seq < from) message,
    ];
    _messages[forkId] = copies;
    try {
      await _toolResults?.copy(chatId, forkId, gaiaKeptCallIds(copies));
      await _toolResults?.remove(chatId, gaiaKeptCallIds(dropped));
    } on FileSystemException catch (error) {
      debugPrint('[gaia] tool results not moved: $error');
    }
    // The old session's process and any take-back's cut go with it.
    for (final runner in _runners.values) {
      if (runner is GaiaSessionForker) {
        await (runner as GaiaSessionForker).rewound(chatId, forkId);
      }
    }
    // Shown under its original, not folded away.
    if (sidebar.collapsed.contains(fork.forkOf)) {
      unawaited(sidebar.setCollapsed(fork.forkOf!, false));
    }
    // The prompt back in the composer, as Edit & resend puts it (§4 step 5),
    // unless something's been typed there.
    var draftKept = false;
    if (at.role == GaiaMessageRole.user) {
      if (chatId == currentChatId && _draftEmpty(chatId)) {
        editMessage(at);
      } else {
        draftKept = true;
      }
    }
    notifyListeners();
    // Tapped, it opens the auto-fork.
    _toasts.add((
      chatId: forkId,
      title: 'Rewound',
      body:
          "The later messages are in '${fork.title}'"
          '${draftKept ? ', your message too; your draft was kept' : ''}. '
          'This rewinds the conversation, not what was done.',
      error: false,
      question: false,
    ));
  }

  /// Once [chatId] has no run here.
  Future<void> _whenIdle(String chatId) async {
    if (!_running.contains(chatId)) return;
    final idle = Completer<void>();
    void check() {
      if (!_running.contains(chatId) && !idle.isCompleted) idle.complete();
    }

    addListener(check);
    try {
      await idle.future;
    } finally {
      removeListener(check);
    }
  }

  /// Replies another device finished in a range a rewind here dropped
  /// (GAIA_REWIND_HLD.md §5.1), each moved into the range's auto-fork. A
  /// rewind is settled once its auto-fork has the range's end, or once it
  /// has waited [kGaiaLateReplyWait].
  Future<void> _moveLateReplies() async {
    if (_movingLate) return;
    _movingLate = true;
    try {
      for (final chat in [...chats]) {
        List<GaiaMessage>? stored;
        for (final rewind in chat.rewinds) {
          if (rewind.by != _deviceId ||
              _settledRewinds.contains(rewind.forkId)) {
            continue;
          }
          final fork = _chat(rewind.forkId);
          if (fork == null ||
              utcNow().difference(fork.createdAt) > kGaiaLateReplyWait ||
              (await _messagesOf(
                rewind.forkId,
              )).any((m) => m.seq >= rewind.to)) {
            _settledRewinds.add(rewind.forkId);
            continue;
          }
          stored ??= await _messagesOf(chat.id);
          for (final late in stored) {
            if (!rewind.covers(late.seq) ||
                late.isDeleted ||
                late.status == GaiaMessageStatus.streaming) {
              continue;
            }
            await _pipe.request('moveLate', {
              'late': late.toJson(),
              'copy': _copiesInto(rewind.forkId, [
                late,
              ], utcNow()).single.toJson(),
            });
          }
        }
      }
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] late reply not moved: $error');
    } finally {
      _movingLate = false;
    }
  }

  var _movingLate = false;

  /// [chatId]'s messages as stored, those deleted and those a rewind dropped
  /// too.
  Future<List<GaiaMessage>> _messagesOf(String chatId) async => [
    for (final json
        in (await _pipe.request('messages', {'chatId': chatId}))! as List)
      GaiaMessage.fromJson((json as Map).cast<String, Object?>()),
  ];

  /// The native session a fork of [source] at [point] starts from on this
  /// device (GAIA_FORKING_HLD.md §5.5): one of the source's sessions here
  /// that has every turn up to the fork, cut where they end (§5.2), on the
  /// adapter the source's tier runs on if it can. Null when there's none,
  /// and the fork hands its turns over instead (§6).
  Future<GaiaForkRecord?> _forkRecord(
    GaiaChat source,
    GaiaMessage point,
    List<GaiaMessage> list,
  ) async {
    final tier = source.tier;
    for (final adapter in {
      ?(tier == null ? null : agentFor(tier)?.adapter),
      kGaiaClaudeCodeAdapter,
      kGaiaCodexAdapter,
    }) {
      if (await _forkRecordOn(adapter, source, point, list)
          case final record?) {
        return record;
      }
    }
    return null;
  }

  /// [_forkRecord] on [adapter]. [quiet] doesn't show "Forking…" at [point]
  /// while it waits: a side question's (GAIA_BTW_HLD.md §5.1).
  Future<GaiaForkRecord?> _forkRecordOn(
    String adapter,
    GaiaChat source,
    GaiaMessage point,
    List<GaiaMessage> list, {
    bool quiet = false,
  }) async {
    final runner = _runners[adapter];
    if (runner is! GaiaSessionForker) return null;
    // What the fork's session knows: up to the message before a prompt
    // forked at, which its first send then names (§3). A reply cut short
    // counts as forking at its prompt: Claude Code's session holds the CLI's
    // placeholder for that turn, not the partial text shown, so the first
    // send hands both over (BUG-368).
    final cutShort =
        point.role != GaiaMessageRole.user &&
        const {
          GaiaMessageStatus.cancelled,
          GaiaMessageStatus.interrupted,
          GaiaMessageStatus.aborted,
        }.contains(point.status);
    final prompt = cutShort
        ? list.lastWhereOrNull(
            (m) => m.role == GaiaMessageRole.user && m.seq < point.seq,
          )
        : null;
    final lastSeq = point.role == GaiaMessageRole.user
        ? point.seq - 1
        : prompt != null
        ? prompt.seq - 1
        : point.seq;
    // The last prompt that session answered, which it must have.
    final answered = list.lastWhereOrNull(
      (m) => m.role == GaiaMessageRole.user && m.seq <= lastSeq,
    );
    if (answered == null) return null;
    GaiaAccount? account;
    GaiaAgentSession? session;
    for (final candidate in accountsFor(adapter)) {
      final mine =
          source.agentSessions[gaiaSessionKey(
            _deviceId,
            adapter: adapter,
            account: candidate.id,
          )];
      if (mine != null &&
          !source.rewound(mine.lastSeq) &&
          mine.lastSeq >= lastSeq &&
          (session == null || mine.lastSeq > session.lastSeq)) {
        account = candidate;
        session = mine;
      }
    }
    // A fork not sent in yet: its own record's source session, cut no later
    // than that record's cut, which is as far as the copies go (§10.5).
    String? endAt;
    if (source.fork case final pending?
        when session == null && pending.lastSeq >= lastSeq) {
      account = _accountForKey(adapter, pending.sessionKey);
      session = GaiaAgentSession(
        sessionId: pending.sourceSessionId,
        lastSeq: pending.lastSeq,
        pinned: pending.pinned,
      );
      endAt = pending.keepAt;
    }
    if (account == null || session == null) return null;
    // A turn running here on that session: its prompt may not have reached
    // the session's file yet. A fork's first turn runs on a session of its
    // own.
    final live = endAt == null && _running.contains(source.id)
        ? list.lastWhereOrNull(
            (m) =>
                m.status == GaiaMessageStatus.streaming &&
                m.adapter == adapter &&
                m.account == account!.id,
          )
        : null;
    final livePrompt = live == null
        ? null
        : list.lastWhereOrNull(
            (m) => m.role == GaiaMessageRole.user && m.seq < live.seq,
          );
    final awaiting = livePrompt != null && livePrompt.seq > lastSeq
        ? livePrompt.entryId
        : null;
    if (awaiting != null && !quiet) {
      _forkingAt = point.id;
      notifyListeners();
    }
    final String? keepAt;
    try {
      keepAt = await (runner as GaiaSessionForker).forkCut(
        chatId: source.id,
        sessionId: session.sessionId,
        account: account,
        after: answered.entryId,
        next: [
          for (final message in list)
            if (message.role == GaiaMessageRole.user && message.seq > lastSeq)
              message.entryId,
        ],
        awaiting: awaiting,
        endAt: endAt,
      );
    } on FileSystemException catch (error) {
      debugPrint('[gaia] fork of ${source.id} not native: $error');
      return null;
    }
    if (keepAt == null) return null;
    return GaiaForkRecord(
      sessionKey: gaiaSessionKey(
        _deviceId,
        adapter: adapter,
        account: account.id,
      ),
      sourceSessionId: session.sessionId,
      keepAt: keepAt,
      lastSeq: lastSeq,
      pinned: session.pinned,
    );
  }

  /// The fork record [chatId]'s first send on [to] forks with (§5.3), the
  /// source session copied to [to] first when it's another account's
  /// (§5.4). Null for none, as on another adapter, whose session the record
  /// isn't for; one whose session can't be had on [to] is dropped.
  Future<GaiaForkRecord?> _forkFor(
    String chatId,
    GaiaAgentRunner runner,
    GaiaAccount to,
  ) async {
    final fork = _chat(chatId)?.fork;
    if (fork == null) return null;
    if (_accountForKey(to.adapter, fork.sessionKey) == null) return null;
    if (await _forkSourceOn(fork, runner, to)) return fork;
    _dropFork(chatId);
    return null;
  }

  /// Whether [fork]'s source session can be forked on [to], an account of
  /// its adapter: copied there first when it's another's (§5.4).
  Future<bool> _forkSourceOn(
    GaiaForkRecord fork,
    GaiaAgentRunner runner,
    GaiaAccount to,
  ) async {
    final from = _accountForKey(to.adapter, fork.sessionKey);
    if (from == null) return false;
    if (from.id == to.id) return true;
    // A chat already followed the source session to [to]: that copy is the
    // newer one, and copying over it would lose its later turns.
    final toKey = gaiaSessionKey(
      _deviceId,
      adapter: to.adapter,
      account: to.id,
    );
    if (chats.any(
      (chat) => chat.agentSessions[toKey]?.sessionId == fork.sourceSessionId,
    )) {
      return true;
    }
    try {
      if (runner is GaiaSessionCopier &&
          await (runner as GaiaSessionCopier).copySession(
            sessionId: fork.sourceSessionId,
            from: from,
            to: to,
          )) {
        return true;
      }
    } on FileSystemException catch (error) {
      debugPrint('[gaia] fork source not copied to ${to.label}: $error');
    }
    return false;
  }

  /// [adapter]'s account here whose session key is [key].
  GaiaAccount? _accountForKey(String adapter, String key) =>
      accountsFor(adapter)
          .where(
            (account) =>
                gaiaSessionKey(
                  _deviceId,
                  adapter: adapter,
                  account: account.id,
                ) ==
                key,
          )
          .firstOrNull;

  /// Forgets [chatId]'s fork record: its session was made, or can't be.
  void _dropFork(String chatId) {
    chats = [
      for (final c in chats) c.id == chatId ? c.copyWith(clearFork: true) : c,
    ];
    unawaited(_request('dropFork', {'chatId': chatId}));
  }

  /// Pins or unpins [chatId], moving it in the list at once: pinned, to the
  /// bottom of its pinned chats.
  Future<void> setPinned(String chatId, bool pinned) async {
    final wasTemporary = _chat(chatId)?.temporary ?? false;
    chats = [
      for (final c in chats) c.id == chatId ? gaiaPinned(c, pinned, chats) : c,
    ]..sort(gaiaChatListed);
    notifyListeners();
    // Where it's shown, rather than worked out again against the stored
    // chats, which may not be these.
    final order = pinned ? _chat(chatId)?.order : null;
    await _request('setPinned', {
      'chatId': chatId,
      'pinned': pinned,
      'order': ?order,
    });
    // Pinned, a temporary one is read up to its last message now, which the
    // curator goes by (GAIA_TEMP_HLD.md §3.3).
    if (pinned && wasTemporary) await _refresh();
  }

  /// Archives or unarchives [chatId], moving it in the list at once.
  Future<void> setArchived(String chatId, bool archived) async {
    final wasTemporary = _chat(chatId)?.temporary ?? false;
    chats = [
      for (final c in chats) c.id == chatId ? gaiaArchived(c, archived) : c,
    ]..sort(gaiaChatListed);
    notifyListeners();
    await _request('setArchived', {'chatId': chatId, 'archived': archived});
    // Unarchived, a temporary one is read up to its last message now, which
    // the curator goes by (GAIA_TEMP_HLD.md §3.3).
    if (!archived && wasTemporary) await _refresh();
  }

  /// `/temp` (GAIA_TEMP_HLD.md §3): the chat in view made temporary, or an
  /// ordinary chat again; in a new chat, the chat its first send makes. The
  /// suggested memories it threw out, by id, for its toast's Undo; null when
  /// it turned temporary off.
  Future<List<String>?> toggleTemporary() async {
    final chat = currentChat;
    if (chat == null) {
      if (draftAbout == null) {
        newChatTemporary = !newChatTemporary;
      } else if (!_askTemporary.remove(currentChatId)) {
        _askTemporary.add(currentChatId!);
      }
      notifyListeners();
      return draftTemporary ? const [] : null;
    }
    final thrown = await setTemporary(chat.id, !chat.temporary);
    return chat.temporary ? null : thrown;
  }

  /// [chatId] made temporary, or an ordinary chat again with the
  /// suggestions making it temporary threw out, [restore], brought back
  /// (GAIA_TEMP_HLD.md §3.1, §3.3). Those it threw out, by id.
  Future<List<String>> setTemporary(
    String chatId,
    bool temporary, {
    List<String> restore = const [],
  }) async {
    chats = [
      for (final c in chats)
        c.id != chatId
            ? c
            : temporary
            ? gaiaTemporary(c)
            : gaiaArchived(c, false),
    ]..sort(gaiaChatListed);
    // Never read for memories from now on (§5).
    if (temporary) _curateSoon.remove(chatId)?.cancel();
    notifyListeners();
    final Object? result;
    try {
      result = await _pipe.request('setTemporary', {
        'chatId': chatId,
        'temporary': temporary,
        'restore': restore,
      });
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] setTemporary not saved: $error');
      await _refresh();
      rethrow;
    }
    // Read up to its last message now, which the curator goes by (§3.3).
    if (!temporary) await _refresh();
    return [...?((result as Map?)?['thrown'] as List?)?.cast<String>()];
  }

  /// What `/temp`'s toast says once [toggleTemporary] threw out [thrown];
  /// null for turned off.
  ({String title, String body}) temporaryNote(List<String>? thrown) =>
      thrown == null
      ? (
          title: 'Not temporary',
          body:
              "It stays on the chat lists, and what's said from now on can "
              'become a memory.',
        )
      : (
          title: 'Temporary chat',
          body:
              "It's archived when you leave, and nothing in it becomes a "
              'memory.${switch (thrown.length) {
                0 => '',
                1 => ' 1 suggested memory from it was thrown out.',
                final n => ' $n suggested memories from it were thrown out.',
              }}',
        );

  /// [chatId] dragged in the sidebar to [order] (`GaiaChat.order`).
  Future<void> reorderChat(String chatId, double order) async {
    final at = utcNow();
    chats = [
      for (final c in chats)
        c.id == chatId ? c.copyWith(order: order, orderedAt: at) : c,
    ]..sort(gaiaChatListed);
    notifyListeners();
    await _request('reorderChat', {'chatId': chatId, 'order': order});
  }

  /// [projectId] dragged in the sidebar to [order] (`GaiaProject.order`).
  Future<void> reorderProject(String projectId, double order) async {
    final at = utcNow();
    projects = [
      for (final p in projects)
        p.id == projectId ? p.copyWith(order: order, orderedAt: at) : p,
    ];
    notifyListeners();
    await _request('reorderProject', {'projectId': projectId, 'order': order});
  }

  /// A new chat started in [projectId] (GAIA_PROJECTS_HLD.md §3.2): its
  /// header shows the project, which can be changed before the first send
  /// as after it.
  void newChatIn(String? projectId) {
    newChat();
    newChatProject = projectId;
    notifyListeners();
  }

  /// The new chat's project changed in its header, before its first send.
  void pickNewChatProject(String? projectId) {
    newChatProject = projectId;
    notifyListeners();
  }

  /// Projects made by [createProject] with `unnamed`, not saved yet.
  final _unnamedProjects = <String>{};

  /// Whether [projectId] was made unnamed and isn't saved yet.
  bool isUnnamed(String projectId) => _unnamedProjects.contains(projectId);

  /// A project named [name], made at once; gives it back. With [unnamed],
  /// only on the list until [renameProject] names it, which saves it, or
  /// [dropProject] takes it off.
  Future<GaiaProject> createProject(String name, {bool unnamed = false}) async {
    final now = utcNow();
    final made = GaiaProject(
      id: _uuid.v4(),
      name: name,
      createdAt: now,
      updatedAt: now,
    );
    projects = [...projects, made];
    notifyListeners();
    if (unnamed) {
      _unnamedProjects.add(made.id);
    } else {
      await _request('putProject', {'project': made.toJson()});
    }
    return made;
  }

  /// Takes unnamed [projectId] off the list, never having saved it.
  void dropProject(String projectId) {
    _unnamedProjects.remove(projectId);
    projects = [
      for (final p in projects)
        if (p.id != projectId) p,
    ];
    notifyListeners();
  }

  Future<void> renameProject(String projectId, String name) async {
    final from = project(projectId);
    if (from == null || name.isEmpty || name == from.name) return;
    projects = [
      for (final p in projects) p.id == projectId ? p.copyWith(name: name) : p,
    ];
    notifyListeners();
    if (_unnamedProjects.remove(projectId)) {
      await _request('putProject', {'project': project(projectId)!.toJson()});
      return;
    }
    await _request('renameProject', {'projectId': projectId, 'name': name});
  }

  /// [projectId]'s folder on this device (GAIA_PROJECTS_HLD.md §4); null
  /// when it has none here.
  String? projectFolder(String? projectId) =>
      project(projectId)?.folderPaths[_deviceId];

  /// [projectId]'s folder on this device is [path], or none for null
  /// (GAIA_PROJECTS_HLD.md §4). Its chats get it from their next turn.
  Future<void> setProjectFolder(String projectId, String? path) async {
    final from = project(projectId);
    if (from == null || from.folderPaths[_deviceId] == path) return;
    projects = [
      for (final p in projects)
        p.id == projectId
            ? p.copyWith(folders: {...p.folders, _deviceId: path ?? ''})
            : p,
    ];
    notifyListeners();
    await _request('setProjectFolder', {'projectId': projectId, 'path': path});
  }

  /// [chatId] moved into [projectId], or out of its project for null
  /// (GAIA_PROJECTS_HLD.md §3.2). One replying picks it up on its next
  /// turn.
  Future<void> moveChat(String chatId, String? projectId) async {
    GaiaChat moved(GaiaChat c) {
      final moved = projectId == null
          ? c.copyWith(clearProjectId: true)
          : c.copyWith(projectId: projectId);
      // Pinned, to the bottom of the pinned chats there ([gaiaMoveChat]).
      return moved.pinned ? gaiaPinned(moved, true, chats) : moved;
    }

    chats = [for (final c in chats) c.id != chatId ? c : moved(c)]
      ..sort(gaiaChatListed);
    notifyListeners();
    // As for [setPinned].
    final chat = _chat(chatId);
    final order = chat != null && chat.pinned ? chat.order : null;
    await _request('setProject', {
      'chatId': chatId,
      'projectId': projectId,
      'order': ?order,
    });
    // Summarized here, the device that moved it (GAIA_PROJECTS_HLD.md §5.5).
    if (projectId != null &&
        _chat(chatId)?.currentSummary == null &&
        !debug.dummyMode) {
      unawaited(
        _shownMessages(chatId).then(
          (shown) =>
              shown == null ? null : _summarize(chatId, shown, moved: true),
        ),
      );
    }
  }

  /// Deletes [projectId] (GAIA_PROJECTS_HLD.md §3.3): its chats let go to
  /// no project, or with [withChats], deleted with it.
  Future<void> deleteProject(
    String projectId, {
    required bool withChats,
  }) async {
    projects = [
      for (final p in projects)
        if (p.id != projectId) p,
    ];
    final gone = {
      if (withChats)
        for (final chat in chats)
          if (chat.projectId == projectId) chat.id,
    };
    chats = [
      for (final c in chats)
        if (!gone.contains(c.id)) c,
    ];
    for (final chatId in gone) {
      _messages.remove(chatId);
    }
    if (newChatProject == projectId) newChatProject = null;
    if (gone.contains(currentChatId)) {
      newChat();
    } else {
      notifyListeners();
    }
    await _request('deleteProject', {
      'projectId': projectId,
      'withChats': withChats,
    });
  }

  /// Takes [chatId] off the list at once and deletes it in the main
  /// instance. Returns what [restoreChat] needs to undo it: when its images
  /// were taken off with it. Throws [GaiaPipeException] when it wasn't
  /// deleted, the list as it was again.
  Future<String?> deleteChat(String chatId) async {
    chats = [
      for (final c in chats)
        if (c.id != chatId) c,
    ];
    _messages.remove(chatId);
    if (currentChatId == chatId) {
      newChat();
    } else {
      notifyListeners();
    }
    try {
      final result = await _pipe.request('deleteChat', {'chatId': chatId});
      return (result as Map?)?['mediaDeletedAt'] as String?;
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] chat not deleted: $error');
      await _refresh();
      rethrow;
    }
  }

  /// [deleteChat] for [chatIds] at once, in one request. Returns each chat
  /// deleted's id to what [restoreChats] needs to undo it.
  Future<Map<String, String?>> deleteChats(List<String> chatIds) async {
    final gone = chatIds.toSet();
    chats = [
      for (final c in chats)
        if (!gone.contains(c.id)) c,
    ];
    gone.forEach(_messages.remove);
    if (gone.contains(currentChatId)) {
      newChat();
    } else {
      notifyListeners();
    }
    try {
      final result = await _pipe.request('deleteChats', {'chatIds': chatIds});
      return (result! as Map).cast<String, String?>();
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] chats not deleted: $error');
      await _refresh();
      rethrow;
    }
  }

  /// [restoreChat] for each of [deleted], from [deleteChats]; [open] in
  /// view again, once it's back.
  Future<void> restoreChats(
    Map<String, String?> deleted, {
    String? open,
  }) async {
    try {
      for (final MapEntry(key: chatId, value: at) in deleted.entries) {
        await _request('restoreChat', {'chatId': chatId, 'mediaDeletedAt': at});
      }
    } finally {
      // Those restored before one failed show.
      await _refresh();
    }
    if (open != null && _chat(open) != null) await selectChat(open);
  }

  /// Stops those of [chatIds] that are running, and waits till their runs
  /// have ended, so none writes to its chat after a delete.
  Future<void> stopAll(Iterable<String> chatIds) async {
    final ids = chatIds.where(isRunning).toList();
    if (ids.isEmpty) return;
    final ended = Completer<void>();
    void check() {
      if (!ids.any(isRunning) && !ended.isCompleted) ended.complete();
    }

    addListener(check);
    try {
      await Future.wait([for (final id in ids) stop(id)]);
      check();
      await ended.future;
    } finally {
      removeListener(check);
    }
    // A stopped message going back to the composer.
    await Future.wait([for (final id in ids) ?_takingBack[id]]);
  }

  /// With [open], as it was when deleted: the chat in view again, once
  /// it's back.
  Future<void> restoreChat(
    String chatId,
    String? mediaDeletedAt, {
    bool open = false,
  }) async {
    await _request('restoreChat', {
      'chatId': chatId,
      'mediaDeletedAt': mediaDeletedAt,
    });
    await _refresh();
    if (open && _chat(chatId) != null) await selectChat(chatId);
  }

  /// The chat and the JSON of the messages [_load] last fetched. A reply
  /// saving as it streams elsewhere refreshes the shown chat each second;
  /// one that came back unchanged isn't drawn again.
  (String, String)? _loaded;

  Future<void> _load(String chatId) async {
    final list = (await _pipe.request('messages', {'chatId': chatId}))! as List;
    // Even for a running chat, whose messages a run already set: its earlier
    // calls' results are only known kept once listed.
    try {
      await _toolResults?.list(chatId);
    } on FileSystemException catch (error) {
      debugPrint('[gaia] tool results not listed: $error');
    }
    // A run that started meanwhile has the newer list.
    if (_running.contains(chatId)) return;
    final loaded = (chatId, jsonEncode(list));
    if (loaded == _loaded && _messages.containsKey(chatId)) return;
    _loaded = loaded;
    final chat = _chat(chatId);
    _messages[chatId] = [
      for (final json in list)
        if (GaiaMessage.fromJson((json as Map).cast<String, Object?>())
            case final message
            // A rewind's, never shown here (GAIA_REWIND_HLD.md §5.1).
            when !(chat?.rewound(message.seq) ?? false))
          message,
    ];
    notifyListeners();
  }

  /// Runs a built-in command (§9.2). `/new` takes what's left of the draft
  /// with it.
  Future<void> runBuiltin(GaiaBuiltin builtin) async {
    switch (builtin) {
      // An Ask Gaia chat is about the card in front, so it stays (§7.1).
      case GaiaBuiltin.newChat:
        if (asking != null) {
          _note(
            'Not in an Ask Gaia chat',
            "This chat is about the memory in front of you. Esc goes back to "
                'the deck.',
          );
        } else {
          moveDraftToNewChat();
        }
      case GaiaBuiltin.stop:
        if (currentChatId case final chatId?) await stop(chatId);
      case GaiaBuiltin.remember:
        await remember('');
      case GaiaBuiltin.queue:
        await enqueue('');
      case GaiaBuiltin.queuePop:
        await popQueue(send: false);
      case GaiaBuiltin.queuePopSend:
        await popQueue(send: true);
      case GaiaBuiltin.drain:
        await toggleDrain();
      case GaiaBuiltin.stash:
        stashDraft();
      case GaiaBuiltin.stashPop:
        popStash();
      case GaiaBuiltin.thisControl:
        await attachThis();
      case GaiaBuiltin.btw:
        openBtws();
      // Picked from in the composer (GAIA_PROJECTS_HLD.md §7.5): sent from
      // elsewhere, as a popped queue's, there's nothing to pick from.
      case GaiaBuiltin.project:
        break;
      // Sent from elsewhere, as a popped queue's: its toast has no Undo.
      case GaiaBuiltin.temp:
        try {
          final note = temporaryNote(await toggleTemporary());
          _note(note.title, note.body);
        } on GaiaPipeException catch (error) {
          _note('Temporary chat not changed', '$error', error: true);
        }
      case GaiaBuiltin.usage:
        _usageOpens.add(null);
      case GaiaBuiltin.stats:
        _statsOpens.add(null);
      case GaiaBuiltin.controlOff:
        await setHand(GaiaHand.off);
        noteHand();
      case GaiaBuiltin.controlAsk:
        await setHand(GaiaHand.ask);
        noteHand();
      // The composer shows Auto's notice first; this is for a send from
      // elsewhere, which can't, as a popped queue's.
      case GaiaBuiltin.controlAuto:
        if (!await autoConsented()) {
          return _note(
            'Auto not turned on',
            "Pick Auto from the hand's menu once to read its notice.",
          );
        }
        await setHand(GaiaHand.auto);
        noteHand();
      case GaiaBuiltin.screen:
        final wasAuto = hand == GaiaHand.auto;
        await toggleSeeScreen();
        _note(
          canSeeScreen ? 'Screen on' : 'Screen off',
          canSeeScreen
              ? 'Gaia can see your screen in this chat.'
              : wasAuto
              ? "Gaia can't see your screen. Control dropped to Ask."
              : "Gaia can't see your screen in this chat.",
        );
      case GaiaBuiltin.window:
        toggleWindowContext();
      case GaiaBuiltin.routine:
        await openRoutineLaunch('');
    }
  }

  /// Routines and their runs (GAIA_ROUTINES_HLD.md §5), as the main instance
  /// last gave them.
  List<GaiaRoutine> routines = const [];
  List<GaiaRoutineRun> routineRuns = const [];

  /// The card `/routine` posted (§7.1): its routine, and the chat it was
  /// typed in, the run's home; null for a new chat. The run it started, once
  /// it has, which the card goes on showing.
  ({GaiaRoutine routine, String? chatId, String? runId})? routineLaunch;

  /// Runs this device's routine runs, one at a time (§8).
  late final GaiaRoutineRunner routineRunner = GaiaRoutineRunner(
    save: (run) async {
      routineRuns = [
        for (final kept in routineRuns)
          if (kept.id != run.id) kept,
        run,
      ];
      notifyListeners();
      // The debug menu's made-up run is never written. Its Pause or End
      // lets go of its made-up handoff, which no item turn waits on.
      if (routinePreview) {
        if (run.state != GaiaRunState.running &&
            routineRunner.handoff != null) {
          routineRunner.handoff = null;
          _routineChanged();
        }
        return;
      }
      try {
        await _pipe.request('putRun', {'run': run.toJson()});
      } on GaiaPipeException catch (error) {
        debugPrint('[gaia] routine run not saved: $error');
      }
    },
    sendItem: _sendItem,
    stopItem: (chatId, why) => stop(chatId, why: why),
    focused: _itemAddress,
    materials: _routineMaterials,
    planUsage: _routinePlan,
    submitted: () => {
      ...gaiaSubmittedUrls(routineRuns, landed: false),
      ...trackedUrls,
    },
    idle: gaiaUserIdle,
    hasChat: (chatId) => _chat(chatId) != null,
    submittedItem: _routineJob,
    contextWindow: (tier) => gaiaContextWindow(agentFor(tier)?.model),
    finished: _runFinished,
  )..addListener(_routineChanged);

  /// The Jobs tracker as routines need it (§7.3, §13.2), as last read: its
  /// stages in order, its seasons not archived, and its entries' links,
  /// normalized.
  List<String> jobStages = const [];
  List<({String id, String name})> jobSeasons = const [];
  Set<String> trackedUrls = const {};

  Future<void> loadJobTracker() async {
    try {
      final tracker = await _pipe.request('jobTracker');
      if (tracker is! Map) return;
      jobStages = [for (final stage in tracker['stages'] as List) '$stage'];
      jobSeasons = [
        for (final season in tracker['seasons'] as List)
          if (season is Map) (id: '${season['id']}', name: '${season['name']}'),
      ];
      trackedUrls = {
        for (final url in tracker['urls'] as List) gaiaNormalizeUrl('$url'),
      };
    } catch (error) {
      debugPrint('[gaia] jobs tracker not read: $error');
    }
  }

  /// Files submitted [item] of [run] in the Jobs tracker (§13.1), with no
  /// card to accept, and logs it as an accepted job proposal on the run's
  /// message, which puts it in the Actions tab with its Undo.
  Future<void> _routineJob(GaiaRoutineRun run, GaiaRunItem item) async {
    final routine = routines.firstWhereOrNull((r) => r.id == run.routineId);
    if (routine == null) {
      return _note(
        'Not added to the Jobs tracker',
        '${item.label}: its routine is gone.',
        error: true,
      );
    }
    final fields = gaiaJobFields(
      routine,
      item,
      day: DateTime.now(),
      runStarted: run.startedAt,
    );
    final Map<Object?, Object?> record;
    try {
      record = (await _pipe.request('routineJob', {'fields': fields}))! as Map;
    } on GaiaPipeException catch (error) {
      return _note(
        'Not added to the Jobs tracker',
        '${item.label}: ${error.message}',
        error: true,
      );
    }
    trackedUrls = {...trackedUrls, gaiaNormalizeUrl(item.url)};
    // What the card shows; the posting stays in the entry's notes.
    final shown = {
      for (final key in gaiaProposalFieldKeys(GaiaProposalEntity.job))
        key: fields[key],
    };
    await _putRunMessage(
      run,
      card: GaiaCardPart(
        id: _uuid.v4(),
        kind: GaiaCardKind.proposal,
        state: GaiaCardState.accepted,
        tool: 'routine',
        proposal: GaiaProposal(entity: GaiaProposalEntity.job, fields: shown),
        // Its own time in the Actions tab: the message is the run's (§17.3).
        answer: {
          'fields': shown,
          'committed': record.cast<String, Object?>(),
          'at': utcNow().toIso8601String(),
        },
      ),
    );
  }

  /// "I submitted it" on ready [item] of [run] (§13.1): it counts as
  /// submitted, and gets its Jobs tracker entry. A run not running has its
  /// summary rewritten to match. Why it can't, when it can't.
  Future<String?> markRoutineSubmitted(
    GaiaRoutineRun run,
    GaiaRunItem item,
  ) async {
    // The debug menu's made-up run is shown, never acted on.
    if (routinePreview) return 'Not in the preview.';
    // A run is written only by the device that ran it.
    if (run.deviceId != _deviceId) return 'That run was on another device.';
    final next = await routineRunner.submittedByYou(run, item);
    if (next == null) return null;
    await _routineJob(
      next,
      next.items.firstWhere(
        (kept) => kept.url == item.url && kept.chatId == item.chatId,
      ),
    );
    final routine = routines.firstWhereOrNull((r) => r.id == next.routineId);
    if (routine != null && next.state != GaiaRunState.running) {
      await _postRunSummary(routine, next);
    }
    return null;
  }

  /// A run done, ended or paused at the plan line: its summary (§12), and
  /// its side panel opened on it, so its end is seen with Gaia hidden or
  /// the panel closed (BUG-479). Not over Gaia in front in another mode (the
  /// window, a floater being typed in, a crop or pick-up), nor over another
  /// routine's launch card.
  Future<void> _runFinished(GaiaRoutine routine, GaiaRoutineRun run) async {
    // The debug menu's made-up run has no summary to write.
    if (routinePreview) return;
    final launch = routineLaunch;
    final shown = _window.shown;
    if (!(shown != null && shown != GaiaMode.panel && _window.foreground) &&
        (launch == null || launch.runId == run.id)) {
      routineLaunch = (
        routine:
            routines.firstWhereOrNull((r) => r.id == run.routineId) ?? routine,
        chatId: run.chatId,
        runId: run.id,
      );
      unawaited(openRoutinePanel());
    }
    await _postRunSummary(routine, run);
  }

  /// The run's summary in its launch chat (§12), once it's done, ended or
  /// paused at the plan line: counts and lists from the items, its usage,
  /// the utility model's narrative and the questions to answer.
  Future<void> _postRunSummary(GaiaRoutine routine, GaiaRoutineRun run) async {
    final seq = _summarySeq[run.id] = (_summarySeq[run.id] ?? 0) + 1;
    final asked = gaiaRunQuestions(run);
    final questions = asked.isEmpty
        ? asked
        : await _unansweredQuestions(routine, asked);
    final narrative = await _utility?.runNarrative(gaiaRunOutcomes(run));
    // A later summary of the run began meanwhile: it's the one written.
    if (_summarySeq[run.id] != seq) return;
    await _putRunMessage(
      run,
      summary: {
        'routine': routine.toJson(),
        'questions': questions,
        'narrative': ?narrative,
      },
    );
  }

  /// The latest summary begun of each run, by run id.
  final _summarySeq = <String, int>{};

  /// Which of [asked] the answer bank of [routine] doesn't answer yet
  /// (§10.1), by the utility model; all of them when it can't say.
  Future<List<String>> _unansweredQuestions(
    GaiaRoutine routine,
    List<String> asked,
  ) async {
    var answers = '';
    if (projectFolder(routine.projectId) case final folder?) {
      try {
        answers = await File(p.join(folder, 'answers.md')).readAsString();
      } on FileSystemException catch (error) {
        debugPrint('[gaia] answers.md not read: ${error.message}');
      }
    }
    return await _utility?.newQuestions(asked, answers) ?? asked;
  }

  /// **Answer these** (§10.1): a chat in [run]'s routine's project that asks
  /// the questions its items met that the answer bank doesn't answer yet,
  /// then appends the answers to `answers.md`. Why it can't, when it can't.
  Future<String?> answerRoutineQuestions(GaiaRoutineRun run) async {
    // The debug menu's made-up run is shown, never acted on.
    if (routinePreview) return 'Not in the preview.';
    final routine = routines.firstWhereOrNull((r) => r.id == run.routineId);
    if (routine == null) return 'Its routine is gone.';
    final asked = gaiaRunQuestions(run);
    final questions = asked.isEmpty
        ? asked
        : await _unansweredQuestions(routine, asked);
    if (questions.isEmpty) return 'The answer bank answers them already.';
    final chatId = _uuid.v4();
    final why = await _sendRemote(
      gaiaAnswerPrompt(routine, questions),
      chatId: chatId,
      tier: routine.tier,
      projectId: routine.projectId,
    );
    if (why != null) return why;
    await selectChat(chatId);
    return null;
  }

  /// Writes to [run]'s message in its launch chat (§12, §13.1): its
  /// [summary] (its routine, questions and narrative), or a tracker entry's
  /// [card] added. The host writes it from the message as stored, one write
  /// at a time with an Undo in the Actions tab, so neither undoes the other.
  Future<void> _putRunMessage(
    GaiaRoutineRun run, {
    Map<String, Object?>? summary,
    GaiaCardPart? card,
  }) async {
    final chatId = run.chatId;
    if (chatId == null || _chat(chatId) == null) {
      debugPrint('[gaia] run ${run.id} has no chat for its summary');
      return;
    }
    final name =
        routines.firstWhereOrNull((r) => r.id == run.routineId)?.name ?? '';
    final Object? written;
    try {
      written = await _pipe.request('runMessage', {
        'run': run.toJson(),
        'fallback':
            'Routine "$name": the applications it submitted, in the Jobs '
            'tracker.',
        'summary': ?summary,
        'card': ?card?.toJson(),
      });
    } on GaiaPipeException catch (error) {
      return debugPrint('[gaia] run message not written: $error');
    }
    if (written is! Map) return;
    final message = GaiaMessage.fromJson(written.cast<String, Object?>());
    if (_messages[chatId] case final shown?) {
      final at = shown.indexWhere((m) => m.id == message.id);
      at < 0 ? shown.add(message) : shown[at] = message;
      notifyListeners();
    }
  }

  void _routineChanged() {
    _syncRoutineSignals();
    notifyListeners();
  }

  /// What the main instance was last told to show for routines: the lit
  /// edge's label and whether the Resume hotkey is held.
  ({String? edge, bool hotkey})? _routineSignals;

  /// The screen edge lights while an attended run waits on the user (§9.3),
  /// and the Resume hotkey is held while a run is paused or waiting (§11.2).
  void _syncRoutineSignals() {
    final run = routineRunner.run;
    final waiting = routineRunner.waitingOnYou;
    final signals = (
      edge: waiting == null
          ? null
          : 'Your turn: ${waiting.isEmpty ? 'Gaia needs you' : waiting} · '
                '${_resumeCombo.isEmpty ? 'Resume' : _resumeCombo} to resume',
      hotkey: waiting != null || run?.state == GaiaRunState.paused,
    );
    if (signals == _routineSignals) return;
    _routineSignals = signals;
    unawaited(
      _pipe
          .request('routineSignals', {
            'edge': signals.edge,
            'hotkey': signals.hotkey,
          })
          .then<void>(
            (_) {},
            onError: (Object error) {
              debugPrint('[gaia] routine signals not sent: $error');
            },
          ),
    );
  }

  /// The Resume hotkey's combo (§11.2), as the settings have it.
  String get _resumeCombo => gaiaComboFor(GaiaKeybind.resume, keybinds);

  /// The Resume hotkey or a Resume button (§9.3, §11.2): an attended
  /// handoff goes on with [notes], or a paused run resumes, with [tokenCap]
  /// when given. The side panel comes back to follow it (BUG-484).
  Future<void> resumeRoutine({
    String? notes,
    int? tokenCap,
    bool toBank = false,
  }) async {
    // The debug menu's made-up run goes on as shown, with no item to run.
    if (routinePreview) {
      previewRoutine(state: GaiaRunState.running);
      return;
    }
    // A second click while the first still writes the bank would add its
    // note twice.
    if (_resuming) return;
    _resuming = true;
    try {
      await _resumeRoutine(notes: notes, tokenCap: tokenCap, toBank: toBank);
    } finally {
      _resuming = false;
    }
  }

  bool _resuming = false;

  Future<void> _resumeRoutine({
    String? notes,
    int? tokenCap,
    required bool toBank,
  }) async {
    // Nothing to resume: the panel stays as it was.
    final waited =
        routineRunner.handoff != null ||
        routineRunner.run?.state == GaiaRunState.paused;
    // A handoff's notes go to the answer bank too, as a parked item's do
    // (BUG-511). Not written, they still reach the item chat.
    var saved = false;
    if (toBank && (notes?.trim().isNotEmpty ?? false)) {
      final run = routineRunner.run;
      final item = run?.items.firstWhereOrNull(routineRunner.waitsOnYou);
      final routine = routines.firstWhereOrNull((r) => r.id == run?.routineId);
      if (item != null && routine != null) {
        if (await _toAnswerBank(routine, item, notes!) case final error?) {
          debugPrint('[gaia] routine handoff note: $error');
        } else {
          saved = true;
        }
      }
    }
    await routineRunner.resume(notes: notes, tokenCap: tokenCap, saved: saved);
    if (waited && routineRunner.run?.state == GaiaRunState.running) {
      await openRoutinePanel();
    }
  }

  /// A note on parked [item] of [run] (§10.2): kept on the item, added to
  /// the routine's `answers.md` under its question when [toBank], and the
  /// item queued to run again. Why it can't, when it can't.
  Future<String?> noteRoutineItem(
    GaiaRoutineRun run,
    GaiaRunItem item,
    String note, {
    required bool toBank,
  }) async {
    // The debug menu's made-up run is shown, never acted on.
    if (routinePreview) return 'Not in the preview.';
    final routine = routines.firstWhereOrNull((r) => r.id == run.routineId);
    if (routine == null) return 'Its routine is gone.';
    // Refused before the bank is written, or each try adds the note again.
    if (run.deviceId != _deviceId) return 'That run was on another device.';
    if (routineRunner.run case final current? when current.id != run.id) {
      return 'Another run is running or paused on this device. Resume or end '
          'it first.';
    }
    if (toBank && note.trim().isNotEmpty) {
      if (await _toAnswerBank(routine, item, note) case final error?) {
        return error;
      }
    }
    return retryRoutineItem(run, item, note: note);
  }

  /// [note] appended to [routine]'s `answers.md` under [item]'s question
  /// (§10.2). Why it wasn't, when it wasn't.
  Future<String?> _toAnswerBank(
    GaiaRoutine routine,
    GaiaRunItem item,
    String note,
  ) async {
    final folder = projectFolder(routine.projectId);
    if (folder == null) {
      return "The routine's project has no folder on this device.";
    }
    try {
      await File(p.join(folder, 'answers.md')).writeAsString(
        '\n\n## ${gaiaNoteQuestion(item)}\n\n${note.trim()}\n',
        mode: FileMode.append,
        flush: true,
      );
    } on FileSystemException catch (error) {
      return 'answers.md not written: ${error.message}';
    }
    return null;
  }

  /// The run and item whose item chat [chatId] is, the latest run's.
  (GaiaRoutineRun, GaiaRunItem)? _runItemIn(String? chatId) {
    if (chatId == null) return null;
    for (final run in [?routineRunner.run, ...routineRuns.reversed]) {
      if (run.items.firstWhereOrNull((item) => item.chatId == chatId)
          case final item?) {
        return (run, item);
      }
    }
    return null;
  }

  /// [text], typed in [item]'s chat (BUG-474): an attended handoff's notes
  /// for Resume, or a parked item's note for its Retry. Anything else, or a
  /// retry refused, goes back in the draft with why.
  Future<void> _messageToItem(
    GaiaRoutineRun run,
    GaiaRunItem item,
    String text,
    List<GaiaPastePart> pastes,
    List<GaiaDraftImage> images,
    List<GaiaFilePart> files,
  ) async {
    final chatId = item.chatId;
    final expanded = gaiaExpandPastes(text, pastes);
    String? why;
    if (images.isNotEmpty || files.isNotEmpty) {
      why = "A routine item's chat takes a note as text only.";
    } else if (routineRunner.waitsOnYou(item)) {
      await resumeRoutine(notes: expanded.trim());
      return;
    } else if (!gaiaItemParked(item)) {
      why = switch (item.status) {
        GaiaRunItemStatus.waiting => "It hasn't run yet.",
        GaiaRunItemStatus.running => "It's running.",
        GaiaRunItemStatus.submitted => 'It was submitted.',
        _ => 'It was skipped.',
      };
    } else {
      why = await noteRoutineItem(run, item, expanded, toBank: false);
    }
    if (why != null) {
      _note(
        'Not sent',
        "This is a routine item's chat, so a message goes to the item as a "
            'note for its Retry. $why',
        error: true,
      );
      return _giveBack(chatId, text, images, files, pastes);
    }
  }

  /// Runs parked [item] of [run] again (§10.2), with [note] added.
  Future<String?> retryRoutineItem(
    GaiaRoutineRun run,
    GaiaRunItem item, {
    String? note,
  }) async {
    // The debug menu's made-up run is shown, never acted on.
    if (routinePreview) return 'Not in the preview.';
    // Its tab is on the device that ran it.
    if (run.deviceId != _deviceId) return 'That run was on another device.';
    final routine = routines.firstWhereOrNull((r) => r.id == run.routineId);
    if (routine == null) return 'Its routine is gone.';
    final error = await routineRunner.retry(routine, run, item, note: note);
    if (error == null) {
      _noteQueued(item, withNote: note?.trim().isNotEmpty ?? false);
      // A finished run opened again shows on its card as live.
      if (routineLaunch case final launch? when launch.runId == run.id) {
        routineLaunch = (
          routine: routine,
          chatId: launch.chatId,
          runId: run.id,
        );
      }
      // Back to the run's window, which the note's typing took the front
      // from (§10.2).
      unawaited(_giveBackToRun());
    }
    return error;
  }

  /// Says where retried [item] went in the queue (BUG-478): its row leaves
  /// the parked ones, and a waiting item shows nowhere on the card.
  void _noteQueued(GaiaRunItem item, {required bool withNote}) {
    final run = routineRunner.run;
    final at =
        run?.items.indexWhere(
          (kept) =>
              kept.url == item.url &&
              kept.chatId == item.chatId &&
              kept.status == GaiaRunItemStatus.waiting,
        ) ??
        -1;
    if (run == null || at < 0) return;
    final ahead = run.items
        .take(at)
        .where((kept) => kept.status == GaiaRunItemStatus.waiting)
        .length;
    final busy = run.items.any(
      (kept) => kept.status == GaiaRunItemStatus.running,
    );
    _note(
      withNote ? 'Sent to the item as a note' : 'Queued to run again',
      run.state == GaiaRunState.paused
          ? 'It runs next when you resume the run.'
          : ahead > 0
          ? 'It runs after the $ahead ${ahead == 1 ? 'item' : 'items'} '
                'still waiting.'
          : busy
          ? 'It runs next.'
          : 'It runs now.',
    );
  }

  /// The side panel (§11): the Gaia window docked to the right edge, on top,
  /// without the focus.
  Future<void> openRoutinePanel() => _show(GaiaMode.panel);

  Future<void> closeRoutinePanel() async {
    if (_window.shown != GaiaMode.panel) return;
    _window.hide();
    onScreen.value = false;
    layout = GaiaMode.small;
    notifyListeners();
  }

  /// An item's chat, opened in the Gaia window, where an attended
  /// `ask_user` waits for its answer (§9.1).
  Future<void> openRoutineItemChat(String chatId) async {
    // The debug menu's made-up items have no chats, but for its question's.
    if (routinePreview && chatId != routineRunner.itemChat) return;
    await selectChat(chatId);
    await _show(GaiaMode.window);
  }

  /// The panel took the front from the run: the item's session goes on in
  /// its window.
  Future<void> _giveBackToRun() async {
    if (_window.shown != GaiaMode.panel || !_window.foreground) return;
    try {
      await _pipe.request('osResume', {'chatId': routineRunner.itemChat});
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] run not given the front back: $error');
    }
  }

  /// The open tabs of the browser windows, for the launch card (§7.2): each
  /// one's title and address. Reading one that isn't in front selects it,
  /// and the tab that was is selected again after.
  Future<List<({String title, String url})>> browserTabs() async {
    // The debug menu's launch card lists made-up tabs, leaving Chrome alone.
    if (routinePreview) {
      return const [
        (
          title: 'Platform Engineer - Orbit',
          url: 'https://boards.greenhouse.io/orbit/jobs/4417',
        ),
        (
          title: 'Software Engineer, Tools - Quill',
          url: 'https://jobs.lever.co/quill/9f2c',
        ),
      ];
    }
    final listed = await _pipe.request('browserTabs') as List? ?? const [];
    return [
      for (final tab in listed)
        if (tab is Map && tab['url'] is String)
          (title: '${tab['title'] ?? ''}', url: tab['url'] as String),
    ];
  }

  /// Reads the routines and runs; a run this device was running when Gaia
  /// went away is paused, its running item needing you (§8.7).
  Future<void> loadRoutines() async {
    try {
      final (listed, runs) = await (
        _pipe.request('routines'),
        _pipe.request('runs'),
      ).wait;
      routines = [
        for (final json in listed! as List)
          GaiaRoutine.fromJson((json as Map).cast()),
      ];
      routineRuns = [
        for (final json in runs! as List)
          GaiaRoutineRun.fromJson((json as Map).cast()),
      ];
    } catch (error) {
      debugPrint('[gaia] routines not read: $error');
      return;
    }
    await loadJobTracker();
    if (routineRunner.run == null) {
      for (final run in routineRuns.reversed) {
        if (run.deviceId != _deviceId ||
            (run.state != GaiaRunState.running &&
                run.state != GaiaRunState.paused)) {
          continue;
        }
        final routine = routines.firstWhereOrNull((r) => r.id == run.routineId);
        if (routine == null) continue;
        final paused = run.state == GaiaRunState.running
            ? gaiaRestartedRun(run)
            : run;
        routineRunner.adopt(routine, paused);
        if (!identical(paused, run)) await routineRunner.save(paused);
        break;
      }
    }
    notifyListeners();
  }

  /// Saves [routine], new, edited or deleted (§6). A new one's setup
  /// interview starts in its project, and opens.
  Future<void> saveRoutine(GaiaRoutine routine) async {
    final isNew = routines.every((kept) => kept.id != routine.id);
    routines = [
      for (final kept in routines)
        if (kept.id != routine.id) kept,
      if (!routine.isDeleted) routine,
    ];
    notifyListeners();
    await _pipe.request('putRoutine', {'routine': routine.toJson()});
    if (!isNew) return;
    final chatId = _uuid.v4();
    final started = Completer<String?>();
    unawaited(
      send(
        gaiaSetupInterviewPrompt(routine),
        remote: (
          chatId: chatId,
          tier: routine.tier,
          projectId: routine.projectId,
        ),
        started: started,
      ),
    );
    if (await started.future == null) await selectChat(chatId);
  }

  /// `/routine <name>` (§7.1): the launch card in the chat in view, or
  /// a note when there's no such routine.
  Future<void> openRoutineLaunch(String name) async {
    await loadRoutines();
    final wanted = name.trim().toLowerCase();
    final routine = routines.firstWhereOrNull(
      (routine) => routine.name.toLowerCase() == wanted,
    );
    // With no name, in a run's launch chat, its card comes back (BUG-481):
    // its ready items' "I submitted it", notes and Retry are there.
    if (wanted.isEmpty && routineRunner.run == null) {
      final last = routineRuns.lastWhereOrNull(
        (run) => run.chatId != null && run.chatId == currentChatId,
      );
      final of = routines.firstWhereOrNull((r) => r.id == last?.routineId);
      if (last != null && of != null) {
        routineLaunch = (routine: of, chatId: currentChatId, runId: last.id);
        notifyListeners();
        return;
      }
    }
    if (routine == null && routineRunner.run == null) {
      return _note(
        wanted.isEmpty ? 'Which routine?' : 'No routine named "${name.trim()}"',
        routines.isEmpty
            ? 'Make one in the Routines tab of the settings panel.'
            : 'Type /routine and one of: ${routines.map((r) => r.name).join(', ')}.',
        error: wanted.isNotEmpty,
      );
    }
    // One run at a time: its card instead, here (§7.1).
    final active = routineRunner.run;
    routineLaunch = (
      routine: routineRunner.routine ?? routine!,
      chatId: currentChatId,
      runId: active?.id,
    );
    notifyListeners();
  }

  void closeRoutineLaunch() {
    routineLaunch = null;
    notifyListeners();
  }

  /// Debug menu: a made-up routine run on the routine's card, side panel,
  /// lit edge and Resume hotkey, as a real run shows them, with nothing run.
  /// Held in memory only: never saved or synced. Its Pause, Resume and End
  /// change only what's shown; a note, Retry, "I submitted it" and Answer
  /// these are refused. Not while a real run is on this device.
  bool routinePreview = false;

  static const _previewRunId = 'routine-preview-run';
  static const _previewItemChat = 'routine-preview-item';

  /// Scripts the next turn of a chat plays, by chat id, whether or not
  /// scripted replies are on: the preview's question.
  final _previewScripts = <String, GaiaDebugScript>{};

  /// Whether a real run on this device keeps the preview off.
  bool get routinePreviewBlocked =>
      !routinePreview && routineRunner.run != null;

  /// The preview's launch card in the chat in view, or its run as [state]
  /// with its card, waiting on the user for [waiting] when given.
  void previewRoutine({GaiaRunState? state, String? waiting}) {
    if (routinePreviewBlocked) return;
    routinePreview = true;
    final run = state == null
        ? null
        : _previewRun(_previewRunId, state, chatId: currentChatId);
    final live = state == GaiaRunState.running || state == GaiaRunState.paused;
    routineRunner
      ..routine = _previewRoutine
      ..gate = null
      ..itemChat = null
      ..run = live ? run : null
      ..handoff = live && waiting != null
          ? (chatId: _previewItemChat, reason: waiting)
          : null;
    routineRuns = [
      for (final kept in routineRuns)
        if (kept.id != _previewRunId) kept,
      if (run != null && !live) run,
    ];
    routineLaunch = (
      routine: _previewRoutine,
      chatId: currentChatId,
      runId: run?.id,
    );
    _routineChanged();
  }

  /// Ends the preview: its card, panel, lit edge and hotkey go.
  void endRoutinePreview() {
    if (!routinePreview) return;
    routinePreview = false;
    routineRunner
      ..run = null
      ..routine = null
      ..handoff = null
      ..gate = null
      ..itemChat = null;
    routineRuns = [
      for (final kept in routineRuns)
        if (kept.id != _previewRunId) kept,
    ];
    if (routineLaunch?.routine.id == _previewRoutine.id) routineLaunch = null;
    unawaited(closeRoutinePanel());
    _routineChanged();
  }

  /// The preview's run waiting on an item's `ask_user` (§9.1): a new
  /// temporary chat stands in for the item's, where a scripted turn asks the
  /// question, then gives one fixed reply whatever the answer. Answer in
  /// chat opens it; the run goes back to running once the turn ends.
  Future<void> previewRoutineQuestion() async {
    if (routinePreviewBlocked) return;
    previewRoutine(state: GaiaRunState.running);
    const question = 'Which start date should I give?';
    final now = utcNow();
    final chat = GaiaChat(
      id: _uuid.v4(),
      title: 'Routine preview: Kestrel Systems',
      createdAt: now,
      updatedAt: now,
      lastMessageAt: now,
      temporaryAt: now,
      tier: GaiaTier.standard,
    );
    await _pipe.request('putChat', {'chat': chat.toJson()});
    chats = [chat, ...chats]..sort(gaiaChatListed);
    final gate = GaiaRoutineGate(
      routine: _previewRoutine,
      mode: GaiaRunMode.attended,
      itemUrl: 'https://jobs.ashbyhq.com/kestrel/5be0',
      uploadPaths: const [],
      isDuplicate: (_) => false,
      focused: () async => null,
      stopTurn: (_) {},
    )..asking = question;
    routineRunner
      ..gate = gate
      ..itemChat = chat.id;
    _routineChanged();
    _previewScripts[chat.id] = const GaiaDebugScript('A routine question', [
      GaiaDebugQuestion({
        'question': question,
        'options': [
          {'label': 'As soon as possible', 'description': ''},
          {'label': 'In two weeks', 'description': 'After notice at work'},
        ],
      }),
      GaiaDebugText(
        "Thanks, I've put that in and I'm carrying on with the form.",
      ),
    ]);
    unawaited(
      send(
        'Apply to Kestrel Systems — Full Stack Engineer: '
        'https://jobs.ashbyhq.com/kestrel/5be0',
        remote: (chatId: chat.id, tier: GaiaTier.standard, projectId: null),
      ).whenComplete(() {
        _previewScripts.remove(chat.id);
        // Not if the preview moved on meanwhile.
        if (!routinePreview || !identical(routineRunner.gate, gate)) return;
        routineRunner
          ..gate = null
          ..itemChat = null;
        _routineChanged();
      }),
    );
  }

  /// The summary a done run posts (§12), for the preview's run, in a new
  /// temporary chat, shown. Like [previewRoutineQuestion]'s, the chat is a
  /// real one, and stays behind.
  Future<void> postRoutinePreviewSummary() async {
    final now = utcNow();
    final chat = GaiaChat(
      id: _uuid.v4(),
      title: 'Routine preview',
      createdAt: now,
      updatedAt: now,
      lastMessageAt: now,
      temporaryAt: now,
    );
    await _pipe.request('putChat', {'chat': chat.toJson()});
    chats = [chat, ...chats]..sort(gaiaChatListed);
    await selectChat(chat.id);
    // Its own id: the message's id is the run's.
    final run = _previewRun(_uuid.v4(), GaiaRunState.done, chatId: chat.id);
    await _putRunMessage(
      run,
      summary: {
        'routine': _previewRoutine.toJson(),
        'questions': gaiaRunQuestions(run),
        'narrative':
            'Two applications went in, both for backend roles that matched '
            'your materials closely. Brightpath stopped at a portfolio link '
            "the materials don't have, and Halcyon was skipped for asking "
            'eight years of SRE work.',
      },
    );
  }

  static final _previewRoutine = GaiaRoutine(
    id: 'routine-preview',
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    name: 'Job applications',
    instructions: '',
    projectId: '',
  );

  /// The preview's nine items, as a run in [state] has them: one of each
  /// way an item ends, one running while the run is live, and three
  /// waiting until it's done.
  GaiaRoutineRun _previewRun(String id, GaiaRunState state, {String? chatId}) {
    Map<String, Object?> job(String company, String role, [String? asked]) => {
      'company': company,
      'role': role,
      'new_questions': [?asked],
    };
    final now = utcNow();
    final finished = state == GaiaRunState.done;
    final current = switch (state) {
      GaiaRunState.running => (GaiaRunItemStatus.running, null),
      GaiaRunState.paused => (GaiaRunItemStatus.needsYou, 'stopped by you'),
      GaiaRunState.ended => (GaiaRunItemStatus.needsYou, 'ended by you'),
      GaiaRunState.done => (GaiaRunItemStatus.submitted, 'submitted'),
    };
    return GaiaRoutineRun(
      id: id,
      createdAt: now,
      updatedAt: now,
      routineId: _previewRoutine.id,
      deviceId: _deviceId,
      chatId: chatId,
      mode: GaiaRunMode.attended,
      state: state,
      startedAt: now.subtract(const Duration(minutes: 47)),
      endedAt: state == GaiaRunState.done || state == GaiaRunState.ended
          ? now
          : null,
      stopReason: switch (state) {
        GaiaRunState.paused => 'stopped by you',
        GaiaRunState.ended => 'ended by you',
        _ => null,
      },
      usage: const GaiaRunUsage(
        input: 286000,
        output: 41000,
        cacheWrite: 85000,
        cacheRead: 1900000,
        planStart: {
          'claude': {'5-hour': 0.12, 'weekly': 0.31},
        },
        planEnd: {
          'claude': {'5-hour': 0.58, 'weekly': 0.37},
        },
      ),
      items: [
        GaiaRunItem(
          url: 'https://boards.greenhouse.io/northwind/jobs/101',
          status: GaiaRunItemStatus.submitted,
          reason: 'submitted',
          outcome: job(
            'Northwind',
            'Software Engineer',
            'Are you willing to relocate to Austin?',
          ),
        ),
        GaiaRunItem(
          url: 'https://jobs.lever.co/lumen/7a1d',
          status: GaiaRunItemStatus.ready,
          reason: 'filled in, waiting for you to submit',
          outcome: job('Lumen Labs', 'Backend Engineer'),
        ),
        GaiaRunItem(
          url: 'https://brightpath.wd5.myworkdayjobs.com/careers/job/221',
          status: GaiaRunItemStatus.needsYou,
          reason: "asks for a portfolio link the materials don't have",
          outcome: job(
            'Brightpath',
            'Platform Engineer',
            'A link to a portfolio or personal site?',
          ),
        ),
        GaiaRunItem(
          url: 'https://boards.greenhouse.io/halcyon/jobs/88',
          status: GaiaRunItemStatus.skipped,
          reason: 'skip rule: 8+ years of SRE work',
          posting: job('Halcyon', 'Senior SRE'),
        ),
        GaiaRunItem(
          url: 'https://apply.workable.com/tidewater/j/3C9E',
          status: GaiaRunItemStatus.failed,
          reason: "the page didn't load",
        ),
        GaiaRunItem(
          url: 'https://jobs.ashbyhq.com/kestrel/5be0',
          status: current.$1,
          reason: current.$2,
          chatId: _previewItemChat,
          posting: job('Kestrel Systems', 'Full Stack Engineer'),
        ),
        GaiaRunItem(
          url: 'https://boards.greenhouse.io/orbit/jobs/4417',
          status: finished
              ? GaiaRunItemStatus.submitted
              : GaiaRunItemStatus.waiting,
          reason: finished ? 'submitted' : null,
          outcome: finished ? job('Orbit', 'Platform Engineer') : null,
        ),
        GaiaRunItem(
          url: 'https://jobs.lever.co/quill/9f2c',
          status: finished
              ? GaiaRunItemStatus.skipped
              : GaiaRunItemStatus.waiting,
          reason: finished ? 'skip rule: on-site in Toronto' : null,
          posting: finished ? job('Quill', 'Software Engineer, Tools') : null,
        ),
        GaiaRunItem(
          url: 'https://apply.workable.com/fernway/j/8B1C',
          status: finished
              ? GaiaRunItemStatus.ready
              : GaiaRunItemStatus.waiting,
          reason: finished ? 'filled in, waiting for you to submit' : null,
          outcome: finished ? job('Fernway', 'Developer Experience') : null,
        ),
      ],
    );
  }

  /// Starts the launch card's run over [urls] (§7.1); why it can't, when it
  /// can't.
  Future<String?> startRoutine(
    List<String> urls, {
    required GaiaRunMode mode,
    String? googleAccount,
  }) async {
    final launch = routineLaunch;
    if (launch == null) return null;
    if (urls.isEmpty) return 'Paste at least one link.';
    // The debug menu's launch card starts its made-up run.
    if (routinePreview) {
      previewRoutine(state: GaiaRunState.running);
      return null;
    }
    if (routineRunner.run != null) {
      return 'Another run is running or paused on this device. Resume or '
          'end it first.';
    }
    if (!await autoConsented()) {
      return "Item chats run in Auto: pick Auto from the hand's menu once to "
          'read its notice.';
    }
    final folder = projectFolder(launch.routine.projectId);
    if (folder == null) {
      return "The routine's project has no folder on this device.";
    }
    final missing = [
      for (final name in [
        ...launch.routine.materials,
        ...launch.routine.uploads,
      ])
        if (!await File(p.join(folder, name)).exists()) name,
    ];
    if (missing.isNotEmpty) {
      return 'Missing from the project folder: ${missing.join(', ')}.';
    }
    final account = googleAccount?.trim() ?? '';
    final routine = account == (launch.routine.googleAccount ?? '')
        ? launch.routine
        : account.isEmpty
        ? launch.routine.copyWith(clearGoogleAccount: true)
        : launch.routine.copyWith(googleAccount: account);
    // Its summary and tracker entries need a chat (§12): one of its own when
    // it was started from a new chat.
    final String chatId;
    try {
      chatId = launch.chatId ?? await _routineChat(routine);
    } on GaiaPipeException catch (error) {
      return "The run's chat wasn't made: ${error.message}";
    }
    final now = utcNow();
    final run = GaiaRoutineRun(
      id: _uuid.v4(),
      createdAt: now,
      updatedAt: now,
      routineId: routine.id,
      deviceId: _deviceId,
      chatId: chatId,
      mode: mode,
      items: [for (final url in urls) GaiaRunItem(url: url)],
      startedAt: now,
      usage: GaiaRunUsage(
        planStart: gaiaPlanShares(await _routinePlan(routine)),
      ),
    );
    routineLaunch = (routine: launch.routine, chatId: chatId, runId: run.id);
    await routineRunner.start(routine, run);
    unawaited(openRoutinePanel());
    return null;
  }

  /// A chat of its own for a run of [routine] started from a new chat,
  /// shown, so the run's card stays in view above its composer.
  Future<String> _routineChat(GaiaRoutine routine) async {
    final now = utcNow();
    final chat = GaiaChat(
      id: _uuid.v4(),
      title: _clipTitle('Routine: ${routine.name}'),
      createdAt: now,
      updatedAt: now,
      lastMessageAt: now,
    );
    await _pipe.request('putChat', {'chat': chat.toJson()});
    chats = [chat, ...chats]..sort(gaiaChatListed);
    await selectChat(chat.id);
    return chat.id;
  }

  /// One item's turn (§8.1): a fresh temporary chat in the routine's
  /// project, in Auto, on its tier, its tools through the item's gate.
  /// Titled for the posting once it's known.
  Future<({GaiaMessageStatus status, String? error})?> _sendItem(
    GaiaItemTurn turn,
  ) async {
    // A retry or a Resume goes on in the item's chat (§9.3, §10.2), unless
    // it's gone: then the item starts afresh.
    final resume = turn.resume;
    _itemEnded.remove(turn.chatId);
    // In Auto, a retry's or a Resume's turn in its old chat too, whose grants
    // may have been turned off since (BUG-485).
    if (_chat(turn.chatId) case final chat?
        when !(chat.grants[_deviceId]?.isAuto ?? false)) {
      try {
        await _pipe.request('setAuto', {
          'chatId': chat.id,
          'on': true,
          'consented': false,
        });
        chats = [
          for (final c in chats)
            c.id == chat.id
                ? c.copyWith(
                    grants: {
                      ...c.grants,
                      _deviceId: GaiaGrant(
                        seeScreen: true,
                        canControl: true,
                        auto: true,
                        at: utcNow(),
                      ),
                    },
                  )
                : c,
        ];
      } on GaiaPipeException catch (error) {
        debugPrint('[gaia] item chat not put in Auto: $error');
      }
    }
    await send(
      resume != null && _chat(turn.chatId) != null ? resume : turn.prompt,
      remote: (
        chatId: turn.chatId,
        tier: turn.routine.tier,
        projectId: turn.routine.projectId,
      ),
      routine: turn,
    );
    final reported = turn.gate.outcome ?? turn.gate.posting;
    if (reported?['company'] case final String company
        when company.trim().isNotEmpty) {
      final role = '${reported!['role'] ?? ''}'.trim();
      await renameChat(
        turn.chatId,
        _clipTitle(role.isEmpty ? company : '$company — $role'),
      );
    }
    // Null when the turn didn't start.
    return _itemEnded.remove(turn.chatId);
  }

  /// The address of the window [chatId]'s os_ tools work on, as a URL
  /// (Chrome's address bar leaves out `https://`); null off a browser page,
  /// or when it can't be read.
  Future<String?> _itemAddress(String chatId) async {
    try {
      final answer =
          (await _pipe.request('osRead', {
                'chatId': chatId,
                'tool': 'os_focused_window',
                'arguments': <String, Object?>{},
              }))!
              as Map;
      final address = RegExp(
        r'^Address: (.+)$',
        multiLine: true,
      ).firstMatch(answer['text']! as String)?.group(1)?.trim();
      return address == null ? null : gaiaAddressUrl(address);
    } on GaiaPipeException {
      return null;
    }
  }

  /// [routine]'s materials, read from its project's folder by name, and its
  /// uploads' paths there (§8.2).
  Future<GaiaRoutineMaterials> _routineMaterials(GaiaRoutine routine) async {
    final folder = projectFolder(routine.projectId) ?? '';
    Future<String> read(String name) async {
      try {
        return await File(p.join(folder, name)).readAsString();
      } on FileSystemException {
        return '(missing)';
      }
    }

    return (
      files: {for (final name in routine.materials) name: await read(name)},
      uploads: {for (final name in routine.uploads) name: p.join(folder, name)},
    );
  }

  /// The plan windows of the account [routine]'s tier runs on (§8.8.2),
  /// read again unless they were within the minute. A limit a run hit
  /// counts as full.
  Future<Map<String, List<GaiaPlanWindow>>> _routinePlan(
    GaiaRoutine routine,
  ) async {
    final agent = agentFor(routine.tier);
    if (agent == null) return const {};
    final account = currentAccount(agent.adapter);
    final checked = _usageCheckedAt[account.key];
    if (checked == null ||
        DateTime.now().difference(checked) > const Duration(minutes: 1)) {
      await _readUsage(account);
    }
    final known = _trackedUsage(account);
    final model = agent.model.toLowerCase();
    return {
      account.key: [
        if (_hitLimit(account.key))
          (name: 'plan', used: 1.0, resetsAt: _limitHits[account.key]),
        for (final window in known?.windows ?? const <GaiaUsageWindow>[])
          if (window.kind != GaiaUsageKind.weeklyModel ||
              model.contains((window.model ?? '').toLowerCase()))
            (
              name: gaiaLimitName(window),
              used: window.usedNow,
              resetsAt: window.resetsAt,
            ),
      ],
    };
  }

  /// The hand's toast, after a command set it.
  void noteHand() => switch (hand) {
    GaiaHand.off => _note(
      'Control off',
      "Gaia can't click or type in this chat.",
    ),
    GaiaHand.ask => _note('Control: Ask', 'A card before each step list.'),
    GaiaHand.auto => _note('Control: Auto', 'No cards, commands too.'),
  };

  /// E over Gaia itself (§15.2): asks the composer to attach what's selected
  /// in the chat.
  Stream<void> get quoteAsks => _quoteAsks.stream;
  final _quoteAsks = StreamController<void>.broadcast();

  /// Asks the window to show the usage bars (`/usage`).
  Stream<void> get usageOpens => _usageOpens.stream;
  final _usageOpens = StreamController<void>.broadcast();

  /// Asks the window to show the lifetime stats (`/stats`).
  Stream<void> get statsOpens => _statsOpens.stream;
  final _statsOpens = StreamController<void>.broadcast();

  /// Each chat's side questions as last loaded (GAIA_BTW_HLD.md §2), oldest
  /// first; a streaming one of this device's as it now stands.
  final _btws = <String, List<GaiaBtw>>{};
  final _liveBtws = <String, GaiaBtw>{};

  /// Ticks as a side question's answer streams in: what the panel redraws
  /// on, rather than all of Gaia.
  final btwStreamed = ValueNotifier(0);

  /// Asks the window to open the side questions at a btw's id, or at the
  /// chat's last for null (§8.2).
  Stream<String?> get btwOpens => _btwOpens.stream;
  final _btwOpens = StreamController<String?>.broadcast();

  /// Whether the side questions are open: the chip shows only while they're
  /// not (§8.2).
  bool get btwPanelOpen => _btwOpenOn != null;

  /// The chat the side questions are open on; null while closed. Here, not
  /// in the panel, so a panel built afresh, as the window switching to or
  /// from a floater builds it, opens again as it was.
  String? get btwOpenOn => _btwOpenOn;
  set btwOpenOn(String? chatId) {
    if (_btwOpenOn == chatId) return;
    _btwOpenOn = chatId;
    notifyListeners();
  }

  String? _btwOpenOn;

  /// Set while a side question's fork flies: a refresh the host asks for
  /// then (as the fork's own save brings) would rebuild all of Gaia
  /// mid-flight, so it waits until the flight lands.
  set refreshHeld(bool held) {
    if (held) {
      _refreshHeld ??= false;
      return;
    }
    final asked = _refreshHeld ?? false;
    _refreshHeld = null;
    if (asked) unawaited(_refresh().then((_) => _drainIdle()));
  }

  /// Null when not held; true once a refresh was asked for meanwhile.
  bool? _refreshHeld;

  /// The btw last shown on each chat, which the panel opens at again.
  final btwLastViewed = <String, String>{};

  /// The btw the panel shows while open, so its end raises no toast.
  String? btwShown;

  /// [chatId]'s side questions, oldest first.
  List<GaiaBtw> btwsFor(String? chatId) {
    if (chatId == null) return const [];
    final loaded = _btws[chatId] ?? const [];
    return [
      for (final btw in loaded) _liveBtws[btw.id] ?? btw,
      for (final live in _liveBtws.values)
        if (live.chatId == chatId && !loaded.any((btw) => btw.id == live.id))
          live,
    ];
  }

  /// Side questions whose backend has gone quiet for [_btwQuietAfter] where
  /// it shouldn't: a dropped connection can take the CLI minutes to notice,
  /// and it says nothing until then. Not saved.
  final _quietBtws = <String>{};
  static const _btwQuietAfter = Duration(seconds: 20);

  bool btwQuiet(String id) => _quietBtws.contains(id);

  /// Side questions asked again, having had no response at all in
  /// [_btwResendAfter], until that one gets one. Not saved.
  final _resentBtws = <String>{};
  static const _btwResendAfter = Duration(seconds: 45);

  bool btwResent(String id) => _resentBtws.contains(id);

  /// Btw [id] held up by nothing any more.
  void _clearBtwTrouble(String id) {
    _quietBtws.remove(id);
    _resentBtws.remove(id);
    _retrying.remove(id);
    _cutOff.remove(id);
    _endWait(id);
  }

  /// Whether btw [id] is running here, so it can be stopped.
  bool btwRunning(String id) => _liveBtws.containsKey(id);

  Future<void> _loadBtws(String chatId) async {
    try {
      final listed = await _pipe.request('btws', {'chatId': chatId});
      if (listed is! List) return;
      // What a read changes that isn't streaming here: a streaming one's
      // saves come back as reads, and its panel redraws on [btwStreamed].
      List<(String, int)> settled(List<GaiaBtw>? btws) => [
        for (final btw in btws ?? const <GaiaBtw>[])
          if (!_liveBtws.containsKey(btw.id)) (btw.id, btw.version),
      ];
      final had = settled(_btws[chatId]);
      final hadPreviews = _btwPreviews.isNotEmpty;
      _endBtwPreviews();
      _btws[chatId] = [
        for (final json in listed)
          GaiaBtw.fromJson((json as Map).cast<String, Object?>()),
      ];
      if (hadPreviews || !listEquals(had, settled(_btws[chatId]))) {
        notifyListeners();
      }
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] side questions not read: $error');
    }
  }

  /// `/btw` alone (§8.2).
  void openBtws() => _btwOpens.add(null);

  /// A search's side question (§9): its chat opened, then the panel at it.
  Future<void> revealBtw(String chatId, String btwId) async {
    await selectChat(chatId);
    await _loadBtws(chatId);
    _btwOpens.add(btwId);
  }

  /// Asks [question] about the chat in view, beside it (§3): it runs as a
  /// run of its own, keyed by the btw, and never enters the chat. With no
  /// tools, on a native fork of the chat's session here where there is one
  /// (§5.1), else by handoff (§5.2): the chat's transcript up to the btw's
  /// anchor. [retried] is the quotes of one asked again, in place of the
  /// draft's, which stay on it.
  Future<void> askBtw(String question, {List<GaiaQuotePart>? retried}) async {
    final chatId = currentChatId;
    final chat = chatId == null ? null : _chat(chatId);
    if (chat == null) {
      return _note(
        'Nothing to ask about yet',
        'Side questions are about a chat. Send a message first.',
        error: true,
      );
    }
    if (aborted) return _note('Gaia is aborted', 'Rearm to ask.', error: true);
    // The draft's quote chips go with it, and off the draft (§8.4).
    final quotes = retried ?? [...draftQuotes];
    if (retried == null) draftQuotes.clear();
    if (!_messages.containsKey(chat.id)) await _load(chat.id);
    final messages = [
      for (final message in _messages[chat.id] ?? const <GaiaMessage>[])
        if (!message.isDeleted) message,
    ];
    // Mid-reply, the reply's prompt and its text so far go in the btw's own
    // prompt, and its history stops before them (§5).
    final answering = isRunning(chat.id)
        ? messages.lastWhereOrNull(
            (m) =>
                m.role == GaiaMessageRole.assistant &&
                m.status == GaiaMessageStatus.streaming,
          )
        : null;
    final asking = answering == null
        ? null
        : messages.lastWhereOrNull(
            (m) => m.role == GaiaMessageRole.user && m.seq < answering.seq,
          );
    final anchorSeq =
        messages
            .where((m) => asking == null || m.seq < asking.seq)
            .lastOrNull
            ?.seq ??
        -1;
    final tier = chat.tier ?? nextTier;
    final agent = agentFor(tier);
    final runner = agent == null ? null : _runners[agent.adapter];
    final account = agent == null ? null : currentAccount(agent.adapter);
    final now = utcNow();
    final earlier = [
      for (final btw in btwsFor(chat.id))
        if (btw.status == GaiaMessageStatus.complete &&
            !_btwPreviews.contains(btw.id))
          btw,
    ];
    var btw = GaiaBtw(
      id: _uuid.v4(),
      chatId: chat.id,
      question: question,
      quotes: quotes,
      status: GaiaMessageStatus.streaming,
      anchorSeq: anchorSeq,
      deviceId: _deviceId,
      tier: tier,
      model: agent?.model,
      adapter: agent?.adapter,
      account: account?.id,
      createdAt: now,
      updatedAt: now,
    );
    _liveBtws[btw.id] = btw;
    notifyListeners();
    _btwOpens.add(btw.id);
    var lastSave = DateTime.now();
    Future<void> save() async {
      lastSave = DateTime.now();
      try {
        await _pipe.request('putBtw', {'btw': btw.toJson()});
      } on GaiaPipeException catch (error) {
        debugPrint('[gaia] side question not saved: $error');
      }
    }

    await save();
    final key = 'btw:${btw.id}';
    // No provider in dummy mode, as for a chat's reply: the dummy script.
    final dummy = debug.dummyMode;
    var builder = GaiaTurnBuilder();
    Timer? quiet;
    // Claude Code only: Codex doesn't say when its model starts answering,
    // so a long think would look the same.
    void listenForQuiet() {
      quiet?.cancel();
      if (dummy || agent?.adapter != kGaiaClaudeCodeAdapter) return;
      quiet = Timer(_btwQuietAfter, () {
        _quietBtws.add(btw.id);
        btwStreamed.value++;
      });
    }

    // Asked again once, when nothing at all comes back: a new process has a
    // new connection, where the first could wait minutes on a dead one.
    Timer? resend;
    Future<void>? resending;
    var resent = false;

    try {
      if (agent == null || runner == null) {
        throw GaiaRunException(
          agent == null
              ? 'No agent is set for ${tier.label}. Pick one on the Gaia page.'
              : "${agent.label} can't run on this device.",
        );
      }
      // [fork] the chat's session here cut at the anchor, caught up on what
      // it lacks (§5.1); null hands the chat over (§5.2). [chained]: it's an
      // earlier btw's session instead, which has those as turns of its own
      // (§4.1), so they aren't told again. [inside]: [fork] has the reply
      // running up to its last finished tool call (§5.1).
      Future<GaiaTurnResult> ask(
        GaiaForkRecord? fork, {
        bool chained = false,
        bool inside = false,
      }) async {
        final transcript = dummy
            ? ''
            : await _btwTranscript(
                chat.id,
                anchorSeq,
                lastSeq: fork?.lastSeq ?? -1,
              );
        final prompt = [
          if (transcript.isNotEmpty) transcript,
          gaiaBtwPrompt(
            question,
            quotes: quotes,
            earlier: chained ? const [] : earlier,
            asking: asking,
            answering: answering,
            inside: inside,
          ),
        ].join('\n');
        if (aborted || !_liveBtws.containsKey(btw.id)) {
          throw StateError('Stopped.');
        }
        void onEvent(GaiaAgentEvent event) {
          if (resending != null || !_liveBtws.containsKey(btw.id)) return;
          if (_noteRetry(btw.id, event)) btwStreamed.value++;
          final changed = builder.apply(event);
          // It's answering, or has said it's retrying. Thinking comes after
          // a message's start and shows nothing, so only text is timed on.
          if (changed || event is GaiaMessageStart || event is GaiaRetrying) {
            quiet?.cancel();
            resend?.cancel();
            if (_quietBtws.remove(btw.id) | _resentBtws.remove(btw.id)) {
              btwStreamed.value++;
            }
          }
          if (!changed) return;
          listenForQuiet();
          if (event is GaiaBlocksAbandoned) {
            _cutOff[btw.id] = '';
          } else if (event is! GaiaTextStart) {
            _cutOff.remove(btw.id);
          }
          btw = _liveBtws[btw.id] = btw.copyWith(answer: _btwAnswer(builder));
          btwStreamed.value++;
          _noteWriting(
            btw.id,
            writing: btw.answer.isNotEmpty,
            changed: () => btwStreamed.value++,
          );
          if (DateTime.now().difference(lastSave) > _persistEvery) {
            unawaited(save());
          }
        }

        if (dummy) {
          return _scripted.send(
            chatId: key,
            script: gaiaDummyScript,
            replyDelay: debug.replyDelay,
            streamSpeed: debug.streamSpeed,
            onEvent: onEvent,
            tools: const _NoTools(),
          );
        }
        // The chat's, which its system prompt lists: the btw's fork reads
        // the chat's prompt cache only with the same (GAIA_BTW_HLD.md §6).
        final directories = await _runDirectories(
          chat.id,
          _messages[chat.id] ?? const [],
        );
        Future<GaiaTurnResult> send() => runner.send(
          chatId: key,
          sessionId: null,
          model: agent.model,
          effort: agent.effort,
          prompt: prompt,
          account: account,
          promptId: btw.id,
          directories: directories,
          fork: fork == null
              ? null
              : (sessionId: fork.sourceSessionId, keepAt: fork.keepAt),
          toolless: true,
          // Gated as its item chat's routine turns are, so its flags, and with
          // them its prompt cache, are the chat's (GAIA_BTW_HLD.md §6).
          tools: _BtwTools(gated: _runItemIn(chat.id) != null),
          tier: tier,
          onEvent: onEvent,
        );

        listenForQuiet();
        if (!resent && agent.adapter == kGaiaClaudeCodeAdapter) {
          resend = Timer(_btwResendAfter, () {
            debugPrint('[gaia] side question ${btw.id}: no response, resent');
            resent = true;
            resending = runner.stop(key);
            _resentBtws.add(btw.id);
            btwStreamed.value++;
          });
        }
        try {
          final result = await send();
          if (resending == null) return result;
        } catch (_) {
          if (resending == null) rethrow;
        } finally {
          resend?.cancel();
        }
        // The silent one's gone before its key is run again.
        await resending;
        runner.forgetStop(key);
        resending = null;
        if (aborted || !_liveBtws.containsKey(btw.id)) {
          throw StateError('Stopped.');
        }
        return send();
      }

      // A reply running with a tool call made: cut inside it, so the btw
      // sees what its finished calls got (§5.1). An earlier btw's session
      // has only what had finished when it was asked.
      final tooled =
          answering?.parts.any((part) => part is GaiaActivityPart) ?? false;
      final chain = account == null || dummy || tooled
          ? null
          : await _btwChain(chat, anchorSeq, earlier, runner, account);
      final inside = account == null || dummy || !tooled || asking == null
          ? null
          : await _btwInside(
              chat,
              asking,
              answering!,
              anchorSeq,
              runner,
              account,
            );
      var fork =
          chain ??
          inside ??
          (account == null || dummy
              ? null
              : await _btwFork(chat, anchorSeq, runner, account));
      var result = await ask(
        fork,
        chained: chain != null,
        inside: inside != null,
      );
      // Refused, or failed with nothing to show, as a fork's first turn is
      // (GAIA_FORKING_HLD.md §10.5): asked again, with nothing said.
      bool refused() =>
          fork != null &&
          _liveBtws.containsKey(btw.id) &&
          (!result.sessionFound ||
              (result.isError &&
                  builder.finished.isEmpty &&
                  !gaiaRunLimited(result.text) &&
                  !gaiaRunAuthFailed(result.text)));
      // An earlier btw's session: on the chat's instead, told of them.
      if (chain != null && refused()) {
        fork = await _btwFork(chat, anchorSeq, runner, account!);
        builder = GaiaTurnBuilder();
        result = await ask(fork);
      }
      // The chat's: by handoff.
      if (refused()) {
        fork = null;
        builder = GaiaTurnBuilder();
        result = await ask(null);
      }
      // A fork that didn't hold may know later turns: said beside the
      // answer, and forking it hands the chat over rather than carry it on.
      final notice = fork == null ? null : result.notice;
      // Stopped or aborted while it ran, whatever the run itself said.
      if (aborted || !_liveBtws.containsKey(btw.id)) {
        throw StateError('Stopped.');
      }
      btw = btw.copyWith(
        answer: _btwAnswer(builder),
        status: result.isError
            ? GaiaMessageStatus.error
            : GaiaMessageStatus.complete,
        error: result.isError
            ? gaiaRunErrorText(result.text, account)
            : notice == null
            ? null
            : "This answer may know more of the chat than it was asked at: "
                  "the chat's session may not have been cut where it was.",
        // Only Claude Code's carries on as a chat: Codex keeps a tool-less
        // thread out of chats, which it would have no shell in (§6).
        session:
            !dummy &&
                !result.isError &&
                notice == null &&
                result.sessionFound &&
                result.sessionId.isNotEmpty &&
                account != null &&
                agent.adapter == kGaiaClaudeCodeAdapter
            ? GaiaBtwSession(
                sessionKey: gaiaSessionKey(
                  _deviceId,
                  adapter: agent.adapter,
                  account: account.id,
                ),
                sessionId: result.sessionId,
                // A fork's are its source's; handed over, it's given none.
                pinned: fork != null ? fork.pinned : const [],
              )
            : null,
      );
    } catch (error) {
      final failed = !aborted && _liveBtws.containsKey(btw.id);
      btw = btw.copyWith(
        answer: _btwAnswer(builder),
        status: aborted
            ? GaiaMessageStatus.aborted
            : failed
            ? GaiaMessageStatus.error
            : GaiaMessageStatus.cancelled,
        error: failed ? gaiaRunErrorText('$error', account) : null,
      );
    }
    quiet?.cancel();
    _clearBtwTrouble(btw.id);
    // Shown as it ended while it's saved; one cleared meanwhile isn't.
    if (_liveBtws.containsKey(btw.id)) _liveBtws[btw.id] = btw;
    btwStreamed.value++;
    await save();
    // Never taken back: what a stop kept for that goes once it's ended.
    for (final runner in _runners.values) {
      runner.forgetStop(key);
    }
    _settleBtw(btw);
    btwStreamed.value++;
    _reportBtw(btw);
    await _loadBtws(chat.id);
  }

  /// A side question answered or failed raises a toast as a finished reply
  /// does (§14), unless the panel is showing it with Gaia in front. Clicked,
  /// it opens the btw.
  void _reportBtw(GaiaBtw btw) {
    if (!_notifyOnDone || draining != null) return;
    if (_window.foreground && btwShown == btw.id) return;
    final String title;
    final String body;
    switch (btw.status) {
      case GaiaMessageStatus.complete:
        title = 'Side question answered';
        final line = btw.question.trim().split('\n').first;
        body = line.length > 120 ? '${line.substring(0, 120)}…' : line;
      case GaiaMessageStatus.error:
        title = 'Side question failed';
        body = btw.error ?? '';
      default:
        return;
    }
    _toast(
      btw.chatId,
      title,
      body,
      tag: btw.status == GaiaMessageStatus.error
          ? 'Side question failed'
          : 'Side question',
      error: btw.status == GaiaMessageStatus.error,
      btwId: btw.id,
    );
  }

  /// Btw [btw], no longer running here, shown as it ended until the chat's
  /// side questions are read again, rather than as last read.
  void _settleBtw(GaiaBtw btw) {
    _liveBtws.remove(btw.id);
    // Only in place: one cleared meanwhile isn't put back.
    final loaded = _btws[btw.chatId];
    if (loaded == null) return;
    _btws[btw.chatId] = [
      for (final stored in loaded) stored.id == btw.id ? btw : stored,
    ];
  }

  /// A side question's answer as it stands: its text, without the tools it
  /// has none of.
  static String _btwAnswer(GaiaTurnBuilder builder) => [
    for (final part in builder.finished)
      if (part is GaiaTextPart) part.text,
  ].join('\n\n');

  /// The native fork a side question about [chat] at [anchorSeq] runs on
  /// (§5.1): the chat's session here on [account]'s adapter, cut where a fork
  /// of the chat at the anchor would be, its source copied to [account] when
  /// it's another's. Null for none, and it's asked by handoff (§5.2).
  Future<GaiaForkRecord?> _btwFork(
    GaiaChat chat,
    int anchorSeq,
    GaiaAgentRunner runner,
    GaiaAccount account,
  ) async {
    final list = _messages[chat.id] ?? const <GaiaMessage>[];
    final point = list.lastWhereOrNull(
      (m) => m.seq <= anchorSeq && !m.isDeleted,
    );
    if (point == null) return null;
    final record = await _forkRecordOn(
      account.adapter,
      chat,
      point,
      list,
      quiet: true,
    );
    if (record == null || !await _forkSourceOn(record, runner, account)) {
      return null;
    }
    return record;
  }

  /// The fork a side question asked while [answering], the reply to
  /// [asking], runs here takes inside it (§5.1): the turn's own session,
  /// kept up to its last finished tool call, so the btw sees what its tools
  /// got. Null for none: no call has finished, the backend can't cut inside
  /// a turn, or the turn runs on another account.
  Future<GaiaForkRecord?> _btwInside(
    GaiaChat chat,
    GaiaMessage asking,
    GaiaMessage answering,
    int anchorSeq,
    GaiaAgentRunner runner,
    GaiaAccount account,
  ) async {
    final sessionId = _liveSessions[chat.id];
    if (sessionId == null ||
        runner is! GaiaSessionForker ||
        answering.adapter != account.adapter ||
        answering.account != account.id) {
      return null;
    }
    final String? keepAt;
    try {
      keepAt = await (runner as GaiaSessionForker).forkCut(
        chatId: chat.id,
        sessionId: sessionId,
        account: account,
        after: asking.entryId,
        next: const [],
        awaiting: asking.entryId,
        into: asking.entryId,
      );
    } on FileSystemException catch (error) {
      debugPrint('[gaia] side question not cut inside the reply: $error');
      return null;
    }
    if (keepAt == null) return null;
    final key = gaiaSessionKey(
      _deviceId,
      adapter: account.adapter,
      account: account.id,
    );
    return GaiaForkRecord(
      sessionKey: key,
      sourceSessionId: sessionId,
      keepAt: keepAt,
      lastSeq: anchorSeq,
      pinned: chat.agentSessions[key]?.pinned,
    );
  }

  /// The fork a side question about [chat] at [anchorSeq] carries on from an
  /// earlier one's own session, as Claude Code's own /btw keeps its history
  /// (§4.1): the newest of [earlier], when it was answered here on
  /// [account] at this same anchor, after every other of them had ended.
  /// Its session then has the chat up to the anchor and each earlier side
  /// question as turns of its own, which the model owns and corrects,
  /// rather than as text it's told of and doubts. Null for none.
  Future<GaiaForkRecord?> _btwChain(
    GaiaChat chat,
    int anchorSeq,
    List<GaiaBtw> earlier,
    GaiaAgentRunner runner,
    GaiaAccount account,
  ) async {
    if (earlier.isEmpty || runner is! GaiaSessionForker) return null;
    final base = earlier.reduce(
      (newest, btw) => btw.createdAt.isAfter(newest.createdAt) ? btw : newest,
    );
    final key = gaiaSessionKey(
      _deviceId,
      adapter: account.adapter,
      account: account.id,
    );
    final session = base.session;
    if (session == null ||
        session.sessionKey != key ||
        base.adapter != account.adapter ||
        base.anchorSeq != anchorSeq) {
      return null;
    }
    // Rewound since: the anchor's seq is another message now.
    final anchor = (_messages[chat.id] ?? const <GaiaMessage>[])
        .lastWhereOrNull((m) => m.seq == anchorSeq && !m.isDeleted);
    if (anchor != null && anchor.createdAt.isAfter(base.createdAt)) {
      return null;
    }
    // One that ended after it was asked isn't in its session.
    if (earlier.any(
      (btw) => btw.id != base.id && btw.updatedAt.isAfter(base.createdAt),
    )) {
      return null;
    }
    final String? keepAt;
    try {
      keepAt = await (runner as GaiaSessionForker).forkCut(
        chatId: 'btw:${base.id}',
        sessionId: session.sessionId,
        account: account,
        // Its prompt went with its id as its uuid.
        after: base.id,
        next: const [],
      );
    } on FileSystemException catch (error) {
      debugPrint('[gaia] side question ${base.id} not carried on: $error');
      return null;
    }
    if (keepAt == null) return null;
    return GaiaForkRecord(
      sessionKey: key,
      sourceSessionId: session.sessionId,
      keepAt: keepAt,
      lastSeq: anchorSeq,
      pinned: session.pinned,
    );
  }

  /// The chat as a side question sees it (§5): its turns after [lastSeq],
  /// what its session already has, up to [anchorSeq]; handed over as a new
  /// session's would be for -1, else as a catch-up. Empty for none.
  Future<String> _btwTranscript(
    String chatId,
    int anchorSeq, {
    required int lastSeq,
  }) async {
    // Read again once captioned, which writes the captions to them.
    // Not a CLI command left unsent, as the chat's catch-up (BUG-799).
    List<GaiaMessage> unseen() => [
      for (final message in gaiaUnseenTurns(
        _messages[chatId] ?? const [],
        lastSeq: lastSeq,
        beforeSeq: anchorSeq + 1,
      ))
        if (!message.nativeCommand) message,
    ];
    if (unseen().isEmpty) return '';
    await _caption(unseen()).timeout(_captionWait, onTimeout: () {});
    final (older, recent) = gaiaSplitHandoff(unseen());
    final summary = older.isEmpty
        ? null
        : await _utility?.summarize(gaiaTranscriptText(older));
    final ids = {
      for (final message in [...older, ...recent])
        for (final image in message.parts.whereType<GaiaImagePart>())
          image.mediaId,
    };
    final paths = await Future.wait(ids.map(imageFile));
    return gaiaHandoffPreamble(
      recent: recent,
      joining: lastSeq < 0,
      summary: summary,
      omitted: summary == null ? older.length : 0,
      labels: {for (final a in agents) a.model: a.label},
      older: older,
      files: Map.fromIterables(ids, paths),
    );
  }

  /// Asks [btw], which failed or was stopped, again as a new one about the
  /// chat as it now stands (§3): an ended btw never changes.
  Future<void> retryBtw(GaiaBtw btw) async {
    if (!_btwPreviews.contains(btw.id)) {
      return askBtw(btw.question, retried: btw.quotes);
    }
    // A preview's: shown answering, until it's stopped; nothing runs.
    final now = utcNow();
    final again = GaiaBtw(
      id: _uuid.v4(),
      chatId: btw.chatId,
      question: btw.question,
      status: GaiaMessageStatus.streaming,
      anchorSeq: btw.anchorSeq,
      deviceId: _deviceId,
      createdAt: now,
      updatedAt: now,
    );
    _btwPreviews.add(again.id);
    _btws[btw.chatId] = [...?_btws[btw.chatId], again];
    _liveBtws[again.id] = again;
    notifyListeners();
    _btwOpens.add(again.id);
  }

  /// Stops btw [id] (§3): it's kept as it got, cancelled. The chat's own run
  /// goes on.
  Future<void> stopBtw(String id) async {
    // A preview's: kept as it got, as a real one is; nothing ran.
    if (_btwPreviews.contains(id)) {
      final live = _liveBtws[id];
      if (live == null) return;
      _settleBtw(live.copyWith(status: GaiaMessageStatus.cancelled));
      _clearBtwTrouble(id);
      btwStreamed.value++;
      return notifyListeners();
    }
    final live = _liveBtws[id];
    if (live == null) return;
    _settleBtw(live.copyWith(status: GaiaMessageStatus.cancelled));
    btwStreamed.value++;
    _scripted.stop('btw:$id');
    await Future.wait([
      for (final runner in _runners.values) runner.stop('btw:$id'),
    ]);
  }

  /// Clears the chat in view's side questions everywhere (§4.2), those
  /// running here stopped first. Gives back what [restoreBtws] takes to undo
  /// it; null when there were none.
  Future<List<String>?> clearBtws() async {
    final chatId = currentChatId;
    if (chatId == null || btwsFor(chatId).isEmpty) return null;
    // Previews only: none stored is cleared. Undo reads the chat's own back.
    if (btwsFor(chatId).any((btw) => _btwPreviews.contains(btw.id))) {
      _endBtwPreviews();
      _btws[chatId] = [];
      notifyListeners();
      return const [];
    }
    for (final btw in btwsFor(chatId)) {
      if (btwRunning(btw.id)) await stopBtw(btw.id);
    }
    final List<String> ids;
    try {
      ids = [
        for (final id
            in await _pipe.request('clearBtws', {'chatId': chatId}) as List)
          id as String,
      ];
    } on GaiaPipeException catch (error) {
      _note("Couldn't clear the side questions", error.message, error: true);
      return null;
    }
    _btws[chatId] = [];
    notifyListeners();
    return ids;
  }

  Future<void> restoreBtws(String chatId, List<String> ids) async {
    await _request('restoreBtws', {'ids': ids});
    await _loadBtws(chatId);
  }

  /// A new chat carrying on from [btw] (§7): its chat's messages up to the
  /// btw's anchor, copied as a fork copies them, then its question and
  /// answer as messages. Its first send forks the btw's own session where
  /// that's this device's; otherwise it hands the copies over. Opened.
  Future<void> forkBtw(GaiaBtw btw) async {
    final source = _chat(btw.chatId);
    if (source == null || btw.status == GaiaMessageStatus.streaming) return;
    if (_btwPreviews.contains(btw.id)) {
      return _note(
        "A preview isn't forked",
        'Debug menu side questions are made up: forking one would make a '
            'real chat of them.',
      );
    }
    // A failed or stopped one's session isn't carried on: it's handed over.
    final session = btw.status == GaiaMessageStatus.complete
        ? btw.session
        : null;
    final account = session == null || btw.adapter == null
        ? null
        : _accountForKey(btw.adapter!, session.sessionKey);
    final runner = btw.adapter == null ? null : _runners[btw.adapter!];
    // A native fork of its session, made on the first send, so forking it
    // twice doesn't give two chats one session.
    GaiaForkRecord? record;
    if (account != null && runner is GaiaSessionForker) {
      try {
        final keepAt = await (runner as GaiaSessionForker).forkCut(
          chatId: 'btw:${btw.id}',
          sessionId: session!.sessionId,
          account: account,
          // Its prompt went with its id as its uuid.
          after: btw.id,
          next: const [],
        );
        if (keepAt != null) {
          record = GaiaForkRecord(
            sessionKey: session.sessionKey,
            sourceSessionId: session.sessionId,
            keepAt: keepAt,
            lastSeq: btw.anchorSeq + 2,
            pinned: session.pinned,
          );
        }
      } on FileSystemException catch (error) {
        debugPrint('[gaia] side question ${btw.id} not forked: $error');
      }
    }
    if (!_messages.containsKey(source.id)) await _load(source.id);
    final copied = [
      for (final message in _messages[source.id] ?? const <GaiaMessage>[])
        if (message.seq <= btw.anchorSeq && !message.isDeleted) message,
    ];
    if (copied.any(
      (message) => message.parts.any(
        (part) =>
            part is GaiaImagePart && uploadingImages.contains(part.mediaId),
      ),
    )) {
      return _note(
        "Couldn't fork the side question",
        'Its images are still being attached. Try again in a moment.',
        error: true,
      );
    }
    final now = utcNow();
    final forkId = _uuid.v4();
    final fork = GaiaChat(
      id: forkId,
      title: '${source.title} (btw)',
      createdAt: now,
      updatedAt: now,
      lastMessageAt: now,
      tier: source.tier,
      // The copies are the source's to curate; the btw's turns are its own.
      curatedSeq: btw.anchorSeq,
      // Its session has the copies and the btw (§7).
      fork: record,
      forkOf: source.forkOf ?? source.id,
      projectId: source.projectId,
      temporaryAt: source.temporaryAt,
    );
    final messages = [
      ..._copiesInto(forkId, copied, now),
      GaiaMessage(
        id: _uuid.v4(),
        chatId: forkId,
        seq: btw.anchorSeq + 1,
        role: GaiaMessageRole.user,
        parts: [GaiaTextPart(btw.question), ...btw.quotes],
        status: GaiaMessageStatus.complete,
        createdAt: btw.createdAt,
        updatedAt: now,
      ),
      GaiaMessage(
        id: _uuid.v4(),
        chatId: forkId,
        seq: btw.anchorSeq + 2,
        role: GaiaMessageRole.assistant,
        parts: [if (btw.answer.isNotEmpty) GaiaTextPart(btw.answer)],
        // As it ended, so a failed one reads as a failed reply.
        status: btw.status,
        error: btw.status == GaiaMessageStatus.complete ? null : btw.error,
        model: btw.model,
        adapter: btw.adapter,
        account: btw.account,
        createdAt: btw.updatedAt,
        updatedAt: now,
      ),
    ];
    try {
      await _pipe.request('forkChat', {
        'chat': fork.toJson(),
        'messages': [for (final message in messages) message.toJson()],
      });
    } on GaiaPipeException catch (error) {
      return _note(
        "Couldn't fork the side question",
        error.message,
        error: true,
      );
    }
    // A refresh while the main instance was still answering may have
    // listed it already.
    chats = [
      fork,
      for (final c in chats)
        if (c.id != forkId) c,
    ]..sort(gaiaChatListed);
    _messages[forkId] = messages;
    try {
      await _toolResults?.copy(source.id, forkId, gaiaKeptCallIds(messages));
    } on FileSystemException catch (error) {
      debugPrint('[gaia] tool results not copied: $error');
    }
    if (sidebar.collapsed.contains(fork.forkOf)) {
      unawaited(sidebar.setCollapsed(fork.forkOf!, false));
    }
    await selectChat(forkId);
  }

  /// Every waiting prompt (§13), in order; the global queue's have no chat.
  var queue = const <GaiaQueueItem>[];

  /// [chatId]'s waiting prompts, in order.
  List<GaiaQueueItem> queueFor(String? chatId) => [
    for (final item in queue)
      if (item.chatId == chatId) item,
  ];

  /// Waiting prompts drain mode won't send, by id: neither this desktop nor a
  /// device paired with it signed them (GA-001). They're the user's to send.
  var undrained = const <String>{};

  Future<void> _loadQueue() async {
    try {
      final listed = await _pipe.request('queue', {'all': true});
      if (listed is! List) return;
      undrained = {
        for (final json in listed)
          if ((json as Map)['trusted'] == false) json['id'] as String,
      };
      queue = [
        for (final json in listed)
          GaiaQueueItem.fromJson((json as Map).cast<String, Object?>()),
      ];
      notifyListeners();
      _drainIdle();
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] queue not read: $error');
    }
  }

  void _note(String title, String body, {bool error = false}) => _toasts.add((
    chatId: '',
    title: title,
    body: body,
    error: error,
    question: false,
  ));

  /// `/queue <text>` (§13): [text] at the end of [chatId]'s queue, the
  /// chat in view's by default, or the global one before a chat starts.
  Future<void> enqueue(String text, {String? chatId}) async {
    if (text.trim().isEmpty) {
      return _note('Nothing to queue', 'Type it after /queue.');
    }
    final to = chatId ?? currentChatId;
    try {
      await _pipe.request('enqueue', {'chatId': to, 'text': text.trim()});
      await _loadQueue();
      final waiting = queueFor(to).length;
      _note(
        'Queued',
        waiting == 1 ? '1 prompt waiting.' : '$waiting prompts waiting.',
      );
    } on GaiaPipeException catch (error) {
      if (draft.text.isEmpty) draft.text = '/queue $text';
      _note("Couldn't queue that", error.message, error: true);
    }
  }

  /// `/queue-pop` puts the chat in view's next prompt in the composer to
  /// review; `/queue-pop!` sends it (§13).
  Future<void> popQueue({required bool send}) async {
    final GaiaQueueItem? next;
    try {
      next = switch (await _pipe.request('queuePop', {
        'chatId': currentChatId,
      })) {
        final Map json => GaiaQueueItem.fromJson(json.cast()),
        _ => null,
      };
    } on GaiaPipeException catch (error) {
      return _note("Couldn't read the queue", error.message, error: true);
    }
    unawaited(_loadQueue());
    if (next == null) return _note('Nothing queued', 'This chat has no queue.');
    if (send) return this.send(next.text);
    draft.text = draft.text.isEmpty ? next.text : '${draft.text}\n${next.text}';
    notifyListeners();
  }

  /// The settings panel's Queue tab (GAIA_SETTINGS_HLD.md §4): waiting
  /// prompt [id] rewritten as [text], shown at once.
  /// Throws [GaiaPipeException] when it couldn't save.
  Future<void> editQueued(String id, String text) async {
    final was = queue.where((item) => item.id == id).firstOrNull;
    queue = [
      for (final item in queue)
        item.id == id ? item.copyWith(text: text) : item,
    ];
    notifyListeners();
    try {
      await _pipe.request('queueEdit', {'id': id, 'text': text});
    } on GaiaPipeException {
      // Only this text goes back: the queue may hold another edit by now.
      queue = [
        for (final item in queue)
          item.id == id && item.text == text && was != null
              ? item.copyWith(text: was.text)
              : item,
      ];
      notifyListeners();
      unawaited(_loadQueue());
      rethrow;
    }
  }

  /// The Queue tab's delete. Throws [GaiaPipeException] when it couldn't.
  Future<void> deleteQueued(String id) =>
      _pipe.request('queueDelete', {'id': id});

  /// The Queue tab's drag: [id] moved to [order] (`GaiaQueueItem.order`).
  Future<void> reorderQueued(String id, double order) async {
    final was = queue;
    queue = [
      for (final item in queue)
        item.id == id ? item.copyWith(order: order) : item,
    ]..sort((a, b) => a.order.compareTo(b.order));
    notifyListeners();
    try {
      await _pipe.request('queueReorder', {'id': id, 'order': order});
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] queueReorder not saved: $error');
      // Back to the order that's stored.
      queue = was;
      notifyListeners();
    }
  }

  /// The Queue tab's switch: [chatId]'s drain mode on or off.
  Future<void> setChatDrain(String chatId, bool drain) async {
    final was = chats;
    chats = [
      for (final c in chats) c.id == chatId ? c.copyWith(drain: drain) : c,
    ];
    notifyListeners();
    try {
      await _pipe.request('setDrain', {'chatId': chatId, 'drain': drain});
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] setDrain not saved: $error');
      chats = was;
      notifyListeners();
    }
  }

  /// `/drain` (§13): the chat in view's drain mode on or off.
  Future<void> toggleDrain() async {
    final chat = currentChat;
    if (chat == null) {
      return _note('No chat yet', 'Drain mode is for a chat that has begun.');
    }
    final drain = !chat.drain;
    chats = [
      for (final c in chats) c.id == chat.id ? c.copyWith(drain: drain) : c,
    ];
    notifyListeners();
    await _request('setDrain', {'chatId': chat.id, 'drain': drain});
    _note(
      drain ? 'Drain mode on' : 'Drain mode off',
      drain
          ? 'Queued prompts go one after another as replies finish.'
          : 'Queued prompts wait to be sent.',
    );
    if (drain && !_running.contains(chat.id)) _drainNext(chat.id);
  }

  /// A new chat's *can see screen*, until its first message makes it one.
  var _newChatSeesScreen = false;

  /// Turned on just now: the warning stays beside the toggle (§15.6) until
  /// the next message, or the toggle or the chat changes.
  var seeScreenWarning = false;

  /// *Can see screen* (§15.6) for the chat in view, on this device.
  bool get canSeeScreen => switch (currentChat) {
    final chat? => chat.grants[_deviceId]?.seeScreen ?? false,
    null => _newChatSeesScreen,
  };

  Future<void> toggleSeeScreen() async {
    final chat = currentChat;
    final on = !canSeeScreen;
    seeScreenWarning = on;
    if (chat == null) {
      _newChatSeesScreen = on;
      // Auto needs reading (GAIA_AUTONOMY_HLD.md §4): off drops to Ask.
      if (!on) _newChatAuto = null;
      notifyListeners();
      return;
    }
    chats = [
      for (final c in chats)
        c.id == chat.id
            ? c.copyWith(
                grants: {
                  ...c.grants,
                  _deviceId: GaiaGrant(
                    seeScreen: on,
                    canControl: c.grants[_deviceId]?.canControl ?? false,
                    // Auto needs reading (GAIA_AUTONOMY_HLD.md §4).
                    auto: on && (c.grants[_deviceId]?.auto ?? false),
                    at: utcNow(),
                  ),
                },
              )
            : c,
    ];
    notifyListeners();
    await _request('setSeeScreen', {'chatId': chat.id, 'on': on});
  }

  /// A new chat's *can control*, until its first message makes it one.
  var _newChatCanControl = false;

  /// A new chat's Auto (GAIA_AUTONOMY_HLD.md §4), until its first message
  /// makes it one: null when it isn't, else whether its notice was confirmed
  /// just now. Only for that chat, never the next new one.
  bool? _newChatAuto;

  /// *Can control* (§15.6) for the chat in view, on this device.
  bool get canControl => switch (currentChat) {
    final chat? => chat.grants[_deviceId]?.canControl ?? false,
    null => _newChatCanControl,
  };

  /// The hand (GAIA_AUTONOMY_HLD.md §4) for the chat in view, on this device.
  GaiaHand get hand => switch (currentChat?.grants[_deviceId]) {
    final grant? when grant.isAuto => GaiaHand.auto,
    _ when currentChat == null && _newChatAuto != null => GaiaHand.auto,
    _ => canControl ? GaiaHand.ask : GaiaHand.off,
  };

  /// Whether Auto's notice has been confirmed on this device (§4).
  Future<bool> autoConsented() async {
    try {
      return await _pipe.request('autoConsented') == true;
    } on GaiaPipeException {
      return false;
    }
  }

  /// Sets the hand. A new chat's Auto is its own, never the next new chat's,
  /// and the main instance refuses Auto until its notice is [consented] to,
  /// once per device (§4).
  Future<void> setHand(GaiaHand to, {bool consented = false}) async {
    final chat = currentChat;
    if (to == hand) return;
    if (chat == null) {
      _newChatAuto = to == GaiaHand.auto ? consented : null;
      // Auto needs reading (§4).
      if (to == GaiaHand.auto) _newChatSeesScreen = true;
      _newChatCanControl = to != GaiaHand.off;
      notifyListeners();
      return;
    }
    final grant = chat.grants[_deviceId];
    final auto = to == GaiaHand.auto;
    chats = [
      for (final c in chats)
        c.id == chat.id
            ? c.copyWith(
                grants: {
                  ...c.grants,
                  _deviceId: GaiaGrant(
                    seeScreen: auto || (grant?.seeScreen ?? false),
                    canControl: to != GaiaHand.off,
                    auto: auto,
                    at: utcNow(),
                  ),
                },
              )
            : c,
    ];
    notifyListeners();
    if (to == GaiaHand.off) {
      await _request('setCanControl', {'chatId': chat.id, 'on': false});
    } else if (auto || (grant?.auto ?? false)) {
      await _request('setAuto', {
        'chatId': chat.id,
        'on': auto,
        'consented': consented,
      });
      if (!auto && !(grant?.canControl ?? false)) {
        await _request('setCanControl', {'chatId': chat.id, 'on': true});
      }
    } else {
      await _request('setCanControl', {'chatId': chat.id, 'on': true});
    }
  }

  /// In drain mode, [chatId]'s next prompt goes once its reply finished
  /// cleanly (§13): not after an error, a stop or Abort, nor while a card
  /// waits on the user.
  void _drainNext(String chatId, [GaiaMessage? reply]) {
    final chat = _chat(chatId);
    if (chat == null || !chat.drain || aborted || draining != null) return;
    if (_running.contains(chatId)) return;
    final next = queueFor(chatId).firstOrNull;
    if (next == null || undrained.contains(next.id)) return;
    if (reply != null && !_endedCleanly(reply)) return;
    if (!_drainPopping.add(chatId)) return;
    unawaited(() async {
      try {
        // Idle, it goes by the chat's last message as saved: what's in
        // memory here may not have the reply another device stopped. Before
        // the lease: one taken for a chat that can't go is only let go again,
        // on every change.
        if (reply == null && !await _lastEndedCleanly(chatId)) return;
        // The lease before the pop: a prompt popped for a chat another
        // desktop runs would only go back in the queue, which starts this
        // over. That desktop drains the chat itself; if it lets go first, its
        // reply syncing here brings this back.
        if (await _takeLease(chatId) != null) return;
        final popped = aborted || _running.contains(chatId)
            ? null
            : await _pipe
                  .request('queuePop', {'chatId': chatId, 'draining': true})
                  .catchError((Object _) => null);
        if (popped is! Map) {
          if (!_running.contains(chatId)) {
            unawaited(_request('releaseLease', {'chatId': chatId}));
          }
          return;
        }
        unawaited(_loadQueue());
        await _sendPopped(GaiaQueueItem.fromJson(popped.cast()), chatId);
      } finally {
        _drainPopping.remove(chatId);
      }
    }());
  }

  /// [send] for a message that isn't this desktop's draft. Gives back null
  /// once its reply is under way, or why it didn't start.
  Future<String?> _sendRemote(
    String text, {
    required String chatId,
    GaiaTier? tier,
    String? projectId,
    bool fromQueue = false,
    void Function()? onQueued,
  }) {
    final started = Completer<String?>();
    unawaited(
      send(
        text,
        remote: (chatId: chatId, tier: tier, projectId: projectId),
        started: started,
        fromQueue: fromQueue,
        onQueued: onQueued,
      ).catchError((Object error) {
        debugPrint('[gaia] send to $chatId failed: $error');
        if (!started.isCompleted) started.complete('$error');
      }),
    );
    return started.future;
  }

  /// Sends [item], just taken off [chatId]'s queue. One that doesn't start
  /// goes back at the front (§13): it's marked sent, which stays, so nothing
  /// else would ever send it. Gives back why it didn't start.
  Future<String?> _sendPopped(GaiaQueueItem item, String chatId) async {
    var queued = false;
    final why = await _sendRemote(
      item.text,
      chatId: chatId,
      fromQueue: true,
      onQueued: () => queued = true,
    );
    if (why != null && !queued && item.text.trim().isNotEmpty) {
      try {
        await _pipe.request('enqueue', {
          'chatId': chatId,
          'text': item.text,
          'front': true,
        });
        unawaited(_loadQueue());
      } on GaiaPipeException catch (error) {
        debugPrint('[gaia] queued prompt not put back: $error');
      }
    }
    return why;
  }

  /// A reply that finished as it should, with no card waiting.
  bool _endedCleanly(GaiaMessage reply) =>
      reply.status == GaiaMessageStatus.complete &&
      !reply.parts.any((p) => p is GaiaCardPart && p.isOpen);

  /// Whether [chatId] may go on: no messages, or a last reply that ended
  /// cleanly. A question last means its reply is still running somewhere.
  Future<bool> _lastEndedCleanly(String chatId) async {
    try {
      final list =
          (await _pipe.request('messages', {'chatId': chatId}))! as List;
      if (list.isEmpty) return true;
      final last = GaiaMessage.fromJson(
        (list.last as Map).cast<String, Object?>(),
      );
      return last.role == GaiaMessageRole.assistant && _endedCleanly(last);
    } on GaiaPipeException {
      return false;
    }
  }

  /// Chats [_drainNext] is taking a prompt off the queue for.
  final _drainPopping = <String>{};

  /// Drain mode switched on from another device, or a prompt queued from
  /// one, for a chat sitting idle here: it starts without a reply ending.
  void _drainIdle() {
    for (final chat in chats) {
      if (chat.drain) _drainNext(chat.id);
    }
  }

  /// `/remember <text>` (§11): [text] saved as a memory, active at once,
  /// since the user wrote it. Not saved, it goes back in the draft. In a
  /// project chat, or a new chat with a project picked, it's filed in the
  /// project's topic, unless it starts `--global` (GAIA_MEMORY_TOPICS_HLD.md
  /// §5), and the utility model files it after. `--pin` pins it (§3.3).
  Future<void> remember(String text) async {
    void toast(String title, String body, {bool error = false}) => _toasts.add((
      chatId: '',
      title: title,
      body: body,
      error: error,
      question: false,
    ));
    final (text: body, :global, :pin) = gaiaRememberOptions(text);
    if (body.isEmpty) {
      return toast('Nothing to remember', 'Type it after /remember.');
    }
    try {
      // Said already, or a correction, which is applied at once (§27.3).
      final check = await _saveCheck(body, place: true, byUser: true);
      final reply =
          (await _pipe.request('remember', {
                'chatId': currentChatId,
                if (currentChatId == null) 'projectId': newChatProject,
                'text': body,
                'global': global,
                if (pin) 'pin': true,
                'same': ?check?.sameId,
                'replaces': ?check?.replacesId,
              }))!
              as Map;
      // In Unsorted, or its project's topic, until this returns.
      if (reply['memoryId'] case final String memoryId) {
        final placement = check?.placement;
        unawaited(
          placement != null
              ? _placed(memoryId, placement)
              : _place(memoryId, body),
        );
      }
      if (reply['updated'] case final Map updated) {
        final was = gaiaMemoryFromJson(updated);
        _undoToasts.add((
          toast: (
            chatId: '',
            title:
                // "and pinned" only when the pin changed.
                (pin && reply['pinFailed'] == null && !was.pinned
                    ? 'Updated and pinned'
                    : 'Updated') +
                switch (reply['elsewhere']) {
                  'global' => ' (global memory)',
                  'project' => ' (project memory)',
                  _ => '',
                },
            body: was.text,
            error: false,
            question: false,
          ),
          undo: () async {
            try {
              await revertMemories(memories: [was]);
            } on GaiaPipeException catch (error) {
              _note("Couldn't undo it", error.message, error: true);
            }
          },
        ));
        if (reply['pinFailed'] case final String why) {
          toast('Updated, not pinned', why, error: true);
        }
        return;
      }
      if (reply['same'] case final String same) {
        if (reply['pinFailed'] case final String why) {
          return toast('Not pinned', why, error: true);
        }
        return toast(
          pin ? 'Already remembered, now pinned' : 'Already remembered',
          same,
        );
      }
      if (reply['pinFailed'] case final String why) {
        toast(
          reply['saved'] == true ? 'Remembered, not pinned' : 'Not pinned',
          why,
          error: true,
        );
      } else {
        final pinned = pin ? ' and pinned' : '';
        reply['saved'] == true
            ? toast(
                reply['project'] == true
                    ? 'Remembered$pinned for this project'
                    : 'Remembered$pinned',
                body,
              )
            : toast(
                pin ? 'Already remembered, now pinned' : 'Already remembered',
                body,
              );
      }
    } on GaiaPipeException catch (error) {
      if (draft.text.isEmpty) draft.text = '/remember $text';
      toast("Couldn't remember that", error.message, error: true);
    }
  }

  /// "Add to dictionary" from the composer: the main instance adds [word]
  /// to the user's dictionary, which comes back as [textSettings].
  Future<void> addWord(String word) async {
    try {
      await _pipe.request('addWord', {'word': word});
    } on GaiaPipeException catch (error) {
      _toasts.add((
        chatId: '',
        title: "Couldn't add that word",
        body: error.message,
        error: true,
        question: false,
      ));
    }
  }

  /// [text] with a user's command expanded (§9.2); [text] itself when it
  /// doesn't start with one.
  Future<String> _expand(String text) async {
    final name = RegExp(r'^/([\w-]+)').firstMatch(text)?.group(1);
    final command = commands.where((c) => c.name == name).firstOrNull;
    if (command == null) return text;
    return expandGaiaCommand(
          text,
          commands,
          clipboard: command.template.contains(r'$CLIPBOARD')
              ? await _clipboard()
              : '',
          now: DateTime.now(),
          selection: _summonSelection,
        ) ??
        text;
  }

  /// Sends [text] with [images] (§9.3), which this send now owns, and
  /// [files].
  ///
  /// [remote] is a message a paired device sent (§12.2), to that chat, a
  /// new one by that id when there's none: it has no draft, quotes or
  /// window, leaves the chat in view as it is, and goes on [remote]'s tier
  /// if it names one. [started] completes once its reply is under way, with
  /// null, or with why it didn't start. [fromQueue] is a prompt just taken
  /// off its queue: if it has to wait, it waits at the front. [resent] is a
  /// prompt being sent again, already expanded, with its own quotes and window
  /// in place of the draft's.
  Future<void> send(
    String text, {
    List<GaiaDraftImage> images = const [],
    List<GaiaFilePart> files = const [],
    List<GaiaPastePart> pastes = const [],
    ({String chatId, GaiaTier? tier, String? projectId})? remote,
    Completer<String?>? started,
    void Function()? onQueued,
    bool fromQueue = false,
    ({
      List<GaiaQuotePart> quotes,
      GaiaContextPart? context,
      GaiaElementPart? control,
    })?
    resent,
    GaiaItemTurn? routine,
  }) async {
    void notStarted(String why) {
      if (started != null && !started.isCompleted) started.complete(why);
    }

    if (remote == null && resent == null) {
      if (gaiaBuiltinIn(text) case final builtin?) return runBuiltin(builtin);
      if (gaiaRememberText(text) case final memory?) return remember(memory);
      if (gaiaBtwText(text) case final question?) return askBtw(question);
      if (gaiaRoutineText(text) case final name?) {
        return openRoutineLaunch(name);
      }
      // A message in a run item's chat would be a turn of its own, past the
      // item's gate and fighting the run for the screen: it goes to the item
      // instead (BUG-474).
      if (_runItemIn(currentChatId) case (final run, final item)?
          when !_running.contains(currentChatId)) {
        return _messageToItem(run, item, text, pastes, images, files);
      }
    }
    // A command the CLI runs itself goes as typed, alone: the CLI reads one
    // only when it starts the message (GAIA_NATIVE_COMMANDS.md §5). Only the
    // ones the palette offers: a Gaia name the CLI shares is Gaia's.
    final natives = [
      for (final item in gaiaPaletteItems(
        commands,
        accounts: accounts,
        natives: nativeCommands ?? const [],
      ))
        ?item.native,
    ];
    // A retry of one goes as one too, unless it carries what a command
    // can't (BUG-800).
    final native =
        remote == null &&
            (resent == null ||
                (resent.quotes.isEmpty &&
                    resent.context == null &&
                    resent.control == null &&
                    images.isEmpty &&
                    files.isEmpty)) &&
            text.trimLeft().startsWith('/')
        ? gaiaNativeIn(text, natives)
        : null;
    if (native != null &&
        resent == null &&
        (images.isNotEmpty ||
            files.isNotEmpty ||
            draftQuotes.isNotEmpty ||
            draftControl != null)) {
      _note(
        'Send /${native.name} on its own',
        'A CLI command has to be the whole message. Send the attachments '
            'with your next one.',
        error: true,
      );
      return _giveBack(currentChatId, text, images, files, pastes);
    }
    var prompt = resent != null
        ? text.trim()
        : (await _expand(text.trim())).trim();
    if (prompt.isEmpty &&
        images.isEmpty &&
        files.isEmpty &&
        (remote != null || (resent?.quotes ?? draftQuotes).isEmpty)) {
      return notStarted('There is nothing to send.');
    }
    final targetId = remote?.chatId ?? currentChatId;
    // A chat sent to before its messages came: they're numbered on from.
    if (targetId case final id?
        when !_messages.containsKey(id) && !_running.contains(id)) {
      await _load(id);
    }
    // After a stopped message's take-back, which then leaves it in the chat.
    if (targetId case final id? when _takingBack.containsKey(id)) {
      _takeBackSuperseded.add(id);
      await _takingBack[id];
    }
    // A remote message to a chat that's running, or just starting, waits
    // in its queue (§13).
    if (remote != null &&
        !aborted &&
        _running.contains(remote.chatId) &&
        prompt.isNotEmpty) {
      try {
        await _pipe.request('enqueue', {
          'chatId': remote.chatId,
          'text': prompt,
          'front': fromQueue,
        });
      } on GaiaPipeException catch (error) {
        return notStarted(error.message);
      }
      unawaited(_loadQueue());
      onQueued?.call();
      return notStarted('Queued.');
    }
    if (aborted ||
        draining != null ||
        (targetId != null && _running.contains(targetId))) {
      notStarted(
        aborted
            ? 'Gaia is aborted.'
            : draining != null
            ? 'Gaia is closing for an update.'
            : 'This chat is already running.',
      );
      if (remote != null) return;
      return _giveBack(currentChatId, text, images, files, pastes);
    }
    var chat = remote == null ? currentChat : _chat(remote.chatId);
    final isNew = chat == null;
    // An Ask Gaia chat's first message (GAIA_SETTINGS_HLD.md §7.2): the chat
    // is made with the id it was opened with, archived from the start, and
    // the message carries the memory it's about.
    final about = remote == null && resent == null && isNew
        ? _askRefs[currentChatId]
        : null;
    // A new chat's Auto notice, confirmed just now: setAuto carries it.
    var newAutoConsented = false;
    // Claimed now, so a second send can't start while this one's images
    // upload or its tier is picked.
    final chatId =
        chat?.id ??
        remote?.chatId ??
        (about == null ? _uuid.v4() : currentChatId!);
    _running.add(chatId);
    _lastTurnAt = DateTime.now();
    // Read once it's idle again.
    _curateSoon.remove(chatId)?.cancel();
    // Numbered on from the chat's images, so no two of its messages have
    // the same [image N].
    final (relabeled, labeled) = gaiaRelabelDraft(
      prompt,
      images,
      gaiaNextImageLabel(_messages[chatId] ?? const []),
    );
    prompt = relabeled;
    // The message keeps each long paste as its token and a part, shown as
    // a card; the agent, and all that reads the prompt, get it whole.
    final shown = prompt;
    prompt = gaiaExpandPastes(prompt, pastes);
    // What the router and the title go by: a files-only message's names, a
    // quote-only one's first quote.
    final topic = prompt.isNotEmpty
        ? prompt
        : files.isNotEmpty
        ? files.map((file) => p.basename(file.path)).join(', ')
        : (resent?.quotes ?? draftQuotes).first.text;
    // The summon's window goes with this message only. A remote one has
    // neither, nor quotes: they're the desktop's draft's.
    // Not a command's: the window waits for the next message.
    final context = resent != null
        ? resent.context
        : remote == null && native == null
        ? windowContext
        : null;
    final control = resent != null
        ? resent.control
        : remote == null
        ? draftControl
        : null;
    final quotes =
        resent?.quotes ??
        (remote == null ? [...draftQuotes] : <GaiaQuotePart>[]);
    if (remote == null && resent == null) {
      if (native == null) windowContext = null;
      draftControl = null;
      draftQuotes.clear();
    }
    final sentAt = utcNow();
    if (remote == null) seeScreenWarning = false;
    // Back on the new chat if the send doesn't happen (§5).
    GaiaGreeting? greeting;
    if (chat == null) {
      chat = GaiaChat(
        id: chatId,
        projectId: about != null
            ? null
            : remote == null
            ? project(newChatProject)?.id
            : remote.projectId,
        // An item chat goes by its host until the posting names it
        // (GAIA_ROUTINES_HLD.md §8.1).
        title: routine != null
            ? _clipTitle(
                Uri.tryParse(routine.item.url)?.host ?? routine.item.url,
              )
            : about == null
            ? _firstLineTitle(shown, files, quotes)
            : _clipTitle(about.label),
        createdAt: sentAt,
        updatedAt: sentAt,
        lastMessageAt: sentAt,
        archivedAt: about == null ? null : sentAt,
        // After `/temp` in the new chat (GAIA_TEMP_HLD.md §3.2).
        // An item chat too: off the sidebar, never read for memories
        // (GAIA_ROUTINES_HLD.md §8.1).
        temporaryAt:
            (about != null
                    ? _askTemporary.remove(chatId)
                    : remote == null && newChatTemporary) ||
                routine != null
            ? sentAt
            : null,
        tier:
            remote?.tier ??
            (remote == null ? nextTier : defaultTier ?? lastTier),
        grants: remote == null && (_newChatSeesScreen || _newChatCanControl)
            ? {
                _deviceId: GaiaGrant(
                  seeScreen: _newChatSeesScreen,
                  canControl: _newChatCanControl,
                  auto: _newChatAuto != null,
                  at: sentAt,
                ),
              }
            // An item chat acts in Auto (GAIA_ROUTINES_HLD.md §8.1).
            : routine != null
            ? {
                _deviceId: GaiaGrant(
                  seeScreen: true,
                  canControl: true,
                  auto: true,
                  at: sentAt,
                ),
              }
            : const {},
      );
      // Not an Ask Gaia chat's: the new chat's draft keeps them.
      if (remote == null && about == null) {
        // The next new chat draws a line of its own.
        greeting = _heldGreetings.remove(GaiaDraft.newChatId);
        newChatProject = null;
        newChatTemporary = false;
        newAutoConsented = _newChatAuto ?? false;
        _newChatSeesScreen = false;
        _newChatCanControl = false;
        _newChatAuto = null;
      }
      chats = [chat, ...chats]..sort(gaiaChatListed);
      // A remote chat is listed, but the one in view stays.
      if (remote == null) currentChatId = chatId;
      // The picker shows Auto until the router answers.
      if (remote == null && native == null) _routing.add(chatId);
    }
    final list = _messages[chatId] ??= [];
    // Shown at once, its images from the draft's own files while they're
    // attached; saved only once they are.
    final uploading = [for (final _ in labeled) 'uploading-${_uuid.v4()}'];
    for (final (i, image) in labeled.indexed) {
      _imageFiles[uploading[i]] = Future.value(image.preview ?? image.path);
    }
    uploadingImages.addAll(uploading);
    var question = GaiaMessage(
      id: _uuid.v4(),
      chatId: chatId,
      // Past any a rewind dropped (GAIA_REWIND_HLD.md §5).
      seq: chat.nextSeq(list.lastOrNull),
      role: GaiaMessageRole.user,
      parts: [
        GaiaTextPart(shown),
        ...pastes,
        for (final (i, image) in labeled.indexed)
          GaiaImagePart(
            mediaId: uploading[i],
            label: image.label,
            width: 0,
            height: 0,
          ),
        ...files,
        ...quotes,
        ?about,
        ?context,
        ?control,
      ],
      status: GaiaMessageStatus.complete,
      createdAt: sentAt,
      updatedAt: sentAt,
      nativeCommand: native != null,
    );
    if (list.isEmpty && chatId == currentChatId) _sentFrom = chatId;
    if (remote != null) _sentAway.add(question.id);
    list.add(question);
    notifyListeners();
    final imageParts = <GaiaImagePart>[];
    final imageInputs = <GaiaImageInput>[];
    final referenceIds = <String>[];
    final uploads = <String>[];
    // This send's entry in [_cancelSend], set below.
    void Function()? cancel;
    // The images [undo] puts back: once sent, copies of the stored ones, as
    // the draft's own files are gone by then.
    var imagesBack = images;
    // The tier pick this send took, for [undo] to put back.
    GaiaTier? sentPick;

    // The send didn't happen: the question comes off the chat, and a new
    // chat with it, and it all goes back in the draft; a remote one's
    // sender is told [why].
    void undo([String why = "It didn't start.", bool giveBack = true]) {
      // Only its own: a resend after a stop has its own.
      if (identical(_cancelSend[chatId], cancel)) _cancelSend.remove(chatId);
      // A stop that came once the run was to have it: there's no run.
      _stopping.remove(chatId);
      notStarted(why);
      for (final referenceId in referenceIds) {
        unawaited(_request('detachImage', {'referenceId': referenceId}));
      }
      uploadingImages.removeAll(uploading);
      uploading.forEach(_imageFiles.remove);
      list.removeWhere((message) => message.id == question.id);
      _running.remove(chatId);
      _routing.remove(chatId);
      if (isNew) {
        chats = [
          for (final c in chats)
            if (c.id != chatId) c,
        ];
        _messages.remove(chatId);
        // Unless a new chat opened meanwhile has drawn its own.
        if (greeting != null) {
          _heldGreetings.putIfAbsent(GaiaDraft.newChatId, () => greeting!);
        }
        if (about != null) {
          // Still the Ask Gaia chat, unsent, to try again in.
          _messages[chatId] = [];
          if (chat?.temporary ?? false) _askTemporary.add(chatId);
          if (_pickAt(chatId) == null) _setPickAt(chatId, sentPick);
        } else {
          if (currentChatId == chatId) _viewChat(null);
          _pickToNewChat(chatId, sentPick);
          // What was typed in it since goes back to a new chat with the rest.
          if (_drafts.remove(chatId) case final typed?) {
            _giveBack(
              null,
              typed.text.text,
              typed.images,
              typed.files,
              typed.pastes,
              typed.quotes,
            );
          }
        }
      }
      if (remote != null || !giveBack) {
        _reportRuns();
        return _settleDrain();
      }
      windowContext = context;
      draftControl = control;
      // A new chat's choices go back with its draft, less any made in it
      // since; what it may see and control only if that's in view.
      if (isNew && about == null) {
        newChatProject ??= project(chat?.projectId)?.id;
        newChatTemporary = newChatTemporary || (chat?.temporary ?? false);
        if (currentChatId == null && !aborted) {
          if (chat?.grants[_deviceId] case final grant?) {
            _newChatSeesScreen = grant.seeScreen;
            _newChatCanControl = grant.canControl;
            _newChatAuto = grant.auto ? newAutoConsented : null;
          }
        }
      }
      _giveBack(
        isNew && about == null ? null : chatId,
        text,
        imagesBack,
        files,
        pastes,
        quotes,
      );
      _reportRuns();
      _settleDrain();
    }

    // Stopped before its run started: undone at once, and each step still
    // under way when it was quits once it's done, leaving nothing behind.
    var stopped = false;
    _cancelSend[chatId] = cancel = () {
      stopped = true;
      undo('Stopped.');
      notifyListeners();
    };

    // Before anything is saved: an image that can't be attached stops the
    // send.
    for (final image in labeled) {
      try {
        if (debug.attachDelay > Duration.zero) {
          await Future<void>.delayed(debug.attachDelay);
        }
        if (stopped) break;
        // Edits are flattened now (§9.4), and a capture is a BMP, which the
        // media module doesn't take.
        final upload = await gaiaUploadablePath(image.path, edits: image.edits);
        if (upload != image.path) uploads.add(upload);
        if (stopped) break;
        final stored =
            (await _pipe.request('attachImage', {
                  'chatId': chatId,
                  'path': upload,
                  // Ingested when it joined the draft: its asset is the
                  // unedited image.
                  if (image.edits.isEmpty) 'mediaId': ?image.mediaId,
                }))!
                as Map;
        if (stopped) {
          unawaited(
            _request('detachImage', {'referenceId': stored['referenceId']}),
          );
          break;
        }
        final mediaId = stored['mediaId']! as String;
        final path = stored['path']! as String;
        _imageFiles[mediaId] = Future.value(path);
        referenceIds.add(stored['referenceId']! as String);
        imageParts.add(
          GaiaImagePart(
            mediaId: mediaId,
            label: image.label,
            width: stored['width']! as int,
            height: stored['height']! as int,
          ),
        );
        imageInputs.add((
          label: image.label,
          path: path,
          mimeType: stored['mimeType']! as String,
        ));
      } catch (error) {
        uploads.forEach(_deleteQuietly);
        if (stopped) return;
        _toasts.add((
          chatId: '',
          title: "Couldn't attach ${gaiaImageToken(image.label)}",
          body: error is GaiaPipeException ? error.message : '$error',
          error: true,
          question: false,
        ));
        return undo();
      }
    }
    uploads.forEach(_deleteQuietly);
    if (stopped) return;
    if (labeled.isNotEmpty) {
      uploadingImages.removeAll(uploading);
      // A lightbox opened on one while it uploaded still asks by it.
      for (final (i, image) in imageParts.indexed) {
        _imageFiles[uploading[i]] = _imageFiles[image.mediaId]!;
      }
      question = _replace(
        question,
        question.copyWith(
          parts: [
            GaiaTextPart(shown),
            ...pastes,
            ...imageParts,
            ...files,
            ...quotes,
            ?about,
            ?context,
            ?control,
          ],
          bumpVersion: false,
          touch: false,
        ),
      );
    }
    // What recall matches on besides the prompt (GAIA_MEMORY_TOPICS_HLD.md
    // §33). An edited image's own text may be cropped out or covered, so
    // it's read again as sent.
    final imageText = [
      for (final (i, image) in labeled.indexed)
        (
          label: image.label,
          text:
              (image.edits.isEmpty ? image.text : null) ??
              _imageText(imageInputs[i].path),
        ),
    ];
    // By its id: the user may have moved on while its images uploaded, its
    // pick put away with its draft.
    var tier =
        (remote == null
            ? _pickAt(chatId) ?? _chat(chatId)?.tier
            : remote.tier ?? chat.tier) ??
        defaultTier ??
        lastTier;
    // The router picks only a new chat's first tier, and never over the
    // user's own pick (§7.2).
    // Nor a command's, whose CLI is the one its palette row came from.
    // Memory recall's utility pass goes beside it (GAIA_MEMORY_TOPICS_HLD.md
    // §4.3), for the chat's first session; picked or not, recall runs
    // below.
    Future<List<GaiaRecalledMemory>>? recalling;
    if (isNew &&
        native == null &&
        (remote == null ? _pickAt(chatId) : remote.tier) == null &&
        !debug.dummyMode) {
      if (_utility == null) debugPrint('[gaia] router: no utility model');
      if (_utility != null &&
          debug.recallPick &&
          debug.scriptFor(prompt) == null) {
        // Dropped by the returns before handedOver awaits it: its error
        // mustn't go unhandled.
        recalling = _recall(
          chatId,
          question.seq,
          prompt,
          const [],
          images: imageText,
        )..ignore();
      }
      tier = await _utility?.route(topic) ?? tier;
      // In the picker at once, not once the chat is saved below.
      if (_routing.remove(chatId)) {
        chats = [
          for (final c in chats) c.id == chatId ? c.copyWith(tier: tier) : c,
        ];
        notifyListeners();
      }
    } else {
      _routing.remove(chatId);
      debugPrint(
        '[gaia] router: skipped, '
        '${debug.dummyMode
            ? 'dummy mode'
            : !isNew
            ? 'not a new chat'
            : native != null
            ? 'a CLI command'
            : 'tier picked: ${(remote?.tier ?? _pickAt(chatId))!.name}'}',
      );
    }
    debugPrint('[gaia] router: sending on ${tier.name}');
    if (stopped) return;
    // Aborted, or the drain cancelled, while its images uploaded or its tier
    // was picked: no run starts.
    if (aborted || _drainCancelled) return undo('Gaia is aborted.');
    // One device runs a chat at a time (§8): another running it keeps it.
    final heldBy = await _takeLease(chatId);
    if (stopped) {
      // Not if a resend since has the chat running on the same lease.
      if (heldBy == null && !_running.contains(chatId)) {
        unawaited(_request('releaseLease', {'chatId': chatId}));
      }
      return;
    }
    // Past here a stop is the run's.
    _cancelSend.remove(chatId);
    if (heldBy != null) {
      // It waits in the chat's queue instead (§8, §13), text alone: images,
      // files, quotes and the summon's window belong to this device's draft,
      // which gets them back.
      if (!isNew &&
          images.isEmpty &&
          files.isEmpty &&
          quotes.isEmpty &&
          context == null &&
          prompt.isNotEmpty) {
        try {
          await _pipe.request('enqueue', {
            'chatId': chatId,
            'text': prompt,
            'front': fromQueue,
          });
          unawaited(_loadQueue());
          // Before undo says it didn't start, so the sender hears it's queued.
          onQueued?.call();
          undo('This chat is running on $heldBy.', false);
          _note(
            'Queued: running on $heldBy',
            'It goes once $heldBy finishes, or send it from the queue.',
          );
          return;
        } on GaiaPipeException catch (error) {
          debugPrint('[gaia] not queued: $error');
        }
      }
      if (remote == null) {
        _note(
          'Running on $heldBy',
          'This chat is running on another device. Send again once it '
              'finishes.',
          error: true,
        );
      }
      return undo('This chat is running on $heldBy.');
    }
    // After the router, so the reply's orb doesn't count it as bloom time.
    final now = utcNow();
    // This chat's own pick: one made in another chat stays there.
    if (remote == null) {
      sentPick = _pickAt(chatId);
      // A pick made while the router or the lease was awaited wins (§7.2).
      if (sentPick case final picked? when picked != tier) {
        debugPrint('[gaia] router: overridden, tier picked: ${picked.name}');
        tier = picked;
      }
      _setPickAt(chatId, null);
    }
    final agent = agentFor(tier);
    // Saved stamped with the reply, as it always was: a message later than
    // its chat's last has the main instance write the chat again, which
    // can land over this run's session.
    question = _replace(
      question,
      GaiaMessage(
        id: question.id,
        chatId: chatId,
        seq: question.seq,
        role: GaiaMessageRole.user,
        parts: question.parts,
        status: GaiaMessageStatus.complete,
        createdAt: now,
        updatedAt: now,
        nativeCommand: question.nativeCommand,
      ),
    );
    if (isNew) {
      // As it's listed now, so a rename while it was unsaved is kept.
      chat = (_chat(chatId) ?? chat).copyWith(tier: tier, lastMessageAt: now);
      chats = [for (final c in chats) c.id == chatId ? chat : c];
      // Auto goes by setAuto, which checks its notice and Abort (§4).
      final auto = chat.grants[_deviceId]?.isAuto ?? false;
      final ask = GaiaGrant(seeScreen: true, canControl: true, at: now);
      try {
        await _pipe.request('putChat', {
          'chat':
              (auto
                      ? chat.copyWith(grants: {...chat.grants, _deviceId: ask})
                      : chat)
                  .toJson(),
        });
        if (auto) {
          try {
            await _pipe.request('setAuto', {
              'chatId': chatId,
              'on': true,
              'consented': newAutoConsented,
            });
          } on GaiaPipeException catch (error) {
            // Refused: the chat goes in Ask.
            chat = chat.copyWith(grants: {...chat.grants, _deviceId: ask});
            chats = [for (final c in chats) c.id == chatId ? chat : c];
            _note("Couldn't turn on Auto", error.message, error: true);
          }
        }
      } on GaiaPipeException catch (error) {
        // The main instance is going away: no run whose chat can't be kept.
        debugPrint('[gaia] chat not saved, not sending: $error');
        unawaited(_request('releaseLease', {'chatId': chatId}));
        _toasts.add((
          chatId: '',
          title: "Couldn't start the chat",
          body: error.message,
          error: true,
          question: false,
        ));
        return undo(error.message);
      }
      // Titled now, while the reply runs, so the sidebar, the tray and the
      // reply's toast have it; unless renamed while it was unsaved.
      if (!debug.dummyMode &&
          about == null &&
          routine == null &&
          _titledOnSend(prompt) &&
          chat.title == _firstLineTitle(shown, files, quotes)) {
        unawaited(_retitle(chatId, topic));
      }
    }
    // A routine's item turn is the run's prompt, not the user's.
    _noteSent(isNew: isNew, own: routine == null);
    // Sent: the main instance keeps its own copies.
    for (final image in images) {
      for (final path in {image.path, ?image.preview}) {
        unawaited(_deleteQuietly(path));
      }
    }
    if (chat.tier != tier) {
      chat = chat.copyWith(tier: tier);
      chats = [for (final c in chats) c.id == chatId ? chat : c];
      unawaited(_request('setTier', {'chatId': chatId, 'tier': tier.name}));
    }
    if (tier != lastTier) {
      lastTier = tier;
      unawaited(_request('setLastTier', {'tier': tier.name}));
    }
    final script = _previewScripts.remove(chatId) ?? debug.scriptFor(prompt);
    final runner = agent == null ? null : _runners[agent.adapter];
    // Fixed for the run: a switch while it goes applies to the next message.
    final account = agent == null ? null : currentAccount(agent.adapter);
    var reply = GaiaMessage(
      id: _uuid.v4(),
      chatId: chatId,
      seq: question.seq + 1,
      role: GaiaMessageRole.assistant,
      parts: const [],
      status: GaiaMessageStatus.streaming,
      createdAt: now,
      updatedAt: now,
      model: script == null ? agent?.model : 'gaia-debug-script',
      adapter: script == null ? agent?.adapter : null,
      account: script == null ? account?.id : null,
    );
    list.add(reply);
    _moveToTop(chatId, now);
    _reportRuns();
    // Sent from this desktop: the chat's no longer a phone's to hear about.
    if (remote == null) _pipe.notify('localRun', {'chatId': chatId});
    notifyListeners();
    unawaited(_persist(question));
    unawaited(_persist(reply));
    if (started != null && !started.isCompleted) started.complete(null);
    // Ready for a later handoff; this turn's agent sees the images.
    if (script == null) unawaited(_caption([question]));
    if (script == null && agent != null) unawaited(_recheckCli(agent.adapter));

    final builder = GaiaTurnBuilder();
    _liveSessions.remove(chatId);
    var session = agent == null
        ? null
        : chat.agentSessions[gaiaSessionKey(
            _deviceId,
            adapter: agent.adapter,
            account: account!.id,
          )];
    // A fork's first send here: a native session made from its source
    // chat's, which knows the chat up to the record's lastSeq
    // (GAIA_FORKING_HLD.md §5.3).
    GaiaForkRecord? fork;
    // The project the session now knows it's in (GAIA_PROJECTS_HLD.md §5.2):
    // what it was told before, or this turn's block, and its folder then.
    String? toldProject;
    String? toldFolder;
    // The memories the session has been given (GAIA_MEMORY_TOPICS_HLD.md
    // §4.4), and this turn's, shown on the reply as a chip (§4.5).
    var toldRecalled = const <String>[];
    // The pins its system prompt carries (§4.1), null when not known.
    List<String>? toldPins;
    GaiaRecallPart? recallPart;
    List<GaiaPart> withRecall(List<GaiaPart> parts) => [?recallPart, ...parts];
    // Here at once, so a next message straight away resumes it; the main
    // instance's copy follows. A null [sessionId] drops the chat's.
    // [lastSeq] is the last message it has, the reply when not given.
    void recordSession(String adapter, String? sessionId, {int? lastSeq}) {
      final key = gaiaSessionKey(
        _deviceId,
        adapter: adapter,
        account: account!.id,
      );
      if (_chat(chatId) case final current?) {
        final updated = current.copyWith(
          agentSessions: sessionId == null
              ? ({...current.agentSessions}..remove(key))
              : {
                  ...current.agentSessions,
                  key: GaiaAgentSession(
                    sessionId: sessionId,
                    lastSeq: lastSeq ?? reply.seq,
                    project: toldProject,
                    folder: toldFolder,
                    recalled: toldRecalled,
                    pinned: toldPins,
                  ),
                },
        );
        chats = [for (final c in chats) c.id == chatId ? updated : c];
      }
      unawaited(
        _request('setSession', {
          'chatId': chatId,
          'adapter': adapter,
          'account': account.id,
          'sessionId': sessionId,
          'lastSeq': lastSeq ?? reply.seq,
          'project': toldProject,
          'folder': toldFolder,
          'recalled': toldRecalled,
          'pinned': toldPins,
        }),
      );
    }

    // Its last turn dropped by a rewind: stale, and the chat is handed over
    // (GAIA_REWIND_HLD.md §5).
    if (session != null && (_chat(chatId) ?? chat).rewound(session.lastSeq)) {
      session = null;
      recordSession(agent!.adapter, null);
    }

    // What the session didn't see: the whole chat for a new session, or
    // the turns another agent or device took since (§7.4).
    // The window it was asked from goes ahead of it (§15.4), and the
    // messages attached to it (§9.3).
    // Its files' paths after it (§9.3).
    final askedText = [
      // Never ahead of a command of the CLI's own, which it would read as text.
      if (native == null)
        // A new chat's grant as settled above: a refresh still under way
        // can list it with the Ask grant it was stored with (BUG-524).
        ?gaiaAccessPreamble(
          (isNew ? chat : _chat(chatId) ?? chat).grants[_deviceId],
        ),
      ?context?.preamble,
      ?control?.preamble,
      for (final quote in quotes) quote.preamble,
      ?about?.preamble,
      // Empty when only files were sent.
      if (prompt.isNotEmpty) prompt,
      if (files.isNotEmpty) gaiaFilesPreamble(files),
    ].join('\n\n');
    // A new session's memory prompt, noting the pins it carries.
    Future<String> newSessionPrompt() async {
      final prompt = await _memoryPrompt();
      toldPins = prompt.pinned;
      return prompt.text;
    }

    Future<String> handedOver() async {
      if (script != null || agent == null || runner == null) return askedText;
      // The chat's project, on a session's first turn and the first after a
      // move (GAIA_PROJECTS_HLD.md §5.2); never ahead of a command of the
      // CLI's own, which it would read as text.
      // Told again when its folder here changed.
      toldProject = session?.project;
      toldFolder = session?.folder;
      toldRecalled = session?.recalled ?? const [];
      // A fork's first session carries its source's.
      toldPins = fork != null ? fork.pinned : session?.pinned;
      // A retry's chip shows what its own session was given.
      recallPart = null;
      final project = this.project(_chat(chatId)?.projectId);
      final folder = gaiaProjectFolder(project, _deviceId);
      final told = native != null
          ? null
          : gaiaProjectPreamble(
              told: toldProject,
              toldFolder: toldFolder,
              project: project,
              folder: folder,
              chats: chats.where((c) => c.projectId == project?.id).length,
            );
      if (told != null) {
        toldProject = project?.id;
        toldFolder = folder;
      }
      // The memories that fit this message and are new to the session
      // (GAIA_MEMORY_TOPICS_HLD.md §4.4); none ahead of a native command.
      // The pass begun beside the router serves a first session only.
      final early = toldRecalled.isEmpty ? recalling : null;
      recalling = null;
      // Nor in an item chat, whose facts are the routine's materials
      // (GAIA_ROUTINES_HLD.md §14).
      final recalled = native != null || routine != null
          ? const <GaiaRecalledMemory>[]
          : await (early ??
                _recall(
                  chatId,
                  question.seq,
                  prompt,
                  toldRecalled,
                  pinned: toldPins,
                  images: imageText,
                ));
      // Shown on the reply, or a retry's earlier chip taken off it.
      if (recalled.isNotEmpty || reply.parts.firstOrNull is GaiaRecallPart) {
        toldRecalled = [
          ...toldRecalled,
          for (final memory in recalled) memory.id,
        ];
        if (recalled.isNotEmpty) {
          recallPart = GaiaRecallPart(recalled);
          // What pin suggestions count (GAIA_MEMORY_TOPICS_HLD.md §3.3).
          unawaited(
            _pipe
                .request('recalled', {
                  'chatId': chatId,
                  'memoryIds': [for (final memory in recalled) memory.id],
                })
                .catchError((Object error) {
                  debugPrint('[gaia] recall history: $error');
                  return null;
                }),
          );
        }
        reply = _replace(
          reply,
          reply.copyWith(parts: _keepChecks(reply, withRecall(builder.parts))),
        );
        unawaited(_persist(reply));
      }
      final asked = [
        ?told,
        ?gaiaMemoriesPreamble(recalled),
        askedText,
      ].join('\n\n');
      // Not a CLI command left unsent, as a stopped `/compact`: there's
      // nothing in it to catch up on (BUG-799).
      List<GaiaMessage> unseen() => [
        for (final message in gaiaUnseenTurns(
          _messages[chatId] ?? list,
          lastSeq: session?.lastSeq ?? fork?.lastSeq ?? -1,
          beforeSeq: question.seq,
        ))
          if (!message.nativeCommand) message,
      ];
      final captioning = unseen();
      if (captioning.isEmpty) return asked;
      // Catching the session up would put the chat ahead of the command,
      // and the CLI would read it as text (GAIA_NATIVE_COMMANDS.md §5).
      if (native != null) {
        throw GaiaRunException(
          "${agent.label} hasn't caught up on this chat yet. Send a message "
          'first, then /${native.name}.',
        );
      }
      // Images go as captions and files (§7.4): the captions first, for a
      // while, read back from the messages they were written to.
      await _caption(captioning).timeout(_captionWait, onTimeout: () {});
      final turns = unseen();
      final (older, recent) = gaiaSplitHandoff(turns);
      final summary = older.isEmpty
          ? null
          : await _utility?.summarize(gaiaTranscriptText(older));
      final ids = {
        for (final message in turns)
          for (final image in message.parts.whereType<GaiaImagePart>())
            image.mediaId,
      };
      final paths = await Future.wait(ids.map(imageFile));
      final imagePaths = Map.fromIterables(ids, paths);
      final joining = session == null && fork == null;
      // An Ask Gaia chat's memory, told again to a session joining it: a
      // handoff, or a retry after a first send that failed (§7.3).
      final again = joining && about == null ? _joiningAbout(chatId) : null;
      return '${gaiaHandoffPreamble(recent: recent, joining: joining, summary: summary, omitted: summary == null ? older.length : 0, labels: {for (final a in agents) a.model: a.label}, older: older, files: imagePaths)}\n${again == null ? '' : '${again.preamble}\n\n'}$asked';
    }

    var retried = false;
    String failed(Object error) {
      final text = gaiaRunErrorText('$error', account);
      return retried
          ? "This chat's earlier session wasn't found, and starting a new one "
                'failed too: $text'
          : text;
    }

    // Set once the reply is settled: a card voided as its run ends comes
    // too late to change it.
    var ended = false;
    // The reply's next save, when the last change came too soon after one.
    Timer? persistSoon;
    // The runner was handed the turn, so a stop may need it taken back.
    var runnerHeard = false;
    // The session the turn runs on, for one cut short before its result.
    String? startedSession;
    // A stop gave the message back (§9.6), or why its session kept it.
    var takenBack = false;
    String? keptBecause;
    // The draft's images, should the session's take-back, run once the
    // chat has stopped, give the message back.
    List<GaiaDraftImage>? takeBackCopies;
    void onEvent(GaiaAgentEvent event) {
      if (ended) return;
      // Kept as it comes, so a turn stopped later still counts. One from a
      // run on the account before a config dir change isn't this one's.
      if (event case GaiaUsageUpdate(
        usage: final turnUsage,
      ) when account != null && _usageDirs[account.key] == account.dir) {
        usage[account.key] =
            usage[account.key]?.updatedBy(turnUsage) ?? turnUsage;
        _usageCheckedAt[account.key] = DateTime.now();
        _usageChanged();
      }
      if (event is GaiaSessionStarted) {
        startedSession = _liveSessions[chatId] = event.sessionId;
      }
      if (event is GaiaContextUpdate) {
        _liveContext[chatId] = event;
        // An item's context ceiling (GAIA_ROUTINES_HLD.md §8.5).
        routineRunner.context(chatId, event.tokens);
        notifyListeners();
      }
      if (_noteRetry(reply.id, event)) notifyListeners();
      if (event case GaiaCompacting(
        active: true,
      ) when !_compacting.containsKey(reply.id)) {
        _compacting[reply.id] = reply.parts.length;
        notifyListeners();
      }
      if (_subagentEvent(reply.id, event)) notifyListeners();
      // What an abandon takes back is what it cuts off the end.
      final before = event is GaiaBlocksAbandoned ? builder.parts : null;
      if (!builder.apply(event)) return;
      if (_compacting.remove(reply.id) case final at?) {
        _compactEnded(reply.id, at);
        notifyListeners();
      }
      reply = _replace(
        reply,
        reply.copyWith(parts: _keepChecks(reply, withRecall(builder.parts))),
        textOnly: event is GaiaTextDelta,
      );
      _noteWriting(
        reply.id,
        writing: reply.parts.lastOrNull is GaiaTextPart,
        changed: notifyListeners,
      );
      if (event case GaiaToolUse(
        name: 'Agent' || 'Task',
        :final id?,
        :final detail,
      )) {
        final part = reply.parts.lastIndexWhere((p) => p is GaiaActivityPart);
        (_subagents[reply.id] ??= {})[id] = (
          part: part,
          status: (task: detail, tool: null, detail: null),
        );
        notifyListeners();
      }
      if (event is GaiaBlocksAbandoned) {
        // Its calls were taken back before any ran.
        _subagents.remove(reply.id);
        _cutOff[reply.id] = before!
            .skip(builder.parts.length)
            .whereType<GaiaTextPart>()
            .map((part) => part.text)
            .join('\n\n');
        notifyListeners();
        // Not for a new text block's start, which shows nothing yet.
      } else if (event is! GaiaTextStart && _cutOff.remove(reply.id) != null) {
        notifyListeners();
      }
      final last = _lastPersist[reply.id];
      // A card at once: it's what the Gaia page and other devices wait on.
      if ((event is GaiaCardUpdate && event.saveNow) ||
          event is GaiaMemoryOffered ||
          last == null ||
          DateTime.now().difference(last) > _persistEvery) {
        persistSoon?.cancel();
        persistSoon = null;
        unawaited(_persist(reply));
      } else {
        // Saved once the second is up, so a change with nothing after it,
        // such as a tool's command just before a long run, isn't left
        // unsaved until the next event.
        persistSoon ??= Timer(
          _persistEvery - DateTime.now().difference(last),
          () {
            persistSoon = null;
            if (!ended) unawaited(_persist(reply));
          },
        );
      }
      if (event case GaiaCardUpdate(:final card) when card.isOpen) {
        _reportCard(chatId, card);
      }
    }

    // Gaia's tools for this turn (§5.3): cards in this reply, reads from
    // the main instance.
    final tools = _chatTools(chatId, onEvent, gate: routine?.gate);
    _turnTools[chatId] = tools;

    try {
      // Moved here from another account (§6.5): a copy of its newest session
      // here, caught up from there, rather than a transcript. Back on an
      // account it already has one on, it resumes that (§7.4).
      if (session == null && script == null && runner != null) {
        fork = await _forkFor(chatId, runner, account!);
        if (fork == null) {
          session = await _followSession(chatId, runner, account);
        }
      }
      final sent = await handedOver();
      final directories = await _runDirectories(
        chatId,
        _messages[chatId] ?? list,
      );
      // Stopped or aborted while its chat was saved or its context gathered:
      // no runner had started to hear it, so it ends here.
      if (aborted || _stopping.contains(chatId)) throw StateError('Stopped.');
      // From here a stop's turn may be in the agent's session (§9.6).
      runnerHeard = script == null && runner != null;
      var result = script != null
          ? await _scripted.send(
              chatId: chatId,
              script: script,
              replyDelay: debug.replyDelay,
              streamSpeed: debug.streamSpeed,
              onEvent: onEvent,
              tools: tools,
            )
          : agent == null
          ? GaiaTurnResult(
              sessionId: '',
              isError: true,
              text:
                  'No agent is set for ${tier.label}. Pick one on the Gaia '
                  'page.',
            )
          : runner == null
          ? GaiaTurnResult(
              sessionId: '',
              isError: true,
              text: "${agent.label} can't run on this device.",
            )
          : await runner.send(
              chatId: chatId,
              sessionId: session?.sessionId,
              model: agent.model,
              effort: agent.effort,
              prompt: sent,
              images: imageInputs,
              directories: directories,
              tools: tools,
              // A resumed session keeps the pins and topics it started
              // with, and a fork its source's.
              // An item chat has no memories (GAIA_ROUTINES_HLD.md §14).
              sessionInstructions:
                  session == null && fork == null && routine == null
                  ? await newSessionPrompt()
                  : '',
              account: account,
              promptId: question.id,
              fork: fork == null
                  ? null
                  : (sessionId: fork.sourceSessionId, keepAt: fork.keepAt),
              tier: tier,
              onEvent: onEvent,
            );
      // A resume that found no session, say one under another Claude config
      // folder, or a fork that couldn't be made (GAIA_FORKING_HLD.md §6):
      // once more as a new session with the chat handed over. So is a fork
      // whose first turn failed with nothing to show, as one cut from before
      // a compaction might: forking again would only fail the same way. Not
      // one stopped by a usage limit or a login, which isn't the cut's doing:
      // it keeps the record, and the next send forks again.
      if ((session != null || fork != null) &&
          (!result.sessionFound ||
              (fork != null &&
                  result.isError &&
                  builder.finished.isEmpty &&
                  !gaiaRunLimited(result.text) &&
                  !gaiaRunAuthFailed(result.text))) &&
          !_stopping.contains(chatId)) {
        // Dropped first: a retry that dies still leaves it gone. A fork's
        // falls back with nothing said.
        if (fork != null) {
          fork = null;
          _dropFork(chatId);
        } else {
          session = null;
          retried = true;
          recordSession(agent!.adapter, null);
        }
        result = await runner!.send(
          chatId: chatId,
          sessionId: null,
          model: agent!.model,
          effort: agent.effort,
          prompt: await handedOver(),
          images: imageInputs,
          directories: directories,
          tools: tools,
          sessionInstructions: routine == null ? await newSessionPrompt() : '',
          account: account,
          promptId: question.id,
          tier: tier,
          onEvent: onEvent,
        );
      }
      // An earlier take-back, or the fork, that didn't hold (§9.6).
      if (result.notice case final notice?) {
        _note(
          fork != null
              ? "This fork may not match what it shows"
              : "A stopped message wasn't fully taken back",
          notice,
          error: true,
        );
      }
      // A compaction may have dropped the project and memory blocks: the
      // next turn tells them again (GAIA_PROJECTS_HLD.md §8,
      // GAIA_MEMORY_TOPICS_HLD.md §4.4).
      if (result.compacted) {
        toldProject = toldFolder = null;
        toldRecalled = const [];
      }
      // A scripted reply, or one no agent ran, has no session to resume. A failed turn's is kept when it was already
      // the chat's, or the agent got as far as replying or a tool; a
      // new one that failed straight away, like "Not logged in", exists
      // only where the login wasn't (BUG-317). One a resume didn't find
      // is dropped.
      final keep =
          result.sessionFound &&
          (!result.isError || session != null || builder.finished.isNotEmpty);
      if (result.sessionId.isNotEmpty &&
          agent != null &&
          (keep || session != null)) {
        recordSession(agent.adapter, keep ? result.sessionId : null);
      }
      // Made: from here it's an ordinary chat's session. One that failed
      // straight away isn't kept, and the next send forks again.
      if (fork != null && keep && result.sessionId.isNotEmpty) {
        _dropFork(chatId);
      }
      ended = true;
      if (account != null && runner != null && script == null) {
        // Compared with a usage source's 401 (§6.4).
        if (!result.isError) {
          _runAuth[account.key] = GaiaRunAuth.working;
          _runWorkedAt[account.key] = DateTime.now();
          _limitHits.remove(account.key);
          _limitDismissed.remove(account.key);
        } else if (gaiaRunAuthFailed(result.text)) {
          _runAuth[account.key] = GaiaRunAuth.failing;
        } else if (gaiaRunLimited(result.text)) {
          _recordLimitHit(account);
        }
        unawaited(_readUsage(account));
      }
      // A turn can end with a call still held: Codex stops waiting on a
      // tool after about 30 s. Nothing is left to take a proposal's or a
      // permission's answer, so they're voided; a question stays open and,
      // answered later, goes as the next message.
      cards.voidAll(chatId: chatId);
      final parts = _keepChecks(reply, [
        ?recallPart,
        for (final part in builder.finished)
          part is GaiaCardPart &&
                  part.isOpen &&
                  part.kind != GaiaCardKind.question
              ? part.decided(GaiaCardState.voided)
              : part,
      ]);
      reply = _replace(
        reply,
        result.isError
            ? reply.copyWith(
                parts: parts,
                status: GaiaMessageStatus.error,
                error: failed(result.text),
              )
            : reply.copyWith(
                parts: parts,
                status: GaiaMessageStatus.complete,
                contextTokens: result.contextTokens,
                contextWindow: result.contextWindow,
                // Or a question card left open, its wait run out.
                needsInput:
                    gaiaEndsWithQuestion(
                      parts.whereType<GaiaTextPart>().lastOrNull?.text ?? '',
                    ) ||
                    parts.any(
                      (part) =>
                          part is GaiaCardPart &&
                          part.isOpen &&
                          part.kind == GaiaCardKind.question,
                    ),
              ),
      );
    } catch (error) {
      final stopped = _stopping.contains(chatId);
      // A fork whose first turn died: the next send hands the chat over
      // rather than forking again into the same failure. A stop isn't the
      // fork's doing, and keeps it; nor is a usage limit or a login.
      if (fork != null &&
          !stopped &&
          !gaiaRunLimited('$error') &&
          !gaiaRunAuthFailed('$error')) {
        _dropFork(chatId);
      }
      // A new session cut short partway is the chat's from here: only it has
      // what the tools gave the agent, the user's answers included (§7.4).
      // Known up to the message, so the next turn is told the reply's text
      // too, the end of which the session may not have. Not a routine item's:
      // one parked at its context ceiling starts afresh on a retry.
      if (startedSession case final started?
          when session == null &&
              agent != null &&
              routine == null &&
              builder.finished.isNotEmpty) {
        // As a finished turn's: a compaction may have dropped them.
        if (builder.finished.any((part) => part is GaiaCompactPart)) {
          toldProject = toldFolder = null;
          toldRecalled = const [];
        }
        recordSession(agent.adapter, started, lastSeq: question.seq);
        if (fork != null) _dropFork(chatId);
      }
      // Its open cards go with it: nothing is left to answer them. Before
      // anything's awaited, so a late event can't change what's decided.
      ended = true;
      // Stopped before anything showed, with nothing typed since: the
      // message goes back to the composer, once its session no longer has
      // it (§9.6). Otherwise it stays, as any stopped message does.
      if (stopped &&
          !aborted &&
          !_drainCancelled &&
          !_keepStopped.contains(chatId) &&
          remote == null &&
          builder.finished.isEmpty &&
          _draftEmpty(chatId)) {
        final copies = await _draftCopies(images, imageInputs);
        if (copies != null && runnerHeard && session != null) {
          // Once the run has ended: a stop doesn't wait on it.
          takeBackCopies = copies;
        } else if (copies != null && _draftEmpty(chatId)) {
          imagesBack = copies;
          takenBack = true;
        } else {
          copies?.forEach((image) => unawaited(_deleteQuietly(image.path)));
        }
      }
      if (agent != null && script == null && gaiaRunUnreadable('$error')) {
        unreadableClis = {...unreadableClis, agent.adapter};
      }
      if (account != null && script == null) {
        if (gaiaRunLimited('$error')) {
          _recordLimitHit(account);
        } else if (gaiaRunAuthFailed('$error')) {
          // Compared with a usage source's 401 (§6.4).
          _runAuth[account.key] = GaiaRunAuth.failing;
          unawaited(_readUsage(account));
        }
      }
      cards.voidAll(chatId: chatId);
      reply = _replace(
        reply,
        reply.copyWith(
          parts: _keepChecks(reply, [
            ?recallPart,
            for (final part in builder.finished)
              part is GaiaCardPart && part.isOpen
                  ? part.decided(GaiaCardState.voided)
                  : part,
          ]),
          status: aborted
              ? GaiaMessageStatus.aborted
              : _drainCancelled
              ? GaiaMessageStatus.interrupted
              : stopped
              ? GaiaMessageStatus.cancelled
              : GaiaMessageStatus.error,
          error: aborted || _drainCancelled || stopped ? null : failed(error),
        ),
      );
    } finally {
      _stopping.remove(chatId);
      _running.remove(chatId);
      _lastTurnAt = DateTime.now();
      _turnTools.remove(chatId);
      persistSoon?.cancel();
      _lastPersist.remove(reply.id);
      _retrying.remove(reply.id);
      _endWait(reply.id);
      if (_compacting.remove(reply.id) case final at?) {
        _compactEnded(reply.id, at);
      }
      _subagents.remove(reply.id);
      _cutOff.remove(reply.id);
      _liveContext.remove(chatId);
      _reportRuns();
      notifyListeners();
    }
    if (routine != null) {
      _itemEnded[chatId] = (status: reply.status, error: reply.error);
    }
    if (takeBackCopies case final copies?) {
      final done = Completer<void>();
      _takingBack[chatId] = done.future;
      String? why;
      try {
        why = await runner!.takeBack(chatId);
      } catch (error) {
        why = '$error';
      } finally {
        _takingBack.remove(chatId);
        done.complete();
      }
      final superseded = _takeBackSuperseded.remove(chatId);
      if (why == null && !superseded && _draftEmpty(chatId)) {
        imagesBack = copies;
        takenBack = true;
      } else {
        // Typed or sent since: it stays, though the session no longer has it.
        keptBecause =
            why ??
            "Something was typed or sent since, so it wasn't put back in the "
                "draft. The agent's session no longer has it.";
        for (final image in copies) {
          unawaited(_deleteQuietly(image.path));
        }
      }
    }
    if (takenBack) {
      // Off the chat everywhere, and a new chat with it; back in the draft.
      list.removeWhere((message) => message.id == reply.id);
      unawaited(
        _request('takeBack', {
          'messages': [question.toJson(), reply.toJson()],
          'chat': isNew,
        }),
      );
      undo('Stopped.');
      return notifyListeners();
    }
    await _persist(reply);
    if (keptBecause case final why?) {
      _note('The stopped message stays in the chat', why, error: true);
    }
    // A run's items report on its card, not one toast each.
    if (routine == null) _reportDone(chatId, reply);
    if (reply.status == GaiaMessageStatus.complete &&
        !debug.dummyMode &&
        routine == null &&
        _awaitsTitle(chatId, reply)) {
      unawaited(_retitle(chatId, topic, reply.text));
    }
    if (reply.status == GaiaMessageStatus.complete &&
        script == null &&
        !debug.dummyMode) {
      _curateLater(chatId, _curateAfter);
    }
    _settleDrain();
    _drainNext(chatId, reply);
  }

  /// Copies [chatId]'s newest session on another of [to]'s adapter's accounts
  /// into [to]; the session to resume, or null when there's none to follow,
  /// and the chat is handed over to a new one (§7.4).
  Future<GaiaAgentSession?> _followSession(
    String chatId,
    GaiaAgentRunner runner,
    GaiaAccount to,
  ) async {
    final chat = _chat(chatId);
    if (chat == null || runner is! GaiaSessionCopier) return null;
    GaiaAccount? from;
    GaiaAgentSession? newest;
    for (final account in accountsFor(to.adapter)) {
      final session =
          chat.agentSessions[gaiaSessionKey(
            _deviceId,
            adapter: to.adapter,
            account: account.id,
          )];
      if (session != null &&
          !chat.rewound(session.lastSeq) &&
          account.id != to.id &&
          (newest == null || session.lastSeq > newest.lastSeq)) {
        from = account;
        newest = session;
      }
    }
    if (from == null || newest == null) return null;
    try {
      final copied = await (runner as GaiaSessionCopier).copySession(
        sessionId: newest.sessionId,
        from: from,
        to: to,
      );
      return copied ? newest : null;
    } on FileSystemException catch (error) {
      debugPrint('[gaia] session not copied to ${to.label}: $error');
      return null;
    }
  }

  /// Curates [chatId] after [wait], in place of any wait it had.
  void _curateLater(String chatId, Duration wait) {
    _curateSoon.remove(chatId)?.cancel();
    late final Timer timer;
    timer = Timer(wait, () {
      if (_curateSoon[chatId] == timer) _curateSoon.remove(chatId);
      unawaited(_idle(chatId));
    });
    _curateSoon[chatId] = timer;
  }

  /// This device's last turn in [chat] when it ran the chat's last turn,
  /// which stands in for the run lease (§11); null when another device did.
  int? _ranLast(GaiaChat chat) {
    var last = -1;
    var mine = -1;
    for (final MapEntry(:key, :value) in chat.agentSessions.entries) {
      last = max(last, value.lastSeq);
      if (key.startsWith('$_deviceId/')) mine = max(mine, value.lastSeq);
    }
    return mine < last ? null : mine;
  }

  /// Chats this device ran last whose newest turns the curator hasn't read,
  /// their wait cut short by a quit (§11): each is curated once the rest of
  /// its wait has passed, those already due one at a time.
  Future<void> _curateMissed() async {
    if (debug.dummyMode) return;
    final now = DateTime.now();
    final due = <String>[];
    for (final chat in chats) {
      final idle = now.difference(chat.lastMessageAt);
      if (idle > kGaiaCurateMissedWithin ||
          _curateSoon.containsKey(chat.id) ||
          chat.temporary) {
        continue;
      }
      final mine = _ranLast(chat);
      if (mine == null ||
          (mine <= chat.curatedSeq &&
              (project(chat.projectId) == null ||
                  mine <= chat.summarizedSeq))) {
        continue;
      }
      if (idle < _curateAfter) {
        _curateLater(chat.id, _curateAfter - idle);
      } else {
        due.add(chat.id);
      }
    }
    for (final chatId in due) {
      await _idle(chatId);
    }
  }

  /// [chatId] has sat idle: the curator reads it, and a project chat's
  /// summary is brought up to date (GAIA_PROJECTS_HLD.md §5.5).
  Future<void> _idle(String chatId) async {
    final chat = _chat(chatId);
    // Neither reads a chat another device went on with, nor a temporary one
    // (GAIA_TEMP_HLD.md §5).
    if (_utility == null ||
        chat == null ||
        chat.temporary ||
        _ranLast(chat) == null) {
      return;
    }
    final shown = await _shownMessages(chatId);
    if (shown == null) return;
    await _curate(chatId, shown);
    await _summarize(chatId, shown);
  }

  /// [chatId]'s messages as the user sees them, for the utility model: none
  /// still streaming, none a rewind dropped. Null when the main instance
  /// can't say.
  Future<List<GaiaMessage>?> _shownMessages(String chatId) async {
    final chat = _chat(chatId);
    if (chat == null) return null;
    try {
      final listed =
          (await _pipe.request('messages', {'chatId': chatId}))! as List;
      return [
        for (final json in listed)
          if (GaiaMessage.fromJson((json as Map).cast<String, Object?>())
              case final message
              when message.status != GaiaMessageStatus.streaming &&
                  !chat.rewound(message.seq))
            message,
      ];
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] messages for the utility model: $error');
      return null;
    }
  }

  /// A project chat's summary (GAIA_PROJECTS_HLD.md §5.5): the utility model
  /// reads its [shown] turns since the last one and writes it again. Only
  /// the device that ran the chat's last turn does, as with the curator,
  /// unless it was [moved] here into a project. A chat in no project is
  /// never summarized.
  Future<void> _summarize(
    String chatId,
    List<GaiaMessage> shown, {
    bool moved = false,
  }) async {
    final utility = _utility;
    final chat = _chat(chatId);
    // Nor a temporary one's: it's the chat as other chats see it
    // (GAIA_TEMP_HLD.md §7).
    if (utility == null ||
        chat == null ||
        chat.temporary ||
        project(chat.projectId) == null ||
        (!moved && _ranLast(chat) == null) ||
        aborted ||
        _running.contains(chatId)) {
      return;
    }
    // One a rewind cut into is written again from the start.
    final previous = chat.currentSummary;
    final from = previous == null ? -1 : chat.summarizedSeq;
    final turns = [
      for (final message in shown)
        if (message.seq > from) message,
    ];
    // Until a turn past the rewind, a new one couldn't take the old one's
    // place: the later summary wins, here and in sync.
    if (turns.isEmpty || turns.last.seq <= chat.summarizedSeq) return;
    final summary = await utility.chatSummary(
      previous,
      gaiaTranscriptText(turns),
    );
    // Sent again meanwhile: its next idle reads these turns too.
    if (summary == null || aborted || _running.contains(chatId)) return;
    final seq = turns.last.seq;
    try {
      await _pipe.request('setSummary', {
        'chatId': chatId,
        'summary': summary,
        'seq': seq,
      });
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] chat summary: $error');
      return;
    }
    chats = [
      for (final c in chats)
        c.id == chatId && c.summarizedSeq < seq
            ? c.copyWith(summary: summary, summarizedSeq: seq)
            : c,
    ];
  }

  /// What a new session's system prompt carries of the memories
  /// (GAIA_MEMORY_TOPICS_HLD.md §4.1): the pins and the topic list as they
  /// are now, which the session keeps, and the pinned memories' ids. Empty
  /// when the main instance can't say.
  Future<({String text, List<String> pinned})> _memoryPrompt() async {
    try {
      final prompt = await _pipe.request('memoryPrompt') as Map?;
      return (
        text: prompt?['text'] as String? ?? '',
        pinned: [...?(prompt?['pinned'] as List?)?.cast<String>()],
      );
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] memory prompt: $error');
      return (text: '', pinned: const <String>[]);
    }
  }

  /// The memories for [chatId]'s message [prompt] at [seq] that its session
  /// wasn't given yet ([recalled]) nor carries pinned ([pinned], null for
  /// those pinned now) (GAIA_MEMORY_TOPICS_HLD.md §4.2-§4.4),
  /// matched with the end of the reply before it too, so a vague follow-up
  /// still has context, and with the text in its [images] (§33). With [GaiaDebug.recallPick] on, the utility model
  /// picks them on the chat's first message, and on a later one with a new
  /// strong candidate; stage 1's picks otherwise, or when it fails. None when
  /// the main instance can't say.
  Future<List<GaiaRecalledMemory>> _recall(
    String chatId,
    int seq,
    String prompt,
    List<String> recalled, {
    List<String>? pinned,
    List<({int label, Future<String> text})> images = const [],
  }) async {
    final last = (_messages[chatId] ?? const <GaiaMessage>[])
        .where(
          (message) =>
              message.seq < seq && message.role == GaiaMessageRole.assistant,
        )
        .lastOrNull;
    final chat = _chat(chatId);
    var before = [
      for (final part in last?.parts ?? const <GaiaPart>[])
        if (part is GaiaTextPart) part.text,
    ].join('\n');
    if (before.length > _recallContext) {
      before = before.substring(before.length - _recallContext);
    }
    var imageText = [
      for (final image in images)
        if (await image.text case final text when text.isNotEmpty)
          'Text read in image ${image.label}:\n$text',
    ].join('\n\n');
    if (imageText.length > _imageTextLength) {
      imageText = imageText.substring(0, _imageTextLength);
    }
    // Not in `message`, whose words alone can run stage 2 on a later one: a
    // screenful of text would on most of them.
    final text = [
      prompt,
      if (imageText.isNotEmpty) imageText,
      if (before.isNotEmpty) before,
    ].join('\n\n');
    if (text.trim().isEmpty) return const [];
    final GaiaRecall found;
    try {
      found = gaiaRecallFromJson(
        await _pipe.request('memoryRecall', {
          'chatId': chatId,
          'text': text,
          'message': prompt,
          'recalled': recalled,
          'pinned': pinned,
          'projectId': chat?.projectId,
        }),
      );
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] memory recall: $error');
      return const [];
    }
    final utility = _utility;
    final first = last == null;
    // Counted over a week for §11: how often a later message runs stage 2.
    debugPrint(
      '[gaia] memory recall: ${first ? 'first message' : 'later message'}, '
      '${found.candidates.length} candidates'
      '${found.strong == null ? '' : ', a new strong one (${found.strong})'}',
    );
    if (utility == null ||
        !debug.recallPick ||
        debug.dummyMode ||
        found.candidates.isEmpty ||
        !(first || found.strong != null)) {
      return found.picks;
    }
    debugPrint(
      '[gaia] memory recall: asking the utility model, '
      '${first ? 'first message' : 'a new strong candidate'}',
    );
    return await utility.recall(
          prompt,
          first ? null : chat?.title,
          found.candidates,
          imageText: imageText,
        ) ??
        found.picks;
  }

  /// The memory curator (§11): the utility model reads [chatId]'s turns
  /// since it last did, and what it finds goes to the inbox, or straight in
  /// with auto-accept on. Only the device that ran the chat's last turn
  /// curates it, so two never propose the same. A failure leaves the turns
  /// for next time.
  Future<void> _curate(String chatId, List<GaiaMessage> shown) async {
    final utility = _utility;
    // A chat deleted while it waited is left alone, and one another device
    // went on with is its to curate.
    final chat = _chat(chatId);
    if (utility == null ||
        chat == null ||
        _ranLast(chat) == null ||
        aborted ||
        _running.contains(chatId)) {
      return;
    }
    final from = chat.curatedSeq;
    final turns = [
      for (final message in shown)
        if (message.seq > from) message,
    ];
    // Only copies: a rewind's auto-fork not carried on, whose dropped turns
    // aren't learned from until it is (GAIA_REWIND_HLD.md §9).
    if (turns.every((message) => message.origin != null)) return;
    final transcript = gaiaTranscriptText(turns);
    final Map<Object?, Object?> context;
    final List<GaiaSuggestedTopic> pending;
    try {
      // The memories nearest these turns, so none is offered again, and the
      // topics to file what it finds in (GAIA_MEMORY_TOPICS_HLD.md §5).
      context =
          (await _pipe.request('curatorContext', {'text': transcript}))! as Map;
      pending = await _pendingTopics();
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] curator: $error');
      return;
    }
    final found = await utility.curate(
      transcript,
      context['kept'] as String? ?? '',
      gaiaTopicLinesFromJson(context['topics']),
      [...?(context['ids'] as List?)?.cast<String>()],
      pending,
    );
    // Sent again meanwhile: its next idle reads these turns too.
    if (found == null || _running.contains(chatId)) return;
    final seq = turns.last.seq;
    debugPrint('[gaia] curator: ${found.length} from $chatId up to $seq');
    try {
      await _pipe.request('curated', {
        'chatId': chatId,
        'seq': seq,
        'memories': [
          for (final memory in found)
            {
              'text': memory.text,
              'tags': memory.tags,
              'topicIds': memory.topicIds,
              'suggested': gaiaSuggestedTopicToJson(memory.suggested),
              if (memory.pin) 'pin': true,
              'replacesId': ?memory.replacesId,
            },
        ],
      });
    } on GaiaPipeException catch (error) {
      // Not marked read: the next idle reads these turns again.
      debugPrint('[gaia] curator: $error');
      return;
    }
    chats = [
      for (final c in chats)
        c.id == chatId && c.curatedSeq < seq ? c.copyWith(curatedSeq: seq) : c,
    ];
  }

  /// A send that didn't happen: its [text] and [images] go back in
  /// [chatId]'s draft, the text unless the user has typed again; its
  /// [quotes] ahead of any attached there since.
  void _giveBack(
    String? chatId,
    String text,
    List<GaiaDraftImage> images,
    List<GaiaFilePart> files, [
    List<GaiaPastePart> pastes = const [],
    List<GaiaQuotePart> quotes = const [],
  ]) {
    List<GaiaQuotePart> withQuotes(List<GaiaQuotePart> had) => [
      for (final quote in quotes)
        if (!had.any((q) => q.role == quote.role && q.text == quote.text))
          quote,
      ...had,
    ];
    if (chatId != currentChatId) {
      final had = _drafts[_keyOf(chatId)];
      final hadFiles = had?.files ?? const <GaiaFilePart>[];
      _drafts[_keyOf(chatId)] = (
        text: had == null || had.text.text.isEmpty
            ? TextEditingValue(text: text)
            : had.text,
        images: [...?had?.images, ...images],
        files: [
          ...hadFiles,
          for (final file in files)
            if (!hadFiles.any((had) => p.equals(had.path, file.path))) file,
        ],
        pastes: had == null || had.text.text.isEmpty ? pastes : had.pastes,
        quotes: withQuotes(had?.quotes ?? const []),
      );
      return notifyListeners();
    }
    final hadQuotes = withQuotes(draftQuotes);
    draftQuotes
      ..clear()
      ..addAll(hadQuotes);
    if (draft.text.isEmpty) {
      // First: the text names them.
      draftPastes
        ..clear()
        ..addAll(pastes);
      draft.text = text;
    }
    draftImages.addAll(images);
    // One attached again meanwhile is still one.
    draftFiles.addAll(
      files.where(
        (file) => !draftFiles.any((had) => p.equals(had.path, file.path)),
      ),
    );
    notifyListeners();
  }

  /// Whether [chatId]'s composer is empty: a stopped message given back
  /// (§9.6) mustn't land over what's been typed since.
  bool _draftEmpty(String chatId) {
    if (chatId == currentChatId) {
      return draft.text.isEmpty && draftImages.isEmpty && draftFiles.isEmpty;
    }
    final had = _drafts[_keyOf(chatId)];
    return had == null ||
        (had.text.text.isEmpty && had.images.isEmpty && had.files.isEmpty);
  }

  /// A sent message's [images] again for the draft, under their draft
  /// labels: copies of the stored files [sent] went as, edits applied, since
  /// the draft's own were deleted once sent. Null when one can't be copied.
  Future<List<GaiaDraftImage>?> _draftCopies(
    List<GaiaDraftImage> images,
    List<GaiaImageInput> sent,
  ) async {
    final copies = <GaiaDraftImage>[];
    try {
      for (final (i, image) in images.indexed) {
        final copy = p.join(_draftDirectory, '${_uuid.v4()}.img');
        await Directory(_draftDirectory).create(recursive: true);
        await File(sent[i].path).copy(copy);
        copies.add(GaiaDraftImage(label: image.label, path: copy));
      }
      return copies;
    } on FileSystemException catch (error) {
      debugPrint('[gaia] stopped message kept, an image is gone: $error');
      for (final copied in copies) {
        unawaited(_deleteQuietly(copied.path));
      }
      return null;
    }
  }

  /// Takes [chatId]'s run lease (§8) through the main instance: null when
  /// this device may run it, else the name of the one running it. A main
  /// instance that can't say lets the run go ahead.
  Future<String?> _takeLease(String chatId) async {
    try {
      final reply = await _pipe.request('takeLease', {'chatId': chatId});
      return (reply as Map?)?['heldBy'] as String?;
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] lease not checked: $error');
      return null;
    }
  }

  /// A command from a paired device (§12.2), verified and claimed by the
  /// main instance. Throws a [GaiaPipeException] saying why it can't run.
  Future<Object?> _onRemote(Map<String, Object?> params) async {
    final chatId = params['chatId'] as String?;
    final payload =
        (params['payload'] as Map?)?.cast<String, Object?>() ??
        const <String, Object?>{};
    switch (params['type']) {
      case 'prompt':
        final text = payload['text'] as String? ?? '';
        if (chatId == null) throw GaiaPipeException('No chat given.');
        var queued = false;
        final why = await _sendRemote(
          text,
          chatId: chatId,
          tier: gaiaTierFromName(payload['tier']),
          projectId: payload['projectId'] as String?,
          onQueued: () => queued = true,
        );
        if (why != null && !queued) throw GaiaPipeException(why);
        return queued ? {'queued': true} : {'started': true};
      case 'queuePop':
        if (chatId == null || _running.contains(chatId)) {
          throw GaiaPipeException('That chat is running; it goes next.');
        }
        final popped = await _pipe.request('queuePop', {'chatId': chatId});
        if (popped is! Map) throw GaiaPipeException('Nothing is queued.');
        unawaited(_loadQueue());
        final item = GaiaQueueItem.fromJson(popped.cast());
        if (await _sendPopped(item, chatId) case final why?) {
          throw GaiaPipeException(why);
        }
        return {'started': true};
      case 'answer':
        return _remoteAnswer(chatId, payload);
      case 'cancel':
        if (chatId == null || !_running.contains(chatId)) {
          throw GaiaPipeException('Nothing is running in that chat.');
        }
        await stop(chatId);
        return null;
      default:
        throw GaiaPipeException('Unknown command ${params['type']}.');
    }
  }

  /// A card answered on the phone (§12.2): as its own buttons would. A
  /// proposal is accepted as proposed: the phone has no editor.
  Future<Object?> _remoteAnswer(
    String? chatId,
    Map<String, Object?> payload,
  ) async {
    final cardId = payload['cardId'] as String?;
    if (chatId != null && !_messages.containsKey(chatId)) await _load(chatId);
    final card = [
      for (final message in _messages[chatId] ?? const <GaiaMessage>[])
        ...message.parts.whereType<GaiaCardPart>(),
    ].where((card) => card.id == cardId).firstOrNull;
    if (card == null || !card.isOpen) {
      throw GaiaPipeException('That card was already decided.');
    }
    final text = payload['text'] as String? ?? '';
    if (payload['decision'] == 'reject') {
      rejectCard(card, message: text);
      return null;
    }
    switch (card.kind) {
      case GaiaCardKind.question:
        final selected = {
          ...((payload['selected'] as List?) ?? const []).cast<String>(),
        };
        _cardPicks[card.id] = {
          for (final (i, option) in card.options.indexed)
            if (selected.contains(option.label)) i,
        };
        if (!await answerCard(card, text: text, remoteChat: chatId)) {
          throw GaiaPipeException('Pick an option or write an answer.');
        }
      case GaiaCardKind.permission:
        if (!cards.isWaiting(card.id)) {
          throw GaiaPipeException('That request is no longer waiting.');
        }
        allowCard(card);
      case GaiaCardKind.proposal:
        if (!acceptProposal(card, asProposed: true)) {
          throw GaiaPipeException(
            gaiaProposalProblem(card.proposal!, card.proposal!.fields) ??
                'That proposal is no longer waiting.',
          );
        }
      case GaiaCardKind.control:
        // The phone can say no. Yes takes someone at this screen, who can see
        // the border and press Esc (§15.6).
        throw GaiaPipeException(
          'Real input on this desktop is approved at the desktop.',
        );
    }
    return null;
  }

  Future<void> stop(String chatId, {String? why}) async {
    if (_cancelSend.remove(chatId) case final cancel?) return cancel();
    if (!_running.contains(chatId)) return;
    _stopping.add(chatId);
    if (why != null) _turnTools[chatId]?.logStopped(why);
    cards.voidAll(chatId: chatId);
    // A debug preview's: no real run to stop.
    if (_ownTurnStops.remove(chatId) case final stop?) return stop();
    if (_pipe.connected) {
      unawaited(
        _pipe.request('osStop', {'chatId': chatId}).catchError((_) => null),
      );
    }
    _scripted.stop(chatId);
    await Future.wait([
      for (final runner in _runners.values) runner.stop(chatId),
    ]);
  }

  /// Tells the main instance which chats are running, for the tray and the
  /// Gaia page (§14).
  void _reportRuns() => _pipe.notify('runs', {
    'runs': [
      for (final chatId in _running)
        {'chatId': chatId, 'title': _chat(chatId)?.title ?? ''},
    ],
  });

  /// A reply that finished while Gaia was hidden, or its window covered by
  /// other apps, raises a Windows toast (§14), one that ends on a question
  /// saying so (§10.1). In front, Gaia's own toast says the same, unless the
  /// chat is the one in view; still on screen while another app has focus (a
  /// floater, or the window beside that app), it shows it for every chat.
  void _reportDone(String chatId, GaiaMessage reply) {
    if (!_notifyOnDone || draining != null) return;
    if (_window.foreground && chatId == currentChatId) return;
    final String title;
    final String body;
    switch (reply.status) {
      case GaiaMessageStatus.complete:
        title = reply.needsInput ? 'Gaia has a question' : 'Gaia is done';
        body = gaiaToastSnippet(reply.text, question: reply.needsInput);
      case GaiaMessageStatus.error:
        title = 'Gaia ran into an error';
        body = reply.error ?? '';
      default:
        return;
    }
    _toast(
      chatId,
      title,
      body,
      // A finished reply's is the chat's title alone.
      tag: reply.status == GaiaMessageStatus.error
          ? 'Failed'
          : reply.needsInput
          ? 'Question'
          : null,
      error: reply.status == GaiaMessageStatus.error,
      question: reply.needsInput,
    );
  }

  /// Gaia's tools for a turn in [chatId] (§5.3): cards in its reply,
  /// which [onEvent] takes, and reads from the main instance. [gate]: an
  /// item turn's (GAIA_ROUTINES_HLD.md §8.3).
  GaiaChatTools _chatTools(
    String chatId,
    void Function(GaiaAgentEvent event) onEvent, {
    GaiaRoutineGate? gate,
  }) {
    return GaiaChatTools(
      chatId: chatId,
      cards: cards,
      onCard: (card) => onEvent(GaiaCardUpdate(card)),
      onWait: (waiting) => unawaited(
        _pipe
            .request('osHold', {'chatId': chatId, 'on': waiting})
            .then<void>(
              (_) {},
              onError: (Object error) =>
                  debugPrint('[gaia] card wait not held: $error'),
            ),
      ),
      onResult: (callId, result) async {
        try {
          await _toolResults?.save(chatId, callId, result);
          notifyListeners();
        } on FileSystemException catch (error) {
          debugPrint('[gaia] tool result not kept: $error');
        }
      },
      read: (tool, arguments) async {
        try {
          // Saved in the inbox, with a card in the reply that takes the
          // user's edit and answer without holding up the turn (§11).
          if (tool == 'memory_propose') {
            // Said already, or an update to a kept one (§27.3); filed by the
            // same call when the agent named no topics.
            final check = await _saveCheck(
              arguments['text'] as String? ?? '',
              place: switch (arguments['topics']) {
                final List topics => !topics.any(
                  (topic) => topic is String && topic.trim().isNotEmpty,
                ),
                _ => true,
              },
            );
            final proposed =
                ((await _pipe.request('proposeMemory', {
                          'arguments': arguments,
                          'chatId': chatId,
                          'same': ?check?.sameId,
                          'replaces': ?check?.replacesId,
                        }))!
                        as Map)
                    .cast<String, Object?>();
            if (proposed['memoryId'] case final String memoryId) {
              onEvent(
                GaiaMemoryOffered(
                  GaiaMemoryPart(
                    memoryId: memoryId,
                    text: proposed['memoryText']! as String,
                    project: proposed['project'] == true,
                    was: proposed['was'] as String?,
                  ),
                ),
              );
              // From an Ask Gaia chat during an inbox review: it joins the
              // end of the deck (GAIA_SETTINGS_HLD.md §6.1).
              if (_askChats.containsValue(chatId)) {
                review?.addProposal(memoryId);
                if (memoryList != null) unawaited(_loadMemories());
              }
              // The agent named no topics: the utility model files it, and
              // its card shows where (GAIA_MEMORY_TOPICS_HLD.md §5).
              final placement = check?.placement;
              if (proposed['place'] == true) {
                unawaited(
                  placement != null
                      ? _placed(memoryId, placement, proposal: true)
                      : _place(
                          memoryId,
                          proposed['memoryText']! as String,
                          proposal: true,
                        ),
                );
              }
            }
            return proposed['text']! as String;
          }
          // A card in the reply, applied or not by the user
          // (GAIA_SETTINGS_HLD.md §7.4).
          if (tool == 'memory_revise') {
            final offer =
                ((await _pipe.request('offerRevision', {
                          'chatId': chatId,
                          'arguments': arguments,
                        }))!
                        as Map)
                    .cast<String, Object?>();
            final topics = [
              for (final change in offer['topics'] as List? ?? const [])
                GaiaTopicChange.fromJson((change! as Map).cast()),
            ];
            onEvent(
              GaiaMemoryOffered(
                GaiaRevisionPart(
                  id: _uuid.v4(),
                  memoryId: offer['memoryId']! as String,
                  was: offer['was']! as String,
                  text: offer['text']! as String,
                  why: offer['why'] as String?,
                  topics: topics,
                  had: offer['had'] as int?,
                ),
              ),
            );
            return topics.isEmpty
                ? 'Offered. A card in the chat shows the user the old text '
                      "and yours; the memory changes only if they apply it."
                : 'Offered. A card in the chat shows the user the change; '
                      'the memory changes only if they apply it.';
          }
          if (tool == 'memory_move_topic') {
            final offer =
                ((await _pipe.request('offerTopicMove', {
                          'chatId': chatId,
                          'arguments': arguments,
                        }))!
                        as Map)
                    .cast<String, Object?>();
            final why = (arguments['why'] as String? ?? '').trim();
            onEvent(
              GaiaMemoryOffered(
                GaiaTopicMovePart(
                  id: _uuid.v4(),
                  topicId: offer['topicId']! as String,
                  from: offer['from']! as String,
                  to: offer['to']! as String,
                  parentId: offer['parentId'] as String?,
                  why: why.isEmpty ? null : why,
                ),
              ),
            );
            return 'Offered. A card in the chat shows the user the move; the '
                'topic moves only if they apply it.';
          }
          return await _pipe.request(
                isGaiaMemoryTool(tool)
                    ? 'memoryTool'
                    : isGaiaProjectTool(tool)
                    ? 'projectTool'
                    : isGaiaVoyagerWrite(tool)
                    ? 'voyagerWrite'
                    : 'voyagerRead',
                {'tool': tool, 'arguments': arguments, 'chatId': chatId},
              )
              as String;
        } on GaiaPipeException catch (error) {
          throw GaiaToolException(error.message);
        }
      },
      screen: (tool, arguments) async {
        try {
          final answer =
              ((await _pipe.request('osRead', {
                        'chatId': chatId,
                        'tool': tool,
                        'arguments': arguments,
                      }))!
                      as Map)
                  .cast<String, Object?>();
          return GaiaToolResult(
            text: answer['text']! as String,
            isError: false,
            image: answer['image'] as String?,
            mimeType: answer['mimeType'] as String?,
          );
        } on GaiaPipeException catch (error) {
          throw GaiaToolException(error.message);
        }
      },
      proposals: (
        prepare: (cardId, tool, arguments) async {
          try {
            return GaiaProposal.fromJson(
              ((await _pipe.request('prepareProposal', {
                        'cardId': cardId,
                        'tool': tool,
                        'arguments': arguments,
                      }))!
                      as Map)
                  .cast<String, Object?>(),
            );
          } on GaiaPipeException catch (error) {
            throw GaiaToolException(error.message);
          }
        },
        commit: (cardId, token, fields) async {
          try {
            final committed =
                (await _pipe.request('commitProposal', {
                          'cardId': cardId,
                          'token': token,
                          'fields': fields,
                        })
                        as Map)
                    .cast<String, Object?>();
            return (
              record: (committed['record']! as Map).cast<String, Object?>(),
              text: committed['text']! as String,
            );
          } on GaiaPipeException catch (error) {
            throw GaiaToolException(error.message);
          }
        },
        drop: (cardId) {
          _proposalEdits.remove(cardId);
          if (_pipe.connected) {
            unawaited(
              _pipe
                  .request('dropProposal', {'cardId': cardId})
                  .catchError((_) => null),
            );
          }
        },
      ),
      control: (
        plan: (cardId, tool, arguments) async {
          try {
            return ((await _pipe.request('osPlan', {
                      'chatId': chatId,
                      'cardId': cardId,
                      'tool': tool,
                      'arguments': arguments,
                    }))!
                    as Map)
                .cast<String, Object?>();
          } on GaiaPipeException catch (error) {
            throw GaiaToolException(error.message);
          }
        },
        run: (cardId, {required once}) async {
          try {
            return ((await _pipe.request('osRun', {
                      'chatId': chatId,
                      'cardId': cardId,
                      'once': once,
                    }))!
                    as Map)
                .cast<String, Object?>();
          } on GaiaPipeException catch (error) {
            throw GaiaToolException(error.message);
          }
        },
        drop: (cardId) {
          if (_pipe.connected) {
            unawaited(
              _pipe
                  .request('osDrop', {'cardId': cardId})
                  .catchError((_) => null),
            );
          }
        },
      ),
      aborted: () => aborted,
      // Asked at each CLI prompt (GAIA_AUTONOMY_HLD.md §5.7), where it counts.
      isAuto: () async {
        try {
          return await _pipe.request('isAuto', {'chatId': chatId}) == true;
        } on GaiaPipeException {
          return false;
        }
      },
      // An Auto turn's activity row changes with each step, and is saved as
      // the reply streams (§7).
      onActivity: (card) => onEvent(GaiaCardUpdate(card, saveNow: false)),
      resume: () {
        if (_pipe.connected) {
          unawaited(
            _pipe
                .request('osResume', {'chatId': chatId})
                .catchError((_) => null),
          );
        }
      },
      hold: _cardHold,
      routine: gate,
    );
  }

  /// A turn [chatId]'s agent began itself, on the notice of a background
  /// task it left running (a `Monitor`'s event): a reply of its own with no
  /// prompt, shown once it has something to show, and reported as a finished
  /// reply is (§14). It has Gaia's tools, and raises cards as any turn does,
  /// but for a routine's item chat, whose calls go through the run's gate:
  /// there every call and permission prompt is refused. Null, and it's left
  /// unshown, for a run that isn't a chat's here (a side question's).
  /// [preview]: the debug menu's, which is never saved and leaves the
  /// chat's session as it is.
  GaiaOwnTurn? _ownTurn(String chatId, {bool preview = false}) {
    if (_chat(chatId) == null) return null;
    final builder = GaiaTurnBuilder();
    GaiaMessage? reply;
    var ended = false;
    Timer? persistSoon;
    GaiaChatTools? tools;
    Future<void>? loading;
    GaiaMessage? finished;
    // The other device running the chat, once the lease says so.
    GaiaOverlapPart? overlap;
    // Added with the first part, while nothing else runs in the chat: an
    // empty turn shows nothing.
    GaiaMessage? shown() {
      if (reply case final reply?) return reply;
      final list = _messages[chatId];
      final chat = _chat(chatId);
      if (list == null || chat == null || aborted) return null;
      if (_running.contains(chatId)) return null;
      final earlier = list.lastWhereOrNull(
        (m) => m.role == GaiaMessageRole.assistant && m.adapter != null,
      );
      final now = utcNow();
      final added = reply = GaiaMessage(
        id: _uuid.v4(),
        chatId: chatId,
        seq: chat.nextSeq(list.lastOrNull),
        role: GaiaMessageRole.assistant,
        parts: const [],
        status: GaiaMessageStatus.streaming,
        createdAt: now,
        updatedAt: now,
        model: earlier?.model,
        adapter: earlier?.adapter,
        account: earlier?.account,
      );
      list.add(added);
      _running.add(chatId);
      if (tools != null) _turnTools[chatId] = tools;
      _lastTurnAt = DateTime.now();
      _moveToTop(chatId, now);
      _reportRuns();
      if (!preview) {
        unawaited(
          _leaseOwnTurn(chatId).then((heldBy) {
            if (heldBy == null) return;
            final part = overlap = GaiaOverlapPart(heldBy);
            // Over before the lease answered: marked now.
            if (finished case final done?) {
              final now = _shown(done) ?? done;
              final marked = now.copyWith(parts: [...now.parts, part]);
              unawaited(_persist(_replace(now, marked)));
            }
          }),
        );
      }
      notifyListeners();
      return added;
    }

    // The reply so far, once its chat is loaded.
    late final void Function() showLoaded;

    // A chat neither running nor in view isn't kept ([_refresh]): read again
    // for the reply to go in, while [builder] keeps what comes meanwhile.
    void loadChat() {
      if (loading != null || aborted || _messages.containsKey(chatId)) return;
      loading = () async {
        try {
          await _load(chatId);
        } on GaiaPipeException catch (error) {
          debugPrint('[gaia] chat of an own turn not loaded: $error');
        }
        loading = null;
        if (!ended) showLoaded();
      }();
    }

    showLoaded = () {
      final current = shown();
      if (current == null) return;
      final updated = reply = _replace(
        current,
        current.copyWith(parts: _keepChecks(current, builder.parts)),
      );
      for (final card in updated.parts.whereType<GaiaCardPart>()) {
        if (card.isOpen) _reportCard(chatId, card);
      }
      if (!preview) unawaited(_persist(updated));
    };

    void onEvent(GaiaAgentEvent event) {
      if (ended) return;
      if (event is GaiaContextUpdate && reply != null) {
        _liveContext[chatId] = event;
        notifyListeners();
      }
      if (!builder.apply(event)) return;
      final current = shown();
      if (current == null) return loadChat();
      final updated = reply = _replace(
        current,
        current.copyWith(parts: _keepChecks(current, builder.parts)),
        textOnly: event is GaiaTextDelta,
      );
      _noteWriting(
        updated.id,
        writing: updated.parts.lastOrNull is GaiaTextPart,
        changed: notifyListeners,
      );
      if (event case GaiaCardUpdate(:final card) when card.isOpen) {
        _reportCard(chatId, card);
      }
      if (preview) return;
      final last = _lastPersist[updated.id];
      // A card at once, as a turn of Gaia's saves it.
      if ((event is GaiaCardUpdate && event.saveNow) ||
          event is GaiaMemoryOffered ||
          last == null ||
          DateTime.now().difference(last) > _persistEvery) {
        persistSoon?.cancel();
        persistSoon = null;
        unawaited(_persist(updated));
      } else {
        persistSoon ??= Timer(
          _persistEvery - DateTime.now().difference(last),
          () {
            persistSoon = null;
            if (!ended && reply != null) unawaited(_persist(reply!));
          },
        );
      }
    }

    void finish(GaiaTurnResult? result) {
      final current = reply;
      if (current == null) return;
      final stopped = _stopping.remove(chatId);
      final complete = result != null && !result.isError;
      final parts = [
        for (final part in builder.finished)
          part is GaiaCardPart &&
                  part.isOpen &&
                  (!complete ||
                      preview ||
                      part.kind != GaiaCardKind.question)
              ? part.decided(GaiaCardState.voided)
              : part,
        // Last, so no part's place changes: ticks go by it.
        ?overlap,
      ];
      final done = finished = _replace(
        current,
        result == null
            ? current.copyWith(
                parts: parts,
                status: aborted
                    ? GaiaMessageStatus.aborted
                    : stopped
                    ? GaiaMessageStatus.cancelled
                    : GaiaMessageStatus.interrupted,
              )
            : result.isError
            ? current.copyWith(
                parts: parts,
                status: GaiaMessageStatus.error,
                error: gaiaRunErrorText(result.text, null),
              )
            : current.copyWith(
                parts: parts,
                status: GaiaMessageStatus.complete,
                contextTokens: result.contextTokens,
                contextWindow: result.contextWindow,
                needsInput: gaiaEndsWithQuestion(
                  parts.whereType<GaiaTextPart>().lastOrNull?.text ?? '',
                ),
              ),
      );
      _running.remove(chatId);
      _lastTurnAt = DateTime.now();
      _lastPersist.remove(done.id);
      _endWait(done.id);
      _liveContext.remove(chatId);
      _reportRuns();
      notifyListeners();
      if (!preview) unawaited(_persist(done));
      // The session has the reply: the next turn isn't told it again.
      if (!preview && complete) _ownTurnHeard(chatId, result, done);
      _reportDone(chatId, done);
      _settleDrain();
      _drainNext(chatId, done);
    }

    if (chatId != routineRunner.itemChat) tools = _chatTools(chatId, onEvent);
    return (
      onEvent: onEvent,
      tools: tools,
      end: (result) {
        if (ended) return;
        ended = true;
        persistSoon?.cancel();
        // Nothing is left to take a card's answer; a question stays open
        // once the turn has finished, and goes as the next message.
        cards.voidAll(chatId: chatId);
        if (_turnTools[chatId] == tools) _turnTools.remove(chatId);
        if (reply == null && builder.parts.isNotEmpty) loadChat();
        if (loading case final loading?) {
          unawaited(
            loading.then((_) {
              shown();
              finish(result);
            }),
          );
        } else {
          finish(result);
        }
      },
    );
  }

  /// The run lease (§8) for a turn [chatId]'s agent began itself, so another
  /// desktop asked to run the chat finds it taken. The turn is under way
  /// already, so it goes on even when another device holds it: gives back that
  /// device's name, for the reply to say so.
  Future<String?> _leaseOwnTurn(String chatId) async {
    if (await _takeLease(chatId) case final heldBy?) return heldBy;
    // Over before the lease came: nothing else lets it go.
    if (!_running.contains(chatId) && !_drainPopping.contains(chatId)) {
      unawaited(_request('releaseLease', {'chatId': chatId}));
    }
    return null;
  }

  /// Debug menu: what ends each preview turn [previewOwnTurn] is playing
  /// when Stop is pressed, by chat, so no real run is stopped for it.
  final _ownTurnStops = <String, void Function()>{};

  /// Debug menu: plays [kind] in the open chat after the reply delay, as
  /// turns its agent began itself would come, through the same path. Never
  /// saved, and the chat's session is left as it is; it goes when the chat
  /// is read again.
  Future<void> previewOwnTurn(GaiaOwnTurnPreview kind) async {
    final chatId = currentChatId;
    if (chatId == null || _running.contains(chatId)) return;
    await Future<void>.delayed(debug.replyDelay);
    for (final (i, turn) in kind.turns.indexed) {
      if (i > 0) await Future<void>.delayed(const Duration(seconds: 3));
      if (_running.contains(chatId)) return;
      final own = _ownTurn(chatId, preview: true);
      if (own == null) return;
      var stopped = false;
      _ownTurnStops[chatId] = () {
        stopped = true;
        own.end(null);
      };
      own.onEvent(const GaiaMessageStart());
      for (final (n, tool) in turn.tools.indexed) {
        final id = 'preview-$i-$n';
        own.onEvent(GaiaToolUse(tool.name, id: id, detail: tool.detail));
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (tool.failure case final failure?) {
          own.onEvent(GaiaToolFailures({id: failure}, finished: {id}));
        }
      }
      var text = turn.text;
      // A real card, through the turn's tools: nothing runs either way.
      if ((turn.permit, own.tools) case (final command?, final tools?)
          when !stopped) {
        final id = 'preview-$i-permit';
        own.onEvent(GaiaToolUse('Bash', id: id, detail: command));
        final decision = await tools.permit(
          tool: 'Bash',
          input: {'command': command},
          description: 'Upgrade ctranslate2 to match the CUDA version',
        );
        if (!decision.allow) {
          own.onEvent(
            GaiaToolFailures({
              id: decision.message.isEmpty
                  ? 'The user declined.'
                  : decision.message,
            }, finished: {id}),
          );
          text = turn.declined;
        }
      }
      if ((turn.ask, own.tools) case (final ask?, final tools?)
          when !stopped) {
        final answer = await tools.call('ask_user', {
          'question': ask.question,
          'options': [
            for (final option in ask.options) {'label': option},
          ],
        });
        if (answer.isError) text = turn.declined;
      }
      if (text.isNotEmpty && !stopped) {
        own.onEvent(const GaiaTextStart());
        const chunk = 6;
        final pause = Duration(
          microseconds: (chunk * 1000000 / max(debug.streamSpeed, 1)).round(),
        );
        for (var at = 0; at < text.length && !stopped; at += chunk) {
          own.onEvent(
            GaiaTextDelta(text.substring(at, min(at + chunk, text.length))),
          );
          await Future<void>.delayed(pause);
        }
      }
      if (_ownTurnStops[chatId] != null && !stopped) {
        own.end(switch (turn.end) {
          GaiaOwnTurnEnd.done => GaiaTurnResult(
            sessionId: 'preview',
            isError: false,
            text: text,
          ),
          GaiaOwnTurnEnd.error => const GaiaTurnResult(
            sessionId: 'preview',
            isError: true,
            text: 'Claude Code exited (code 1)',
          ),
          GaiaOwnTurnEnd.cutShort => null,
        });
      }
      _ownTurnStops.remove(chatId);
      if (stopped) return;
    }
  }

  /// Moves on the last message the chat's session [result] ran on has to
  /// [reply], a turn it began itself, as a finished turn's reply does.
  void _ownTurnHeard(String chatId, GaiaTurnResult result, GaiaMessage reply) {
    final chat = _chat(chatId);
    if (chat == null) return;
    for (final MapEntry(:key, value: session) in chat.agentSessions.entries) {
      if (session.sessionId != result.sessionId ||
          !key.startsWith('$_deviceId/') ||
          session.lastSeq >= reply.seq) {
        continue;
      }
      final moved = GaiaAgentSession(
        sessionId: session.sessionId,
        lastSeq: reply.seq,
        project: session.project,
        folder: session.folder,
        recalled: session.recalled,
        pinned: session.pinned,
      );
      chats = [
        for (final c in chats)
          c.id == chatId
              ? c.copyWith(agentSessions: {...c.agentSessions, key: moved})
              : c,
      ];
      final parts = key.split('/');
      unawaited(
        _request('setSession', {
          'chatId': chatId,
          'adapter': parts[1],
          'account': parts.length > 2 ? parts[2] : kGaiaDefaultAccountId,
          'sessionId': session.sessionId,
          'lastSeq': reply.seq,
          'project': session.project,
          'folder': session.folder,
          'recalled': session.recalled,
          'pinned': session.pinned,
        }),
      );
    }
  }

  /// A card raised while its chat isn't in view raises a toast as a
  /// finished run does (§14).
  void _reportCard(String chatId, GaiaCardPart card) {
    if (!_notifyOnDone || draining != null) return;
    if (_window.foreground && chatId == currentChatId) return;
    final String title;
    final String tag;
    final String body;
    switch (card.kind) {
      case GaiaCardKind.question:
        title = 'Gaia has a question';
        tag = 'Question';
        body = card.question;
      case GaiaCardKind.permission:
        title = 'Gaia needs your permission';
        tag = 'Permission';
        body = card.description.isNotEmpty ? card.description : card.tool;
      case GaiaCardKind.proposal:
        title = 'Gaia has something to save';
        tag = 'Save';
        body = gaiaProposalTitle(card.proposal!, card.proposal!.fields);
      case GaiaCardKind.control:
        title = 'Gaia asks to control the screen';
        tag = 'Screen control';
        body = '${card.input['window'] ?? ''}';
    }
    _toast(
      chatId,
      title,
      body.length > 120 ? '${body.substring(0, 120)}…' : body,
      tag: tag,
      question: true,
    );
    unawaited(_attend(chatId));
  }

  /// A card opened in [chatId] while the user is in another app: Gaia comes
  /// up on that chat, in front of the app, but without the focus, so the
  /// keys they're typing never land on the card. Hidden, it comes up as the
  /// small floater. Not over a crop or the pick-up pill, nor away from
  /// another chat in view that's running: its toast is enough.
  Future<void> _attend(String chatId) async {
    // Checked again once the chat has loaded: the user may have moved.
    bool away() =>
        !_window.foreground &&
        cropping == null &&
        !_pickingUp &&
        _window.shown != GaiaMode.overlay &&
        _window.shown != GaiaMode.pickUp;
    if (!away()) return;
    if (chatId != currentChatId) {
      if (currentRunning) return;
      await selectChat(chatId);
      if (!away()) return;
    }
    if (_window.shown == null) return _show(GaiaMode.small, activate: false);
    _window.attend();
  }

  /// Most of Gaia on screen, Gaia's own toast; otherwise a Windows one. Its
  /// title is the chat's, after [tag] when there is one, the icon saying
  /// it's Gaia's; [title] only with no chat title to show.
  void _toast(
    String chatId,
    String title,
    String body, {
    String? tag,
    bool error = false,
    bool question = false,
    String? btwId,
  }) {
    final chatTitle = _chat(chatId)?.title ?? '';
    final toast = (
      chatId: chatId,
      title: chatTitle.isEmpty
          ? title
          : tag == null
          ? chatTitle
          : '$tag · $chatTitle',
      body: body,
      error: error,
      question: question,
    );
    if (_window.visible) {
      if (btwId == null) {
        _toasts.add(toast);
      } else {
        _btwToasts.add((toast: toast, btwId: btwId));
      }
      return;
    }
    _pipe.notify('runDone', {
      'chatId': toast.chatId,
      'title': toast.title,
      'body': toast.body,
      'btwId': ?btwId,
    });
  }

  /// The main instance is about to quit or update (§3.2). With runs going,
  /// the Gaia window asks whether to wait for them or cancel them; `drained`
  /// follows once none are left.
  Future<Object?> _drain() async {
    final running = _running.length;
    if (running == 0) return {'running': 0};
    draining = running;
    drainWaiting = false;
    unawaited(openWindow());
    notifyListeners();
    return {'running': running};
  }

  void waitForDrain() {
    drainWaiting = true;
    notifyListeners();
  }

  /// Stops every run; each reply is kept, marked `interrupted`.
  Future<void> cancelDrain() async {
    _drainCancelled = true;
    _scripted.killAll();
    await _killAll();
  }

  void _settleDrain() {
    if (draining == null) return;
    draining = _running.length;
    if (_running.isEmpty) {
      draining = null;
      _pipe.notify('drained');
    }
    notifyListeners();
  }

  /// Every run is killed with its process tree, and each reply it was
  /// writing saved as aborted, before the main instance hears back (§15.7).
  Future<void> _abort() async {
    aborted = true;
    _newChatSeesScreen = false;
    _newChatCanControl = false;
    _newChatAuto = null;
    seeScreenWarning = false;
    _dropPointed();
    // Their tool calls refuse, and the cards show voided (§15.7).
    cards.voidAll();
    final saves = <Future<void>>[];
    for (final list in _messages.values) {
      for (final message in list) {
        if (message.status != GaiaMessageStatus.streaming) continue;
        saves.add(
          _persist(
            _replace(
              message,
              message.copyWith(status: GaiaMessageStatus.aborted),
            ),
          ),
        );
      }
    }
    notifyListeners();
    _scripted.killAll();
    // And the utility model's jobs: titles, summaries, the curator (§15.7).
    await Future.wait([_killAll(), ?_utility?.killAll(), ...saves]);
  }

  Future<void> rearm() async {
    await _pipe.request('rearm');
    aborted = false;
    notifyListeners();
  }

  GaiaChat? _chat(String id) => chats.where((c) => c.id == id).firstOrNull;

  /// To the top of its own kind: an unpinned chat stays below the pinned,
  /// and a pinned one where it was pinned or dragged to.
  void _moveToTop(String chatId, DateTime at) {
    chats = [
      for (final c in chats) c.id == chatId ? c.copyWith(lastMessageAt: at) : c,
    ]..sort(gaiaChatListed);
  }

  /// Swaps [updated] in for [old] in its chat's list, and redraws.
  /// [textOnly]: only its text changed, which [streamed] tells. The listed
  /// copy's chapter stays, as the store keeps it: only [setChapter] changes
  /// it, and a run's copy of its prompt can be older.
  GaiaMessage _replace(
    GaiaMessage old,
    GaiaMessage updated, {
    bool textOnly = false,
  }) {
    final list = _messages[old.chatId];
    final index = list?.indexWhere((m) => m.id == old.id) ?? -1;
    if (index >= 0) {
      final chapter = list![index].chapter;
      if (updated.chapter != chapter) {
        updated = updated.copyWith(
          chapter: chapter,
          clearChapter: chapter == null,
          bumpVersion: false,
          touch: false,
        );
      }
      list[index] = updated;
    }
    if (textOnly) {
      // Only the shown chat's messages are drawn.
      if (old.chatId == currentChatId) streamed.value++;
    } else {
      notifyListeners();
    }
    return updated;
  }

  /// A streaming reply's [parts] as its run rebuilt them, with the ticks
  /// the user has made on it meanwhile ([toggleCheck]), part by part, and
  /// the memory cards they decided ([decideMemory]).
  List<GaiaPart> _keepChecks(GaiaMessage reply, List<GaiaPart> parts) {
    final shown = _shown(reply)?.parts ?? const <GaiaPart>[];
    return gaiaKeepMemoryDecisions(
      gaiaKeepChecks(parts, gaiaChecksOf(shown)),
      shown,
    );
  }

  /// [message] as it's shown now.
  /// [chapters] changed as stored, by message id, null for unpinned: shown
  /// in each listed chat, a running one too, which [_load] leaves alone.
  void _adoptChapters(Map<String, Object?> chapters) {
    var changed = false;
    for (final list in _messages.values) {
      for (final (i, message) in list.indexed) {
        if (!chapters.containsKey(message.id)) continue;
        final chapter = chapters[message.id] as String?;
        if (message.chapter == chapter) continue;
        list[i] = message.copyWith(
          chapter: chapter,
          clearChapter: chapter == null,
          bumpVersion: false,
          touch: false,
        );
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  GaiaMessage? _shown(GaiaMessage message) =>
      _messages[message.chatId]?.where((m) => m.id == message.id).firstOrNull;

  /// Ticks or unticks task [task] in [message]'s text part [part], and
  /// saves it: shown only, never sent to Gaia. Shown at once; stored by the
  /// main instance, whose ticks a streaming reply's writes keep. Sent as
  /// the state it's shown in, not a flip, so a tick from the Gaia page this
  /// hasn't taken up yet isn't undone; shown back as it was if not saved.
  Future<void> toggleCheck(GaiaMessage message, int part, int task) async {
    final current = _shown(message);
    if (current?.parts.elementAtOrNull(part) case final GaiaTextPart text?) {
      final flipped = !text.checks.contains(task);
      _replace(
        current!,
        current.copyWith(
          parts: gaiaWithCheck(current.parts, part, task, flipped),
        ),
      );
      final turn = _checkTurns[message.id] = (_checkTurns[message.id] ?? 0) + 1;
      try {
        final stored = await _pipe.request('toggleCheck', {
          'messageId': message.id,
          'part': part,
          'task': task,
          'flipped': flipped,
        });
        if (_checkTurns[message.id] == turn) _adoptChecks(message, stored);
      } on GaiaPipeException catch (error) {
        debugPrint('[gaia] tick not saved: $error');
        final shown = _shown(message);
        if (_checkTurns[message.id] == turn && shown != null) {
          _replace(
            shown,
            shown.copyWith(
              parts: gaiaWithCheck(shown.parts, part, task, !flipped),
            ),
          );
        }
      }
    }
  }

  /// Ticks sent to the main instance, by message id: what a write gives
  /// back is taken up only if no tick went after it ([_adoptChecks]).
  final _checkTurns = <String, int>{};

  /// [message] shown with the ticks the main instance has [stored] for it,
  /// as [gaiaChecksToJson] made them: the Gaia page's among them.
  void _adoptChecks(GaiaMessage message, Object? stored) {
    final current = _shown(message);
    if (stored == null || current == null) return;
    final parts = gaiaKeepChecks(current.parts, gaiaChecksFromJson(stored));
    final was = gaiaChecksOf(current.parts);
    final now = gaiaChecksOf(parts);
    if ([
      for (var i = 0; i < was.length; i++) i,
    ].every((i) => setEquals(was[i], now[i]))) {
      return;
    }
    _replace(
      current,
      current.copyWith(parts: parts, bumpVersion: false, touch: false),
      textOnly: true,
    );
  }

  /// Captions [messages]' images that have none (§7.4), a few at a time,
  /// and saves each message they're written to. A message already being
  /// captioned is waited on, not done again; an image that failed isn't
  /// tried again ([_captionFailed]).
  Future<void> _caption(List<GaiaMessage> messages) async {
    final utility = _utility;
    if (utility == null) return;
    final pending = [
      for (final message in messages)
        if (message.parts.any(
          (p) =>
              p is GaiaImagePart &&
              p.caption == null &&
              !_captionFailed.contains(p.mediaId),
        ))
          message,
    ];
    for (var i = 0; i < pending.length; i += _captionsAtOnce) {
      await Future.wait([
        for (final message in pending.skip(i).take(_captionsAtOnce))
          _captioning[message.id] ??= _captionOne(
            utility,
            message,
          ).whenComplete(() => _captioning.remove(message.id)),
      ]);
    }
  }

  Future<void> _captionOne(GaiaUtility utility, GaiaMessage message) async {
    final captions = <int, String>{};
    for (final image in message.parts.whereType<GaiaImagePart>()) {
      if (image.caption != null || _captionFailed.contains(image.mediaId)) {
        continue;
      }
      final path = await imageFile(image.mediaId);
      if (path == null) continue;
      final format = MediaImageFormat.fromPath(path);
      final caption = await utility.caption((
        label: image.label,
        path: path,
        mimeType: (format ?? MediaImageFormat.jpeg).mimeType,
      ));
      if (caption == null) {
        _captionFailed.add(image.mediaId);
      } else {
        captions[image.label] = caption;
      }
    }
    final current = _messages[message.chatId]
        ?.where((m) => m.id == message.id)
        .firstOrNull;
    if (captions.isEmpty || current == null) return;
    final updated = _replace(
      current,
      current.copyWith(
        parts: [
          for (final part in current.parts)
            switch (part) {
              GaiaImagePart(:final label) when captions.containsKey(label) =>
                part.withCaption(captions[label]!),
              _ => part,
            },
        ],
      ),
    );
    await _persist(updated);
  }

  /// Where every file the chat has attached is, not just this message's:
  /// the agent may go back to one. Those from another device aren't here.
  /// Checked off the UI thread: an offline drive can take seconds to say.
  /// The project's folder on this device too, never as the cwd
  /// (GAIA_PROJECTS_HLD.md §4).
  Future<Set<String>> _runDirectories(
    String chatId,
    List<GaiaMessage> messages,
  ) async => {
    for (final directory in {
      for (final message in messages)
        for (final file in message.parts.whereType<GaiaFilePart>())
          file.folder ? file.path : p.dirname(file.path),
      ?projectFolder(_chat(chatId)?.projectId),
    })
      if (await Directory(directory).exists()) directory,
  };

  /// A new chat's title until the utility model gives it one (§5.1). Its
  /// images' tokens are in it; its files aren't.
  String _firstLineTitle(
    String prompt,
    List<GaiaFilePart> files,
    List<GaiaQuotePart> quotes,
  ) {
    final firstLine = prompt.isNotEmpty
        ? prompt.split('\n').first
        : files.isNotEmpty
        ? p.basename(files.first.path)
        : quotes.first.text.trim().split('\n').first;
    return _clipTitle(firstLine);
  }

  String _clipTitle(String line) =>
      line.length > 60 ? '${line.substring(0, 60)}…' : line;

  /// Whether a new chat is titled from [prompt] as it's sent: not one of
  /// under three words, its image tokens aside, nor one of files or quotes
  /// alone, which wait for the reply to say what they're about.
  bool _titledOnSend(String prompt) =>
      prompt
          .replaceAll(gaiaImageTokenPattern, ' ')
          .split(RegExp(r'\s+'))
          .where((word) => word.isNotEmpty)
          .length >=
      3;

  /// Whether [reply] is the chat's first to finish, a failed or stopped one
  /// before it not counting, with the title still the first message's first
  /// line: any other title is the user's own name for it.
  bool _awaitsTitle(String chatId, GaiaMessage reply) {
    final list = _messages[chatId];
    if (list == null) return false;
    final answered = list.any(
      (message) =>
          message.role == GaiaMessageRole.assistant &&
          message.seq < reply.seq &&
          message.status == GaiaMessageStatus.complete,
    );
    if (answered) return false;
    final first = list.first;
    return _chat(chatId)?.title ==
        _firstLineTitle(
          first.text,
          first.parts.whereType<GaiaFilePart>().toList(),
          first.parts.whereType<GaiaQuotePart>().toList(),
        );
  }

  /// The utility model's title for a chat, over the first-line one it
  /// started with, unless it was renamed meanwhile: from its first message
  /// as it's sent, or, with [reply], from its first answered exchange when
  /// that message was too thin to name ([_titledOnSend]) or the title from
  /// it didn't come.
  Future<void> _retitle(String chatId, String prompt, [String? reply]) async {
    final from = _chat(chatId)?.title;
    if (from == null) return;
    if (!_titling.add(chatId)) {
      if (reply != null) _titleReplies[chatId] = reply;
      return;
    }
    final title = await _utility?.title(prompt, reply);
    _titling.remove(chatId);
    final waiting = _titleReplies.remove(chatId);
    if (aborted) return;
    final current = _chat(chatId);
    if (current == null || current.title != from) return;
    if (title == null) {
      if (waiting != null) await _retitle(chatId, prompt, waiting);
      return;
    }
    chats = [
      for (final c in chats) c.id == chatId ? c.copyWith(title: title) : c,
    ];
    notifyListeners();
    await _request('setTitle', {
      'chatId': chatId,
      'title': title,
      'from': from,
    });
  }

  /// A write to the main instance the run doesn't wait on: one lost to a
  /// main instance going away is only logged.
  Future<void> _request(String method, Map<String, Object?> params) async {
    try {
      await _pipe.request(method, params);
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] $method not saved: $error');
    }
  }

  Future<void> _persist(GaiaMessage message) async {
    _lastPersist[message.id] = DateTime.now();
    final turn = _checkTurns[message.id];
    try {
      final stored = await _pipe.request('putMessage', {
        'message': message.toJson(),
      });
      if (_checkTurns[message.id] == turn) _adoptChecks(message, stored);
    } on GaiaPipeException catch (error) {
      debugPrint('[gaia] message not saved: $error');
    }
  }
}

/// [line] of a reply's markdown as a toast shows it, which draws plain text:
/// without its heading, quote or list marker, its emphasis and code marks,
/// and a link as its text alone.
String gaiaPlainLine(String line) => line
    .replaceFirst(RegExp(r'^\s*(#{1,6}\s+|>\s?|[-*+]\s+)'), '')
    .replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'(\*\*|__|~~|`)(.+?)\1'), (m) => m[2]!)
    .replaceAllMapped(
      RegExp(r'(?<![\w*])\*([^*\s][^*]*?)\*(?![\w*])'),
      (m) => m[1]!,
    )
    .trim();

/// A reply's [text] as its toast's body: its prose as plain text on one
/// line, its headings, code blocks, tables and rules left out, cut at a word
/// by 120 characters. With [question], its last sentence that asks one, the
/// prose whole when none does.
String gaiaToastSnippet(String text, {bool question = false}) {
  var code = false;
  final lines = <String>[];
  for (final line in text.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.startsWith('```')) {
      code = !code;
    } else if (!code &&
        trimmed.isNotEmpty &&
        !RegExp(r'^#{1,6}\s').hasMatch(trimmed) &&
        !trimmed.startsWith('|') &&
        !RegExp(r'^([-*_]\s*){3,}$').hasMatch(trimmed)) {
      lines.add(gaiaPlainLine(trimmed));
    }
  }
  var plain = lines.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (question) {
    final asked = plain
        .split(RegExp(r'''(?<=[.!?]["'”’)\]]*)\s+'''))
        .lastWhere(
          (s) => RegExp(r'''\?["'”’)\]]*$''').hasMatch(s),
          orElse: () => '',
        );
    if (asked.isNotEmpty) plain = asked;
  }
  if (plain.length <= 120) return plain;
  final cut = plain.lastIndexOf(' ', 120);
  return '${plain.substring(0, cut > 60 ? cut : 120).trimRight()}…';
}

/// A search hit's [snippet] on one line as plain text: each of its prose
/// lines as [gaiaPlainLine] makes it, less the bold, strike and code marks
/// its cut left unpaired; a code block's lines as they are, its fences
/// dropped. [inCode] when it starts inside a block. The match marks
/// ([GaiaSearchHit.start], [GaiaSearchHit.end]) are kept; when the match was
/// only in what's stripped (a link's URL, a fence's line), [snippet] as it
/// is, so the row still shows it.
String gaiaPlainSnippet(String snippet, {bool inCode = false}) {
  var code = inCode;
  final lines = <String>[];
  for (final line in snippet.split('\n')) {
    if (line.trimLeft().startsWith('```')) {
      code = !code;
    } else {
      lines.add(
        code ? line : gaiaPlainLine(line).replaceAll(RegExp(r'\*\*|~~|`'), ''),
      );
    }
  }
  final plain = lines.join(' ');
  final kept =
      plain.contains(GaiaSearchHit.start) ||
      !snippet.contains(GaiaSearchHit.start);
  return (kept ? plain : snippet).replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// A side question's: its hook refuses every call first, so these only refuse
/// too, as no tools would.
class _BtwTools implements GaiaTurnTools, GaiaGatedTools {
  const _BtwTools({required this.gated});

  @override
  final bool gated;

  @override
  Future<GaiaToolResult> call(String name, Map<String, Object?> arguments) =>
      Future.value(
        const GaiaToolResult(
          text: 'A side question has no tools.',
          isError: true,
        ),
      );

  @override
  Future<GaiaPermission> permit({
    required String tool,
    required Map<String, Object?> input,
    required String description,
  }) => Future.value((allow: false, message: 'A side question has no tools.'));
}

/// A side question's in dummy mode: its script has no cards, which never
/// call it.
class _NoTools implements GaiaTurnTools {
  const _NoTools();

  @override
  Future<GaiaToolResult> call(String name, Map<String, Object?> arguments) =>
      throw UnimplementedError();

  @override
  Future<GaiaPermission> permit({
    required String tool,
    required Map<String, Object?> input,
    required String description,
  }) => throw UnimplementedError();
}

/// How a debug preview turn of [GaiaOwnTurnPreview] ends.
enum GaiaOwnTurnEnd { done, error, cutShort }

/// One made-up turn an agent began itself: its tool calls, by name, what
/// they were called with, and why one failed; a command it asks to run, or
/// a question it asks, with a card; then its text, or [declined] when the
/// card was turned down, and how it ends.
class GaiaOwnTurnScript {
  const GaiaOwnTurnScript({
    this.tools = const [],
    this.permit,
    this.ask,
    this.text = '',
    this.declined = '',
    this.end = GaiaOwnTurnEnd.done,
  });

  final List<({String name, String detail, String? failure})> tools;
  final String? permit;
  final ({String question, List<String> options})? ask;
  final String text;
  final String declined;
  final GaiaOwnTurnEnd end;
}

/// The debug menu's turns an agent began itself, each as a background task's
/// notice would start them ([GaiaController.previewOwnTurn]).
enum GaiaOwnTurnPreview {
  reports('Reports back', [
    GaiaOwnTurnScript(
      text:
          'The transcription finished: 1 h 52 min of audio, saved to Final '
          'Review Transcript.txt. Want me to pull out the unit questions next?',
    ),
  ]),
  progress('Progress, then done', [
    GaiaOwnTurnScript(
      text:
          'The model has downloaded and transcription has started on the '
          'GPU.',
    ),
    GaiaOwnTurnScript(
      text: 'Halfway through: 56 of 112 minutes transcribed.',
    ),
    GaiaOwnTurnScript(
      text: 'Done. The transcript is saved beside the recording.',
    ),
  ]),
  checks('Checks the output', [
    GaiaOwnTurnScript(
      tools: [
        (
          name: 'Read',
          detail: r'C:\Users\you\Notes\Final Review Transcript.txt',
          failure: null,
        ),
      ],
      text:
          'I read the transcript back: it runs the whole 1 h 52 min, with no '
          'gaps where the audio dropped.',
    ),
  ]),
  permission('Needs approval', [
    GaiaOwnTurnScript(
      permit: 'pip install --upgrade ctranslate2',
      text:
          'Upgraded ctranslate2 and started the transcription again. I will '
          'report back when it finishes.',
      declined:
          "Okay, I won't upgrade it. The transcription can't run on the GPU "
          'until ctranslate2 matches the CUDA version.',
    ),
  ]),
  asks('Asks with a card', [
    GaiaOwnTurnScript(
      ask: (
        question: 'The transcript is ready. What should I do with it?',
        options: ['Pull out unit questions', 'Summarize it', 'Nothing'],
      ),
      text: 'Got it, on it now.',
      declined: 'Okay, I will leave the transcript as it is.',
    ),
  ]),
  question('Asks a question', [
    GaiaOwnTurnScript(
      text: 'The watch timed out after 30 minutes. Should I start it again?',
    ),
  ]),
  fails('Fails', [
    GaiaOwnTurnScript(
      text: 'The transcription finished, and I',
      end: GaiaOwnTurnEnd.error,
    ),
  ]),
  cutShort('Cut short', [
    GaiaOwnTurnScript(
      text: 'The download is at 40% and',
      end: GaiaOwnTurnEnd.cutShort,
    ),
  ]),
  long('Long, to stop', [
    GaiaOwnTurnScript(
      text:
          'Here is what the recording covered, unit by unit, so you can '
          'check it against the exam topics. Unit 1 went over the toolchain '
          'and separate compilation, with a long aside on include guards. '
          'Unit 2 was classes, constructors and the big five, worked through '
          'on a linked list. Unit 3 covered inheritance and virtual '
          'dispatch, and why a destructor in a base class should be virtual. '
          'Unit 4 was the design patterns: observer, decorator, factory '
          'method, template method and visitor, each with a short example. '
          'Unit 5 was exceptions and exception safety, and the last unit '
          'was templates and the standard library.',
    ),
  ]),
  empty('Nothing to show', [GaiaOwnTurnScript()]);

  const GaiaOwnTurnPreview(this.label, this.turns);

  final String label;
  final List<GaiaOwnTurnScript> turns;
}
