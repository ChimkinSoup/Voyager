import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/features/gaia/companion/gaia_ocr.dart';

/// The text merged from what `GaiaReadImageText` returns
/// (GAIA_MEMORY_TOPICS_HLD.md §33).
String _merge(List<String> rows) {
  final passes = gaiaParseOcr(
    rows.map((row) => '${row.replaceAll('|', '\t')}\n').join(),
  );
  return gaiaMergeOcr(passes.normal, passes.inverted);
}

void main() {
  test('a word the inverted pass read differently follows its line', () {
    expect(
      _merge([
        '0|0|40|500|60|me:4cs246/1269/projects\$',
        '1|2|41|498|61|me:~/cs246/1269/projects\$',
      ]),
      'me:4cs246/1269/projects\$ [or: cs246]',
    );
  });

  test('the same words go once, whatever their spacing, case and '
      'punctuation', () {
    expect(
      _merge(['0|0|0|300|20|notes .pdf T 10', '1|0|0|300|20|Notes. pdf t10']),
      'notes .pdf T 10',
    );
  });

  test('a line only one pass found is kept, in its place', () {
    expect(
      _merge([
        '0|0|0|300|20|first',
        '0|0|80|300|100|third',
        '1|0|40|300|60|second',
        '1|0|80|300|100|third',
        // A speck.
        '1|0|120|10|130|-',
      ]),
      'first\nsecond\nthird',
    );
  });

  test('a line the inverted pass split in two is matched with both', () {
    expect(
      _merge([
        '0|0|0|400|20|copy the files over',
        '1|220|0|400|20|flies over',
        '1|0|0|200|20|copy the',
      ]),
      'copy the files over [or: flies]',
    );
  });

  test('no text', () => expect(_merge([]), ''));
}
