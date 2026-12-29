
import 'package:material_ui/material_ui.dart';
import '../mcu/mcu_edit_request.dart';
import 'circuit_model.dart';
import 'component_limits.dart';
import 'sim_view.dart';
import 'unit_prefix.dart';
import 'voltSim_Engine/live_analog.dart' show kLiveAnalogUnits;
import 'voltSim_Engine/live_electromech.dart' show kLiveElectromechUnits;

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
    this.onMirror,
    this.onDial,
    this.onToggleDetails,
    this.detailsShown = false,
    this.onSlide,
    this.docked = false,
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

  /// Non-null for transistors: mirrors the part left-to-right.
  final VoidCallback? onMirror;

  /// Non-null for transistors: shows / hides the operating-point card on the
  /// canvas beside the part.
  final VoidCallback? onToggleDetails;
  final bool detailsShown;

  /// Called with the vertical drag delta while the user drags the handle, so
  /// the host can slide the panel down to reveal the canvas.
  final ValueChanged<double>? onSlide;

  /// Wide screens: the panel fills a side column on the right (no rounded
  /// top, no drag handle) instead of sliding up from the bottom.
  final bool docked;

  /// Close the panel and adjust [key] with the on-canvas dial instead.
  /// [unit] is the parameter's display unit ('' if none).
  final void Function(String key, String unit)? onDial;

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

  /// Chosen SI prefix exponent per prefix-capable parameter (-6 = micro).
  final Map<String, int> _exp = {};

  bool _usesPrefix(String key, Object? value) =>
      value is num && unitTakesPrefix(_unitForParameter(key));

  @override
  void initState() {
    super.initState();

    final component = widget.component;

    _labelController = TextEditingController(text: component?.label ?? '');

    _paramControllers = {};
    if (component != null) {
      for (final entry in component.params.entries) {
        var text = _formatValue(entry.value);
        if (_usesPrefix(entry.key, entry.value)) {
          final v = (entry.value as num).toDouble();
          final e = bestPrefixExp(v);
          _exp[entry.key] = e;
          text = formatMantissa(fromBase(v, e));
        }
        _paramControllers[entry.key] = TextEditingController(text: text);
      }
    }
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

  /// The stored value of [key] as text in the currently chosen prefix.
  String _textFor(String key) {
    final component = widget.component;
    final v = component?.params[key];
    if (v is num && _exp.containsKey(key)) {
      return formatMantissa(fromBase(v.toDouble(), _exp[key]!));
    }
    return _formatValue(v ?? 0);
  }

  void _commitParam(String key, String value) {
    final component = widget.component;
    if (component == null) return;

    final parsed = double.tryParse(value.trim().replaceAll(',', '.'));

    if (parsed == null) {
      _paramControllers[key]!.text = _textFor(key);
      return;
    }

    final base = _exp.containsKey(key) ? toBase(parsed, _exp[key]!) : parsed;
    widget.board.setComponentParam(component.id, key, base);
  }

  /// Switch the prefix of [key]. The number in the box stays exactly as it
  /// is: only its unit changes (4.7 k becomes 4.7 M), and the new value is
  /// stored straight away.
  void _changePrefix(String key, int newExp) {
    final component = widget.component;
    final oldExp = _exp[key];
    if (component == null || oldExp == null || oldExp == newExp) return;
    final controller = _paramControllers[key]!;
    setState(() => _exp[key] = newExp);
    final typed = double.tryParse(controller.text.trim().replaceAll(',', '.'));
    if (typed == null) {
      final stored = (component.params[key] as num?)?.toDouble() ?? 0.0;
      controller.text = formatMantissa(fromBase(stored, newExp));
    } else {
      _commitParam(key, controller.text);
    }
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
    if (key == kBlownKey) return true;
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

  String _formatPower(double? value) {
    if (value == null) return '—';
    final m = value.abs();
    if (m < 1e-12) return '0 W';
    if (m >= 1.0) return '${value.toStringAsFixed(3)} W';
    if (m >= 1e-3) return '${(value * 1e3).toStringAsFixed(3)} mW';
    if (m >= 1e-6) return '${(value * 1e6).toStringAsFixed(3)} µW';
    return '${(value * 1e9).toStringAsFixed(3)} nW';
  }

  String _unitForParameter(String key) {
    switch (key) {
      case 'maxCurrent':
      case 'minCurrent':
        return 'A';
      case 'powerRating':
        return 'W';
      case 'maxVoltage':
        return 'V';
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
      case 'rs':
      case 'rb':
      case 'rc':
      case 're':
        return 'Ω';
      case 'farads':
      case 'motionalCapacitance':
      case 'shuntCapacitance':
      case 'cj0':
      case 'cje':
      case 'cjc':
      case 'cgs':
      case 'cgd':
      case 'cds':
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
      case 'vaf':
      case 'bv':
        return 'V';
      case 'amps':
      case 'rmsAmps':
      case 'photocurrent':
      case 'peakCurrent':
      case 'referenceCurrent':
      case 'idss':
      case 'bodyIs':
        return 'A';
      case 'frequencyHz':
        return 'Hz';
      case 'period':
      case 'pulseWidth':
      case 'delay':
      case 'riseTime':
      case 'fallTime':
      case 'tt':
      case 'tf':
      case 'tr':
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
      case 'gamma':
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
        return kLiveElectromechUnits[key] ?? kLiveAnalogUnits[key] ?? '';
    }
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
        'pwmVoltageSource',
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

  Widget _buildHandle() {
    if (widget.docked) return const SizedBox(height: 10);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: widget.onSlide == null
          ? null
          : (d) => widget.onSlide!(d.delta.dy),
      child: SizedBox(
        height: 30,
        width: double.infinity,
        child: Center(
          child: Container(
            width: 44,
            height: 5,
            decoration: BoxDecoration(
              color: ComponentPropertiesPanel._border,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWirePanel() {
    final wire = widget.wire!;

    return ClipRRect(
      borderRadius: widget.docked
          ? BorderRadius.zero
          : const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
            ),
      child: Material(
        color: ComponentPropertiesPanel._panel,
        elevation: 12,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: widget.docked
                    ? double.infinity
                    : MediaQuery.sizeOf(context).height * 0.7,
              ),
              child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHandle(),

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
      borderRadius: widget.docked
          ? BorderRadius.zero
          : const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
            ),
      child: Material(
        color: ComponentPropertiesPanel._panel,
        elevation: 12,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: widget.docked
                    ? double.infinity
                    : MediaQuery.sizeOf(context).height * 0.7,
              ),
              child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHandle(),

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

                    if (widget.onToggleDetails != null)
                      IconButton(
                        icon: Icon(
                          widget.detailsShown
                              ? Icons.analytics
                              : Icons.analytics_outlined,
                          color: ComponentPropertiesPanel._accent,
                        ),
                        tooltip: widget.detailsShown
                            ? 'Hide transistor details'
                            : 'Show transistor details on canvas',
                        onPressed: widget.onToggleDetails,
                      ),

                    IconButton(
                      icon: const Icon(
                        Icons.rotate_90_degrees_cw,
                        color: ComponentPropertiesPanel._accent,
                      ),
                      tooltip: 'Rotate 90°',
                      onPressed: widget.onRotate,
                    ),

                    if (widget.onMirror != null)
                      IconButton(
                        icon: const Icon(
                          Icons.flip,
                          color: ComponentPropertiesPanel._accent,
                        ),
                        tooltip: 'Flip horizontally',
                        onPressed: widget.onMirror,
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
                if (widget.sim?.isLogicPart(component) == true)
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
                  _MeasurementLine(
                    label: 'Power',
                    value: _formatPower(
                      widget.sim?.powerOfComponent(component),
                    ),
                  ),
                ],

                if (component.def.engineType == 'dgMcu' ||
                    component.def.engineType == 'dgCpu') ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () =>
                          kMcuEditRequests.value = McuEditRequest(component.id),
                      icon: const Icon(Icons.code, size: 18),
                      label: const Text('Edit code'),
                    ),
                  ),
                ],

                if (isBlown(component)) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(
                        Icons.close_rounded,
                        color: Color(0xFFFF5C66),
                        size: 20,
                      ),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text(
                          'This part was destroyed (over its limit).',
                          style: TextStyle(
                            color: Color(0xFFFF5C66),
                            fontSize: 12,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => widget.board.repairComponent(
                          component.id,
                        ),
                        child: const Text('Replace part'),
                      ),
                    ],
                  ),
                ],

                // Parameters
                if (component.params.isNotEmpty) ...[
                  const SizedBox(height: 14),

                  for (final key in component.params.keys.where(
                    (k) =>
                        !_isHiddenParam(component, k) &&
                        // Digital inputs are flipped on the canvas.
                        !(k == 'value' && _isDigitalInput(component)),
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
                              suffix: _exp.containsKey(key)
                                  ? ''
                                  : _unitForParameter(key),
                              suffixWidget: _exp.containsKey(key)
                                  ? _PrefixPicker(
                                      unit: _unitForParameter(key),
                                      exp: _exp[key]!,
                                      onChanged: (e) => _changePrefix(key, e),
                                    )
                                  : null,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                    signed: true,
                                  ),
                              onSubmitted: (value) => _commitParam(key, value),
                            ),
                          ),
                          if (widget.onDial != null &&
                              component.params[key] is num) ...[
                            const SizedBox(width: 4),
                            SizedBox(
                              width: 40,
                              height: 40,
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                iconSize: 24,
                                tooltip: 'Adjust with dial',
                                color: ComponentPropertiesPanel._accent,
                                onPressed: () {
                                  _commitParam(
                                    key,
                                    _paramControllers[key]!.text,
                                  );
                                  widget.onDial!(key, _unitForParameter(key));
                                },
                                icon: const Icon(Icons.tune_rounded),
                              ),
                            ),
                          ],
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
        ),
      ),
    );
  }
}

/// Digital input parts (single toggle, 4-bit input) are flipped with switches
/// instead of a typed value.
bool _isDigitalInput(PlacedComponent c) =>
    c.def.engineType == 'dgToggle' || c.def.engineType == 'dgInput4';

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
    this.suffixWidget,
  });

  final TextEditingController controller;
  final TextInputType keyboardType;
  final ValueChanged<String> onSubmitted;
  final String suffix;
  final Widget? suffixWidget;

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
        suffix: suffixWidget,
        suffixText: suffixWidget != null || suffix.isEmpty ? null : suffix,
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

/// Tap-to-choose SI prefix + unit shown at the right of a value field
/// (pΩ nΩ µΩ mΩ Ω kΩ MΩ GΩ).
class _PrefixPicker extends StatelessWidget {
  const _PrefixPicker({
    required this.unit,
    required this.exp,
    required this.onChanged,
  });

  final String unit;
  final int exp;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      tooltip: 'Unit prefix',
      initialValue: exp,
      color: ComponentPropertiesPanel._panel2,
      position: PopupMenuPosition.under,
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final e in kPrefixExps)
          PopupMenuItem<int>(
            value: e,
            height: 36,
            child: Text(
              '${prefixSymbol(e)}$unit',
              style: TextStyle(
                color: e == exp
                    ? ComponentPropertiesPanel._accent
                    : ComponentPropertiesPanel._text,
                fontFamily: 'monospace',
                fontSize: 14,
              ),
            ),
          ),
      ],
      child: Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: ComponentPropertiesPanel._border,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${prefixSymbol(exp)}$unit',
              style: const TextStyle(
                color: ComponentPropertiesPanel._text,
                fontFamily: 'monospace',
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Icon(
              Icons.arrow_drop_down,
              size: 18,
              color: ComponentPropertiesPanel._textDim,
            ),
          ],
        ),
      ),
    );
  }
}
