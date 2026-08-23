import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'circuit_model.dart';
import 'component_palette.dart';

class PartsDrawer extends StatelessWidget {
  const PartsDrawer({
    super.key,
    required this.onSelect,
  });

  final ValueChanged<ComponentDef> onSelect;

  static const _panel = Color(0xFF11151C);
  static const _tile = Color(0xFF171D26);
  static const _tileBorder = Color(0xFF252D39);
  static const _iconBackground = Color(0xFF202936);
  static const _text = Color(0xFFE7ECF2);
  static const _secondaryText = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _panel,

      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // --------------------------------------------------
            // HEADER
            // --------------------------------------------------
            const Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                6,
              ),

              child: Text(
                'Parts',
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: _text,
                ),
              ),
            ),

            const Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 20,
              ),

              child: Text(
                'Choose a component to place on the canvas.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: _secondaryText,
                ),
              ),
            ),

            const SizedBox(height: 18),

            // --------------------------------------------------
            // COMPONENT GRID
            // --------------------------------------------------
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(
                  16,
                  0,
                  16,
                  24,
                ),

                gridDelegate:
                    const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,

                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,

                  childAspectRatio: 0.88,
                ),

                itemCount: kComponentPalette.length,

                itemBuilder: (context, index) {
                  final def = kComponentPalette[index];

                  return _PartTile(
                    def: def,
                    onTap: () => onSelect(def),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
class _PartTile extends StatelessWidget {
  const _PartTile({
    required this.def,
    required this.onTap,
  });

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

            border: Border.all(
              color: _tileBorder,
              width: 1,
            ),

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

                          borderRadius:
                              BorderRadius.circular(10),

                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.18),
                            width: 1,
                          ),
                        ),

                        child: Center(
                          child: SvgPicture.asset(
                            def.svgAsset ?? "",
                            height: 60,
                            width: 60,
                            colorFilter:const ColorFilter.mode(
                              Colors.white,
                               BlendMode.srcIn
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

