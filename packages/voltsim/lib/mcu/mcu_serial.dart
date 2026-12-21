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
