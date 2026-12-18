import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import '../community/community_widgets.dart' show friendlyError, showSnack;
import '../legal/privacy_policy_screen.dart';
import '../theme/app_theme.dart';
import 'subscription_service.dart';

// Must match the PLUS_* limits on the server (_shared/plan_quota.ts).
const _benefits = [
  '200 VoltSim AI questions every month',
  '40 AI circuit builds every month',
  'Up to 30 questions a day',
];

const _manageUrl =
    'https://play.google.com/store/account/subscriptions?package=com.troonics.volt';

class PlusScreen extends StatefulWidget {
  const PlusScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const PlusScreen()),
      );

  @override
  State<PlusScreen> createState() => _PlusScreenState();
}

class _PlusScreenState extends State<PlusScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _hasPlus = false;
  String? _error;
  List<Package> _packages = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final hasPlus = await SubscriptionService.hasPlus();
      final packages = !hasPlus && SubscriptionService.available
          ? await SubscriptionService.packages()
          : const <Package>[];
      if (!mounted) return;
      setState(() {
        _hasPlus = hasPlus;
        _packages = packages;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(e);
        _loading = false;
      });
    }
  }

  /// Runs a purchase or restore, then asks the server what the user now has.
  Future<void> _run(Future<void> Function() action, String notYet) async {
    setState(() => _busy = true);
    try {
      await action();
      await SubscriptionService.sync();
      final hasPlus = await SubscriptionService.hasPlus();
      if (!mounted) return;
      setState(() => _hasPlus = hasPlus);
      showSnack(context, hasPlus ? 'Volt Plus is on. Thank you!' : notYet);
    } on PlatformException catch (e) {
      if (!mounted) return;
      final code = PurchasesErrorHelper.getErrorCode(e);
      if (code == PurchasesErrorCode.purchaseCancelledError) return;
      showSnack(
        context,
        switch (code) {
          PurchasesErrorCode.paymentPendingError =>
            'Your payment is pending. Plus turns on when Google confirms it.',
          PurchasesErrorCode.productAlreadyPurchasedError =>
            'You already own this. Tap "Restore purchases".',
          _ => e.message ?? 'The purchase did not go through.',
        },
      );
    } catch (e) {
      if (mounted) showSnack(context, friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _period(Package p) => switch (p.packageType) {
        PackageType.monthly => 'Monthly',
        PackageType.annual => 'Yearly',
        _ => p.storeProduct.title,
      };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Volt Plus')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Text(
                  _hasPlus ? 'You have Volt Plus' : 'Build more with VoltSim AI',
                  style: text.titleLarge,
                ),
                const SizedBox(height: 16),
                for (final benefit in _benefits)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle_rounded,
                            size: 20, color: AppColors.accent),
                        const SizedBox(width: 12),
                        Expanded(child: Text(benefit)),
                      ],
                    ),
                  ),
                const SizedBox(height: 14),
                if (_error != null) ...[
                  Text(_error!,
                      style: const TextStyle(color: AppColors.danger)),
                  TextButton(onPressed: _load, child: const Text('Try again')),
                ] else if (!_hasPlus && _packages.isEmpty)
                  const Text(
                    'Subscriptions are not available here yet.',
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                if (!_hasPlus)
                  for (final package in _packages)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: FilledButton(
                        onPressed: _busy
                            ? null
                            : () => _run(
                                  () => SubscriptionService.buy(package),
                                  'Payment received. Plus can take a minute to switch on.',
                                ),
                        child: Text(
                          '${_period(package)}  •  ${package.storeProduct.priceString}',
                        ),
                      ),
                    ),
                if (SubscriptionService.available) ...[
                  if (!_hasPlus)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _run(SubscriptionService.restore,
                              'No active subscription found.'),
                      child: const Text('Restore purchases'),
                    ),
                  TextButton(
                    onPressed: () => openExternal(_manageUrl),
                    child: const Text('Manage or cancel in Google Play'),
                  ),
                ],
                const SizedBox(height: 8),
                const Text(
                  'Subscriptions renew automatically until you cancel in '
                  'Google Play. Deleting your Volt account does not cancel them.',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                TextButton(
                  onPressed: () => PrivacyPolicyScreen.open(context),
                  child: const Text('Privacy Policy'),
                ),
              ],
            ),
    );
  }
}
