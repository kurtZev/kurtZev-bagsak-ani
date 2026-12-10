import 'package:flutter/widgets.dart';

/// Marks a widget a "How it works" guide can point at.
///
/// Each screen wraps the parts a guide explains: `TourTarget(id: 'walkin-record', child: ...)`.
/// No GlobalKeys: the same screen may be open twice, so every mounted target
/// registers itself and the newest one with that id wins.
class TourTarget extends StatefulWidget {
  const TourTarget({super.key, required this.id, required this.child});

  final String id;
  final Widget child;

  @override
  State<TourTarget> createState() => _TourTargetState();
}

class _TourTargetState extends State<TourTarget> {
  @override
  void initState() {
    super.initState();
    TourTargets._add(widget.id, this);
  }

  @override
  void didUpdateWidget(TourTarget old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      TourTargets._remove(old.id, this);
      TourTargets._add(widget.id, this);
    }
  }

  @override
  void dispose() {
    TourTargets._remove(widget.id, this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class TourTargets {
  TourTargets._();

  static final Map<String, List<State<TourTarget>>> _live = {};

  static void _add(String id, State<TourTarget> s) => (_live[id] ??= []).add(s);

  static void _remove(String id, State<TourTarget> s) {
    _live[id]?.remove(s);
    if (_live[id]?.isEmpty ?? false) _live.remove(id);
  }

  /// The newest mounted target with this id, or null.
  static BuildContext? contextOf(String id) {
    final list = _live[id];
    if (list == null) return null;
    for (final s in list.reversed) {
      if (s.mounted) return s.context;
    }
    return null;
  }

  /// Where it is on screen (global coordinates), or null when it is not laid out.
  static Rect? rectOf(String id) {
    final ctx = contextOf(id);
    final box = ctx?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
    final topLeft = box.localToGlobal(Offset.zero);
    return topLeft & box.size;
  }
}
