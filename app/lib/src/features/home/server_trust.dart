import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/lightwalletd_presets.dart';
import '../../core/formatting/chain_day.dart';
import '../../core/formatting/member_label.dart';
import '../../core/security/desktop_secrets.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/endpoints_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/policy_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;
import '../payments/payment_page_model.dart' show joinAnd;
import '../payments/payment_widgets.dart';

const kPaused = 'Paying and approving are paused';
const kCancelStillWorks = 'A waiting payment can still be cancelled.';
const kOnlyCancelling = 'Until then only cancelling works.';
const kMayHide = 'The server may be hiding activity';

class ClockTrouble {
  const ClockTrouble._({
    required this.label,
    required this.title,
    required this.body,
    required this.why,
    required this.canCheck,
  });

  final String label;
  final String title;
  final String body;
  final String why;
  final bool canCheck;

  String bodyWith(LightwalletdPreset? second) => !canCheck
      ? body
      : '$body ${second == null ? 'Pick another Zcash server.' : 'If ${second.operator} says the same, paying goes on.'} $kOnlyCancelling';

  static ClockTrouble? of(
    rust.ChainClockInfo? info,
    ChainClock? clock,
  ) => switch (info?.check) {
    rust.HeightCheck.ahead => ClockTrouble._(
      label: 'Server ahead',
      title: 'The Zcash server is too far ahead',
      why: 'The Zcash server is further ahead than it can be.',
      body:
          'It says block ${info!.serverHeight}. This phone expects ${info.height} at most.',
      canCheck: true,
    ),
    rust.HeightCheck.wrongTime => ClockTrouble._(
      label: 'Times don\'t match',
      title: 'The times don\'t match',
      why: 'The Zcash server and this phone are at different times.',
      body: clock == null
          ? 'Check this phone\'s date and time. If they are right, pick another Zcash server. $kOnlyCancelling'
          : 'The Zcash server\'s newest block is from ${momentOf(clock.tip)}. This phone says ${momentOf(clock.now)}. If this phone is right, pick another Zcash server. $kOnlyCancelling',
      canCheck: false,
    ),
    _ => null,
  };
}

final clockTroubleProvider = Provider<ClockTrouble?>(
  (ref) => isDesktopPlatform
      ? null
      : ClockTrouble.of(
          ref.watch(proposalsProvider.select((p) => p.serverClock)),
          ref.watch(chainClockProvider),
        ),
);

LightwalletdPreset? serverToCheckWith(
  String current, [
  List<LightwalletdPreset> presets = kLightwalletdPresets,
]) {
  final operator = lightwalletdPresetFor(current, presets)?.operator;
  for (final preset in presets) {
    if (preset.url != current && preset.operator != operator) return preset;
  }
  return null;
}

final serverToCheckWithProvider = Provider<LightwalletdPreset?>(
  (ref) => serverToCheckWith(
    ref.watch(endpointsProvider.select((e) => e.lightwalletdUrl)),
  ),
);

List<String> knowMore(rust.ContactInfo? contact) => [
  for (final other in contact?.others ?? const <rust.HeardFrom>[])
    if (other.knowsOtherEntries) other.signer,
];

String knowMoreText(List<String> who) =>
    '${joinAnd(who)} ${who.length == 1 ? 'has' : 'have'} seen activity in this vault that this phone hasn\'t. Ask what they see before you approve anything.';

final hiddenActivityProvider = Provider<String?>((ref) {
  if (isDesktopPlatform) return null;
  final names = ref.watch(signerNamesProvider);
  final me = ref.watch(vaultProvider.select((v) => v.myKeyHex));
  final who = [
    for (final key in knowMore(
      ref.watch(proposalsProvider.select((p) => p.contact)),
    ))
      memberLabel(key, me: me, names: names),
  ];
  return who.isEmpty ? null : knowMoreText(who);
});

const _contactIsFresh = Duration(hours: 6);

DateTime? quietSince(rust.ContactInfo? contact, DateTime now) {
  final since = contact?.quietSince;
  if (since == null) return null;
  DateTime at(BigInt secs) =>
      DateTime.fromMillisecondsSinceEpoch(secs.toInt() * 1000);
  if (now.difference(at(contact!.readAt)) > _contactIsFresh) return null;
  return contact.others.any((o) => o.lastHeardAt != null) ? at(since) : null;
}

const kLongAgo = Duration(days: 3);

DateTime? longUnheard(rust.ContactInfo? contact, String signer, DateTime now) {
  for (final other in contact?.others ?? const <rust.HeardFrom>[]) {
    if (other.signer != signer || other.lastHeardAt == null) continue;
    final at = DateTime.fromMillisecondsSinceEpoch(
      other.lastHeardAt!.toInt() * 1000,
    );
    return now.difference(at) >= kLongAgo ? at : null;
  }
  return null;
}

class ServerTrustCards extends ConsumerWidget {
  const ServerTrustCards({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trouble = ref.watch(clockTroubleProvider);
    final hidden = ref.watch(hiddenActivityProvider);
    return Column(
      children: [
        if (trouble != null) ...[
          AlertCard(
            kPaused,
            body: '${trouble.why} $kCancelStillWorks',
            onTap: () => context.push('/status'),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (hidden != null) ...[
          AlertCard(
            kMayHide,
            body: hidden,
            onTap: () => context.push('/status'),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
      ],
    );
  }
}

class QuietSignersStrip extends ConsumerWidget {
  const QuietSignersStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final since = quietSince(
      ref.watch(proposalsProvider.select((p) => p.contact)),
      ref.watch(nowProvider)(),
    );
    final hasWaits = ref.watch(policyProvider).value?.now != null;
    if (since == null ||
        !hasWaits ||
        ref.watch(hiddenActivityProvider) != null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AppTappable(
        onTap: () => context.go('/signers'),
        child: InfoStrip(
          'No other signer seen since ${dayOf(since)}',
          body: 'If they cancelled a payment, it may not show here. Ask them.',
          icon: AppIcons.users,
        ),
      ),
    );
  }
}
