import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import 'package:voltsim/widgets/volt_mascot.dart';
import '../notifications/push_notification_service.dart';

const _seenKey = 'onboarding_seen';

Future<bool> hasSeenOnboarding() async =>
    (await SharedPreferences.getInstance()).getBool(_seenKey) ?? false;

Future<void> markOnboardingSeen() async =>
    (await SharedPreferences.getInstance()).setBool(_seenKey, true);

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
  final VoidCallback onDone;

  const OnboardingScreen({super.key, required this.onDone});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _controller = PageController();
  int _page = 0;
  bool _requestingPermission = false;

  bool get _pushAvailable =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  int get _pageCount => _slides.length + (_pushAvailable ? 1 : 0);

  bool get _isNotificationPage =>
      _pushAvailable && _page == _slides.length;

  bool get _isLast => _page == _pageCount - 1;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    await markOnboardingSeen();
    if (mounted) widget.onDone();
  }

  Future<void> _enableNotifications() async {
    if (_requestingPermission) return;

    setState(() => _requestingPermission = true);

    final enabled =
        await PushNotificationService.instance.setEnabled(true);

    if (!mounted) return;

    setState(() => _requestingPermission = false);

    if (enabled) {
      await _finish();
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Notifications were not enabled. You can enable them later in Settings.',
        ),
      ),
    );
  }

  void _next() {
    if (_isNotificationPage) {
      _enableNotifications();
    } else if (_isLast) {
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
                    child: Opacity(
                      opacity: _isLast ? 0 : 1,
                      child: TextButton(
                        onPressed: _isLast ? null : _finish,
                        child: const Text('Skip'),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    itemCount: _pageCount,
                    onPageChanged: (i) => setState(() => _page = i),
                    itemBuilder: (context, i) {
                      if (i < _slides.length) {
                        return _SlideView(slide: _slides[i]);
                      }
                      return const _NotificationSlide();
                    },
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < _pageCount; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: i == _page ? 22 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: i == _page
                              ? AppColors.accent
                              : AppColors.border,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 28),
                  child: Column(
                    children: [
                      SizedBox(
                        height: 54,
                        width: double.infinity,
                        child: FilledButton(
                          onPressed:
                              _requestingPermission ? null : _next,
                          child: _requestingPermission
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(
                                  _isNotificationPage
                                      ? 'Enable notifications'
                                      : _isLast
                                          ? 'Get started'
                                          : 'Next',
                                ),
                        ),
                      ),
                      if (_isNotificationPage) ...[
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _requestingPermission ? null : _finish,
                          child: const Text('Maybe later'),
                        ),
                      ],
                    ],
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

class _NotificationSlide extends StatelessWidget {
  const _NotificationSlide();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 148,
            height: 148,
            decoration: BoxDecoration(
              color: AppColors.surface,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.notifications_active_rounded,
              size: 76,
              color: AppColors.accent,
            ),
          ),
          const SizedBox(height: 36),
          Text(
            'Stay in the loop',
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 14),
          const Text(
            'Get important announcements, learning updates, and messages from the Volt team, even when the app is closed.',
            textAlign: TextAlign.center,
            style: TextStyle(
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
