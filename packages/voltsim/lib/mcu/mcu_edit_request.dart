import 'package:flutter/foundation.dart';

/// "Open the code editor on this MCU". The properties panel posts one; the
/// active VoltSim screen picks it up and opens the editor.
class McuEditRequest {
  McuEditRequest(this.componentId);
  final String componentId;
}

final ValueNotifier<McuEditRequest?> kMcuEditRequests = ValueNotifier(null);
