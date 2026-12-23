/// Starter sketches for the microcontroller part.
library;

class McuExample {
  const McuExample(this.name, this.description, this.code);
  final String name;
  final String description;
  final String code;
}

const String kMcuStarterSketch = '''// Blink: an LED on pin 13 (use a resistor to ground)
const int LED = 13;

void setup() {
  pinMode(LED, OUTPUT);
}

void loop() {
  digitalWrite(LED, HIGH);
  delay(500);
  digitalWrite(LED, LOW);
  delay(500);
}
''';

const String kMcuKeypadLcdSketch = '''// Keypad 4x4 + LCD 16x4.
// Wire: keypad C1-C4 -> A0-A3, keypad R1-R4 -> D6-D9,
//       LCD RS -> D12, E -> D11, D4 -> D5, D5 -> D4, D6 -> D3, D7 -> D2
// While the simulation runs, press 0-9, A-D, * and # on your keyboard.
#include <LiquidCrystal.h>

LiquidCrystal lcd(12, 11, 5, 4, 3, 2);

const int ROWS[4] = {6, 7, 8, 9};
const int COLS[4] = {A0, A1, A2, A3};
const char KEYS[16] = {'1','2','3','A','4','5','6','B',
                       '7','8','9','C','*','0','#','D'};
char last = 0;
int count = 0;

char scanKeys() {
  for (int c = 0; c < 4; c++) {
    digitalWrite(COLS[c], LOW);
    for (int r = 0; r < 4; r++) {
      if (digitalRead(ROWS[r]) == LOW) {
        digitalWrite(COLS[c], HIGH);
        return KEYS[r * 4 + c];
      }
    }
    digitalWrite(COLS[c], HIGH);
  }
  return 0;
}

void setup() {
  for (int i = 0; i < 4; i++) {
    pinMode(ROWS[i], INPUT_PULLUP);
    pinMode(COLS[i], OUTPUT);
    digitalWrite(COLS[i], HIGH);
  }
  lcd.begin(16, 4);
  lcd.print("Press a key:");
}

void loop() {
  char k = scanKeys();
  if (k != 0 && k != last) {
    lcd.setCursor(0, 1);
    lcd.print("Key: ");
    lcd.print(k);
    lcd.setCursor(0, 2);
    lcd.print("Presses: ");
    count++;
    lcd.print(count);
    lcd.print("   ");
  }
  last = k;
  delay(20);
}
''';

const List<McuExample> kMcuExamples = [
  McuExample(
    'Keypad and LCD',
    'Read a 4x4 keypad (use your keyboard) and show keys on a 16x4 LCD.',
    kMcuKeypadLcdSketch,
  ),
  McuExample('Blink', 'Flash an LED on pin 13.', kMcuStarterSketch),
  McuExample(
    'Button and LED',
    'LED on pin 13 follows a button between pin 2 and GND.',
    '''// Button between D2 and GND, LED (with resistor) on D13
const int BUTTON = 2;
const int LED = 13;

void setup() {
  pinMode(BUTTON, INPUT_PULLUP);
  pinMode(LED, OUTPUT);
}

void loop() {
  // The pull-up makes the pin read HIGH until the button pulls it low.
  if (digitalRead(BUTTON) == LOW) {
    digitalWrite(LED, HIGH);
  } else {
    digitalWrite(LED, LOW);
  }
}
''',
  ),
  McuExample(
    'Fade (PWM)',
    'Breathe an LED on pin 9 with analogWrite.',
    '''// LED (with resistor) on D9
const int LED = 9;
int brightness = 0;
int step = 5;

void setup() {
  pinMode(LED, OUTPUT);
}

void loop() {
  analogWrite(LED, brightness);
  brightness += step;
  if (brightness <= 0 || brightness >= 255) {
    step = -step;
  }
  delay(20);
}
''',
  ),
  McuExample(
    'Potentiometer to LED',
    'Read A0 and set the brightness of the LED on pin 9.',
    '''// Potentiometer wiper on A0, LED (with resistor) on D9
void setup() {
  pinMode(9, OUTPUT);
  Serial.begin(9600);
}

void loop() {
  int reading = analogRead(A0);        // 0 to 1023
  int duty = map(reading, 0, 1023, 0, 255);
  analogWrite(9, duty);
  Serial.print("A0 = ");
  Serial.println(reading);
  delay(100);
}
''',
  ),
  McuExample(
    'Serial counter',
    'Count up and print to the serial monitor.',
    '''int count = 0;

void setup() {
  Serial.begin(9600);
  Serial.println("Counter ready");
}

void loop() {
  Serial.print("count = ");
  Serial.println(count);
  count++;
  delay(1000);
}
''',
  ),
  McuExample(
    'Traffic light',
    'Red, yellow and green LEDs on pins 10, 11 and 12.',
    '''const int RED = 10;
const int YELLOW = 11;
const int GREEN = 12;

void setup() {
  pinMode(RED, OUTPUT);
  pinMode(YELLOW, OUTPUT);
  pinMode(GREEN, OUTPUT);
}

void show(int r, int y, int g, int ms) {
  digitalWrite(RED, r);
  digitalWrite(YELLOW, y);
  digitalWrite(GREEN, g);
  delay(ms);
}

void loop() {
  show(HIGH, LOW, LOW, 3000);   // stop
  show(HIGH, HIGH, LOW, 1000);  // get ready
  show(LOW, LOW, HIGH, 3000);   // go
  show(LOW, HIGH, LOW, 1000);   // slow down
}
''',
  ),
  McuExample(
    'Chaser',
    'Run a light along pins 2 to 9.',
    '''// LEDs (each with a resistor) on D2 to D9
const int FIRST = 2;
const int LAST = 9;

void setup() {
  for (int pin = FIRST; pin <= LAST; pin++) {
    pinMode(pin, OUTPUT);
  }
}

void loop() {
  for (int pin = FIRST; pin <= LAST; pin++) {
    digitalWrite(pin, HIGH);
    delay(80);
    digitalWrite(pin, LOW);
  }
  for (int pin = LAST - 1; pin > FIRST; pin--) {
    digitalWrite(pin, HIGH);
    delay(80);
    digitalWrite(pin, LOW);
  }
}
''',
  ),
  McuExample(
    'Serial echo',
    'Type in the serial monitor and the MCU repeats it.',
    '''void setup() {
  Serial.begin(9600);
  Serial.println("Type something and press Send");
}

void loop() {
  if (Serial.available() > 0) {
    char c = Serial.read();
    Serial.print("You typed: ");
    Serial.println(c);
  }
}
''',
  ),
];
