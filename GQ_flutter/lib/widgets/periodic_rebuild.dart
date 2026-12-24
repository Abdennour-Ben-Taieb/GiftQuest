import 'dart:async';

import 'package:flutter/widgets.dart';

/// Rebuilds [builder] every few seconds, for text that depends on the current
/// time — e.g. "new guesses in 5h 12m".
class PeriodicRebuild extends StatefulWidget {
  const PeriodicRebuild({super.key, required this.builder});

  final WidgetBuilder builder;

  @override
  State<PeriodicRebuild> createState() => _PeriodicRebuildState();
}

class _PeriodicRebuildState extends State<PeriodicRebuild> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
