import 'package:flutter/material.dart';
import 'circuit_model.dart';

/// Bottom-sliding panel for editing a selected component's parameters
/// and label.
class ComponentPropertiesPanel extends StatefulWidget {
  const ComponentPropertiesPanel({
    super.key,
    required this.board,
    required this.component,
    required this.onClose,
    required this.onDelete,
  });

  final CircuitBoard board;
  final PlacedComponent component;
  final VoidCallback onClose;
  final VoidCallback onDelete;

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

class _ComponentPropertiesPanelState
    extends State<ComponentPropertiesPanel> {
  late final TextEditingController _labelController;
  late final Map<String, TextEditingController> _paramControllers;

  @override
  void initState() {
    super.initState();

    _labelController = TextEditingController(
      text: widget.component.label,
    );

    _paramControllers = {
      for (final entry in widget.component.params.entries)
        entry.key: TextEditingController(
          text: _formatValue(entry.value),
        ),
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

  String _formatValue(double value) => value.toString();

  void _commitLabel(String value) {
    final trimmed = value.trim();

    if (trimmed.isEmpty) {
      _labelController.text = widget.component.label;
      return;
    }

    widget.board.renameComponent(
      widget.component.id,
      trimmed,
    );
  }

  void _commitParam(String key, String value) {
    final parsed = double.tryParse(value.trim());

    if (parsed == null) {
      _paramControllers[key]!.text = _formatValue(
        widget.component.params[key] ?? 0,
      );
      return;
    }

    widget.board.setComponentParam(
      widget.component.id,
      key,
      parsed,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      elevation: 16,
      child: Container(
        decoration: const BoxDecoration(
          color: ComponentPropertiesPanel._panel,

          // Top border + rounded top corners.
          border: Border(
            top: BorderSide(
              color: ComponentPropertiesPanel._border,
              width: 1,
            ),
          ),

          borderRadius: BorderRadius.vertical(
            top: Radius.circular(18),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              20,
              10,
              20,
              20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Drag handle.
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    margin: const EdgeInsets.only(
                      bottom: 16,
                      top: 2,
                    ),
                    decoration: BoxDecoration(
                      color: ComponentPropertiesPanel._border,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),

                // Header.
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Component',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.5,
                              color: ComponentPropertiesPanel._textDim,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            widget.component.def.type,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: ComponentPropertiesPanel._text,
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Delete button.
                    _PanelIconButton(
                      icon: Icons.delete_outline,
                      color: ComponentPropertiesPanel._danger,
                      tooltip: 'Delete component',
                      onPressed: widget.onDelete,
                    ),

                    const SizedBox(width: 4),

                    // Close button.
                    _PanelIconButton(
                      icon: Icons.close,
                      color: ComponentPropertiesPanel._textDim,
                      tooltip: 'Close',
                      onPressed: widget.onClose,
                    ),
                  ],
                ),

                const SizedBox(height: 20),

                // Label section.
                const _FieldLabel('LABEL'),
                const SizedBox(height: 6),

                _PanelTextField(
                  controller: _labelController,
                  keyboardType: TextInputType.text,
                  onSubmitted: _commitLabel,
                ),

                // Parameters.
                if (widget.component.params.isNotEmpty) ...[
                  const SizedBox(height: 20),

                  Row(
                    children: [
                      const _FieldLabel('PARAMETERS'),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          height: 1,
                          color: ComponentPropertiesPanel._border,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 12),

                  for (final key in widget.component.params.keys) ...[
                    _FieldLabel(key),
                    const SizedBox(height: 6),

                    _PanelTextField(
                      controller: _paramControllers[key]!,
                      keyboardType:
                          const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      onSubmitted: (value) =>
                          _commitParam(key, value),
                    ),

                    const SizedBox(height: 12),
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
        fontSize: 10,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
        color: ComponentPropertiesPanel._textDim,
      ),
    );
  }
}

class _PanelIconButton extends StatelessWidget {
  const _PanelIconButton({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: ComponentPropertiesPanel._panel2,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onPressed,
          child: SizedBox(
            width: 38,
            height: 38,
            child: Icon(
              icon,
              size: 20,
              color: color,
            ),
          ),
        ),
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
      cursorColor: ComponentPropertiesPanel._accent,
      decoration: InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 13,
          vertical: 12,
        ),
        filled: true,
        fillColor: ComponentPropertiesPanel._panel2,

        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(
            color: ComponentPropertiesPanel._border,
          ),
        ),

        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(
            color: ComponentPropertiesPanel._border,
          ),
        ),

        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(
            color: ComponentPropertiesPanel._accent,
            width: 1.2,
          ),
        ),
      ),
      onSubmitted: onSubmitted,
      onTapOutside: (_) {
        FocusScope.of(context).unfocus();
      },
      onEditingComplete: () {
        FocusScope.of(context).unfocus();
      },
    );
  }
}

