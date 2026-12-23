import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter/widgets.dart' show IconData;

/// One extra icon for the workbench's left icon bar.
class RailAction {
  const RailAction(this.icon, this.tooltip, this.onTap);
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
}

/// Extra icons the active VoltSim screen wants on the left icon bar (the PCB
/// tools). The screen sets them while it builds and clears them when it goes
/// away; the bar reads them when it builds.
class RailActions {
  RailActions._();
  static final RailActions instance = RailActions._();

  Object? _owner;
  List<RailAction> items = const [];

  void setFor(Object owner, List<RailAction> list) {
    _owner = owner;
    items = list;
  }

  void clearFor(Object owner) {
    if (identical(_owner, owner)) {
      _owner = null;
      items = const [];
    }
  }
}
