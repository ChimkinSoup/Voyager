import 'dart:ffi';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';

/// A line of text OCR read in an image: its words, and its box in pixels.
typedef GaiaOcrLine = ({
  List<String> words,
  int left,
  int top,
  int right,
  int bottom,
});

/// The text in the image at [path], read on this device by Windows' own OCR
/// (`windows/runner/gaia_ocr.cpp`), to match memories on
/// (GAIA_MEMORY_TOPICS_HLD.md §33). Empty for none, when it can't be read,
/// and under `flutter test`.
Future<String> gaiaReadImageText(String path) async {
  if (!DynamicLibrary.executable().providesSymbol('GaiaReadImageText')) {
    return '';
  }
  return Isolate.run(() => _read(path));
}

String _read(String path) {
  final runner = DynamicLibrary.executable();
  final read = runner
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf16>),
        Pointer<Utf8> Function(Pointer<Utf16>)
      >('GaiaReadImageText');
  final free = runner
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('GaiaFreeImageText');
  // WinRT takes no forward slashes.
  final native = path.replaceAll('/', r'\').toNativeUtf16();
  final text = read(native);
  malloc.free(native);
  if (text == nullptr) return '';
  final passes = gaiaParseOcr(text.toDartString());
  free(text);
  return gaiaMergeOcr(passes.normal, passes.inverted);
}

/// What `GaiaReadImageText` returned: the lines of the image as it is, and
/// with its colours inverted.
({List<GaiaOcrLine> normal, List<GaiaOcrLine> inverted}) gaiaParseOcr(
  String text,
) {
  final passes = (normal: <GaiaOcrLine>[], inverted: <GaiaOcrLine>[]);
  for (final row in text.split('\n')) {
    if (row.isEmpty) continue;
    final [pass, left, top, right, bottom, words] = row.split('\t');
    (pass == '0' ? passes.normal : passes.inverted).add((
      words: words.split(' '),
      left: int.parse(left),
      top: int.parse(top),
      right: int.parse(right),
      bottom: int.parse(bottom),
    ));
  }
  return passes;
}

/// One text from both passes: the [normal] lines, each followed by the words
/// the [inverted] pass read differently there (`4cs246 [or: cs246]`), and the
/// lines only that pass found. Spacing, case and punctuation don't count as a
/// difference.
String gaiaMergeOcr(List<GaiaOcrLine> normal, List<GaiaOcrLine> inverted) {
  var left = inverted;
  final merged = <GaiaOcrLine>[];
  for (final line in normal) {
    final same = <GaiaOcrLine>[], rest = <GaiaOcrLine>[];
    for (final other in left) {
      (_overlap(line, other) > 0.5 ? same : rest).add(other);
    }
    left = rest;
    same.sort((a, b) => a.left - b.left);
    final other = _differing(_pieces(line.words), [
      for (final match in same) ..._pieces(match.words),
    ]);
    merged.add((
      words: [...line.words, if (other.isNotEmpty) '[or: ${other.join(' ')}]'],
      left: line.left,
      top: line.top,
      right: line.right,
      bottom: line.bottom,
    ));
  }
  merged.addAll(
    left.where((line) => _pieces(line.words).any((p) => p.length > 1)),
  );
  merged.sort((a, b) => a.top != b.top ? a.top - b.top : a.left - b.left);
  return [for (final line in merged) line.words.join(' ')].join('\n');
}

/// How much of the smaller of two boxes the other covers, from 0 to 1.
double _overlap(GaiaOcrLine a, GaiaOcrLine b) {
  final width = min(a.right, b.right) - max(a.left, b.left);
  final height = min(a.bottom, b.bottom) - max(a.top, b.top);
  if (width <= 0 || height <= 0) return 0;
  int area(GaiaOcrLine line) =>
      (line.right - line.left) * (line.bottom - line.top);
  return width * height / min(area(a), area(b));
}

/// [words]' runs of letters and digits.
List<String> _pieces(List<String> words) => [
  for (final word in words)
    for (final piece in word.split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)))
      if (piece.isNotEmpty) piece,
];

/// The pieces of [theirs] that differ from [mine] where the two are lined up
/// by their longest common subsequence. Those only split differently
/// ("t 10" and "t10") are left out, and so are single characters.
List<String> _differing(List<String> mine, List<String> theirs) {
  final a = [for (final piece in mine) piece.toLowerCase()];
  final b = [for (final piece in theirs) piece.toLowerCase()];
  // How many pieces a's from i and b's from j have in common.
  final common = [
    for (var i = 0; i <= a.length; i++) List.filled(b.length + 1, 0),
  ];
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      common[i][j] = a[i] == b[j]
          ? common[i + 1][j + 1] + 1
          : max(common[i + 1][j], common[i][j + 1]);
    }
  }
  final differing = <String>[];
  var i = 0, j = 0;
  while (j < b.length) {
    // From one piece in common to the next, or the end.
    final fromI = i, fromJ = j;
    while (i < a.length && j < b.length && a[i] != b[j]) {
      common[i + 1][j] >= common[i][j + 1] ? i++ : j++;
    }
    if (i == a.length || j == b.length) {
      i = a.length;
      j = b.length;
    }
    if (a.sublist(fromI, i).join() != b.sublist(fromJ, j).join()) {
      differing.addAll([
        for (var k = fromJ; k < j; k++)
          if (b[k].length > 1 && !a.contains(b[k])) theirs[k],
      ]);
    }
    i++;
    j++;
  }
  return differing;
}
