import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_theme.dart';
import '../widget/volt_mascot.dart';

const _seenKey = 'onboarding_seen';

Future<bool> hasSeenOnboarding() async =>
    (await SharedPreferences.getInstance()).getBool(_seenKey) ?? false;

Future<void> markOnboardingSeen() async =>
    (await SharedPreferences.getInstance()).setBool(_seenKey, true);

/// Clears the "seen" flag so onboarding shows again (used by the dev logout).
Future<void> resetOnboarding() async =>
    (await SharedPreferences.getInstance()).remove(_seenKey);

class _Slide {
  final String title;
  final String body;
  final VoltEmotion emotion;
  const _Slide(this.title, this.body, this.emotion);
}

const _slides = [
  _Slide(
    'Learn electronics, one spark at a time',
    'Short, hands-on lessons take you from voltage and current all the way to logic gates.',
    VoltEmotion.curious,
  ),
  _Slide(
    'Build and test in the circuit lab',
    'Wire up circuits in the simulator, see how they behave, and save them for later.',
    VoltEmotion.engineering,
  ),
  _Slide(
    'Earn XP and climb the ranks',
    'Keep your streak alive, unlock badges, and see how you stack up on the leaderboard.',
    VoltEmotion.happy,
  ),
];

class OnboardingScreen extends StatefulWidget {
  /// Called after the user finishes or skips. The caller decides what to show next.
  final VoidCallback onDone;
  const OnboardingScreen({super.key, required this.onDone});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _controller = PageController();
  int _page = 0;

  bool get _isLast => _page == _slides.length - 1;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    await markOnboardingSeen();
    widget.onDone();
  }

  void _next() {
    if (_isLast) {
      _finish();
    } else {
      _controller.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 8, 12, 0),
                    // Keep the space when hidden so the layout doesn't jump.
                    child: Opacity(
                      opacity: _isLast ? 0 : 1,
                      child: TextButton(
                        onPressed: _isLast ? null : _finish,
                        child: Text('Skip'),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    itemCount: _slides.length,
                    onPageChanged: (i) => setState(() => _page = i),
                    itemBuilder: (context, i) => _SlideView(slide: _slides[i]),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < _slides.length; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: i == _page ? 22 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: i == _page ? AppColors.accent : AppColors.border,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 28),
                  child: SizedBox(
                    height: 54,
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _next,
                      child: Text(
                        _isLast
                            ? 'Get started'
                            : 'Next',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SlideView extends StatelessWidget {
  final _Slide slide;
  const _SlideView({required this.slide});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          VoltMascot(size: 170, emotion: slide.emotion),
          const SizedBox(height: 36),
          Text(
            slide.title,
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 14),
          Text(
            slide.body,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 15,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
