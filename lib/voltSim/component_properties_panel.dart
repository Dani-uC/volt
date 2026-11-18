import 'package:material_ui/material_ui.dart';
import 'circuit_model.dart';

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
  }

  @override
  void dispose() {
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

                // Parameters
                if (component.params.isNotEmpty) ...[
                  const SizedBox(height: 14),

                  for (final key in component.params.keys) ...[
                    _FieldLabel(key),
                    const SizedBox(height: 4),

                    _PanelTextField(
                      controller: _paramControllers[key]!,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      onSubmitted: (value) => _commitParam(key, value),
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
  });

  final TextEditingController controller;
  final TextInputType keyboardType;
  final ValueChanged<String> onSubmitted;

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
