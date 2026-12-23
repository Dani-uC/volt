/// What the serial monitor needs from any programmable part (the Arduino-style
/// MCU and the VS8 microprocessor).
abstract interface class McuSerialDevice {
  String get label;

  /// Text printed since the last call.
  String drainSerial();

  /// A compile or runtime error, reported once.
  String? takeError();

  /// Text typed into the serial monitor.
  void receive(String text);
}

/// A part that shows text (the character LCD). The engine reports its
/// screen to the UI whenever it changes.
abstract interface class McuDisplayDevice {
  String get label;

  /// The whole screen as rows*cols characters (row after row), or null when
  /// nothing changed since the last call.
  String? takeFrame();
}
