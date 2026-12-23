import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import '../voltsim_screen.dart' show SimulatorMode;
import 'package:material_ui/material_ui.dart';

import '../../host/platform.dart' show wbKeys;
import '../canvas_info.dart';
import '../circuit_model.dart';
import '../sim_view.dart';
import 'workspace.dart';
import 'rail_actions.dart';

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

enum WbSide { parts, files, settings, account }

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

  /// Code editor docked to the right of the canvas (Mixed mode).
  bool codeOpen = false;
  double codeWidth = 540;

  void toggleCode() {
    codeOpen = !codeOpen;
    notifyListeners();
  }

  void openCode() {
    if (codeOpen) return;
    codeOpen = true;
    notifyListeners();
  }

  void setCodeWidth(double w) {
    codeWidth = w.clamp(360.0, 1100.0).toDouble();
    notifyListeners();
  }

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

/// Smallest workbench size laid out normally. A smaller window gets scroll
/// bars instead of RenderFlex overflow stripes.
const double kWbMinWidth = 640;
const double kWbMinHeight = 420;

/// The canvas always keeps at least this much width.
const double _kMinCanvasWidth = 320;

/// Panel widths actually used for the current window width. The values in
/// [WorkbenchLayout] are what the person dragged them to; they are kept
/// untouched, so widening the window again restores them.
class _PanelFit {
  const _PanelFit(this.sidebar, this.code, this.chat);
  final double sidebar;
  final double code;
  final double chat;
}

_PanelFit _fitPanels(double available, WorkbenchLayout layout, {required bool codeShown}) {
  final wantSide = layout.sidebarOpen ? layout.sidebarWidth : 0.0;
  final wantCode = codeShown ? layout.codeWidth : 0.0;
  final wantChat = layout.chatOpen ? layout.chatWidth : 0.0;

  // Activity bar (48) + one divider/splitter (5) per visible panel.
  final chrome = 48.0 +
      (layout.sidebarOpen ? 5.0 : 1.0) +
      (codeShown ? 5.0 : 0.0) +
      (layout.chatOpen ? 5.0 : 0.0);
  final budget = available - chrome - _kMinCanvasWidth;

  var side = wantSide;
  var code = wantCode;
  var chat = wantChat;
  var over = side + code + chat - budget;
  if (over <= 0) return _PanelFit(side, code, chat);

  double shrink(double value, double floor) {
    final cut = math.min(math.max(0.0, value - floor), over);
    over -= cut;
    return value - cut;
  }

  // Least important first: chat, then the code editor, then the side bar.
  chat = shrink(chat, 260);
  code = shrink(code, 300);
  side = shrink(side, 200);

  // Still too wide: collapse panels completely, same order.
  if (over > 0 && chat > 0) {
    over -= chat;
    chat = 0;
  }
  if (over > 0 && code > 0) {
    over -= code;
    code = 0;
  }
  if (over > 0 && side > 0) {
    side = 0;
  }
  return _PanelFit(side, code, chat);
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

/// The desktop look: navy panels, thin borders, teal/blue accents. Used by
/// the desktop app for the whole window so menus, dialogs, popups and
/// notifications all match the workbench (no default Material tints).
ThemeData voltsimDesktopTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: kWbGreen,
    onPrimary: kWbBg,
    primaryContainer: Color(0xFF123A36),
    onPrimaryContainer: kWbText,
    secondary: kWbAccent,
    onSecondary: kWbBg,
    secondaryContainer: Color(0xFF1E2C47),
    onSecondaryContainer: kWbText,
    tertiary: Color(0xFFFFB454),
    onTertiary: kWbBg,
    error: Color(0xFFFF6B6B),
    onError: Colors.white,
    surface: kWbPanel,
    onSurface: kWbText,
    onSurfaceVariant: kWbDim,
    outline: kWbBorder,
    outlineVariant: kWbBorder,
    surfaceTint: Colors.transparent,
    surfaceContainerLowest: kWbBg,
    surfaceContainerLow: kWbBg,
    surfaceContainer: kWbPanel,
    surfaceContainerHigh: kWbPanel,
    surfaceContainerHighest: Color(0xFF232A36),
    inverseSurface: kWbText,
    onInverseSurface: kWbBg,
    inversePrimary: kWbAccent,
    scrim: Colors.black,
    shadow: Colors.black,
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
  );
  const menuShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(4)),
    side: BorderSide(color: kWbBorder),
  );
  return base.copyWith(
    scaffoldBackgroundColor: kWbBg,
    canvasColor: kWbPanel,
    dividerColor: kWbBorder,
    visualDensity: VisualDensity.compact,
    popupMenuTheme: const PopupMenuThemeData(
      color: kWbPanel,
      surfaceTintColor: Colors.transparent,
      shape: menuShape,
      elevation: 6,
    ),
    menuTheme: const MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(kWbPanel),
        surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(menuShape),
        elevation: WidgetStatePropertyAll(6),
        padding: WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 4)),
      ),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        foregroundColor: const WidgetStatePropertyAll(kWbText),
        iconColor: const WidgetStatePropertyAll(kWbText),
        overlayColor: WidgetStatePropertyAll(kWbAccent.withAlpha(36)),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12.5)),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: kWbPanel,
      surfaceTintColor: Colors.transparent,
      shape: menuShape,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: const Color(0xFF232A36),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: kWbBorder),
      ),
      textStyle: const TextStyle(color: kWbText, fontSize: 11.5),
      waitDuration: const Duration(milliseconds: 500),
    ),
    cardTheme: const CardThemeData(
      color: kWbPanel,
      surfaceTintColor: Colors.transparent,
    ),
    // Desktop-style notification: a small bordered toast, not the stretched
    // dark bar of a phone.
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      width: 380,
      backgroundColor: const Color(0xFF232A36),
      contentTextStyle: const TextStyle(color: kWbText, fontSize: 12.5),
      actionTextColor: kWbAccent,
      elevation: 6,
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: const BorderSide(color: kWbBorder),
      ),
    ),
  );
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
    required this.filesView,
    required this.accountView,
    required this.chatBuilder,
    this.codeView,
    this.docs,
    this.circuitName = '',
    this.onRename,
    required this.scopeView,
    required this.readoutsView,
    required this.logicView,
    required this.onSwitchSimulator,
    this.mode = SimulatorMode.analog,
    this.modes = const [],
    this.onSelectMode,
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
  final Widget filesView;
  final Widget accountView;

  /// Open circuits (editor tabs). Null hides the tab strip.
  final DocsController? docs;

  /// Name shown in the title bar; [onRename] is called when the user edits it.
  final String circuitName;
  final ValueChanged<String>? onRename;

  /// Built the first time the chat is opened (so nothing loads before).
  final Widget Function() chatBuilder;

  /// The code editor (Mixed mode only); null hides its button.
  final Widget? codeView;

  /// Analog only.
  final Widget? scopeView;
  final Widget? readoutsView;

  /// Digital only.
  final Widget? logicView;

  final VoidCallback? onSwitchSimulator;

  /// Current mode, the modes offered as editor tabs, and the callback for
  /// picking one. Mixed is listed only on desktop.
  final SimulatorMode mode;
  final List<SimulatorMode> modes;
  final ValueChanged<SimulatorMode>? onSelectMode;

  bool get mergedCircuit => mode == SimulatorMode.circuit;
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
    return LayoutBuilder(
      builder: (context, box) {
        final w = math.max(box.maxWidth, kWbMinWidth);
        final h = math.max(box.maxHeight, kWbMinHeight);
        if (w == box.maxWidth && h == box.maxHeight) return _buildBody(context);
        // Window smaller than the minimum: scroll instead of overflowing.
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SingleChildScrollView(
            child: SizedBox(width: w, height: h, child: _buildBody(context)),
          ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context) {
    final layout = WorkbenchLayout.instance;
    return ColoredBox(
      color: kWbBg,
      child: ListenableBuilder(
        listenable: layout,
        builder: (context, _) {
          return Column(
            children: [
              _TitleBar(
                title: title,
                name: circuitName,
                onRename: onRename,
                menus: menus(),
                layout: layout,
              ),
              const Divider(height: 1, thickness: 1, color: kWbBorder),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final codeShown = codeView != null && layout.codeOpen;
                    final fit = _fitPanels(
                      box.maxWidth,
                      layout,
                      codeShown: codeShown,
                    );
                    final showSide = layout.sidebarOpen && fit.sidebar > 0;
                    final showCode = codeShown && fit.code > 0;
                    final showChat = layout.chatOpen && fit.chat > 0;
                    return Row(
                  children: [
                    _ActivityBar(layout: layout, hasCode: codeView != null),
                    if (showSide) ...[
                      SizedBox(
                        width: fit.sidebar,
                        child: _SideBar(
                          layout: layout,
                          partsView: partsView,
                          filesView: filesView,
                          settingsView: settingsView,
                          accountView: accountView,
                        ),
                      ),
                      _Splitter(
                        axis: Axis.horizontal,
                        onDrag: (d) =>
                            layout.setSidebarWidth(fit.sidebar + d),
                      ),
                    ] else
                      const VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: kWbBorder,
                      ),
                    Expanded(child: _EditorColumn(wb: this, layout: layout)),
                    if (showCode) ...[
                      _Splitter(
                        axis: Axis.horizontal,
                        onDrag: (d) => layout.setCodeWidth(fit.code - d),
                      ),
                      SizedBox(
                        width: fit.code,
                        child: ClipRect(child: codeView!),
                      ),
                    ],
                    if (showChat) ...[
                      _Splitter(
                        axis: Axis.horizontal,
                        onDrag: (d) => layout.setChatWidth(fit.chat - d),
                      ),
                    ],
                    if (layout.chatEverOpened)
                      Offstage(
                        key: const ValueKey('wb-chat'),
                        offstage: !showChat,
                        child: SizedBox(
                          width: showChat ? fit.chat : layout.chatWidth,
                          child: Material(
                            color: kWbPanel,
                            child: chatBuilder(),
                          ),
                        ),
                      ),
                  ],
                    );
                  },
                ),
              ),
              _StatusBar(
                sim: sim,
                info: info,
                merged: mergedCircuit,
                onSwitch: mergedCircuit ? null : onSwitchSimulator,
              ),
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

class _TitleBar extends StatefulWidget {
  const _TitleBar({
    required this.title,
    required this.name,
    required this.onRename,
    required this.menus,
    required this.layout,
  });

  final String title;
  final String name;
  final ValueChanged<String>? onRename;
  final List<WbMenu> menus;
  final WorkbenchLayout layout;

  @override
  State<_TitleBar> createState() => _TitleBarState();
}

class _TitleBarState extends State<_TitleBar> {
  bool _editing = false;
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _editing) _commit();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _startEdit() {
    if (widget.onRename == null) return;
    setState(() {
      _editing = true;
      _text.text = widget.name;
      _text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.name.length,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  void _commit() {
    if (!_editing) return;
    final v = _text.text.trim();
    setState(() => _editing = false);
    if (v.isNotEmpty && v != widget.name) widget.onRename?.call(v);
  }

  void _cancel() => setState(() => _editing = false);

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final menus = widget.menus;
    final layout = widget.layout;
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
                child: _editing
                    ? CallbackShortcuts(
                        bindings: {
                          const SingleActivator(LogicalKeyboardKey.escape):
                              _cancel,
                        },
                        child: TextField(
                          controller: _text,
                          focusNode: _focus,
                          autofocus: true,
                          maxLength: 80,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: kWbText,
                            fontSize: 12.5,
                          ),
                          cursorColor: kWbGreen,
                          decoration: const InputDecoration(
                            isDense: true,
                            counterText: '',
                            border: InputBorder.none,
                          ),
                          onSubmitted: (_) => _commit(),
                        ),
                      )
                    : Tooltip(
                        message: widget.onRename == null
                            ? ''
                            : 'Click to rename this circuit',
                        child: InkWell(
                          onTap: _startEdit,
                          child: Center(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: kWbDim,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),
          _LayoutToggle(
            icon: Icons.vertical_split_outlined,
            tooltip: wbKeys('Toggle side bar (Ctrl+B)'),
            on: layout.sidebarOpen,
            onTap: layout.toggleSidebar,
          ),
          _LayoutToggle(
            icon: Icons.horizontal_split_outlined,
            tooltip: wbKeys('Toggle oscilloscope panel (Ctrl+J)'),
            on: layout.bottomOpen,
            onTap: layout.toggleBottom,
          ),
          _LayoutToggle(
            icon: Icons.auto_awesome_outlined,
            tooltip: wbKeys('Toggle AI chat (Ctrl+Alt+B)'),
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
  const _ActivityBar({required this.layout, required this.hasCode});
  final WorkbenchLayout layout;
  final bool hasCode;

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
            Icons.widgets_outlined,
            'Parts',
            layout.sidebarOpen && layout.side == WbSide.parts,
            () => layout.toggleSide(WbSide.parts),
          ),
          _item(
            Icons.file_copy_outlined,
            'Files',
            layout.sidebarOpen && layout.side == WbSide.files,
            () => layout.toggleSide(WbSide.files),
          ),
          _item(
            Icons.auto_awesome_outlined,
            'AI assistant',
            layout.chatOpen,
            layout.toggleChat,
          ),
          if (hasCode)
            _item(
              Icons.code,
              wbKeys('Code editor (Ctrl+E)'),
              layout.codeOpen,
              layout.toggleCode,
            ),
          for (final a in RailActions.instance.items)
            _item(a.icon, a.tooltip, false, a.onTap),
          const Spacer(),
          _item(
            Icons.account_circle_outlined,
            'Account',
            layout.sidebarOpen && layout.side == WbSide.account,
            () => layout.toggleSide(WbSide.account),
          ),
          _item(
            Icons.settings_outlined,
            'Settings',
            layout.sidebarOpen && layout.side == WbSide.settings,
            () => layout.toggleSide(WbSide.settings),
          ),
        ],
      ),
    );
  }
}

class _SideBar extends StatelessWidget {
  const _SideBar({
    required this.layout,
    required this.partsView,
    required this.filesView,
    required this.settingsView,
    required this.accountView,
  });

  final WorkbenchLayout layout;
  final Widget partsView;
  final Widget filesView;
  final Widget settingsView;
  final Widget accountView;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: kWbPanel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
            child: Text(
              switch (layout.side) {
                WbSide.parts => 'PARTS',
                WbSide.files => 'FILES',
                WbSide.settings => 'SETTINGS',
                WbSide.account => 'ACCOUNT',
              },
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
              index: layout.side.index,
              children: [partsView, filesView, settingsView, accountView],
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
    final tabs = [
      if (wb.scopeView != null) WbBottom.scope,
      if (wb.logicView != null) WbBottom.logic,
      if (wb.readoutsView != null) WbBottom.readouts,
      WbBottom.problems,
    ];
    final current = tabs.contains(layout.bottom) ? layout.bottom : tabs.first;

    return Column(
      children: [
        _EditorTabs(
          digital: digital,
          mode: wb.mode,
          modes: wb.modes,
          onSelect: wb.onSelectMode,
          onSwitch: wb.onSwitchSimulator,
          trailing: _Toolbar(wb: wb),
        ),
        if (wb.docs != null) _DocTabs(wb: wb),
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
  const _EditorTabs({
    required this.digital,
    required this.onSwitch,
    required this.mode,
    required this.modes,
    required this.onSelect,
    required this.trailing,
  });
  final Widget trailing;
  final bool digital;
  final SimulatorMode mode;
  final List<SimulatorMode> modes;
  final ValueChanged<SimulatorMode>? onSelect;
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
        children: [
          ..._modeTabs(),
          Expanded(
            child: Align(alignment: Alignment.centerRight, child: trailing),
          ),
        ],
      ),
    );
  }

  List<Widget> _modeTabs() {
    return [
      ...(modes.isEmpty
            ? [
                _tab(Icons.show_chart, 'Analog circuit', !digital, onSwitch),
                _tab(Icons.memory, 'Digital circuit', digital, onSwitch),
              ]
            : [
                for (final m in modes)
                  _tab(
                    switch (m) {
                      SimulatorMode.analog => Icons.show_chart,
                      SimulatorMode.digital => Icons.memory,
                      SimulatorMode.circuit => Icons.developer_board,
                    },
                    switch (m) {
                      SimulatorMode.analog => 'Analog',
                      SimulatorMode.digital => 'Digital',
                      SimulatorMode.circuit => 'Mixed',
                    },
                    m == mode,
                    onSelect == null ? null : () => onSelect!(m),
                  ),
              ]),
    ];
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
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: true,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _btn(
                running ? Icons.pause_rounded : Icons.play_arrow_rounded,
                wbKeys(running ? 'Pause (Ctrl+Enter)' : 'Run (Ctrl+Enter)'),
                wb.onRun,
                color: running ? kWbGreen : kWbText,
              ),
              _btn(Icons.replay_rounded, 'Reset', wb.onReset),
              if (wb.sim.supportsStepping)
                _btn(Icons.skip_next_rounded, 'Step', wb.onStep),
              _sep(),
              _btn(
                Icons.undo_rounded,
                wbKeys('Undo (Ctrl+Z)'),
                wb.board.canUndo ? wb.onUndo : null,
              ),
              _btn(
                Icons.redo_rounded,
                wbKeys('Redo (Ctrl+Y)'),
                wb.board.canRedo ? wb.onRedo : null,
              ),
              _sep(),
              _btn(
                Icons.control_point_duplicate,
                wbKeys('Duplicate (Ctrl+D)'),
                wb.onDuplicate,
              ),
              _btn(
                Icons.delete_sweep_outlined,
                'Clear circuit',
                wb.onClear,
                color: const Color(0xFFFF6B6B),
              ),
              _sep(),
              _btn(Icons.zoom_out, wbKeys('Zoom out (Ctrl -)'), wb.onZoomOut),
              _btn(Icons.zoom_in, wbKeys('Zoom in (Ctrl +)'), wb.onZoomIn),
              _btn(Icons.fit_screen_outlined, wbKeys('Fit circuit (Ctrl 0)'), wb.onFit),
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
                      tooltip: wbKeys('Close panel (Ctrl+J)'),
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
    this.merged = false,
  });

  final bool merged;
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
    return LayoutBuilder(builder: (context, box) {
    // Below this width the right-hand readouts are dropped so the row can
    // never overflow (they are also shown elsewhere / on hover).
    final narrow = box.maxWidth < 900;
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
                Text(
                  merged ? 'Mixed' : (sim.isDigital ? 'Digital' : 'Analog'),
                  style: _style,
                ),
              ],
            ),
            onTap: onSwitch,
            tip: merged ? null : 'Switch simulator',
          ),
          Flexible(
            child: ListenableBuilder(
            listenable: sim,
            builder: (context, _) {
              final problems =
                  sim.errors.length + (sim.engineError == null ? 0 : 1);
              final t = sim.snapshot?.simTime ?? 0.0;
              return Row(
                mainAxisSize: MainAxisSize.min,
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
                    Flexible(
                      child: _item(
                        Text(
                          sim.statusLine,
                          style: _style,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          ),
          const Spacer(),
          ListenableBuilder(
            listenable: info,
            builder: (context, _) {
              final h = info.hover;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (info.selection > 0)
                    _item(Text('${info.selection} selected', style: _style)),
                  if (h != null && !narrow)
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
                  if (!narrow) _item(const Text('Grid: snap', style: _style)),
                ],
              );
            },
          ),
        ],
      ),
    );
    });
  }
}

// ---------------------------------------------------------------------
// open circuits (editor tabs)
// ---------------------------------------------------------------------

class _DocTabs extends StatelessWidget {
  const _DocTabs({required this.wb});
  final Workbench wb;

  @override
  Widget build(BuildContext context) {
    final docs = wb.docs!;
    return ListenableBuilder(
      listenable: docs,
      builder: (context, _) {
        final mine = docs.ofMode(wb.mode).toList();
        return Container(
          height: 32,
          decoration: const BoxDecoration(
            color: kWbPanel,
            border: Border(top: BorderSide(color: kWbBorder)),
          ),
          child: Row(
            children: [
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final d in mine) _docTab(d, d.id == docs.activeId),
                  ],
                ),
              ),
              Tooltip(
                message: wbKeys('New circuit (Ctrl+N)'),
                child: InkWell(
                  onTap: () => docs.onNew?.call(wb.mode),
                  child: const SizedBox(
                    width: 34,
                    height: 32,
                    child: Icon(Icons.add, size: 18, color: kWbDim),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _docTab(OpenDoc d, bool active) {
    final docs = wb.docs!;
    return InkWell(
      onTap: active ? null : () => docs.onSelect?.call(d.id),
      child: Container(
        height: 32,
        constraints: const BoxConstraints(maxWidth: 220),
        padding: const EdgeInsets.only(left: 12, right: 4),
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
            Flexible(
              child: Tooltip(
                message: d.path ?? 'Not saved yet',
                child: Text(
                  d.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: active ? kWbText : kWbDim,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            InkWell(
              onTap: () => docs.onClose?.call(d.id),
              child: SizedBox(
                width: 22,
                height: 22,
                child: d.dirty
                    ? const Center(
                        child: Icon(Icons.circle, size: 9, color: kWbText),
                      )
                    : const Icon(Icons.close, size: 14, color: kWbDim),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
