import 'package:material_ui/material_ui.dart';

/// Live facts about the canvas (mouse position, zoom, how many parts are
/// selected) for the desktop status bar. The canvas writes them; the status
/// bar listens.
class CanvasInfo extends ChangeNotifier {
  /// Mouse position in grid cells, or null when the mouse is elsewhere.
  Offset? hover;
  double zoom = 1.0;
  int selection = 0;

  void update({
    Offset? hover,
    bool clearHover = false,
    double? zoom,
    int? selection,
  }) {
    var changed = false;
    if (clearHover && this.hover != null) {
      this.hover = null;
      changed = true;
    }
    if (hover != null && hover != this.hover) {
      this.hover = hover;
      changed = true;
    }
    if (zoom != null && zoom != this.zoom) {
      this.zoom = zoom;
      changed = true;
    }
    if (selection != null && selection != this.selection) {
      this.selection = selection;
      changed = true;
    }
    if (changed) notifyListeners();
  }
}
