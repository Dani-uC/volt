import 'package:material_ui/material_ui.dart';
import 'circuit_model.dart';
import 'component_palette.dart';
import 'circuit_symbols.dart';

class PartsDrawer extends StatefulWidget {
  const PartsDrawer({
    super.key,
    required this.onSelect,
    this.categories,
    this.extraCategories = const [],
  });

  /// Added after the built-in analog categories (the merged Circuit tab
  /// adds the logic parts here).
  final List<MapEntry<String, List<ComponentDef>>> extraCategories;

  final ValueChanged<ComponentDef> onSelect;

  /// Custom categories (name -> parts), in display order. Null shows the
  /// built-in analog catalogue; the digital simulator passes its own.
  final List<MapEntry<String, List<ComponentDef>>>? categories;

  static const _panel = Color(0xFF11151C);
  static const _tile = Color(0xFF171D26);
  static const _tileBorder = Color(0xFF252D39);
  static const _iconBackground = Color(0xFF202936);
  static const _text = Color(0xFFE7ECF2);
  static const _secondaryText = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);

  @override
  State<PartsDrawer> createState() => _PartsDrawerState();

  List<MapEntry<String, List<ComponentDef>>> _allCategories() {
    if (categories != null) return categories!;
    return [
      MapEntry('Passive Components', _passiveParts),
      MapEntry('Independent Sources', _sourceParts),
      MapEntry('Diodes & Semiconductors', _diodeParts),
      MapEntry('Transistors', _transistorParts),
      MapEntry('Controlled Sources', _controlledSourceParts),
      MapEntry('Op-amps & Comparators', _opAmpParts),
      MapEntry('Electromechanical & Magnetic', _electromechanicalParts),
      MapEntry('Specialized Analog', _specializedParts),
      MapEntry('Advanced Analog', _advancedParts),
      MapEntry('Connections', _connectionParts),
      ...extraCategories,
    ];
  }

  List<ComponentDef> _partsIn(Set<String> names) =>
      kComponentPalette.where((d) => names.contains(d.type)).toList();

  List<ComponentDef> get _passiveParts => _partsIn(const {
    'Resistor',
    'Capacitor',
    'Inductor',
    'Potentiometer',
    'Variable resistor (rheostat)',
    'Thermistor (NTC)',
    'Thermistor (PTC)',
    'Photoresistor (LDR)',
    'Varistor (MOV)',
    'Crystal resonator',
    'Coupled inductors',
    'Transformer',
  });

  List<ComponentDef> get _sourceParts => _partsIn(const {
    'DC voltage source',
    'DC current source',
    'AC voltage source',
    'AC current source',
    'Pulse voltage source',
    'Pulse current source',
    'Square-wave voltage source',
    'Square-wave current source',
    'PWM voltage source',
    'Triangle-wave source',
    'Sawtooth-wave source',
    'Sinusoidal voltage source',
    'Sinusoidal current source',
  });

  List<ComponentDef> get _diodeParts => _partsIn(const {
    'PN junction diode',
    'LED',
    'Zener diode',
    'Schottky diode',
    'Photodiode',
    'TVS diode',
    'Tunnel diode',
    'DIAC',
    'TRIAC',
  });

  List<ComponentDef> get _transistorParts => _partsIn(const {
    'NPN BJT',
    'PNP BJT',
    'N-channel MOSFET',
    'P-channel MOSFET',
    'N-channel JFET',
    'P-channel JFET',
    'IGBT',
    'Phototransistor',
    'Depletion-mode MOSFET',
    'Enhancement-mode MOSFET',
  });

  List<ComponentDef> get _controlledSourceParts =>
      _partsIn(const {'VCVS', 'VCCS', 'CCCS', 'CCVS'});

  List<ComponentDef> get _opAmpParts => _partsIn(const {
    'Ideal op-amp',
    'Non-ideal op-amp',
    'LM741',
    'LM358',
    'TL081',
    'Rail-to-rail op-amp',
    'General-purpose comparator',
    'Schmitt trigger',
    'Powered op-amp',
  });

  List<ComponentDef> get _electromechanicalParts => _partsIn(const {
    'Relay',
    'Electromagnetic coil',
    'Solenoid',
    'DC motor equivalent model',
    'AC motor equivalent model',
    'Generator equivalent model',
    'Magnetic core with saturation',
    'Saturable reactor',
    'Electromagnetic actuator',
  });

  List<ComponentDef> get _specializedParts => _partsIn(const {
    'SPST switch',
    'SPDT switch',
    'DPDT switch',
    'Analog switch',
    'Voltage-controlled switch',
    'Current-controlled switch',
    'Fuse',
    'Circuit breaker',
    'Battery model',
    'Photovoltaic model',
    'Electrochemical cell model',
  });

  List<ComponentDef> get _advancedParts => _partsIn(const {
    '555 timer',
    'Voltage regulator',
    'Adjustable voltage regulator',
    'Differential amplifier',
    'Instrumentation amplifier',
    'Current mirror',
    'Voltage reference',
    'Oscillator',
    'Active low-pass filter',
    'Active high-pass filter',
    'Band-pass filter',
    'Band-stop filter',
    'Integrator',
    'Differentiator',
    'Rectifier',
    'Clipper',
    'Clamper',
    'Peak detector',
    'Sample-and-hold circuit',
    'Charge pump',
    'Phase-locked loop (PLL)',
  });

  List<ComponentDef> get _connectionParts => [
    ..._partsIn(const {'Ground'}),
    kTextLabelComponent,
  ];

  Widget _buildCategory(
    String title,
    List<ComponentDef> parts, {
    bool initiallyExpanded = false,
  }) {
    if (parts.isEmpty) return const SizedBox.shrink();
    return Theme(
      data: ThemeData(
        dividerColor: Colors.transparent,
        colorScheme: const ColorScheme.dark(primary: _phosphor),
      ),
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        tilePadding: const EdgeInsets.symmetric(horizontal: 8),
        childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
        iconColor: _phosphor,
        collapsedIconColor: _secondaryText,
        title: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: _text,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text(
              '${parts.length}',
              style: const TextStyle(color: _secondaryText, fontSize: 11),
            ),
          ],
        ),
        children: [
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 0.88,
            ),
            itemCount: parts.length,
            itemBuilder: (context, index) {
              final def = parts[index];
              return _PartTile(def: def, onTap: () => onSelect(def));
            },
          ),
        ],
      ),
    );
  }
}

class _PartTile extends StatelessWidget {
  const _PartTile({required this.def, required this.onTap});

  final ComponentDef def;
  final VoidCallback onTap;

  static const _tile = Color(0xFF171D26);
  static const _tileBorder = Color(0xFF252D39);
  static const _iconBackground = Color(0xFF202936);
  static const _text = Color(0xFFE7ECF2);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,

      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,

        child: Ink(
          decoration: BoxDecoration(
            color: _tile,

            borderRadius: BorderRadius.circular(14),

            border: Border.all(color: _tileBorder, width: 1),

            boxShadow: const [
              BoxShadow(
                color: Color(0x18000000),
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),

          child: Stack(
            children: [
              // ------------------------------------------
              // THICK BOTTOM ACCENT
              // ------------------------------------------
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,

                child: Container(
                  height: 4,

                  decoration: BoxDecoration(
                    color: Colors.blueGrey,

                    borderRadius: const BorderRadius.only(
                      bottomLeft: Radius.circular(14),
                      bottomRight: Radius.circular(14),
                    ),
                  ),
                ),
              ),

              // ------------------------------------------
              // TILE CONTENT
              // ------------------------------------------
              Padding(
                padding: const EdgeInsets.all(10),

                child: Column(
                  children: [
                    Expanded(
                      child: Container(
                        width: double.infinity,

                        decoration: BoxDecoration(
                          color: _iconBackground,

                          borderRadius: BorderRadius.circular(10),

                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.18),
                            width: 1,
                          ),
                        ),

                        // Keep the part's own proportions: FittedBox scales
                        // the whole drawing uniformly into the tile.
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: FittedBox(
                            fit: BoxFit.contain,
                            child: CustomPaint(
                              size: Size(
                                def.size.width * 20,
                                def.size.height * 20,
                              ),
                              painter: CircuitSymbolPainter(
                                strokeColor: const Color(0xFFB8C4D0),
                                strokeWidth: 1.6,
                                definition: def,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 10),

                    SizedBox(
                      height: 32,

                      child: Center(
                        child: Text(
                          def.type,
                          textAlign: TextAlign.center,

                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,

                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.1,
                            color: _text,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 3),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _PartsDrawerState extends State<PartsDrawer> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<MapEntry<String, List<ComponentDef>>> _visible() {
    final all = widget._allCategories();
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return all;
    final words = q.split(RegExp(r'\s+'));
    final out = <MapEntry<String, List<ComponentDef>>>[];
    for (final cat in all) {
      final catName = cat.key.toLowerCase();
      final hits = cat.value.where((d) {
        final hay = '${d.type.toLowerCase()} $catName';
        return words.every(hay.contains);
      }).toList();
      if (hits.isNotEmpty) out.add(MapEntry(cat.key, hits));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    const text = PartsDrawer._text;
    const secondary = PartsDrawer._secondaryText;
    final cats = _visible();
    final searching = _query.trim().isNotEmpty;
    return Material(
      color: PartsDrawer._panel,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 10),
              child: Text(
                'Parts',
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: text,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(color: text, fontSize: 14),
                cursorColor: PartsDrawer._phosphor,
                decoration: InputDecoration(
                  hintText: 'Search parts (e.g. mosfet, 555, led)',
                  hintStyle: const TextStyle(color: secondary, fontSize: 13),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: secondary,
                  ),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: secondary,
                          ),
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                        ),
                  isDense: true,
                  filled: true,
                  fillColor: PartsDrawer._tile,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: PartsDrawer._tileBorder),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: PartsDrawer._phosphor),
                  ),
                ),
              ),
            ),
            Expanded(
              child: cats.isEmpty
                  ? const Center(
                      child: Text(
                        'No parts match.',
                        style: TextStyle(color: secondary, fontSize: 13),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                      children: [
                        for (var i = 0; i < cats.length; i++)
                          KeyedSubtree(
                            key: ValueKey('${cats[i].key}|$searching'),
                            child: widget._buildCategory(
                              cats[i].key,
                              cats[i].value,
                              initiallyExpanded: searching || i == 0,
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
