import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/features/gaia/adapters/claude_code/claude_code_runner.dart';

/// Claude Code is started without cmd where it can be, and a folder cmd would
/// misread is caught where it can't (GA-004).
void main() {
  test('claude.exe is found on PATH, unless an npm shim comes first', () {
    final dir = Directory.systemTemp.createTempSync('gaia_claude');
    addTearDown(() => dir.deleteSync(recursive: true));
    String bin(String name, String file) {
      final path = p.join(dir.path, name);
      File(p.join(path, file)).createSync(recursive: true);
      return path;
    }

    final native = bin('native', 'claude.exe');
    final npm = bin('npm', 'claude.cmd');
    final exe = p.join(native, 'claude.exe');
    expect(claudeExecutable({'Path': '${dir.path};;$native;$npm'}), exe);
    expect(claudeExecutable({'PATH': '"$native"'}), exe);
    expect(claudeExecutable({'PATH': '$npm;$native'}), isNull);
    expect(claudeExecutable({'PATH': dir.path}), isNull);
    expect(claudeExecutable(const {}), isNull);
  });

  test('the folders cmd would misread', () {
    expect(claudeCmdMangles(r'C:\R&D'), isTrue);
    expect(claudeCmdMangles(r'C:\a^b'), isTrue);
    expect(claudeCmdMangles(r'C:\my %TEMP% files'), isTrue);
    // Quoted, for its space.
    expect(claudeCmdMangles(r'C:\R & D'), isFalse);
    expect(claudeCmdMangles(r'C:\100% done'), isFalse);
    expect(claudeCmdMangles(r'C:\Code\Voyager'), isFalse);
  });
}
