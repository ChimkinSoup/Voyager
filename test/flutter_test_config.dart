import 'dart:async';

import 'package:voyager/features/gaia/companion/gaia_aurora_edge.dart';
import 'package:voyager/features/gaia/companion/gaia_btw_fork.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  GaiaAuroraEdge.animate = false;
  // Nothing to warm up for in tests, and its pictures wait on a real GPU.
  GaiaBtwForkWarmUp.done = true;
  await testMain();
}
