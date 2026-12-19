import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:voltsim/host/voltsim_host.dart';

import 'community/community_models.dart' show PostType;
import 'community/image_tools.dart' show compressCircuitPicture;
import 'community/shared_circuit.dart';
import 'community/volt_composer_sheet.dart';
import 'data/volt_repository.dart';
import 'localization/locale_controller.dart';
import 'screens/auth_errors.dart';
import 'subscription/plus_screen.dart';
import 'subscription/subscription_service.dart';

/// Connects the shared VoltSim package to the phone app: our Supabase
/// client, language, Volt Plus screen and the community feed.
/// Call once in main(), after Supabase.initialize.
void installVoltSimHost() {
  VoltSimHost.install(
    VoltSimHost(
      supabase: () => supabase,
      locale: () => localeController.locale,
      userId: () => VoltRepository.currentUserId,
      describeError: (error) {
        final failure = describeAuthError(error);
        return failure.kind == AuthFailureKind.offline ? kOfflineMessage : null;
      },
      cloudBlockedReason: () => DevSession.active.value
          ? 'Cloud saving needs a real account (you are in dev mode).'
          : null,
      aiBlockedReason: () => DevSession.active.value
          ? 'The AI assistant needs a real account (you are in dev mode).'
          : null,
      onUpgrade: SubscriptionService.available
          ? (context) async => PlusScreen.open(context)
          : null,
      shareBlockedReason: () => SharedCircuits.unavailableReason,
      shareCircuit:
          (
            context, {
            required board,
            required name,
            required simulator,
            picture,
          }) async {
            final navigator = Navigator.of(context);
            final messenger = ScaffoldMessenger.of(context);
            final images = picture == null
                ? const <Uint8List>[]
                : [await compressCircuitPicture(picture)];
            final id = await SharedCircuits.share(
              board,
              name: name,
              simulator: simulator,
            );
            if (!navigator.mounted) return;
            final posted = await VoltComposerSheet.show(
              navigator.context,
              type: PostType.discussion,
              sharedCircuitId: id,
              initialTitle: name,
              initialBody:
                  'Here is my circuit. Open it in VoltSim from the post and '
                  'run it. What would you improve?',
              initialImages: images,
            );
            if (posted) {
              messenger
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  const SnackBar(content: Text('Shared with the community.')),
                );
            }
          },
    ),
  );
}
