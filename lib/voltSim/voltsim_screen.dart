import 'package:flutter/material.dart';
import 'package:google_nav_bar/google_nav_bar.dart';

import 'circuit_canvas.dart';
import 'circuit_model.dart';
import 'parts_drawer.dart';
import 'settings_drawer.dart';
import 'voltsim_toolbar.dart';

class VoltSimScreen extends StatefulWidget {
  const VoltSimScreen({super.key});

  @override
  State<VoltSimScreen> createState() => _VoltSimScreenState();
}

class _VoltSimScreenState extends State<VoltSimScreen> {
  // GNav selection
  int _selectedIndex = 1;

  // Drawer states
  bool _partsOpen = false;
  bool _settingsOpen = false;

  // Simulation state
  bool _isRunning = false;
  String _simTime = '0.000000s';

  // Settings
  bool _gridType = true;
  bool _snapToGrid = true;
  int _stepsPerFrame = 50;

  final board = CircuitBoard();

void _closeDrawers() {
  setState(() {
    _partsOpen = false;
    _settingsOpen = false;
    _selectedIndex = 1; // Canvas
  });
}

void _onGNavTap(int index) {
  setState(() {
    switch (index) {
      case 0: // Parts
        if (_partsOpen) {
          // Parts was already open → close it
          _partsOpen = false;
          _selectedIndex = 1;
        } else {
          // Open Parts
          _partsOpen = true;
          _settingsOpen = false;
          _selectedIndex = 0;
        }
        break;

      case 1: // Canvas
        _partsOpen = false;
        _settingsOpen = false;
        _selectedIndex = 1;
        break;

      case 2: // Settings
        if (_settingsOpen) {
          // Settings was already open → close it
          _settingsOpen = false;
          _selectedIndex = 1;
        } else {
          // Open Settings
          _settingsOpen = true;
          _partsOpen = false;
          _selectedIndex = 2;
        }
        break;
    }
  });
}

  @override
  Widget build(BuildContext context) {
    return PopScope(
    canPop: !_partsOpen && !_settingsOpen,

    onPopInvokedWithResult: (didPop, result) {
      if (didPop) return;

      if (_partsOpen || _settingsOpen){
        _closeDrawers();
      }
    },
    
    child: Scaffold(
      backgroundColor: const Color(0xFF232A35),

      // --------------------------------------------------
      // TOOLBAR
      // --------------------------------------------------
      appBar: VoltSimToolbar(
        isRunning: _isRunning,
        simTime: _simTime,
        stepInfo: 'dt = 1µs  ·  $_stepsPerFrame steps/frame',

        onRun: () {
          setState(() {
            _isRunning = true;
          });
        },

        onStop: () {
          setState(() {
            _isRunning = false;
          });
        },

        onReset: () {
          setState(() {
            _simTime = '0.000000s';
          });
        },
      ),

      // --------------------------------------------------
      // MAIN AREA
      // --------------------------------------------------
      body: Stack(
        children: [

          // ----------------------------------------------
          // CIRCUIT CANVAS
          // ----------------------------------------------
          Positioned.fill(
            child:GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
            if (_partsOpen || _settingsOpen) {
            _closeDrawers();
            }
            },
           child: CircuitCanvas(
              board: board,
            ),
          ),
          ),

          // ----------------------------------------------
          // PARTS DRAWER
          // Slides from LEFT
          // ----------------------------------------------
          AnimatedPositioned(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,

            left: _partsOpen ? 0 : -300,
            top: 0,
            bottom: 0,

            width: 300,

            child: Material(
              elevation: 12,
              color: const Color(0xFF1A1F29),

              child: PartsDrawer(
                onSelect: (def) {
                  // Place immediately (packed into a standing row on
                  // the canvas) and leave the drawer open so the user
                  // can keep tapping parts in — they close it manually
                  // when done.
                  setState(() {
                    board.addComponentInRow(def);
                  });
                },
              ),
            ),
          ),

          // ----------------------------------------------
          // SETTINGS DRAWER
          // Slides from RIGHT
          // ----------------------------------------------
          AnimatedPositioned(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,

            right: _settingsOpen ? 0 : -300,
            top: 0,
            bottom: 0,

            width: 300,

            child: Material(
              elevation: 12,
              color: const Color(0xFF1A1F29),

              child: SettingsDrawer(
                showGrid: _gridType,

                snapToGrid: _snapToGrid,

                onShowGridChanged: (value) {
                  setState(() {
                    _gridType = value;
                  });
                },

                onSnapToGridChanged: (value) {
                  setState(() {
                    _snapToGrid = value;
                  });
                },

                stepsPerFrame: _stepsPerFrame,

                onStepsPerFrameChanged: (value) {
                  setState(() {
                    _stepsPerFrame = value.round();
                  });
                },
              ),
            ),
          ),
        ],
      ),

      // --------------------------------------------------
      // BOTTOM NAVIGATION
      // --------------------------------------------------
      bottomNavigationBar: Container(
        color: const Color(0xFF1A1F29),

        padding: const EdgeInsets.symmetric(
          horizontal: 15,
          vertical: 8,
        ),

        child: SafeArea(
          child: GNav(
            selectedIndex: _selectedIndex,

            onTabChange: _onGNavTap,

            backgroundColor: const Color(0xFF1A1F29),

            color: Colors.white70,

            activeColor: Colors.white,

            tabBackgroundColor: const Color(0xFF3A4658),

            gap: 8,

            padding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 10,
            ),

            tabs: const [
              GButton(
                icon: Icons.add,
                text: 'Parts',
              ),

              GButton(
                icon: Icons.memory,
                text: 'Simulate',
              ),

              GButton(
                icon: Icons.settings,
                text: 'Settings',
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}