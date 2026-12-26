import 'dart:async';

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
import '../../providers/member_changes_provider.dart';
import '../../providers/quiet_silence_provider.dart';
import '../../providers/unproven_spends_provider.dart';
import '../../rust/api/members.dart' as rust_members;
import '../../rust/api/vault_ops.dart' as rust;
import '../policy/policy_words.dart' show shownDelayDays;
import '../payments/payment_page_model.dart'
    show
        joinAnd,
        joinOr,
        kSecondDoesntShowIt,
        kSecondShowsItSent,
        kServersDiffer;
import '../payments/payment_widgets.dart';

const kPaused = 'Paying and approving are paused';
const kCancelStillWorks = 'A waiting payment can still be cancelled.';
const kOnlyCancelling = 'Until then only cancelling works.';
const kMayHide = 'Don\'t approve anything yet';
const kDontApproveYet = 'Don\'t approve';
const kCheckServer = 'Check server';
const kFundsSafe = 'Your funds are safe.';
const kBehind = 'A bit behind';
const kEarlierUnread = 'Earlier payments aren\'t read yet';
const kEarlierUnreadWhy =
    'Zafe can\'t reach the payments from before this vault\'s signers changed. If one of them was cancelled, paying the same person now could pay twice. Ask another signer before you pay or approve.';

final earlierUnreadProvider = Provider<bool>(
  (ref) =>
      ref.watch(proposalsProvider.select((p) => p.earlier?.isUnread ?? false)),
);

String behindBody(String newest) =>
    'You can still pay and approve. The Zcash server\'s newest block is from $newest, so dates may run late.';

class ClockTrouble {
  const ClockTrouble._({
    required this.label,
    required this.title,
    required this.body,
    required this.why,
    required this.canCheck,
    this.isWatching = false,
  });

  final String label;
  final String title;
  final String body;
  final String why;
  final bool canCheck;
  final bool isWatching;

  String bodyWith(LightwalletdPreset? second) => !canCheck
      ? body
      : isWatching
      ? '$body $kFundsSafe'
      : '$body $kFundsSafe Payments stop until ${second == null ? 'you pick another server' : 'a second server agrees'}. You can still cancel.';

  static ClockTrouble? of(
    rust.ChainClockInfo? info,
    ChainClock? clock, {
    bool isWatching = false,
  }) {
    final then = isWatching ? '' : ' $kOnlyCancelling';
    return switch (info?.check) {
      rust.HeightCheck.ahead => ClockTrouble._(
        label: isWatching ? kCheckServer : 'Paused',
        isWatching: isWatching,
        title: 'This Zcash server may be wrong',
        why: 'The Zcash server is further ahead than it can be.',
        body: 'It is further ahead than it should be.',
        canCheck: true,
      ),
      rust.HeightCheck.wrongTime => ClockTrouble._(
        label: isWatching ? kCheckServer : 'Paused',
        isWatching: isWatching,
        title: 'The times don\'t match',
        why: 'The Zcash server and $thisDevice are at different times.',
        body: clock == null
            ? 'Check $thisDevice\'s date and time. If they are right, pick another Zcash server. If not, set them in its settings. $kFundsSafe$then'
            : 'The Zcash server\'s newest block is from ${momentOf(clock.tip)}. $thisDeviceTitle says ${momentOf(clock.now)}. If $thisDevice is right, pick another Zcash server. If it\'s wrong, set its date and time in its settings. $kFundsSafe$then',
        canCheck: false,
      ),
      _ => null,
    };
  }
}

final clockTroubleProvider = Provider<ClockTrouble?>(
  (ref) => ClockTrouble.of(
    ref.watch(proposalsProvider.select((p) => p.serverClock)),
    ref.watch(chainClockProvider),
    isWatching: ref.watch(vaultProvider.select((v) => v.isLinked)),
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
    '${joinAnd(who)} ${who.length == 1 ? 'has' : 'have'} seen activity in this vault that $thisDevice hasn\'t, so the server may be hiding it. Ask what they see first.';

final hiddenActivityProvider = Provider<String?>((ref) {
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

DateTime? quietSince(rust.ContactInfo? contact) =>
    switch (contact?.quietSince) {
      final since? => DateTime.fromMillisecondsSinceEpoch(since.toInt() * 1000),
      null => null,
    };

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

bool approvingIsPaused(WidgetRef ref) =>
    ref.watch(clockTroubleProvider) != null;

typedef UnprovenWords = ({String title, String body, String txId});

UnprovenWords? unprovenWords(List<rust.UnprovenSpendInfo> spends) {
  if (spends.isEmpty) return null;
  final latest = spends.reduce((a, b) => b.height > a.height ? b : a);
  final (
    title,
    body,
  ) = spends.any((s) => s.reason == rust.UnprovenReason.notSignedByTheVault)
      ? (
          'The Zcash server may be wrong',
          'It shows a payment the signers\' keys didn\'t sign. Your money is still counted here. Pick another Zcash server.',
        )
      : (
          'Zafe can\'t check a payment',
          'The Zcash server shows money leaving in a way Zafe can\'t check. It\'s still counted here. Pick another Zcash server to compare.',
        );
  return (title: title, body: body, txId: latest.txId);
}

typedef DisagreementWords = ({String title, String body});

DisagreementWords? disagreementWords(List<rust.ProposalInfo> payments) {
  for (final p in payments) {
    if (p.serverDoubt != rust.ServerDoubt.secondDiffers) continue;
    final body = p.stage == rust.ProposalStage.sent
        ? kSecondDoesntShowIt
        : kSecondShowsItSent;
    return (title: kServersDiffer, body: body);
  }
  return null;
}

bool serverMayBeWrong(WidgetRef ref) =>
    ref.watch(unprovenSpendsProvider).isNotEmpty ||
    ref.watch(
      proposalsProvider.select((p) => disagreementWords(p.items) != null),
    );

typedef TrustNews = ({String key, String title, String body});

List<TrustNews> trustNews(WidgetRef ref) {
  final trouble = ref.watch(clockTroubleProvider);
  final hidden = ref.watch(hiddenActivityProvider);
  final unproven = unprovenWords(ref.watch(unprovenSpendsProvider));
  final differs = disagreementWords(
    ref.watch(proposalsProvider.select((p) => p.items)),
  );
  return [
    if (differs != null)
      (key: 'differs', title: differs.title, body: differs.body),
    if (trouble != null)
      (
        key: 'trouble',
        title: trouble.isWatching ? trouble.title : kPaused,
        body: trouble.isWatching
            ? '$kFundsSafe ${trouble.why}'
            : '$kFundsSafe ${trouble.why} $kCancelStillWorks',
      ),
    if (hidden != null) (key: 'hidden', title: kMayHide, body: hidden),
    if (ref.watch(earlierUnreadProvider))
      (key: 'earlier', title: kEarlierUnread, body: kEarlierUnreadWhy),
    if (unproven != null)
      (key: 'unproven', title: unproven.title, body: unproven.body),
  ];
}

class ServerTrustCards extends ConsumerWidget {
  const ServerTrustCards({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    children: [
      for (final news in trustNews(ref)) ...[
        AlertCard(
          news.title,
          body: news.body,
          onTap: () => context.push('/status'),
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    ],
  );
}

class QuietNews {
  const QuietNews({required this.title, required this.body, this.spell});
  final String title;
  final String body;
  final DateTime? spell;
}

QuietNews? quietNews({
  required DateTime? since,
  required DateTime now,
  required rust.PolicyInfo? policy,
  required List<String> others,
  required List<int> due,
  required ChainClock? clock,
  required int? putAway,
}) {
  if (since == null) return null;
  final rules = policy?.now;
  final who = others.length <= 2 ? joinOr(others) : 'the other signers';
  final title = 'No news from $who since ${dayOf(since)}';
  final waiting = [
    for (final height in due)
      if (clock == null || !clock.reached(height)) height,
  ]..sort();
  if (waiting.isNotEmpty) {
    final before = clock == null ? '' : ' before ${clock.day(waiting.first)}';
    return QuietNews(
      title: title,
      body:
          'If one of them cancelled, it may not show here yet. Ask them$before.',
    );
  }
  if (rules == null ||
      now.difference(since) < Duration(days: shownDelayDays(rules)) ||
      putAway == since.millisecondsSinceEpoch) {
    return null;
  }
  return QuietNews(
    title: title,
    body:
        'If that\'s unusual, ask them. A payment they made may not show here.',
    spell: since,
  );
}

QuietNews? quietNewsOf(WidgetRef ref) {
  if (ref.watch(hiddenActivityProvider) != null) return null;
  final now = ref.watch(nowProvider)();
  final contact = ref.watch(proposalsProvider.select((p) => p.contact));
  final me = ref.watch(vaultProvider.select((v) => v.myKeyHex));
  final names = ref.watch(signerNamesProvider);
  final policy = ref.watch(policyProvider).value;
  return quietNews(
    since: quietSince(contact),
    now: now,
    policy: policy,
    others: [
      for (final other in contact?.others ?? const <rust.HeardFrom>[])
        memberLabel(other.signer, me: me, names: names),
    ],
    due: [
      for (final p in ref.watch(proposalsProvider.select((s) => s.items)))
        if (p.stage == rust.ProposalStage.waiting) ?p.sendsAtHeight,
      for (final c in ref.watch(memberChangesProvider).changes)
        if (c.stage == rust_members.MemberChangeStage.waiting) ?c.movesAtHeight,
      ?policy?.nextHeight,
    ],
    clock: ref.watch(chainClockProvider),
    putAway: ref.watch(quietSilenceProvider),
  );
}

class QuietSignersStrip extends ConsumerWidget {
  const QuietSignersStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final news = quietNewsOf(ref);
    if (news == null) return const SizedBox.shrink();
    final spell = news.spell;
    if (spell == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: AppTappable(
          onTap: () => context.go('/signers'),
          child: InfoStrip(news.title, body: news.body, icon: AppIcons.users),
        ),
      );
    }
    final colors = context.colors;
    final quiet = AppTypography.bodySmall.copyWith(
      color: colors.text.secondary,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: AppTappable(
              onTap: () => context.go('/signers'),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
                child: Text('${news.title}. ${news.body}', style: quiet),
              ),
            ),
          ),
          AppTappable(
            onTap: () => unawaited(
              ref.read(quietSilenceProvider.notifier).putAway(spell),
            ),
            semanticsLabel: 'Put this away',
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: AppIcon(
                  AppIcons.cross,
                  size: 16,
                  color: colors.icon.muted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
