import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../canvas_info.dart';
import '../circuit_model.dart';
import '../sim_view.dart';

// The desktop window of VoltSim, laid out like VS Code:
//
//   +----------------------------------------------------------+
//   | title bar: logo, menus, circuit name, layout buttons      |
//   +--+----------+----------------------------+---------------+
//   |  | side bar | editor tabs + toolbar      |  AI chat      |
//   |A |  Parts   | canvas (+ properties)      |  (right)      |
//   |c |  or      +----------------------------+               |
//   |t |  Settings| bottom panel: OSCILLOSCOPE |               |
//   +--+----------+----------------------------+---------------+
//   | status bar                                                |
//   +----------------------------------------------------------+
//
// This file is only the frame. VoltSimScreen passes in the real content
// (canvas, parts, scope, chat), so phone and desktop share one codebase.

const Color kWbBg = Color(0xFF11151C);
const Color kWbPanel = Color(0xFF1A1F29);
const Color kWbBorder = Color(0xFF2E3746);
const Color kWbText = Color(0xFFE7ECF2);
const Color kWbDim = Color(0xFF7C8798);
const Color kWbAccent = Color(0xFF5B93FF);
const Color kWbGreen = Color(0xFF46F0A0);
const Color kWbStatus = Color(0xFF1E4FD8);

enum WbSide { parts, settings }

enum WbBottom { scope, readouts, logic, problems }

/// Which panels are open and how big. One shared object, so the analog and
/// digital simulators (two screens) keep the same layout.
class WorkbenchLayout extends ChangeNotifier {
  WorkbenchLayout._();
  static final WorkbenchLayout instance = WorkbenchLayout._();

  bool sidebarOpen = true;
  WbSide side = WbSide.parts;
  double sidebarWidth = 300;

  bool bottomOpen = true;
  WbBottom bottom = WbBottom.scope;
  double bottomHeight = 280;

  bool chatOpen = false;
  bool chatEverOpened = false;
  double chatWidth = 380;

  void toggleSidebar() {
    sidebarOpen = !sidebarOpen;
    notifyListeners();
  }

  /// Activity-bar click: show [s], or hide the side bar if it is showing.
  void toggleSide(WbSide s) {
    if (sidebarOpen && side == s) {
      sidebarOpen = false;
    } else {
      side = s;
      sidebarOpen = true;
    }
    notifyListeners();
  }

  void openSide(WbSide s) {
    side = s;
    sidebarOpen = true;
    notifyListeners();
  }

  void toggleBottom() {
    bottomOpen = !bottomOpen;
    notifyListeners();
  }

  void showBottom(WbBottom b) {
    bottom = b;
    bottomOpen = true;
    notifyListeners();
  }

  void toggleChat() {
    chatOpen = !chatOpen;
    if (chatOpen) chatEverOpened = true;
    notifyListeners();
  }

  void setSidebarWidth(double w) {
    sidebarWidth = w.clamp(220.0, 520.0).toDouble();
    notifyListeners();
  }

  void setBottomHeight(double h) {
    bottomHeight = h.clamp(120.0, 900.0).toDouble();
    notifyListeners();
  }

  void setChatWidth(double w) {
    chatWidth = w.clamp(300.0, 700.0).toDouble();
    notifyListeners();
  }
}

class WbMenuItem {
  const WbMenuItem(this.label, {this.onTap, this.shortcut, this.checked});
  const WbMenuItem.divider()
    : label = '',
      onTap = null,
      shortcut = null,
      checked = null;

  final String label;
  final VoidCallback? onTap;
  final String? shortcut;

  /// Non-null: shows a tick when true.
  final bool? checked;

  bool get isDivider => label.isEmpty;
}

class WbMenu {
  const WbMenu(this.label, this.items);
  final String label;
  final List<WbMenuItem> items;
}

class Workbench extends StatelessWidget {
  const Workbench({
    super.key,
    required this.sim,
    required this.board,
    required this.info,
    required this.title,
    required this.menus,
    required this.editor,
    required this.partsView,
    required this.settingsView,
    required this.chatBuilder,
    required this.scopeView,
    required this.readoutsView,
    required this.logicView,
    required this.onSwitchSimulator,
    required this.onRun,
    required this.onReset,
    required this.onStep,
    required this.onUndo,
    required this.onRedo,
    required this.onDuplicate,
    required this.onClear,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onFit,
  });

  final SimView sim;
  final CircuitBoard board;
  final CanvasInfo info;
  final String title;
  final List<WbMenu> Function() menus;

  /// Canvas with its overlays.
  final Widget editor;
  final Widget partsView;
  final Widget settingsView;

  /// Built the first time the chat is opened (so nothing loads before).
  final Widget Function() chatBuilder;

  /// Analog only.
  final Widget? scopeView;
  final Widget? readoutsView;

  /// Digital only.
  final Widget? logicView;

  final VoidCallback? onSwitchSimulator;
  final VoidCallback onRun;
  final VoidCallback onReset;
  final VoidCallback? onStep;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onDuplicate;
  final VoidCallback onClear;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) {
    final layout = WorkbenchLayout.instance;
    return ColoredBox(
      color: kWbBg,
      child: ListenableBuilder(
        listenable: layout,
        builder: (context, _) {
          return Column(
            children: [
              _TitleBar(title: title, menus: menus(), layout: layout),
              const Divider(height: 1, thickness: 1, color: kWbBorder),
              Expanded(
                child: Row(
                  children: [
                    _ActivityBar(layout: layout),
                    if (layout.sidebarOpen) ...[
                      SizedBox(
                        width: layout.sidebarWidth,
                        child: _SideBar(
                          layout: layout,
                          partsView: partsView,
                          settingsView: settingsView,
                        ),
                      ),
                      _Splitter(
                        axis: Axis.horizontal,
                        onDrag: (d) =>
                            layout.setSidebarWidth(layout.sidebarWidth + d),
                      ),
                    ] else
                      const VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: kWbBorder,
                      ),
                    Expanded(child: _EditorColumn(wb: this, layout: layout)),
                    if (layout.chatOpen) ...[
                      _Splitter(
                        axis: Axis.horizontal,
                        onDrag: (d) =>
                            layout.setChatWidth(layout.chatWidth - d),
                      ),
                    ],
                    if (layout.chatEverOpened)
                      Offstage(
                        key: const ValueKey('wb-chat'),
                        offstage: !layout.chatOpen,
                        child: SizedBox(
                          width: layout.chatWidth,
                          child: Material(
                            color: kWbPanel,
                            child: chatBuilder(),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              _StatusBar(sim: sim, info: info, onSwitch: onSwitchSimulator),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------
// title bar
// ---------------------------------------------------------------------

class _TitleBar extends StatelessWidget {
  const _TitleBar({
    required this.title,
    required this.menus,
    required this.layout,
  });

  final String title;
  final List<WbMenu> menus;
  final WorkbenchLayout layout;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 38,
      color: kWbPanel,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          const Icon(Icons.bolt_rounded, size: 20, color: kWbGreen),
          const SizedBox(width: 6),
          const Text(
            'VoltSim',
            style: TextStyle(
              color: kWbText,
              fontWeight: FontWeight.w800,
              fontSize: 13,
            ),
          ),
          const SizedBox(width: 10),
          MenuBar(
            style: const MenuStyle(
              backgroundColor: WidgetStatePropertyAll(kWbPanel),
              elevation: WidgetStatePropertyAll(0),
              padding: WidgetStatePropertyAll(EdgeInsets.zero),
              minimumSize: WidgetStatePropertyAll(Size(0, 30)),
            ),
            children: [
              for (final m in menus)
                SubmenuButton(
                  style: const ButtonStyle(
                    foregroundColor: WidgetStatePropertyAll(kWbText),
                    padding: WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 10),
                    ),
                    minimumSize: WidgetStatePropertyAll(Size(0, 28)),
                  ),
                  menuChildren: [
                    for (final item in m.items)
                      if (item.isDivider)
                        const Divider(height: 8, thickness: 1)
                      else
                        MenuItemButton(
                          onPressed: item.onTap,
                          leadingIcon: SizedBox(
                            width: 18,
                            child: item.checked == true
                                ? const Icon(Icons.check, size: 16)
                                : null,
                          ),
                          trailingIcon: item.shortcut == null
                              ? null
                              : Padding(
                                  padding: const EdgeInsets.only(left: 28),
                                  child: Text(
                                    item.shortcut!,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: kWbDim,
                                    ),
                                  ),
                                ),
                          child: Text(item.label),
                        ),
                  ],
                  child: Text(m.label, style: const TextStyle(fontSize: 13)),
                ),
            ],
          ),
          Expanded(
            child: Center(
              child: Container(
                constraints: const BoxConstraints(maxWidth: 420),
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: kWbBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: kWbBorder),
                ),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: kWbDim, fontSize: 12.5),
                ),
              ),
            ),
          ),
          _LayoutToggle(
            icon: Icons.vertical_split_outlined,
            tooltip: 'Toggle side bar (Ctrl+B)',
            on: layout.sidebarOpen,
            onTap: layout.toggleSidebar,
          ),
          _LayoutToggle(
            icon: Icons.horizontal_split_outlined,
            tooltip: 'Toggle oscilloscope panel (Ctrl+J)',
            on: layout.bottomOpen,
            onTap: layout.toggleBottom,
          ),
          _LayoutToggle(
            icon: Icons.auto_awesome_outlined,
            tooltip: 'Toggle AI chat (Ctrl+Alt+B)',
            on: layout.chatOpen,
            onTap: layout.toggleChat,
          ),
        ],
      ),
    );
  }
}

class _LayoutToggle extends StatelessWidget {
  const _LayoutToggle({
    required this.icon,
    required this.tooltip,
    required this.on,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: 18, color: on ? kWbText : kWbDim),
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 32, height: 30),
      padding: EdgeInsets.zero,
      onPressed: onTap,
    );
  }
}

// ---------------------------------------------------------------------
// activity bar (icon rail)
// ---------------------------------------------------------------------

class _ActivityBar extends StatelessWidget {
  const _ActivityBar({required this.layout});
  final WorkbenchLayout layout;

  Widget _item(
    IconData icon,
    String tip,
    bool active,
    VoidCallback onTap,
  ) {
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: active ? kWbAccent : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Icon(icon, size: 24, color: active ? kWbText : kWbDim),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 48,
      color: kWbPanel,
      child: Column(
        children: [
          _item(
            Icons.extension_outlined,
            'Parts',
            layout.sidebarOpen && layout.side == WbSide.parts,
            () => layout.toggleSide(WbSide.parts),
          ),
          _item(
            Icons.folder_open_outlined,
            'Circuits and settings',
            layout.sidebarOpen && layout.side == WbSide.settings,
            () => layout.toggleSide(WbSide.settings),
          ),
          _item(
            Icons.auto_awesome_outlined,
            'AI assistant',
            layout.chatOpen,
            layout.toggleChat,
          ),
          const Spacer(),
        ],
      ),
    );
  }
}

class _SideBar extends StatelessWidget {
  const _SideBar({
    required this.layout,
    required this.partsView,
    required this.settingsView,
  });

  final WorkbenchLayout layout;
  final Widget partsView;
  final Widget settingsView;

  @override
  Widget build(BuildContext context) {
    final parts = layout.side == WbSide.parts;
    return Material(
      color: kWbPanel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
            child: Text(
              parts ? 'PARTS' : 'CIRCUITS AND SETTINGS',
              style: const TextStyle(
                color: kWbDim,
                fontSize: 11,
                letterSpacing: 0.8,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: parts ? 0 : 1,
              children: [partsView, settingsView],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------
// resize handle
// ---------------------------------------------------------------------

class _Splitter extends StatelessWidget {
  const _Splitter({required this.axis, required this.onDrag});

  /// [Axis.horizontal]: a thin vertical bar you drag left and right.
  /// [Axis.vertical]: a thin horizontal bar you drag up and down.
  final Axis axis;
  final ValueChanged<double> onDrag;

  @override
  Widget build(BuildContext context) {
    final horizontal = axis == Axis.horizontal;
    return MouseRegion(
      cursor: horizontal
          ? SystemMouseCursors.resizeColumn
          : SystemMouseCursors.resizeRow,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: horizontal ? (d) => onDrag(d.delta.dx) : null,
        onVerticalDragUpdate: horizontal ? null : (d) => onDrag(d.delta.dy),
        child: SizedBox(
          width: horizontal ? 5 : null,
          height: horizontal ? null : 5,
          child: Center(
            child: Container(
              width: horizontal ? 1 : null,
              height: horizontal ? null : 1,
              color: kWbBorder,
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------
// editor: tabs, toolbar, canvas, bottom panel (oscilloscope)
// ---------------------------------------------------------------------

class _EditorColumn extends StatelessWidget {
  const _EditorColumn({required this.wb, required this.layout});
  final Workbench wb;
  final WorkbenchLayout layout;

  @override
  Widget build(BuildContext context) {
    final digital = wb.sim.isDigital;
    final tabs = digital
        ? const [WbBottom.logic, WbBottom.problems]
        : const [WbBottom.scope, WbBottom.readouts, WbBottom.problems];
    final current = tabs.contains(layout.bottom) ? layout.bottom : tabs.first;

    return Column(
      children: [
        _EditorTabs(digital: digital, onSwitch: wb.onSwitchSimulator),
        _Toolbar(wb: wb),
        const Divider(height: 1, thickness: 1, color: kWbBorder),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final maxBottom = (box.maxHeight - 160).clamp(0.0, 900.0);
              final h = layout.bottomHeight.clamp(0.0, maxBottom).toDouble();
              return Column(
                children: [
                  Expanded(child: wb.editor),
                  if (layout.bottomOpen && h >= 80) ...[
                    _Splitter(
                      axis: Axis.vertical,
                      onDrag: (d) => layout.setBottomHeight(h - d),
                    ),
                    SizedBox(
                      height: h,
                      child: _BottomPanel(
                        wb: wb,
                        layout: layout,
                        tabs: tabs,
                        current: current,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _EditorTabs extends StatelessWidget {
  const _EditorTabs({required this.digital, required this.onSwitch});
  final bool digital;
  final VoidCallback? onSwitch;

  Widget _tab(IconData icon, String label, bool active, VoidCallback? onTap) {
    return InkWell(
      onTap: active ? null : onTap,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: active ? kWbBg : kWbPanel,
          border: Border(
            top: BorderSide(
              color: active ? kWbAccent : Colors.transparent,
              width: 2,
            ),
            right: const BorderSide(color: kWbBorder),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: active ? kWbGreen : kWbDim),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: active ? kWbText : kWbDim,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 34,
      color: kWbPanel,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _tab(Icons.show_chart, 'Analog circuit', !digital, onSwitch),
          _tab(Icons.memory, 'Digital circuit', digital, onSwitch),
        ],
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.wb});
  final Workbench wb;

  Widget _btn(
    IconData icon,
    String tip,
    VoidCallback? onTap, {
    Color color = kWbText,
  }) {
    return IconButton(
      tooltip: tip,
      icon: Icon(icon, size: 20, color: onTap == null ? kWbBorder : color),
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 34, height: 32),
      padding: EdgeInsets.zero,
      onPressed: onTap,
    );
  }

  Widget _sep() => Container(
    width: 1,
    height: 18,
    margin: const EdgeInsets.symmetric(horizontal: 6),
    color: kWbBorder,
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([wb.sim, wb.board]),
      builder: (context, _) {
        final running = wb.sim.running;
        return Container(
          height: 38,
          color: kWbBg,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              _btn(
                running ? Icons.pause_rounded : Icons.play_arrow_rounded,
                running ? 'Pause (F5)' : 'Run (F5)',
                wb.onRun,
                color: running ? kWbGreen : kWbText,
              ),
              _btn(Icons.replay_rounded, 'Reset', wb.onReset),
              if (wb.sim.supportsStepping)
                _btn(Icons.skip_next_rounded, 'Step', wb.onStep),
              _sep(),
              _btn(
                Icons.undo_rounded,
                'Undo (Ctrl+Z)',
                wb.board.canUndo ? wb.onUndo : null,
              ),
              _btn(
                Icons.redo_rounded,
                'Redo (Ctrl+Y)',
                wb.board.canRedo ? wb.onRedo : null,
              ),
              _sep(),
              _btn(
                Icons.control_point_duplicate,
                'Duplicate (Ctrl+D)',
                wb.onDuplicate,
              ),
              _btn(
                Icons.delete_sweep_outlined,
                'Clear circuit',
                wb.onClear,
                color: const Color(0xFFFF6B6B),
              ),
              const Spacer(),
              _btn(Icons.zoom_out, 'Zoom out (Ctrl -)', wb.onZoomOut),
              _btn(Icons.zoom_in, 'Zoom in (Ctrl +)', wb.onZoomIn),
              _btn(Icons.fit_screen_outlined, 'Fit circuit (Ctrl 0)', wb.onFit),
            ],
          ),
        );
      },
    );
  }
}

class _BottomPanel extends StatelessWidget {
  const _BottomPanel({
    required this.wb,
    required this.layout,
    required this.tabs,
    required this.current,
  });

  final Workbench wb;
  final WorkbenchLayout layout;
  final List<WbBottom> tabs;
  final WbBottom current;

  String _label(WbBottom b, int problems) => switch (b) {
    WbBottom.scope => 'OSCILLOSCOPE',
    WbBottom.readouts => 'READOUTS',
    WbBottom.logic => 'LOGIC ANALYZER',
    WbBottom.problems => problems > 0 ? 'PROBLEMS ($problems)' : 'PROBLEMS',
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: wb.sim,
      builder: (context, _) {
        final problems =
            wb.sim.errors.length + (wb.sim.engineError == null ? 0 : 1);
        Widget body(WbBottom b) => switch (b) {
          WbBottom.scope => wb.scopeView ?? const SizedBox.shrink(),
          WbBottom.readouts => wb.readoutsView ?? const SizedBox.shrink(),
          WbBottom.logic => wb.logicView ?? const SizedBox.shrink(),
          WbBottom.problems => _ProblemsView(sim: wb.sim),
        };
        return Material(
          color: kWbBg,
          child: Column(
            children: [
              Container(
                height: 32,
                padding: const EdgeInsets.only(left: 8, right: 4),
                child: Row(
                  children: [
                    for (final t in tabs)
                      InkWell(
                        onTap: () => layout.showBottom(t),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: t == current
                                    ? kWbAccent
                                    : Colors.transparent,
                                width: 1.5,
                              ),
                            ),
                          ),
                          child: Text(
                            _label(t, problems),
                            style: TextStyle(
                              fontSize: 11.5,
                              letterSpacing: 0.4,
                              fontWeight: FontWeight.w600,
                              color: t == current ? kWbText : kWbDim,
                            ),
                          ),
                        ),
                      ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Close panel (Ctrl+J)',
                      icon: const Icon(Icons.close, size: 16, color: kWbDim),
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 28,
                        height: 28,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: layout.toggleBottom,
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, thickness: 1, color: kWbBorder),
              Expanded(
                child: IndexedStack(
                  index: tabs.indexOf(current),
                  children: [for (final t in tabs) body(t)],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ProblemsView extends StatelessWidget {
  const _ProblemsView({required this.sim});
  final SimView sim;

  @override
  Widget build(BuildContext context) {
    final items = <(IconData, Color, String)>[
      for (final e in sim.errors)
        (Icons.warning_amber_rounded, const Color(0xFFFFB454), e),
      if (sim.engineError != null)
        (Icons.error_outline, const Color(0xFFFF6B6B), sim.engineError!),
    ];
    if (items.isEmpty) {
      return const Center(
        child: Text(
          'No problems found in this circuit.',
          style: TextStyle(color: kWbDim, fontSize: 13),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final it in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(it.$1, size: 16, color: it.$2),
                const SizedBox(width: 8),
                Expanded(
                  child: SelectableText(
                    it.$3,
                    style: const TextStyle(color: kWbText, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------
// status bar
// ---------------------------------------------------------------------

class _StatusBar extends StatelessWidget {
  const _StatusBar({
    required this.sim,
    required this.info,
    required this.onSwitch,
  });

  final SimView sim;
  final CanvasInfo info;
  final VoidCallback? onSwitch;

  static String _time(double s) {
    if (s <= 0) return '0 s';
    if (s < 1e-6) return '${(s * 1e9).toStringAsFixed(1)} ns';
    if (s < 1e-3) return '${(s * 1e6).toStringAsFixed(1)} µs';
    if (s < 1) return '${(s * 1e3).toStringAsFixed(2)} ms';
    return '${s.toStringAsFixed(3)} s';
  }

  Widget _item(Widget child, {VoidCallback? onTap, String? tip}) {
    final w = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Center(child: child),
    );
    final tapped = onTap == null ? w : InkWell(onTap: onTap, child: w);
    return tip == null ? tapped : Tooltip(message: tip, child: tapped);
  }

  static const _style = TextStyle(color: Colors.white, fontSize: 12);

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      color: kWbStatus,
      child: Row(
        children: [
          _item(
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.bolt_rounded, size: 14, color: Colors.white),
                const SizedBox(width: 4),
                Text(sim.isDigital ? 'Digital' : 'Analog', style: _style),
              ],
            ),
            onTap: onSwitch,
            tip: 'Switch simulator',
          ),
          ListenableBuilder(
            listenable: sim,
            builder: (context, _) {
              final problems =
                  sim.errors.length + (sim.engineError == null ? 0 : 1);
              final t = sim.snapshot?.simTime ?? 0.0;
              return Row(
                children: [
                  _item(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          sim.running ? Icons.circle : Icons.circle_outlined,
                          size: 10,
                          color: sim.running ? kWbGreen : Colors.white,
                        ),
                        const SizedBox(width: 5),
                        Text(sim.running ? 'Running' : 'Paused', style: _style),
                      ],
                    ),
                  ),
                  _item(Text('t = ${_time(t)}', style: _style)),
                  _item(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          problems > 0
                              ? Icons.warning_amber_rounded
                              : Icons.check_circle_outline,
                          size: 13,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          problems > 0 ? '$problems problem(s)' : 'No problems',
                          style: _style,
                        ),
                      ],
                    ),
                    onTap: () =>
                        WorkbenchLayout.instance.showBottom(WbBottom.problems),
                    tip: 'Show problems',
                  ),
                  if (sim.statusLine.isNotEmpty)
                    _item(Text(sim.statusLine, style: _style)),
                ],
              );
            },
          ),
          const Spacer(),
          ListenableBuilder(
            listenable: info,
            builder: (context, _) {
              final h = info.hover;
              return Row(
                children: [
                  if (info.selection > 0)
                    _item(Text('${info.selection} selected', style: _style)),
                  if (h != null)
                    _item(
                      Text(
                        'x ${h.dx.floor()}, y ${h.dy.floor()}',
                        style: _style,
                      ),
                    ),
                  _item(
                    Text('${(info.zoom * 100).round()}%', style: _style),
                    tip: 'Zoom',
                  ),
                  _item(const Text('Grid: snap', style: _style)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
