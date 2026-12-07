@Tags(['manual'])
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/features/gaia/host/gaia_window_context.dart';
import 'package:win32/win32.dart';

/// A window with a list of a million items (BUG-687): asked for its whole tree
/// at once, the app built every item and stopped responding, as Everything did.
/// A probe-owned WinForms window, shown without taking the foreground. Run it
/// by path:
///   flutter test --run-skipped test/tool/gaia_long_list_live_test.dart
void main() {
  setUpAll(() {
    expect(
      SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2),
      isNot(0),
    );
  });

  const probe = r'''
Add-Type -AssemblyName System.Windows.Forms
$form = New-Object Windows.Forms.Form
$form.Text = 'Gaia long list probe'
$form.Width = 600; $form.Height = 500
$form.StartPosition = 'Manual'; $form.Left = 40; $form.Top = 40
$long = New-Object Windows.Forms.ListView
$long.View = 'Details'; $long.VirtualMode = $true; $long.VirtualListSize = 1000000
[void]$long.Columns.Add('Name', 300)
$long.Add_RetrieveVirtualItem({ $_.Item = New-Object Windows.Forms.ListViewItem("long $($_.ItemIndex)") })
$long.Left = 10; $long.Top = 10; $long.Width = 560; $long.Height = 250
$short = New-Object Windows.Forms.ListBox
$short.Left = 10; $short.Top = 270; $short.Width = 300; $short.Height = 100
foreach ($i in 0..19) { [void]$short.Items.Add("short $i") }
$secret = New-Object Windows.Forms.TextBox
$secret.AccessibleName = 'Password'; $secret.UseSystemPasswordChar = $true
$secret.Left = 10; $secret.Top = 380; $secret.Width = 300
# Collapsed, its 2000 items aren't built, so it isn't a long list.
$tree = New-Object Windows.Forms.TreeView
$tree.Left = 320; $tree.Top = 270; $tree.Width = 250; $tree.Height = 130
$root = $tree.Nodes.Add('folded root')
foreach ($i in 0..1999) { [void]$root.Nodes.Add("folded $i") }
$form.Controls.AddRange(@($long, $short, $secret, $tree))
$form.Add_Shown({ [Console]::Out.WriteLine('SHOWN'); [Console]::Out.Flush() })
$form.ShowInTaskbar = $false
[Windows.Forms.Application]::Run($form)
''';

  test(
    "a window's long list is hidden, not read, and the app keeps answering",
    () async {
      final process = await Process.start('powershell', [
        '-NoProfile',
        '-STA',
        '-Command',
        probe,
      ]);
      addTearDown(process.kill);
      var shown = false;
      process.stdout
          .transform(const SystemEncoding().decoder)
          .listen((chunk) => shown = shown || chunk.contains('SHOWN'));
      for (var i = 0; i < 100 && !shown; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(shown, isTrue);
      final title = 'Gaia long list probe'.toNativeUtf16();
      final hwnd = FindWindow(nullptr, title);
      free(title);
      expect(hwnd, isNot(0));
      expect(gaiaLongListWindows(hwnd), hasLength(1), reason: 'not the tree');

      // As a screenshot's check and a read: before the fix, each ran for
      // minutes while the window stopped answering.
      final scan = await Isolate.run(
        () => gaiaScanWindow(hwnd, browser: false, text: true),
      ).timeout(const Duration(seconds: 20));
      expect(scan, isNotNull);
      expect(scan!.sensitive, hasLength(1), reason: 'the password box');
      expect(scan.unjudged, hasLength(1), reason: 'the long list, blacked out');
      expect(scan.cut, isTrue);
      expect(scan.tree, contains('List (too many items to read)'));
      expect(scan.tree, isNot(contains('long 0')));
      // A short list beside it is still read.
      expect(scan.tree, contains('short 3'));

      final answer = calloc<IntPtr>();
      addTearDown(() => free(answer));
      expect(
        SendMessageTimeout(hwnd, WM_NULL, 0, 0, SMTO_ABORTIFHUNG, 1000, answer),
        isNot(0),
        reason: 'the window still answers',
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  // An expanded tree of 1500 items, which is long, beside more controls than a
  // walk reads: the read is what was walked, and the screenshot hides it all.
  const overBudget = r'''
Add-Type -AssemblyName System.Windows.Forms
$form = New-Object Windows.Forms.Form
$form.Text = 'Gaia over budget probe'
$form.Width = 600; $form.Height = 500
$form.StartPosition = 'Manual'; $form.Left = 40; $form.Top = 40
$tree = New-Object Windows.Forms.TreeView
$tree.Left = 10; $tree.Top = 10; $tree.Width = 560; $tree.Height = 150
$root = $tree.Nodes.Add('open root')
foreach ($i in 0..1499) { [void]$root.Nodes.Add("open $i") }
$root.Expand()
# Six panels of 900, each short of a long container, 5400 controls in all.
$form.Controls.Add($tree)
foreach ($p in 0..5) {
  $panel = New-Object Windows.Forms.FlowLayoutPanel
  $panel.Left = 10; $panel.Top = 170 + 45 * $p; $panel.Width = 560; $panel.Height = 40
  $panel.AutoScroll = $true
  $panel.SuspendLayout()
  foreach ($i in 0..899) {
    $label = New-Object Windows.Forms.Label
    $label.Text = "label $($p * 900 + $i)"; $label.Width = 60; $label.Height = 16
    $panel.Controls.Add($label)
  }
  $panel.ResumeLayout()
  $form.Controls.Add($panel)
}
$form.Add_Shown({ [Console]::Out.WriteLine('SHOWN'); [Console]::Out.Flush() })
$form.ShowInTaskbar = $false
[Windows.Forms.Application]::Run($form)
''';

  test(
    'a window past the walk budget is read in part and hidden whole',
    () async {
      final process = await Process.start('powershell', [
        '-NoProfile',
        '-STA',
        '-Command',
        overBudget,
      ]);
      addTearDown(process.kill);
      var shown = false;
      process.stdout
          .transform(const SystemEncoding().decoder)
          .listen((chunk) => shown = shown || chunk.contains('SHOWN'));
      for (var i = 0; i < 300 && !shown; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(shown, isTrue);
      final title = 'Gaia over budget probe'.toNativeUtf16();
      final hwnd = FindWindow(nullptr, title);
      free(title);
      expect(hwnd, isNot(0));
      expect(gaiaLongListWindows(hwnd), hasLength(1), reason: 'the open tree');

      final scan = await Isolate.run(
        () => gaiaScanWindow(hwnd, browser: false, text: true),
      ).timeout(const Duration(seconds: 60));
      expect(scan, isNotNull);
      expect(scan!.cut, isTrue);
      expect(scan.tree, contains('label 0'));
      expect(scan.tree, isNot(contains('label 5399')));
      // The screenshot's check, with no text cap to stop the walk first.
      final shot = await Isolate.run(
        () => gaiaScanWindow(hwnd, browser: false, text: false),
      ).timeout(const Duration(seconds: 60));
      expect(shot, isNotNull);
      final rect = calloc<RECT>();
      addTearDown(() => free(rect));
      GetWindowRect(hwnd, rect);
      expect(
        shot!.unjudged.any(
          (b) =>
              b.right - b.left >= rect.ref.right - rect.ref.left - 20 &&
              b.bottom - b.top >= rect.ref.bottom - rect.ref.top - 20,
        ),
        isTrue,
        reason: 'the whole window, blacked out',
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
