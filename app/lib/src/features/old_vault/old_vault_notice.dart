import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/docs_links.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/security/desktop_secrets.dart' show thisDevice;
import '../../core/storage/vault_summaries.dart';
import '../../core/storage/zafe_paths.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/point_row.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/received_provider.dart';
import '../../providers/tx_chain_facts_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/proposals.dart' as rust;
import '../home/home_screen.dart' show NoticeCard;
import '../proposals/proposal_status.dart' show proposalExpired;
import '../vaults/vault_actions.dart' show confirmRemoveVault;
import 'old_vault_words.dart';

const kOldVaultPath = '/old-vault';

const kNewVaults = bool.fromEnvironment('ZAFE_NEW_VAULTS');

final kOldVaultLeftoverZat = BigInt.from(10000);

bool oldVaultHoldsMoney(BigInt zat) => zat > kOldVaultLeftoverZat;

class OldVaultSnooze {
  static const length = Duration(days: 7);

  static Future<File> _file(String vaultId) async =>
      File('${(await ZafePaths.get()).vaultDir(vaultId)}/old_vault_hidden.txt');

  static Future<Duration> left(String vaultId) async =>
      leftIn(await _file(vaultId), now: DateTime.now());

  static Future<void> start(String vaultId) async =>
      startIn(await _file(vaultId), now: DateTime.now());

  static Future<Duration> leftIn(
    File file, {
    required DateTime now,
    String? end = kOldVaultsEnd,
  }) async {
    try {
      final [at, ...rest] = await file.readAsLines();
      if (rest.join() != (end ?? '')) return Duration.zero;
      final since = now.difference(DateTime.parse(at));
      return since.isNegative || since >= length
          ? Duration.zero
          : length - since;
    } catch (_) {
      return Duration.zero;
    }
  }

  static Future<void> startIn(
    File file, {
    required DateTime now,
    String? end = kOldVaultsEnd,
  }) async {
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(
        '${now.toUtc().toIso8601String()}\n${end ?? ''}',
        flush: true,
      );
    } catch (_) {}
  }
}

class OldVaultReminder {
  static const pause = Duration(days: 30);

  static String _key(String vaultId) => 'zafe_old_vault_told_$vaultId';

  static bool due(
    SharedPreferences prefs,
    String vaultId, {
    required DateTime now,
    String? end = kOldVaultsEnd,
  }) {
    final [at, ...rest] = (prefs.getString(_key(vaultId)) ?? '').split('\n');
    final told = DateTime.tryParse(at);
    if (told == null || rest.join() != (end ?? '')) return true;
    final since = now.difference(told);
    return since.isNegative || since >= pause;
  }

  static Future<void> rest(
    SharedPreferences prefs,
    String vaultId, {
    required DateTime now,
    String? end = kOldVaultsEnd,
  }) => prefs.setString(
    _key(vaultId),
    '${now.toUtc().toIso8601String()}\n${end ?? ''}',
  );

  static Future<void> opened(String vaultId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await rest(prefs, vaultId, now: DateTime.now());
    } catch (_) {}
  }
}

final oldVaultFundedProvider = FutureProvider.autoDispose<bool?>((ref) async {
  final id = ref.watch(vaultProvider.select((v) => v.activeId));
  final live = ref.watch(vaultProvider.select((v) => v.balance?.totalZat));
  if (id == null) return null;
  final zat = live ?? (await VaultSummaries.read(id)).balanceZat;
  return zat == null ? null : oldVaultHoldsMoney(zat);
});

final oldVaultAlarmProvider = FutureProvider.autoDispose<bool>((ref) async {
  final id = ref.watch(vaultProvider.select((v) => v.activeId));
  final funded = await ref.watch(oldVaultFundedProvider.future);
  if (id == null || funded != true) return false;
  final left = await OldVaultSnooze.left(id);
  if (left == Duration.zero) return true;
  final timer = Timer(left, ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return false;
});

Future<void> hideOldVaultAlarm(WidgetRef ref) async {
  final id = ref.read(vaultProvider).activeId;
  if (id == null) return;
  final container = ProviderScope.containerOf(ref.context, listen: false);
  await OldVaultSnooze.start(id);
  container.invalidate(oldVaultAlarmProvider);
}

enum OldVaultRest {
  checking(kOldVaultChecking),
  waiting(kOldVaultWaiting),
  confirming(kOldVaultConfirming),
  removable(kOldVaultRemovable);

  const OldVaultRest(this.words);

  final String words;
}

const kOldVaultSettled = 10;

const _expiryMargin = 30;

const kOldVaultFresh = Duration(minutes: 10);

bool _mayStillMove(rust.ProposalInfo p, int height) =>
    p.stillSendable ||
    ((p.stage == rust.ProposalStage.open ||
            p.stage == rust.ProposalStage.approved) &&
        !proposalExpired(p, height - _expiryMargin));

bool _sentLately(rust.ProposalInfo p, int height) =>
    p.stage == rust.ProposalStage.sent &&
    (p.expiryHeight <= 0 || height <= p.expiryHeight + _expiryMargin);

final oldVaultRestProvider = Provider.autoDispose<OldVaultRest>((ref) {
  final vault = ref.watch(vaultProvider);
  final proposals = ref.watch(proposalsProvider);
  final received = ref.watch(receivedProvider);
  final balance = vault.balance;
  final syncedAt = vault.syncedAt[vault.activeId];
  if (balance == null ||
      syncedAt == null ||
      DateTime.now().difference(syncedAt) > kOldVaultFresh ||
      vault.syncError != null ||
      !proposals.loaded ||
      proposals.error != null ||
      proposals.newerVersionEntries > 0 ||
      !received.loaded) {
    return OldVaultRest.checking;
  }
  final height = balance.height;
  if (proposals.items.any((p) => _mayStillMove(p, height))) {
    return OldVaultRest.waiting;
  }
  if (balance.incomingPendingZat + balance.changePendingZat > BigInt.zero ||
      received.items.any((r) => r.minedHeight == 0)) {
    return OldVaultRest.confirming;
  }
  var rest = OldVaultRest.removable;
  for (final p in proposals.items.where((p) => _sentLately(p, height))) {
    final txid = p.txid;
    final facts = txid == null
        ? null
        : ref.watch(txChainFactsProvider(txid)).value;
    if (facts == null) return OldVaultRest.checking;
    if (facts.minedHeight == 0 || facts.confirmations < kOldVaultSettled) {
      rest = OldVaultRest.confirming;
    }
  }
  return rest;
});

String oldVaultEmptyTitle(BigInt? zat) => (zat ?? BigInt.zero) == BigInt.zero
    ? kOldVaultEmptyTitle
    : kOldVaultLeftoverTitle;

class OldVaultEmptyCard extends ConsumerWidget {
  const OldVaultEmptyCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zat = ref.watch(vaultProvider.select((v) => v.balance?.totalZat));
    if (zat == null || oldVaultHoldsMoney(zat)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: NoticeCard(
        title: oldVaultEmptyTitle(zat),
        body: ref.watch(oldVaultRestProvider).words,
        icon: AppIcons.wallet,
        whole: true,
        onTap: () => context.push(kOldVaultPath),
      ),
    );
  }
}

Future<void> removeOldVault(BuildContext context, WidgetRef ref) async {
  final vault = ref.read(vaultProvider);
  await confirmRemoveVault(
    context,
    ref,
    vaultId: vault.activeId!,
    name: vault.summary?.name ?? 'this vault',
    threshold: vault.summary?.threshold,
    linked: vault.isLinked,
    empty: true,
  );
}

class OldVaultCard extends ConsumerWidget {
  const OldVaultCard({super.key, this.end = kOldVaultsEnd});

  final String? end;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(oldVaultAlarmProvider).value != true) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: NoticeCard(
        title: oldVaultTitle(end),
        body: kOldVaultWhy,
        whole: true,
        onTap: () => context.push(kOldVaultPath),
        action: AppButton(
          expand: true,
          onPressed: () => context.push('/send'),
          child: const Text(kOldVaultMove),
        ),
      ),
    );
  }
}

class OldVaultNoticeScreen extends ConsumerStatefulWidget {
  const OldVaultNoticeScreen({super.key});

  @override
  ConsumerState<OldVaultNoticeScreen> createState() =>
      _OldVaultNoticeScreenState();
}

class _OldVaultNoticeScreenState extends ConsumerState<OldVaultNoticeScreen> {
  @override
  void initState() {
    super.initState();
    final id = ref.read(vaultProvider).activeId;
    if (id != null) unawaited(OldVaultReminder.opened(id));
  }

  Future<void> _later() async {
    await hideOldVaultAlarm(ref);
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final funded = ref.watch(oldVaultFundedProvider).value;
    final alarm = ref.watch(oldVaultAlarmProvider).value ?? false;
    final rest = funded == false ? ref.watch(oldVaultRestProvider) : null;
    return ZafeScreen(
      title: 'This vault',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (funded != false) ...[
            AppButton(
              expand: true,
              onPressed: () => context.push('/send'),
              child: const Text(kOldVaultMove),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          if (rest == OldVaultRest.removable) ...[
            AppButton(
              expand: true,
              variant: AppButtonVariant.secondary,
              onPressed: () => unawaited(removeOldVault(context, ref)),
              child: Text('Remove from $thisDevice'),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          if (alarm)
            AppButton(
              expand: true,
              variant: AppButtonVariant.ghost,
              onPressed: () => unawaited(_later()),
              child: const Text(kOldVaultLater),
            )
          else
            const OldVaultGuideButton(),
        ],
      ),
      children: [
        OldVaultNoticeBody(
          canSign: ref.watch(vaultProvider.select((v) => v.canSign)),
          empty: funded == false,
          rest: rest ?? OldVaultRest.checking,
          title: funded == false
              ? oldVaultEmptyTitle(
                  ref.watch(vaultProvider.select((v) => v.balance?.totalZat)),
                )
              : null,
        ),
      ],
    );
  }
}

class OldVaultGuideButton extends StatelessWidget {
  const OldVaultGuideButton({super.key});

  @override
  Widget build(BuildContext context) => AppButton(
    expand: true,
    variant: AppButtonVariant.ghost,
    onPressed: () => unawaited(
      launchUrl(
        Uri.parse(kDocsOldVaultsUrl),
        mode: LaunchMode.externalApplication,
      ),
    ),
    child: const Text('Read the guide'),
  );
}

class OldVaultNoticeBody extends StatelessWidget {
  const OldVaultNoticeBody({
    super.key,
    required this.canSign,
    this.empty = false,
    this.rest = OldVaultRest.removable,
    this.title,
    this.end = kOldVaultsEnd,
  });

  final bool canSign;
  final bool empty;
  final OldVaultRest rest;
  final String? title;
  final String? end;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sendAll = canSign ? 'Send all' : 'Send all on your phone';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title ?? (empty ? kOldVaultEmptyTitle : oldVaultTitle(end)),
          style: AppTypography.title.copyWith(color: colors.text.accent),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          empty ? rest.words : kOldVaultWhy,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (empty)
          const PointRow(
            icon: AppIcons.arrowDownCircle,
            title: 'Stop using its address',
            body: kOldVaultEmptyWhy,
          )
        else ...[
          const PointRow(
            icon: AppIcons.users,
            title: 'Agree on where it goes',
            body:
                'A shielded wallet one of you holds, or split across your own '
                'wallets. Whoever holds a wallet controls what\'s in it.',
          ),
          PointRow(
            icon: AppIcons.plane,
            title: 'Send a small amount first',
            body: 'Payments work as before. Once it arrives, use $sendAll.',
          ),
          PointRow(
            icon: AppIcons.lock,
            title: canSign ? 'Keep Zafe and the backup' : 'Keep Zafe',
            body: 'Until everything has arrived.',
          ),
        ],
        PointRow(
          icon: AppIcons.help,
          title: empty ? 'A tiny amount can stay' : 'If some of it stays',
          body: empty
              ? kOldVaultDust
              : 'Money in a waiting payment, or still confirming, comes free '
                    'later. Use $sendAll again. $kOldVaultDust',
          last: true,
        ),
      ],
    );
  }
}

class NewVaultsStoppedScreen extends StatelessWidget {
  const NewVaultsStoppedScreen({super.key, this.invited = false});

  final bool invited;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final body = AppTypography.bodyMedium.copyWith(
      color: colors.text.secondary,
    );
    return ZafeScreen(
      title: invited ? 'Join a vault' : 'New vault',
      bottom: const OldVaultGuideButton(),
      children: [
        Text(
          kNewVaultsTitle,
          style: AppTypography.title.copyWith(color: colors.text.accent),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(kNewVaultsWhy, style: body),
        if (invited) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            'Ask the person who invited you to cancel this setup.',
            style: body,
          ),
        ],
      ],
    );
  }
}
