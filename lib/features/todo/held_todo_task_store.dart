import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/core/platform/app_data_directory.dart';
import 'package:voyager/features/hotkeys/quick_capture.dart';

/// A task typed while the account's lists were still being pulled, under the
/// id it will be added with: one the app was killed while adding is then not
/// added twice.
typedef HeldTodoTask = ({String id, TodoCaptureDraft draft});

/// Keeps the tasks To-Do holds for a pull on this device, so Android ending
/// the app before the lists arrive doesn't lose them (BUG-786). Each
/// account's in a file of its own, so another account signing in next
/// doesn't get them.
class HeldTodoTaskStore {
  /// [directory] defaults to [appDataDirectory]. Tests point it somewhere
  /// temporary.
  HeldTodoTaskStore({Future<Directory> Function()? directory})
    : _directory = directory ?? appDataDirectory;

  final Future<Directory> Function() _directory;

  /// Writes are chained so an older list can never land after a newer one.
  Future<void> _chain = Future<void>.value();

  Future<File> _file(String uid) async =>
      File(
        p.join(
          (await _directory()).path,
          // Escaped: a uid needn't be a valid file name.
          'held_todo_tasks_${Uri.encodeComponent(uid)}.json',
        ),
      );

  /// What [uid]'s account holds.
  Future<List<HeldTodoTask>> load(String uid) async {
    try {
      final file = await _file(uid);
      if (!await file.exists()) return [];
      return [
        for (final held in jsonDecode(await file.readAsString()) as List)
          (
            id: held['id'] as String,
            draft: TodoCaptureDraft(
              title: held['title'] as String,
              dueDate: DateTime.tryParse(held['dueDate'] as String? ?? ''),
              dueHasTime: held['dueHasTime'] as bool,
              listId: held['listId'] as String?,
              listIdBasis: held['listIdBasis'] as String?,
            ),
          ),
      ];
    } catch (error) {
      debugPrint('Held tasks could not be read: $error');
      return [];
    }
  }

  /// Replaces what [uid]'s account keeps with [tasks].
  Future<void> save(String uid, List<HeldTodoTask> tasks) {
    final json = jsonEncode([
      for (final (:id, :draft) in tasks)
        {
          'id': id,
          'title': draft.title,
          'dueDate': draft.dueDate?.toIso8601String(),
          'dueHasTime': draft.dueHasTime,
          'listId': draft.listId,
          'listIdBasis': draft.listIdBasis,
        },
    ]);
    return _chain = _chain.then((_) async {
      try {
        final file = await _file(uid);
        if (tasks.isNotEmpty) {
          await file.writeAsString(json, flush: true);
        } else if (await file.exists()) {
          await file.delete();
        }
      } catch (error) {
        debugPrint('Held tasks could not be saved: $error');
      }
    });
  }
}

final heldTodoTaskStoreProvider = Provider<HeldTodoTaskStore>(
  (ref) => HeldTodoTaskStore(),
);
