import 'package:material_ui/material_ui.dart';
import 'circuit_model.dart';
import 'sim_view.dart';

/// Bottom-sliding panel for editing a selected component's params and
/// label. Keyed by component id from the caller (via ValueKey) so
/// switching the selection tears down and rebuilds this widget's
/// state — otherwise stale TextEditingControllers from the previous
/// component would linger and show the wrong values.
class ComponentPropertiesPanel extends StatefulWidget {
  const ComponentPropertiesPanel({
    super.key,
    required this.board,
    this.component,
    this.wire,
    this.sim,
    required this.onClose,
    required this.onDelete,
    required this.onRotate,
  }) : assert(
         (component == null) != (wire == null),
         'Provide either a component or a wire.',
       );

  final CircuitBoard board;
  final PlacedComponent? component;
  final Wire? wire;
  final SimView? sim;
  final VoidCallback onClose;
  final VoidCallback onDelete;
  final VoidCallback onRotate;

  static const _panel = Color(0xFF11151C);
  static const _panel2 = Color(0xFF151A22);
  static const _border = Color(0xFF232A35);
  static const _text = Color(0xFFE7ECF2);
  static const _textDim = Color(0xFF7C8798);
  static const _accent = Color(0xFF5B93FF);
  static const _danger = Color(0xFFFF647C);

  @override
  State<ComponentPropertiesPanel> createState() =>
      _ComponentPropertiesPanelState();
}

class _ComponentPropertiesPanelState extends State<ComponentPropertiesPanel> {
  late final TextEditingController _labelController;
  late final Map<String, TextEditingController> _paramControllers;

  @override
  void initState() {
    super.initState();

    final component = widget.component;

    _labelController = TextEditingController(text: component?.label ?? '');

    _paramControllers = {
      if (component != null)
        for (final entry in component.params.entries)
          entry.key: TextEditingController(text: _formatValue(entry.value)),
    };
    widget.sim?.addListener(_onSimulationChanged);
  }

  @override
  void didUpdateWidget(covariant ComponentPropertiesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sim != widget.sim) {
      oldWidget.sim?.removeListener(_onSimulationChanged);
      widget.sim?.addListener(_onSimulationChanged);
    }
  }

  void _onSimulationChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.sim?.removeListener(_onSimulationChanged);
    _labelController.dispose();

    for (final controller in _paramControllers.values) {
      controller.dispose();
    }

    super.dispose();
  }

  String _formatValue(Object? value) {
    if (value == null) return '';

    if (value is num) {
      return value.toString();
    }

    return value.toString();
  }

  void _commitLabel(String value) {
    final component = widget.component;
    if (component == null) return;

    final trimmed = value.trim();

    if (trimmed.isEmpty) {
      _labelController.text = component.label;
      return;
    }

    widget.board.renameComponent(component.id, trimmed);
  }

  void _commitParam(String key, String value) {
    final component = widget.component;
    if (component == null) return;

    final parsed = double.tryParse(value.trim());

    if (parsed == null) {
      _paramControllers[key]!.text = _formatValue(component.params[key] ?? 0);
      return;
    }

    widget.board.setComponentParam(component.id, key, parsed);
  }

  /// Switch types whose state is flipped with the button on the canvas and
  /// whose contact resistances are fixed inside the engine.
  static const Set<String> _switchEngineTypes = {
    'spstSwitch',
    'spdtSwitch',
    'dpdtSwitch',
    'analogSwitch',
    'voltageControlledSwitch',
    'currentControlledSwitch',
    'circuitBreaker',
  };

  /// Parameters that are never editable from this panel:
  ///  * transistor polarity (NPN/PNP, N/P-channel is fixed by the part chosen
  ///    from the palette);
  ///  * switch state and contact resistances.
  bool _isHiddenParam(PlacedComponent component, String key) {
    if (key == 'isPnp' || key == 'isPmos' || key == 'isPchannel') return true;
    if (_switchEngineTypes.contains(component.def.engineType)) {
      return key == 'closed' ||
          key == 'position' ||
          key == 'onResistance' ||
          key == 'offResistance';
    }
    return false;
  }

  String _formatVoltage(double? value) =>
      value == null ? '—' : '${value.toStringAsFixed(4)} V';

  String _formatCurrent(double? value) {
    if (value == null) return '—';
    final magnitude = value.abs();
    if (magnitude >= 1.0) return '${value.toStringAsFixed(4)} A';
    if (magnitude >= 1e-3) return '${(value * 1e3).toStringAsFixed(3)} mA';
    return '${(value * 1e6).toStringAsFixed(3)} µA';
  }

  String _unitForParameter(String key) {
    switch (key) {
      case 'delayNs':
        return 'ns';
      case 'dutyPercent':
        return '%';
      case 'ohms':
      case 'maxOhms':
      case 'r0':
      case 'referenceOhms':
      case 'motionalResistance':
      case 'coilResistance':
      case 'contactResistance':
      case 'openResistance':
      case 'armatureResistance':
      case 'equivalentResistance':
      case 'internalResistance':
      case 'polarizationResistance':
      case 'outputResistance':
      case 'inputResistance':
      case 'feedbackResistance':
      case 'loadResistance':
      case 'bridgeResistance':
      case 'shuntResistance':
      case 'leakageResistance':
      case 'holdResistance':
      case 'windingResistance':
      case 'dcLeakResistance':
      case 'dcInputResistance':
      case 'dcFeedbackResistance':
      case 'onResistance':
      case 'offResistance':
      case 'referenceResistance':
      case 'forwardResistance':
      case 'reverseResistance':
      case 'transresistance':
        return 'Ω';
      case 'farads':
      case 'motionalCapacitance':
      case 'shuntCapacitance':
        return 'F';
      case 'henries':
      case 'motionalInductance':
      case 'l1':
      case 'l2':
        return 'H';
      case 'volts':
      case 'rmsVolts':
      case 'breakdownVoltage':
      case 'vth':
      case 'thresholdMagnitude':
      case 'peakVoltage':
      case 'breakoverVoltage':
      case 'outputVoltage':
      case 'supplyVoltage':
      case 'outputLow':
      case 'outputHigh':
      case 'offsetVoltage':
      case 'generatedVoltage':
      case 'voltage':
      case 'openCircuitVoltage':
      case 'referenceVoltage':
      case 'heldVoltage':
      case 'clampVoltage':
        return 'V';
      case 'amps':
      case 'rmsAmps':
      case 'photocurrent':
      case 'peakCurrent':
      case 'referenceCurrent':
      case 'idss':
        return 'A';
      case 'frequencyHz':
        return 'Hz';
      case 'period':
      case 'pulseWidth':
      case 'delay':
      case 'riseTime':
      case 'fallTime':
        return 's';
      case 'temperatureK':
      case 'referenceTemperatureK':
        return 'K';
      case 'lux':
      case 'referenceLux':
        return 'lx';
      case 'gm':
      case 'valleyConductance':
      case 'onConductance':
      case 'offConductance':
        return 'S';
      case 'alpha':
        return '1/K';
      case 'k':
        return 'A/V²';
      case 'position':
      case 'dutyCycle':
      case 'turnsRatio':
      case 'coupling':
      case 'BF':
      case 'BR':
      case 'gain':
      case 'openLoopGain':
      case 'idss':
      case 'phaseDetectorGain':
        return '';
      case 'beta':
        return 'K';
      default:
        return '';
    }
  }

  double _stepForParameter(String key, double value) {
    // Logic parts: integer-valued parameters (delay, input value, modulus,
    // ROM words w0..w15) step by one.
    if (RegExp(r'^w\d+$').hasMatch(key)) return 1;
    switch (key) {
      case 'delayNs':
      case 'value':
      case 'modulus':
        return 1;
      case 'dutyPercent':
        return 5;
      case 'ohms':
      case 'maxOhms':
      case 'r0':
      case 'referenceOhms':
      case 'motionalResistance':
      case 'coilResistance':
      case 'contactResistance':
      case 'openResistance':
      case 'armatureResistance':
      case 'equivalentResistance':
      case 'internalResistance':
      case 'outputResistance':
      case 'inputResistance':
      case 'feedbackResistance':
      case 'loadResistance':
      case 'bridgeResistance':
      case 'shuntResistance':
      case 'leakageResistance':
      case 'holdResistance':
      case 'windingResistance':
      case 'onResistance':
      case 'offResistance':
      case 'referenceResistance':
        return value.abs() >= 100 ? 10 : 1;
      case 'farads':
      case 'motionalCapacitance':
      case 'shuntCapacitance':
        return 1e-7;
      case 'henries':
      case 'motionalInductance':
      case 'l1':
      case 'l2':
        return 1e-4;
      case 'volts':
      case 'rmsVolts':
      case 'breakdownVoltage':
      case 'vth':
      case 'thresholdMagnitude':
      case 'peakVoltage':
      case 'breakoverVoltage':
      case 'outputVoltage':
      case 'supplyVoltage':
      case 'generatedVoltage':
      case 'referenceVoltage':
        return 0.1;
      case 'amps':
      case 'rmsAmps':
      case 'photocurrent':
      case 'peakCurrent':
        return 1e-3;
      case 'frequencyHz':
        return 1;
      case 'position':
      case 'dutyCycle':
      case 'coupling':
        return 0.05;
      case 'BF':
      case 'BR':
      case 'gain':
      case 'openLoopGain':
        return 1;
      default:
        return value.abs() * 0.05 == 0 ? 0.1 : value.abs() * 0.05;
    }
  }

  void _adjustParameter(String key, int direction) {
    final component = widget.component;
    if (component == null) return;
    final current =
        double.tryParse(_paramControllers[key]?.text ?? '') ??
        (component.params[key] as num?)?.toDouble() ??
        0.0;
    var next = current + direction * _stepForParameter(key, current);
    if (const {'position', 'dutyCycle', 'coupling'}.contains(key)) {
      next = next.clamp(0.0, 1.0).toDouble();
    }
    if (const {
          'ohms',
          'maxOhms',
          'r0',
          'referenceOhms',
          'farads',
          'henries',
          'motionalResistance',
          'motionalInductance',
          'motionalCapacitance',
          'beta',
          'temperatureK',
          'lux',
          'frequencyHz',
          'period',
          'pulseWidth',
          'coilResistance',
          'contactResistance',
          'openResistance',
          'armatureResistance',
          'equivalentResistance',
          'internalResistance',
          'outputResistance',
          'inputResistance',
          'feedbackResistance',
          'loadResistance',
          'bridgeResistance',
          'shuntResistance',
          'leakageResistance',
          'holdResistance',
          'windingResistance',
          'onResistance',
          'offResistance',
          'referenceResistance',
          'turnsRatio',
          'breakdownVoltage',
          'peakCurrent',
          'peakVoltage',
          'breakoverVoltage',
        }.contains(key) &&
        next <= 0) {
      next = _stepForParameter(key, current);
    }
    _paramControllers[key]?.text = _formatValue(next);
    _commitParam(key, _paramControllers[key]!.text);
  }

  Widget _buildLedColorPicker(PlacedComponent component) {
    const colors = <Color>[
      Color(0xFFFF3B30),
      Color(0xFFFF9500),
      Color(0xFFFFCC00),
      Color(0xFF34C759),
      Color(0xFF007AFF),
      Color(0xFFFFFFFF),
    ];
    final selected = (component.params['colorIndex'] as num?)?.toInt() ?? 0;
    return Wrap(
      spacing: 10,
      children: [
        for (var index = 0; index < colors.length; index++)
          InkWell(
            onTap: () => widget.board.setComponentParam(
              component.id,
              'colorIndex',
              index.toDouble(),
            ),
            borderRadius: BorderRadius.circular(20),
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: colors[index],
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected == index
                      ? ComponentPropertiesPanel._accent
                      : ComponentPropertiesPanel._border,
                  width: selected == index ? 3 : 1,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildControlSourcePicker(PlacedComponent component) {
    final candidates = widget.board.components.values.where((candidate) {
      if (candidate.id == component.id) return false;
      return const {
        'voltageSource',
        'acVoltageSource',
        'sinusoidalVoltageSource',
        'pulseVoltageSource',
        'squareWaveVoltageSource',
        'triangleWaveSource',
        'sawtoothWaveSource',
      }.contains(candidate.def.engineType);
    }).toList()..sort((a, b) => a.label.compareTo(b.label));
    final current = component.params['controlLabel'] as String? ?? '';
    return DropdownButtonFormField<String>(
      value: candidates.any((candidate) => candidate.label == current)
          ? current
          : null,
      decoration: const InputDecoration(
        filled: true,
        fillColor: ComponentPropertiesPanel._panel2,
        border: OutlineInputBorder(),
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      hint: Text(
        candidates.isEmpty
            ? 'Add a voltage source first'
            : 'Select controlling source',
      ),
      items: candidates
          .map(
            (candidate) => DropdownMenuItem<String>(
              value: candidate.label,
              child: Text(candidate.label),
            ),
          )
          .toList(),
      onChanged: candidates.isEmpty
          ? null
          : (value) {
              if (value != null) {
                widget.board.setComponentParamValue(
                  component.id,
                  'controlLabel',
                  value,
                );
              }
            },
    );
  }

  Widget _buildWirePanel() {
    final wire = widget.wire!;

    return ClipRRect(
      borderRadius: const BorderRadius.only(
        topLeft: Radius.circular(20),
        topRight: Radius.circular(20),
      ),
      child: Material(
        color: ComponentPropertiesPanel._panel,
        elevation: 12,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: ComponentPropertiesPanel._border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),

                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Wire',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          color: ComponentPropertiesPanel._text,
                        ),
                      ),
                    ),

                    IconButton(
                      icon: const Icon(
                        Icons.delete_outline,
                        color: ComponentPropertiesPanel._danger,
                      ),
                      tooltip: 'Delete wire',
                      onPressed: widget.onDelete,
                    ),

                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: ComponentPropertiesPanel._textDim,
                      ),
                      tooltip: 'Close',
                      onPressed: widget.onClose,
                    ),
                  ],
                ),

                const SizedBox(height: 8),

                Text(
                  '${wire.id}  •  '
                  '${wire.fromRef.componentId} Pin ${wire.fromRef.pinIndex + 1}'
                  '  →  '
                  '${wire.toRef.componentId} Pin ${wire.toRef.pinIndex + 1}',
                  style: const TextStyle(
                    color: ComponentPropertiesPanel._textDim,
                    fontSize: 12,
                    fontFamily: 'monospace',
                  ),
                ),

                const SizedBox(height: 12),

                _MeasurementLine(
                  label: 'Current',
                  value: _formatCurrent(
                    widget.sim?.currentThroughWire(wire.id),
                  ),
                ),

                const SizedBox(height: 12),

                const Text(
                  'Select Delete to remove this connection.',
                  style: TextStyle(
                    color: ComponentPropertiesPanel._textDim,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final component = widget.component;

    if (component == null) {
      return _buildWirePanel();
    }

    return ClipRRect(
      borderRadius: const BorderRadius.only(
        topLeft: Radius.circular(20),
        topRight: Radius.circular(20),
      ),
      child: Material(
        color: ComponentPropertiesPanel._panel,
        elevation: 12,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Drag handle
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: ComponentPropertiesPanel._border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),

                // Header
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        component.def.type,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          color: ComponentPropertiesPanel._text,
                        ),
                      ),
                    ),

                    IconButton(
                      icon: const Icon(
                        Icons.rotate_90_degrees_cw,
                        color: ComponentPropertiesPanel._accent,
                      ),
                      tooltip: 'Rotate 90°',
                      onPressed: widget.onRotate,
                    ),

                    IconButton(
                      icon: const Icon(
                        Icons.delete_outline,
                        color: ComponentPropertiesPanel._danger,
                      ),
                      tooltip: 'Delete',
                      onPressed: widget.onDelete,
                    ),

                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: ComponentPropertiesPanel._textDim,
                      ),
                      tooltip: 'Close',
                      onPressed: widget.onClose,
                    ),
                  ],
                ),

                const SizedBox(height: 12),

                // Label
                const _FieldLabel('Label'),
                const SizedBox(height: 4),

                _PanelTextField(
                  controller: _labelController,
                  keyboardType: TextInputType.text,
                  onSubmitted: _commitLabel,
                ),

                const SizedBox(height: 12),
                // Analog parts show voltage and current; logic parts show
                // the level on each of their pins instead.
                if (widget.sim?.isDigital == true)
                  _StateBlock(
                    label: 'Pin levels',
                    value: widget.sim?.stateText(component) ?? '—',
                  )
                else ...[
                  _MeasurementLine(
                    label: 'Voltage drop',
                    value: _formatVoltage(
                      widget.sim?.voltageAcrossComponent(component),
                    ),
                  ),
                  _MeasurementLine(
                    label: 'Current',
                    value: _formatCurrent(
                      widget.sim?.currentThroughComponent(component),
                    ),
                  ),
                ],

                // Parameters
                if (component.params.isNotEmpty) ...[
                  const SizedBox(height: 14),

                  for (final key in component.params.keys.where(
                    (k) => !_isHiddenParam(component, k),
                  )) ...[
                    _FieldLabel(key),
                    const SizedBox(height: 4),

                    if (key == 'colorIndex' && component.def.type == 'LED')
                      _buildLedColorPicker(component)
                    else if (key == 'controlLabel')
                      _buildControlSourcePicker(component)
                    else if (component.params[key] is bool)
                      Switch.adaptive(
                        value: component.params[key] == true,
                        onChanged: (value) => widget.board
                            .setComponentParamValue(component.id, key, value),
                        activeColor: ComponentPropertiesPanel._accent,
                      )
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: _PanelTextField(
                              controller: _paramControllers[key]!,
                              suffix: _unitForParameter(key),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                    signed: true,
                                  ),
                              onSubmitted: (value) => _commitParam(key, value),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                height: 24,
                                width: 28,
                                child: IconButton(
                                  padding: EdgeInsets.zero,
                                  iconSize: 17,
                                  tooltip: 'Increase',
                                  onPressed: () => _adjustParameter(key, 1),
                                  icon: const Icon(Icons.add),
                                ),
                              ),
                              SizedBox(
                                height: 24,
                                width: 28,
                                child: IconButton(
                                  padding: EdgeInsets.zero,
                                  iconSize: 17,
                                  tooltip: 'Decrease',
                                  onPressed: () => _adjustParameter(key, -1),
                                  icon: const Icon(Icons.remove),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),

                    const SizedBox(height: 10),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Label above a value that may be long (wraps instead of overflowing).
class _StateBlock extends StatelessWidget {
  const _StateBlock({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: ComponentPropertiesPanel._textDim,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          softWrap: true,
          style: const TextStyle(
            color: ComponentPropertiesPanel._text,
            fontSize: 12,
            fontFamily: 'monospace',
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

class _MeasurementLine extends StatelessWidget {
  const _MeasurementLine({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              color: ComponentPropertiesPanel._textDim,
              fontSize: 12,
            ),
          ),
        ),
        Text(
          value,
          style: const TextStyle(
            color: ComponentPropertiesPanel._text,
            fontSize: 12,
            fontFamily: 'monospace',
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
        color: ComponentPropertiesPanel._textDim,
      ),
    );
  }
}

class _PanelTextField extends StatelessWidget {
  const _PanelTextField({
    required this.controller,
    required this.keyboardType,
    required this.onSubmitted,
    this.suffix = '',
  });

  final TextEditingController controller;
  final TextInputType keyboardType;
  final ValueChanged<String> onSubmitted;
  final String suffix;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      style: const TextStyle(
        color: ComponentPropertiesPanel._text,
        fontFamily: 'monospace',
        fontSize: 14,
      ),
      decoration: InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        filled: true,
        fillColor: ComponentPropertiesPanel._panel2,
        suffixText: suffix.isEmpty ? null : suffix,
        suffixStyle: const TextStyle(
          color: ComponentPropertiesPanel._textDim,
          fontSize: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: ComponentPropertiesPanel._border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: ComponentPropertiesPanel._border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: ComponentPropertiesPanel._accent),
        ),
      ),
      onSubmitted: onSubmitted,
      onTapOutside: (_) => FocusScope.of(context).unfocus(),
      onEditingComplete: () => FocusScope.of(context).unfocus(),
    );
  }
}
