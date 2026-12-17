import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

/// Copies [plain], and [markdown] beside it for an app that asks for it:
/// Obsidian pastes that as it is, so bold, lists and LaTeX come through,
/// while one that doesn't gets no stray `**`. Not as HTML, which Obsidian
/// would convert, escaping the LaTeX.
Future<void> gaiaCopyText(String plain, {String? markdown}) async {
  if (markdown != null && markdown != plain) {
    if (gaiaMarkdownClipboard?.call(plain, markdown) ?? false) return;
  }
  await Clipboard.setData(ClipboardData(text: plain));
}

/// Puts both on the clipboard, or says it couldn't; null where there's no
/// such thing. Not in a test, which would replace the user's own.
@visibleForTesting
bool Function(String plain, String markdown)? gaiaMarkdownClipboard =
    Platform.isWindows && !Platform.environment.containsKey('FLUTTER_TEST')
    ? gaiaWriteMarkdown
    : null;

/// [plain] as the clipboard's text, and [markdown] as `text/markdown` as
/// Chromium, and so Obsidian, keeps a type Windows has no format for.
/// Written whole, not promised, so it outlives Gaia.
@visibleForTesting
bool gaiaWriteMarkdown(String plain, String markdown) {
  if (!_open()) return false;
  final name = 'Chromium Web Custom MIME Data Format'.toNativeUtf16();
  try {
    EmptyClipboard();
    return _put(CF_UNICODETEXT, _utf16('$plain\x00')) &&
        _put(
          RegisterClipboardFormat(name),
          gaiaWebCustomData({'text/markdown': markdown}),
        );
  } finally {
    free(name);
    CloseClipboard();
  }
}

/// Another process may hold the clipboard open for a moment.
bool _open() {
  for (var attempt = 0; attempt < 5; attempt++) {
    if (OpenClipboard(NULL) != 0) return true;
    Sleep(10);
  }
  return false;
}

bool _put(int format, Uint8List bytes) {
  final memory = GlobalAlloc(GMEM_MOVEABLE, bytes.length);
  if (memory == nullptr) return false;
  GlobalLock(memory).cast<Uint8>().asTypedList(bytes.length).setAll(0, bytes);
  GlobalUnlock(memory);
  // The clipboard owns the memory once this succeeds.
  if (SetClipboardData(format, memory.address) != 0) return true;
  GlobalFree(memory);
  return false;
}

Uint8List _utf16(String text) =>
    Uint16List.fromList(text.codeUnits).buffer.asUint8List();

/// Chromium's pickle of [types]: the length of the rest, how many there are,
/// then each type and its data in UTF-16, after its length and padded to
/// four bytes.
@visibleForTesting
Uint8List gaiaWebCustomData(Map<String, String> types) {
  final body = BytesBuilder();
  void number(int value) =>
      body.add(Uint32List.fromList([value]).buffer.asUint8List());
  void string(String text) {
    number(text.length);
    body.add(_utf16(text));
    if (text.length.isOdd) body.add([0, 0]);
  }

  number(types.length);
  types.forEach((type, data) {
    string(type);
    string(data);
  });
  final payload = body.takeBytes();
  return Uint8List.fromList([
    ...Uint32List.fromList([payload.length]).buffer.asUint8List(),
    ...payload,
  ]);
}
