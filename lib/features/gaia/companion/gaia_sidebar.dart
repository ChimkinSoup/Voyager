import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';

const kGaiaSidebarMinWidth = 200.0;
const kGaiaSidebarMaxWidth = 420.0;

/// The narrowest the chat gets beside the sidebar before the sidebar hides.
const _chatRoom = 600.0;

/// The narrowest the chat gets beside a sidebar the user opened anyway.
const _squeezedChatRoom = 300.0;

/// How far past [kGaiaSidebarMinWidth] a drag goes to close the sidebar.
const _closeDrag = 48.0;

/// The Gaia window's sidebar: whether the user has it open, how wide,
/// which chats have their forks folded away, which projects are open, and
/// which of its sections are folded to their headings.
/// Local to this desktop and never synced, like `GaiaDebug`: kept in a JSON
/// [file] beside Gaia's other files. Null in tests, which keep nothing.
class GaiaSidebar extends ChangeNotifier {
  GaiaSidebar({this.file});

  final File? file;

  var open = true;
  var width = 260.0;

  /// The chats whose forks are hidden under them.
  var collapsed = <String>{};

  /// The projects folded open to their chats (GAIA_PROJECTS_HLD.md §7.1).
  var openProjects = <String>{};

  /// The sections, by heading (`Pinned`, `Projects`, `Chats`), folded to
  /// their headings.
  var foldedSections = <String>{};

  /// Scrolls the sidebar's list to a chat, for one opened from search: set
  /// by the sidebar while it's built.
  void Function(String chatId)? revealChat;

  /// Where the sidebar, as laid out, ends (0 when hidden), so the stars
  /// behind it can fade out at its edge.
  final edge = ValueNotifier(0.0);

  @override
  void dispose() {
    edge.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final file = this.file;
    if (file == null || !await file.exists()) return;
    try {
      final json = jsonDecode(await file.readAsString()) as Map;
      open = json['open'] != false;
      if (json['width'] case final num width) {
        this.width = width.toDouble().clamp(
          kGaiaSidebarMinWidth,
          kGaiaSidebarMaxWidth,
        );
      }
      if (json['collapsed'] case final List ids) {
        collapsed = {for (final id in ids) id as String};
      }
      if (json['openProjects'] case final List ids) {
        openProjects = {for (final id in ids) id as String};
      }
      if (json['foldedSections'] case final List names) {
        foldedSections = {for (final name in names) name as String};
      }
    } catch (error) {
      debugPrint('[gaia] sidebar unreadable, using defaults: $error');
    }
    notifyListeners();
  }

  /// Neither is [save]d mid-drag: the drag saves once it's let go.
  Future<void> setOpen(bool value, {bool save = true}) =>
      _set(() => open = value, save: save);

  Future<void> setWidth(double value, {bool save = true}) =>
      _set(() => width = value, save: save);

  Future<void> setCollapsed(String chatId, bool value) => _set(
    () => collapsed = {...collapsed}
      ..remove(chatId)
      ..addAll([if (value) chatId]),
  );

  Future<void> setProjectOpen(String projectId, bool value) => _set(
    () => openProjects = {...openProjects}
      ..remove(projectId)
      ..addAll([if (value) projectId]),
  );

  Future<void> setSectionFolded(String section, bool value) => _set(
    () => foldedSections = {...foldedSections}
      ..remove(section)
      ..addAll([if (value) section]),
  );

  Future<void> _set(void Function() change, {bool save = true}) {
    change();
    notifyListeners();
    if (!save) return _saved;
    // In turn, so an older write never lands after a newer one.
    return _saved = _saved.then((_) => _save());
  }

  var _saved = Future<void>.value();

  Future<void> _save() async {
    final file = this.file;
    if (file == null) return;
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'open': open,
          'width': width,
          'collapsed': collapsed.toList(),
          'openProjects': openProjects.toList(),
          'foldedSections': foldedSections.toList(),
        }),
      );
    } catch (error) {
      debugPrint('[gaia] sidebar not saved: $error');
    }
  }
}

/// The Gaia window's sidebar beside its chat. The sidebar hides by itself
/// when the window is too narrow for both, and comes back when it widens;
/// its edge drags to resize it, and dragged well past its narrowest, closes
/// it. [chat] gets whether the sidebar shows and how to toggle it.
class GaiaSidebarLayout extends StatefulWidget {
  const GaiaSidebarLayout({
    super.key,
    required this.sidebar,
    required this.side,
    required this.chat,
  });

  final GaiaSidebar sidebar;
  final Widget side;
  final Widget Function(bool shown, VoidCallback toggle) chat;

  @override
  State<GaiaSidebarLayout> createState() => _GaiaSidebarLayoutState();
}

class _GaiaSidebarLayoutState extends State<GaiaSidebarLayout> {
  /// Opened by the user while the window is too narrow for it; cleared once
  /// the window has room again.
  var _squeezed = false;

  /// The width when the current drag began; null when not dragging. A drag
  /// that closes the sidebar goes on, and dragged back, reopens it.
  double? _dragFrom;
  var _dragged = 0.0;

  /// The width kept when the current drag began, which may be wider than
  /// the window lets it show.
  var _keptWidth = 0.0;

  /// Whether the window had room for it at the last build: hidden or back
  /// as the window's size changes, it's there or gone at once, as the
  /// chat it would squeeze can't lay out meanwhile.
  bool? _fitted;

  @override
  Widget build(BuildContext context) {
    final sidebar = widget.sidebar;
    return ListenableBuilder(
      listenable: sidebar,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          // Less the divider.
          final room = constraints.maxWidth - 1;
          final fits = room - kGaiaSidebarMinWidth >= _chatRoom;
          if (fits) _squeezed = false;
          final resized = _fitted != null && _fitted != fits;
          _fitted = fits;
          final shown = sidebar.open && (fits || _squeezed);
          final maxWidth = max(
            kGaiaSidebarMinWidth,
            min(
              kGaiaSidebarMaxWidth,
              room - (fits ? _chatRoom : _squeezedChatRoom),
            ),
          );
          final width = sidebar.width.clamp(kGaiaSidebarMinWidth, maxWidth);
          void toggle() {
            setState(() => _squeezed = !shown && !fits);
            sidebar.setOpen(!shown);
          }

          void dragged(double dx) {
            final from = _dragFrom;
            if (from == null) return;
            _dragged += dx;
            final wanted = from + _dragged;
            if (wanted < kGaiaSidebarMinWidth - _closeDrag) {
              if (!sidebar.open) return;
              // Reopens at the width it had before this drag.
              sidebar.setWidth(_keptWidth, save: false);
              setState(() => _squeezed = false);
              sidebar.setOpen(false, save: false);
              return;
            }
            if (!sidebar.open) {
              setState(() => _squeezed = !fits);
              sidebar.setOpen(true, save: false);
            }
            sidebar.setWidth(
              wanted.clamp(kGaiaSidebarMinWidth, maxWidth),
              save: false,
            );
          }

          void dragEnded() {
            if (_dragFrom == null) return;
            setState(() => _dragFrom = null);
            sidebar.setWidth(sidebar.width);
          }

          // Slides in and out as it opens and closes, the chat giving way;
          // a drag's resizing follows the pointer. The chat's built once
          // for it, not again on each of its frames.
          return TweenAnimationBuilder<double>(
            tween: Tween(end: shown ? 1 : 0),
            duration: resized ? Duration.zero : GaiaMotion.move,
            curve: GaiaMotion.curve,
            child: widget.chat(shown, toggle),
            builder: (context, open, chat) {
              // Past its divider.
              sidebar.edge.value = open > 0 ? width * open + 1 : 0;
              return Stack(
                children: [
                  Row(
                    children: [
                      if (open > 0) ...[
                        SizedBox(
                          width: width * open,
                          // At its full width, its edge coming out first.
                          child: ClipRect(
                            child: OverflowBox(
                              alignment: Alignment.centerRight,
                              minWidth: width,
                              maxWidth: width,
                              child: widget.side,
                            ),
                          ),
                        ),
                        const VerticalDivider(width: 1),
                      ],
                      // Keyed, so the chat keeps its state as the sidebar comes
                      // and goes.
                      Expanded(key: const ValueKey('chat'), child: chat!),
                    ],
                  ),
                  if (shown || _dragFrom != null)
                    Positioned(
                      left: shown ? width * open - 4 : 0,
                      width: 9,
                      top: 0,
                      bottom: 0,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeColumn,
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onHorizontalDragStart: (_) {
                            _dragFrom = width;
                            _keptWidth = sidebar.width;
                            _dragged = 0;
                          },
                          onHorizontalDragUpdate: (details) =>
                              dragged(details.delta.dx),
                          onHorizontalDragEnd: (_) => dragEnded(),
                          onHorizontalDragCancel: dragEnded,
                        ),
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
