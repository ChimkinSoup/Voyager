import 'package:flutter/widgets.dart';
import 'package:voyager/core/layout/window_size_class.dart';

/// Phone-sized type. On the compact shell every font size above 12 is pulled a
/// quarter of the way back toward 12 before the system's own text scale is
/// applied: headings and titles shrink the most (36 → 30, 22 → 19.5), body
/// text a little (16 → 15, 14 → 13.5), and the small labels not at all, so
/// nothing gets harder to read while the screen stops being crowded by type
/// sized for a desktop window. The user's Android font size still applies on
/// top of it.
class CompactTextScaler extends TextScaler {
  const CompactTextScaler(this.system);

  /// The platform's own scaler, applied after the shrink.
  final TextScaler system;

  static double shrink(double fontSize) =>
      fontSize <= 12 ? fontSize : 12 + (fontSize - 12) * 0.75;

  @override
  double scale(double fontSize) => system.scale(shrink(fontSize));

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => system.textScaleFactor;

  @override
  bool operator ==(Object other) =>
      other is CompactTextScaler && other.system == system;

  @override
  int get hashCode => Object.hash(CompactTextScaler, system);
}

/// Gives everything below it [CompactTextScaler] while the phone shell is in
/// effect. Sits above the Navigator, so dialogs and popovers get it too.
class CompactTextScale extends StatelessWidget {
  const CompactTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!context.isCompactWidth) return child;
    final data = MediaQuery.of(context);
    return MediaQuery(
      data: data.copyWith(textScaler: CompactTextScaler(data.textScaler)),
      child: child,
    );
  }
}
