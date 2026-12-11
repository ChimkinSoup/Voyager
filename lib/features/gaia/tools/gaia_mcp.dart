/// Gaia's own tools (GAIA_HLD.md §5.3), served as an MCP server to every
/// agent, whatever its CLI: Claude Code gets it in-process over its
/// stream-json control channel, Codex through the `voyager.exe --gaia-mcp`
/// shim. Both hand each JSON-RPC message to [gaiaMcpAnswer], bound to the
/// turn it came from.
library;

import 'package:voyager/features/gaia/companion/gaia_routines.dart';

/// The server's name, which the CLIs put before each tool's
/// (`mcp__gaia__ask_user`).
const kGaiaMcpServer = 'gaia';

/// `os_type` text this long or longer is pasted rather than typed, so a line
/// break in it is no Enter key.
const kGaiaPasteFrom = 200;

/// The tools a turn can call, bound to its chat and run.
abstract interface class GaiaTurnTools {
  /// A `tools/call`: the result's text, and whether it's an error the agent
  /// should see as one.
  Future<GaiaToolResult> call(String name, Map<String, Object?> arguments);

  /// A permission prompt from the CLI itself (§10.1): may [tool] run with
  /// [input]? Claude Code only; Codex can't ask in `exec`.
  Future<GaiaPermission> permit({
    required String tool,
    required Map<String, Object?> input,
    required String description,
  });
}

/// The tools whose results the device that ran them keeps for the user to see
/// (§15.6): the `os_*` reads, and the project reads (GAIA_PROJECTS_HLD.md
/// §5.4). Never synced.
const kGaiaKeptResultTools = {
  'os_focused_window',
  'os_read_screen',
  'os_screenshot',
  'os_windows',
  'os_clipboard',
  'project_chats',
  'project_search',
  'project_read',
};

/// [GaiaTurnTools] whose own tools have gates of their own while [gated]:
/// a routine's item chat (GAIA_ROUTINES_HLD.md §8.6), where a CLI's own
/// check mustn't overrule them (BUG-477).
abstract interface class GaiaGatedTools {
  bool get gated;
}

/// [GaiaTurnTools] that keep what a kept-result tool answered, by the
/// backend's id for the call.
abstract interface class GaiaResultKeeper {
  void keep(String callId, String name, GaiaToolResult result);
}

/// A tool's answer: its text, whether it's an error the agent should see as
/// one, and any image, as `os_screenshot` has.
class GaiaToolResult {
  const GaiaToolResult({
    required this.text,
    required this.isError,
    this.image,
    this.mimeType,
  });

  final String text;
  final bool isError;

  /// In base64.
  final String? image;
  final String? mimeType;

  @override
  bool operator ==(Object other) =>
      other is GaiaToolResult &&
      other.text == text &&
      other.isError == isError &&
      other.image == image &&
      other.mimeType == mimeType;

  @override
  int get hashCode => Object.hash(text, isError, image, mimeType);
}

/// A tool call that failed in a way the agent should be told, in [message].
class GaiaToolException implements Exception {
  GaiaToolException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// [message] says why not, when the user said.
typedef GaiaPermission = ({bool allow, String message});

/// How long `ask_user` and a permission card hold the agent (§10.1). The
/// CLIs' MCP tool timeouts are set past it.
const kGaiaCardHold = Duration(hours: 1);

/// The CLIs' MCP tool timeout: past [kGaiaCardHold], so a card's wait ends
/// before the CLI's own.
const kGaiaMcpToolTimeout = Duration(hours: 1, minutes: 5);

/// Every tool's definition, as `tools/list` gives it. Names carry no dots:
/// the Messages API allows only letters, digits, `_` and `-`.
const kGaiaToolDefinitions = <Map<String, Object?>>[
  {
    'name': 'ask_user',
    'description':
        'Ask the user a question and wait for their answer. Use this '
        'whenever you need the user to decide something or to fill in '
        'something you can\'t work out, rather than guessing or ending '
        'your turn with a question. Offer options when the answer is one '
        'of a few choices; the user can always type their own answer too. '
        'Their answer comes back as this tool\'s result. If they haven\'t '
        'answered within an hour the result says so: end your turn then, '
        'and their answer comes as their next message.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'question': {
          'type': 'string',
          'description': 'The question, complete on its own.',
        },
        'options': {
          'type': 'array',
          'description':
              'Choices to offer, at most 9. Leave out for a free '
              'answer only.',
          'items': {
            'type': 'object',
            'properties': {
              'label': {'type': 'string', 'description': '1 to 5 words.'},
              'description': {
                'type': 'string',
                'description': 'What picking it means.',
              },
            },
            'required': ['label'],
          },
        },
        'multi_select': {
          'type': 'boolean',
          'description': 'The user may pick more than one option.',
        },
        'recommended': {
          'type': 'string',
          'description': 'The label of the option you recommend, if any.',
        },
      },
      'required': ['question'],
    },
  },
  {
    'name': 'voyager_todos',
    'description':
        "Read the user's todo lists from Voyager: open tasks with their "
        'list, due date, notes, subtasks and id.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'due_by': {
          'type': 'string',
          'description': 'YYYY-MM-DD: only tasks due on or before this day.',
        },
        'list': {
          'type': 'string',
          'description': "A list's name: only that list's tasks.",
        },
        'include_completed': {
          'type': 'boolean',
          'description': 'Completed tasks too.',
        },
      },
    },
  },
  {
    'name': 'voyager_calendar',
    'description':
        "Read the user's calendar from Voyager: events from one day to "
        'another, at most 62 days, repeating ones on each day they occur, '
        'each with its id.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'from': {'type': 'string', 'description': 'YYYY-MM-DD, inclusive.'},
        'to': {'type': 'string', 'description': 'YYYY-MM-DD, inclusive.'},
      },
      'required': ['from', 'to'],
    },
  },
  {
    'name': 'voyager_journal',
    'description':
        "Read the user's journal entries from Voyager, from one day to "
        'another, at most 31 days, each with its id.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'from': {'type': 'string', 'description': 'YYYY-MM-DD, inclusive.'},
        'to': {'type': 'string', 'description': 'YYYY-MM-DD, inclusive.'},
      },
      'required': ['from', 'to'],
    },
  },
  {
    'name': 'voyager_workouts',
    'description':
        "Read the user's workouts from Voyager: sessions from one day to "
        'another, at most 62 days, with each exercise\'s sets.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'from': {'type': 'string', 'description': 'YYYY-MM-DD, inclusive.'},
        'to': {'type': 'string', 'description': 'YYYY-MM-DD, inclusive.'},
      },
      'required': ['from', 'to'],
    },
  },
  {
    'name': 'voyager_trackers',
    'description':
        "Read the user's analytics trackers from Voyager (body weight, "
        'habits, counts…): each tracker with its readings from one day to '
        'another, at most 366 days.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'from': {'type': 'string', 'description': 'YYYY-MM-DD, inclusive.'},
        'to': {'type': 'string', 'description': 'YYYY-MM-DD, inclusive.'},
        'tracker': {
          'type': 'string',
          'description': "A tracker's name: only that tracker.",
        },
      },
      'required': ['from', 'to'],
    },
  },
  {
    'name': 'propose_todo',
    'description':
        'Propose a new task in Voyager, or a change to one. Nothing is '
        'written until the user accepts it: they see it in an editor, can '
        'change any field, and accept or turn it down. The result says what '
        'was saved, with their edits, or what they want changed instead; '
        'propose again with those changes. Pass "id" (from voyager_todos) '
        'to change a task, with only the fields that change.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {
          'type': 'string',
          'description': "An existing task's id, to change it.",
        },
        'title': {'type': 'string'},
        'list': {
          'type': 'string',
          'description': "A list's name. Leave out for the default list.",
        },
        'due': {
          'type': ['string', 'null'],
          'description':
              'YYYY-MM-DD, or YYYY-MM-DDTHH:mm for a time; null clears it.',
        },
        'notes': {'type': 'string'},
        'starred': {'type': 'boolean'},
        'completed': {
          'type': 'boolean',
          'description': 'Mark it done, or not done.',
        },
      },
    },
  },
  {
    'name': 'propose_calendar_event',
    'description':
        'Propose a new calendar event in Voyager, or a change to one. '
        'Nothing is written until the user accepts it in an editor, where '
        'they can change any field. The result says what was saved, with '
        'their edits, or what they want changed instead; propose again with '
        'those changes. Pass "id" (from voyager_calendar) to change an '
        "event, with only the fields that change. Repeating events can't be "
        'changed this way.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {
          'type': 'string',
          'description': "An existing event's id, to change it.",
        },
        'title': {'type': 'string'},
        'start': {
          'type': 'string',
          'description':
              'YYYY-MM-DD for an all-day event, YYYY-MM-DDTHH:mm (local '
              'time) for a timed one.',
        },
        'end': {
          'type': 'string',
          'description':
              'Same form as start; the last day of an all-day event. '
              'Leave out for one day, or an hour.',
        },
        'calendar': {
          'type': 'string',
          'description': "A calendar's name. Leave out for the default.",
        },
        'notes': {'type': 'string'},
      },
    },
  },
  {
    'name': 'propose_journal_entry',
    'description':
        'Propose a new journal entry in Voyager, or a change to one. '
        'Nothing is written until the user accepts it in an editor, where '
        'they can change any of it. The result says what was saved, with '
        'their edits, or what they want changed instead. Pass "id" (from '
        "voyager_journal) to change an entry; a new body replaces the whole "
        'entry, so include everything it should keep.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {
          'type': 'string',
          'description': "An existing entry's id, to change it.",
        },
        'title': {'type': 'string'},
        'body': {'type': 'string', 'description': 'The entry itself.'},
        'date': {
          'type': 'string',
          'description':
              'When it was written: YYYY-MM-DDTHH:mm (local time), or '
              'YYYY-MM-DD. Leave out for now.',
        },
        'journal': {
          'type': 'string',
          'description': "A journal's name. Leave out for the default.",
        },
        'mood': {'type': 'integer', 'minimum': 0, 'maximum': 10},
      },
    },
  },
  {
    'name': 'voyager_reminders',
    'description':
        "Read the user's quick reminders from Voyager's Inbox: short notes "
        'with no due date, such as bugs they found or things to look into, '
        'each with when it was added and its id.',
    'inputSchema': {'type': 'object', 'properties': <String, Object?>{}},
  },
  {
    'name': 'add_reminder',
    'description':
        "Add a quick reminder to Voyager's Inbox: a short note with no due "
        'date. It is saved at once, with no card for the user to accept, so '
        'tell them in your reply what you saved. Use it when the user asks '
        'you to note, jot down or remember something for later in Voyager, '
        'such as a bug they found. For something due at a time, propose a '
        'task instead.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'text': {
          'type': 'string',
          'description':
              'The reminder as the user would write it: short, in their '
              'words, complete on its own.',
        },
      },
      'required': ['text'],
    },
  },
  {
    'name': 'propose_reminder',
    'description':
        'Propose a change to one of the quick reminders in Voyager\'s Inbox, '
        'or deleting it. Nothing is written until the user accepts it: they '
        'see it on a card, can change the text, and accept or turn it down. '
        'The result says what was saved or what they want changed instead. '
        'Pass "id" from voyager_reminders, and either the new "text" or '
        '"delete". To add a new reminder, use add_reminder.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'description': "The reminder's id."},
        'text': {
          'type': 'string',
          'description': 'The whole new text, replacing the old.',
        },
        'delete': {
          'type': 'boolean',
          'description': 'Delete the reminder instead of changing it.',
        },
      },
      'required': ['id'],
    },
  },
  {
    'name': 'memory_search',
    'description':
        "Search what the user has asked Gaia to remember about them: "
        'preferences, people, projects, facts about their life. Returns '
        'each matching memory in full. Your instructions list only the '
        'pinned memories and the topics; those that fit a message are added '
        'to it in <gaia_memories>, and most are in neither, so search when '
        'a request may depend on something the user told Gaia. When the '
        "user names a file, folder, tool or setup you don't know, search "
        'here first, before searching the disk or the workspace: it is '
        'usually a memory, often with its path. Every '
        'memory is searched, from any project, and so are those waiting in '
        "the user's memory inbox, which say so: the user hasn't approved "
        'them yet. Each result shows its id and the topics it is filed '
        'under.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'query': {
          'type': 'string',
          'description':
              'Words to look for; a memory matching more ranks '
              'higher.',
        },
        'tags': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': 'Only memories with every one of these tags.',
        },
        'topic': {
          'type': 'string',
          'description':
              'Only memories filed under this topic or its subtopics: a '
              'name, or a path such as "CS246 › Assignments". On its own, '
              "lists the topic's memories, newest first.",
        },
      },
    },
  },
  {
    'name': 'memory_propose',
    'description':
        'Offer a memory: one short fact about the user worth keeping '
        'across chats, such as a lasting preference, a person or project '
        'in their life, or a decision they made. Not for passing details '
        'of this chat. It waits in the user\'s memory inbox until they '
        'approve it. Use it when the user asks you to remember something, '
        'or when you learn something they would want remembered.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'text': {
          'type': 'string',
          'description':
              'The fact, complete on its own, in the first person as the '
              'user would put it, and at most 500 characters: "I prefer '
              'metric units", not "They said yes".',
        },
        'tags': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': 'A few one-word topics, such as "food" or "work".',
        },
        'topics': {
          'type': 'array',
          'items': {'type': 'string'},
          'description':
              'Topics to file it under, from the topic list in your '
              'instructions: names, or paths such as "CS246 › Assignments". '
              'One not on the list is offered to the user as a new topic. '
              'Leave out to have Gaia file it.',
        },
        'scope': {
          'type': 'string',
          'enum': ['project', 'global'],
          'description':
              "In a project chat, whether it's filed under this project's "
              'topic too (the default) or not. Every memory can come up in '
              'any chat. Leave out elsewhere.',
        },
      },
      'required': ['text'],
    },
  },
  {
    'name': 'memory_revise',
    'description':
        'Offer a change to a memory the user already has: a rewrite '
        '(shorter, clearer, corrected or brought up to date), topics to file '
        'it in or take it out of, or both, in one call. Its id is in '
        '<memory_under_review> or a memory_search result. A card shows the '
        'user the change; the memory changes only if they apply it.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'description': "The memory's id."},
        'text': {
          'type': 'string',
          'description':
              'The whole new text, replacing the old: complete on its own, '
              'in the first person as the user would put it, and at most 500 '
              'characters. Leave out to change only its topics.',
        },
        'addTopics': {
          'type': 'array',
          'items': {'type': 'string'},
          'description':
              'Topics to add it to, by name or path ("CS246 › Assignments"), '
              'as memory_propose takes them. A name no topic has is offered '
              'as a new topic, under the deepest part of its path that '
              'exists. Its other topics stay.',
        },
        'removeTopics': {
          'type': 'array',
          'items': {'type': 'string'},
          'description':
              'Topics it is in now to take it out of, by name or path. With '
              'none left it is Unsorted.',
        },
        'why': {
          'type': 'string',
          'description': 'What changed, in a few words, for the card.',
        },
      },
      'required': ['id'],
    },
  },
  {
    'name': 'memory_move_topic',
    'description':
        "Offer to move one of the user's memory topics, with its memories "
        'and subtopics, under another topic or to the top level. A card '
        'shows the user the move; the topic moves only if they apply it. '
        "To file a memory in a new subtopic, use memory_revise's addTopics "
        'with a path instead.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'topic': {
          'type': 'string',
          'description':
              'The topic to move, by name or path ("CS246 › Assignments").',
        },
        'under': {
          'type': 'string',
          'description':
              'The topic to move it under, by name or path. Leave out to '
              'move it to the top level.',
        },
        'why': {
          'type': 'string',
          'description': 'Why, in a few words, for the card.',
        },
      },
      'required': ['topic'],
    },
  },
  {
    'name': 'project_chats',
    'description':
        "List the other chats in this chat's project: each one's id, title, "
        'when it was last active, how many messages it has, and what it is '
        'about. Only for a chat in a project.',
    'inputSchema': {'type': 'object', 'properties': <String, Object?>{}},
  },
  {
    'name': 'project_search',
    'description':
        "Search the messages of the chats in this chat's project, newest "
        "first: each match's chat, seq, who wrote it and a snippet. Read "
        'around a match with project_read. Only for a chat in a project.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'query': {
          'type': 'string',
          'description': 'Words to look for; a match has every one.',
        },
        'limit': {
          'type': 'integer',
          'minimum': 1,
          'maximum': 30,
          'description': 'At most this many matches. 10 if left out.',
        },
      },
      'required': ['query'],
    },
  },
  {
    'name': 'project_read',
    'description':
        "Read a chat in this chat's project as the user sees it: its "
        'messages from one seq to another, or its last 30 with neither. '
        'Tool calls show by name only. A long range is cut short, and the '
        'result says the seq to go on from. Only for a chat in a project.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'chatId': {
          'type': 'string',
          'description': 'From project_chats or project_search.',
        },
        'from': {'type': 'integer', 'description': 'The first seq, inclusive.'},
        'to': {'type': 'integer', 'description': 'The last seq, inclusive.'},
      },
      'required': ['chatId'],
    },
  },
  {
    'name': 'os_focused_window',
    'description':
        "Say which window the os_ tools read: the app in front of the user, "
        "or the one under Gaia when Gaia is in front. Gaia's own windows are "
        'never read. Works only if the user has turned on "can see screen" '
        "for this chat; if it hasn't, tell them they can, with the eye button "
        'under the composer.',
    'inputSchema': {'type': 'object', 'properties': <String, Object?>{}},
  },
  {
    'name': 'os_read_screen',
    'description':
        "Read that window's controls as text: each one's type, name, value "
        'and position. Exact, cheap, and it shows what can be clicked, so try '
        'this before os_screenshot, and use it rather than a screenshot to '
        'check a value: its text is cheaper on every later turn than an '
        'image. A field with no name of its own, or sharing it with others, '
        'shows the text by it as "labelled by", which steps take as its name, '
        'with its type. '
        'Password, card and one-time code fields are never read. Refused for '
        'apps and sites the user has excluded, and unless "can see screen" is '
        'on for this chat. Asked about a list or a long page, read all of it: '
        'pass offscreen, and if rows are still missing, os_scroll and read '
        'again (needs "can control"), or ask the user to scroll. To wait for a '
        'page, pass until with text the next page shows, never a shell sleep.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'region': {
          'type': 'object',
          'description':
              'Only controls touching this rectangle, in physical screen '
              'pixels. Leave out for the whole window.',
          'properties': {
            'left': {'type': 'integer'},
            'top': {'type': 'integer'},
            'width': {'type': 'integer'},
            'height': {'type': 'integer'},
          },
          'required': ['left', 'top', 'width', 'height'],
        },
        ..._readFilter,
        ..._readWait,
      },
    },
  },
  {
    'name': 'os_screenshot',
    'description':
        "Take a picture of that window, for what os_read_screen can't "
        'describe: canvases, images, games, some Electron apps. Not to check a '
        'value or a page, which os_read_screen does as text. Password, card '
        'and one-time code fields are blacked out. Refused for apps and sites '
        'the user has excluded, and unless "can see screen" is on for this '
        'chat. Called from a script, its result is a string whose last line '
        'is a data: URL. To see it, pass that line to image() in the same '
        'script, as image(r.split("\\n").pop()); never retype the data.',
    'inputSchema': {'type': 'object', 'properties': <String, Object?>{}},
  },
  {
    'name': 'os_windows',
    'description':
        "List the windows open on the user's screen, front first: each one's "
        'id, app, title and position, or that it is minimized, and which one '
        "the os_ tools work on. Pass an id to os_focus. Apps the user has "
        'excluded show only as excluded. Works only if "can see screen" is on '
        'for this chat.',
    'inputSchema': {'type': 'object', 'properties': <String, Object?>{}},
  },
  {
    'name': 'os_click',
    'description':
        'Click in the window the os_ tools work on. Name the control as '
        "os_read_screen shows it; use x and y alone only for what it can't "
        'describe. A named control can also be pressed without taking the '
        "user's screen, while they work in another window, so name controls "
        'rather than give points. That goes for checkboxes and radio buttons '
        'too: one named Yes goes by the question it is labelled by, and a long '
        'option by its name as shown, never by its position. Runs at once or after the user approves a card, depending '
        "on the chat's mode, and the result says what ran. Works only if the "
        'user has turned on "can control" for this chat, with the hand button '
        'under the composer. After any action, read the screen again rather '
        "than assuming it worked. Before anything irreversible the user didn't "
        'clearly ask for, such as sending, buying or deleting, ask them with '
        'ask_user first.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        ..._controlTarget,
        'button': {
          'type': 'string',
          'enum': ['left', 'right'],
          'description': 'Left if left out.',
        },
        'double': {'type': 'boolean', 'description': 'A double click.'},
        ..._anywhere,
        ..._readAfterByDefault,
      },
    },
  },
  {
    'name': 'os_scroll',
    'description':
        'Scroll the mouse wheel over a control or point, or over the middle of '
        'the window with neither. Approved or not like os_click. To read a '
        'long page, try os_read_screen with offscreen first: it often has '
        'the whole page, with no scrolling.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        ..._controlTarget,
        'direction': {
          'type': 'string',
          'enum': ['up', 'down', 'left', 'right'],
        },
        'amount': {
          'type': 'integer',
          'minimum': 1,
          'maximum': 50,
          'description': 'Wheel notches. 3 if left out.',
        },
        ..._readAfter,
      },
      'required': ['direction'],
    },
  },
  {
    'name': 'os_type',
    'description':
        'Type text, at most 2000 characters, into a named control, which is '
        'clicked first, or with none, into whatever has focus. A named '
        "field's text, or one's at x and y, is added to unless append is "
        "false, which replaces it, and reads a named one back: a mismatch "
        "stops with what the field holds (in a "
        "routine's item chat, replacing is the default); empty text replacing "
        'it clears it. Name the field, by '
        'its label if it has no name; read a long form once with offscreen, and fields out of '
        "view are scrolled to. If a named step stops, read again (find the "
        'field) rather than typing into whatever has focus. Password, card '
        'and one-time code fields are refused. Text of 200 characters or more '
        "is pasted, with the user's clipboard put back after, so its line "
        "breaks and tabs don't press Enter or Tab; outside a console. Approved "
        'or not like os_click.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        ..._controlTarget,
        'text': {'type': 'string'},
        ..._append,
        ..._readAfterByDefault,
      },
      'required': ['text'],
    },
  },
  {
    'name': 'os_key',
    'description':
        'Press a key or a chord in that window: "Enter", "Ctrl+S", "Alt+F4", '
        '"Shift+Tab". The Windows key, as "Win" or "Win+R", works only in a '
        'chat in Auto, where Start or the box it opens becomes the window the '
        'os_ tools work on. Approved or not like os_click.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'keys': {'type': 'string'},
        ..._readAfterByDefault,
      },
      'required': ['keys'],
    },
  },
  {
    'name': 'os_steps',
    'description':
        'Several actions in one list, at most 20, run at once or approved by '
        "the user together or one at a time, depending on the chat's mode. "
        'Prefer this to calling os_click and the others in turn, and named '
        'controls to points: read a long form once with offscreen, then fill '
        'it by name, by label where a field has none or shares it, checkboxes '
        'and radio buttons included; controls out of view are '
        "scrolled to. A control that isn't on screen yet, as in a menu an "
        'earlier step opens, can be named too, but when approving, each step '
        'then needs its own approval. When a step stops, read the screen '
        '(find the field) next, rather than clicking points or typing into '
        'whatever has focus. pick and upload are os_pick and os_upload. When '
        'a step opens a dialog, a run that needed approving stops: read the '
        'screen and send the rest as a new list. One that ran at once acts on '
        'the dialog from then on, and the result says so.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'steps': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'action': {
                'type': 'string',
                'enum': [
                  'click',
                  'scroll',
                  'type',
                  'key',
                  'drag',
                  'pick',
                  'upload',
                ],
              },
              ..._controlTarget,
              'button': {
                'type': 'string',
                'enum': ['left', 'right'],
              },
              'double': {'type': 'boolean'},
              'direction': {
                'type': 'string',
                'enum': ['up', 'down', 'left', 'right'],
              },
              'amount': {'type': 'integer'},
              'text': {'type': 'string'},
              'keys': {'type': 'string'},
              ..._append,
              'option': {'type': 'string', 'description': 'For pick.'},
              'path': {'type': 'string', 'description': 'For upload.'},
              ..._anywhere,
              ..._dragEnds,
            },
            'required': ['action'],
          },
        },
        ..._readAfterByDefault,
      },
      'required': ['steps'],
    },
  },
  {
    'name': 'os_pick',
    'description':
        'Pick an option in a field that lists them: a typeahead (type, then '
        'pick, as a city, school or phone country) or a list that opens on a '
        'click (a "Select One" button, a dropdown). Gaia types the option into '
        'a box, or clicks the field, waits up to 10 seconds for the list, '
        'pressing Enter in the field once if none shows, clicks the best '
        'matching option, and reads the field back; a mismatch stops with what '
        'the field holds and the options seen. Use this rather than typing and '
        'clicking the list yourself. Also a pick action in os_steps. Approved '
        'or not like os_click.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        ..._controlTarget,
        'option': {
          'type': 'string',
          'description':
              'The option wanted, as the list words it. Not known yet: '
              'os_click the field to open its list, which lists its options, '
              'rather than picking a guess or a placeholder such as "zzz" to '
              'see them.',
        },
        ..._readAfterByDefault,
      },
      'required': ['name', 'option'],
    },
  },
  {
    'name': 'os_upload',
    'description':
        'With a file dialog (Open, File Upload) in front, choose a file: Gaia '
        "sets the dialog's File name box to path, presses Open, and waits up "
        "to 10 seconds for it to close; if it doesn't, it stops with what the "
        'dialog says. Use this rather than typing the path and double-clicking '
        'or pressing Enter. Also an upload action in os_steps. Approved or not '
        'like os_click.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'path': {'type': 'string', 'description': "The file's full path."},
        ..._readAfterByDefault,
      },
      'required': ['path'],
    },
  },
  {
    'name': 'os_open',
    'description':
        'Open an app, a file or folder, or a web page, bring its window to the '
        'front, and make it the window the os_ tools work on. Use this rather '
        "than starting a program from the shell, whose window Gaia can't tell "
        'apart. The result names the window it opened. Refused for apps and '
        'sites the user has excluded. Approved or not like os_click.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'target': {
          'type': 'string',
          'description':
              "An installed app's name as the Start menu shows it "
              '("Notepad", "Google Chrome"), a full path, or a URL with its '
              'scheme ("https://…", "mailto:…", "ms-settings:").',
        },
        ..._readAfter,
      },
      'required': ['target'],
    },
  },
  {
    'name': 'os_focus',
    'description':
        'Bring an open window to the front, restoring it if minimized, and '
        'make it the window the os_ tools work on. Approved or not like '
        'os_click.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'window': {
          'type': 'string',
          'description':
              "An id from os_windows, or words from the window's title.",
        },
        ..._readAfter,
      },
      'required': ['window'],
    },
  },
  {
    'name': 'os_window',
    'description':
        'Minimize, maximize, restore, move or resize, or close an open window. '
        'close asks the window to close, as its close button does, so it may '
        'ask to save first; whatever comes in front after becomes the window '
        "the os_ tools work on. Voyager's own window can't be closed. Approved "
        'or not like os_click.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'window': {
          'type': 'string',
          'description':
              "An id from os_windows, or words from the window's title.",
        },
        'action': {
          'type': 'string',
          'enum': ['minimize', 'maximize', 'restore', 'move', 'close'],
        },
        'left': {
          'type': 'integer',
          'description': 'For move: physical screen pixels, with top.',
        },
        'top': {'type': 'integer'},
        'width': {
          'type': 'integer',
          'description':
              'For move: physical pixels, with height. Leave out left and '
              'top to only resize, or width and height to only move.',
        },
        'height': {'type': 'integer'},
        ..._readAfter,
      },
      'required': ['window', 'action'],
    },
  },
  {
    'name': 'os_drag',
    'description':
        'Drag with the mouse in the window the os_ tools work on: press at '
        'from, move to to, and let go. Each end is a control as '
        "os_read_screen shows it, or x and y. If the drag is stopped, or "
        'something covers to, Gaia lets go where it started. Also a drag '
        'action in os_steps. Approved or not like os_click.',
    'inputSchema': {
      'type': 'object',
      'properties': {..._dragEnds, ..._readAfter},
      'required': ['from', 'to'],
    },
  },
  {
    'name': 'os_clipboard',
    'description':
        "Read or write the user's clipboard, as text. write replaces what the "
        'user copied, so say you did; it runs at once or after a card, like '
        'os_click, and needs "can control". read returns at most '
        '$gaiaClipboardLimit characters and needs "can see screen". Refused while what is on it '
        'was marked private, as password managers mark what they copy, or came '
        'from an app the user has excluded.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'action': {
          'type': 'string',
          'enum': ['read', 'write'],
        },
        'text': {
          'type': 'string',
          'description': 'For write: at most $gaiaClipboardLimit characters.',
        },
      },
      'required': ['action'],
    },
  },
  // Refused outside a routine's item chats: a CLI lists its tools before a
  // turn says which chat it's for (GAIA_ROUTINES_HLD.md §8.3).
  ...kGaiaRoutineToolDefinitions,
];

/// A drag's two ends (GAIA_AUTONOMY_HLD.md §8.4).
const _dragEnds = <String, Object?>{
  'from': {
    'type': 'object',
    'description': 'For a drag: where it starts.',
    'properties': _controlTarget,
  },
  'to': {
    'type': 'object',
    'description': 'For a drag: where it lets go.',
    'properties': _controlTarget,
  },
};

/// What an action tool can aim at. With a name and a point, the point picks
/// among controls of that name.
const _controlTarget = <String, Object?>{
  'name': {
    'type': 'string',
    'description':
        "The control's name, as os_read_screen shows it. For one with no "
        'name, or sharing it with others (three checkboxes named Yes), its '
        '"labelled by" text with its type, or for a Group or Text, its own '
        'name with x and y. A long name cut short with an ellipsis works as '
        'shown.',
  },
  'type': {
    'type': 'string',
    'description': "The control's type, as os_read_screen shows it: Button.",
  },
  'x': {'type': 'integer', 'description': 'Physical screen pixels.'},
  'y': {'type': 'integer', 'description': 'Physical screen pixels.'},
};

/// Typing that keeps a named field's text (GAIA_ROUTINES_HLD.md §15.5).
const _append = <String, Object?>{
  'append': {
    'type': 'boolean',
    'description':
        'For type into a named field, or one at x and y: true adds to its '
        'text, false replaces '
        "it. Adds by default, except in a routine's item chat.",
  },
};

/// A click outside the window (GAIA_AUTONOMY_HLD.md §5.5).
const _anywhere = <String, Object?>{
  'anywhere': {
    'type': 'boolean',
    'description':
        'A click at x and y outside the window: the taskbar, the tray, '
        'another window. Only in a chat in Auto. Whatever opens in front '
        'becomes the window the os_ tools work on.',
  },
};

/// `os_read_screen`'s choices of what to read, which `read_after` takes too.
const _readFilter = <String, Object?>{
  'offscreen': {
    'type': 'boolean',
    'description':
        'Also the controls scrolled out of view, as the rest of a long page, '
        'so it can be read without scrolling. Not every app has them: a long '
        'list often holds only the rows near the screen.',
  },
  'find': {
    'type': 'string',
    'description':
        'Only controls with this text in their name or value, ignoring case, '
        "each under what it's in.",
  },
  'types': {
    'type': 'array',
    'items': {'type': 'string'},
    'description':
        'Only controls of these types, as os_read_screen shows them: '
        '["Button", "Edit", "Link"]. With find, both must match.',
  },
};

/// `os_read_screen`'s wait, which `read_after` takes too.
const _readWait = <String, Object?>{
  'until': {
    'type': 'string',
    'description':
        'Wait until a control with this text in its name or value shows, as '
        'when a page loads, then read. Ignores case.',
  },
  'gone': {
    'type': 'string',
    'description':
        'Wait until no control shows this text, as when "Loading" goes, then '
        'read. Ignores case.',
  },
  'timeout': {
    'type': 'number',
    'description':
        'How long to wait for until or gone, in seconds: 10 if left out, at '
        'most 30. If it runs out, the read says so and shows the window as '
        'it is.',
  },
};

/// The screen read with an action's result (§5.6).
const _readAfter = <String, Object?>{
  'read_after': {'anyOf': _readAfterShape, 'description': _readAfterAbout},
};

/// [_readAfter] for the actions that read unless told not to.
const _readAfterByDefault = <String, Object?>{
  'read_after': {
    'anyOf': _readAfterShape,
    'default': true,
    'description': '$_readAfterAbout On unless false.',
  },
};

const _readAfterShape = <Object?>[
  {'type': 'boolean'},
  {
    'type': 'object',
    'properties': {
      'region': {
        'type': 'object',
        'properties': {
          'left': {'type': 'integer'},
          'top': {'type': 'integer'},
          'width': {'type': 'integer'},
          'height': {'type': 'integer'},
        },
        'required': ['left', 'top', 'width', 'height'],
      },
      ..._readFilter,
      ..._readWait,
    },
  },
];

const _readAfterAbout =
    'Also return the window as os_read_screen reads it once this has run, '
    'which saves a call. true for the whole window, or '
    "os_read_screen's region, find and types to read less, and its until, "
    'gone and timeout to wait for the screen, as for a page to load. Needs '
    '"can see screen".';

/// The actions whose `read_after` is on unless it's false.
const kGaiaReadAfterByDefault = {
  'os_click',
  'os_type',
  'os_key',
  'os_steps',
  'os_pick',
  'os_upload',
};

/// The `voyager_*` read tools: the main instance answers them.
bool isGaiaVoyagerRead(String name) => name.startsWith('voyager_');

/// The Voyager writes that need no card (§10's one exception: a quick
/// reminder, added at once). The main instance's executor makes them.
bool isGaiaVoyagerWrite(String name) => name == 'add_reminder';

/// The `memory_*` tools (§11): the main instance answers them too.
bool isGaiaMemoryTool(String name) => name.startsWith('memory_');

/// The `project_*` reads (GAIA_PROJECTS_HLD.md §5.1): the main instance
/// answers them too.
bool isGaiaProjectTool(String name) => name.startsWith('project_');

/// The `os_*` read tools (§15.6): the main instance answers them too. An
/// `os_clipboard` read is one.
bool isGaiaOsRead(String name, [Map<String, Object?> arguments = const {}]) =>
    const {
      'os_focused_window',
      'os_read_screen',
      'os_screenshot',
      'os_windows',
    }.contains(name) ||
    (name == 'os_clipboard' && arguments['action'] == 'read');

/// The action tools that find their own window, or need none
/// (GAIA_AUTONOMY_HLD.md §8): their plan isn't tied to the one in front.
const gaiaWindowlessControls = {
  'os_open',
  'os_focus',
  'os_window',
  'os_clipboard',
};

/// The most of the clipboard `os_clipboard` reads or writes, in characters.
const gaiaClipboardLimit = 20000;

/// The `os_*` action tools (§15.6): each is a step list the user approves.
bool isGaiaOsControl(
  String name, [
  Map<String, Object?> arguments = const {},
]) =>
    const {
      'os_click',
      'os_scroll',
      'os_type',
      'os_key',
      'os_steps',
      'os_open',
      'os_focus',
      'os_window',
      'os_drag',
      'os_clipboard',
      'os_pick',
      'os_upload',
    }.contains(name) &&
    !isGaiaOsRead(name, arguments);

/// The protocol version answered when the client names none.
const _protocolVersion = '2025-06-18';

/// The response to one JSON-RPC [message], or null for a notification.
/// [tools] is the turn the call belongs to; a call outside one fails.
/// [callId] is the backend's id for a `tools/call`, which Claude Code puts in
/// its `_meta` instead; a read's answer is kept under it, when [tools] keeps
/// them.
Future<Map<String, Object?>?> gaiaMcpAnswer(
  Map<String, Object?> message,
  GaiaTurnTools? tools, {
  String? callId,
}) async {
  final id = message['id'];
  if (id == null) return null;
  final params = (message['params'] as Map?)?.cast<String, Object?>() ?? {};
  Map<String, Object?> result(Object? value) => {
    'jsonrpc': '2.0',
    'id': id,
    'result': value,
  };
  switch (message['method']) {
    case 'initialize':
      return result({
        'protocolVersion': params['protocolVersion'] ?? _protocolVersion,
        'capabilities': {'tools': <String, Object?>{}},
        'serverInfo': {'name': kGaiaMcpServer, 'version': '1'},
      });
    case 'ping':
      return result(<String, Object?>{});
    case 'tools/list':
      return result({'tools': kGaiaToolDefinitions});
    case 'tools/call':
      final name = params['name'];
      final GaiaToolResult answer;
      if (name is! String ||
          !kGaiaToolDefinitions.any((tool) => tool['name'] == name)) {
        answer = GaiaToolResult(text: 'Unknown tool: $name', isError: true);
      } else if (tools == null) {
        answer = GaiaToolResult(text: 'No Gaia run is active.', isError: true);
      } else {
        final arguments =
            (params['arguments'] as Map?)?.cast<String, Object?>() ?? {};
        answer = await tools.call(name, arguments);
        final id =
            callId ??
            switch (params['_meta']) {
              {'claudecode/toolUseId': final String id} => id,
              _ => null,
            };
        if (tools is GaiaResultKeeper &&
            id != null &&
            !answer.isError &&
            kGaiaKeptResultTools.contains(name) &&
            !isGaiaOsControl(name, arguments)) {
          (tools as GaiaResultKeeper).keep(id, name, answer);
        }
      }
      return result({
        'content': [
          {'type': 'text', 'text': answer.text},
          if (answer.image case final image?)
            {'type': 'image', 'data': image, 'mimeType': answer.mimeType},
        ],
        'isError': answer.isError,
      });
    default:
      return {
        'jsonrpc': '2.0',
        'id': id,
        'error': {
          'code': -32601,
          'message': 'Method not found: ${message['method']}',
        },
      };
  }
}
