import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/errors/zafe_error_copy.dart';
import '../core/storage/zafe_secure_store.dart';
import '../features/onboarding/leave_setup.dart' show openVault;
import '../features/signers/change_model.dart' show kSwitchLabel;
import '../providers/endpoints_provider.dart';
import '../providers/vault_names_provider.dart';
import '../providers/proposals_provider.dart';
import '../providers/vault_provider.dart';
import '../rust/api/error.dart' show ZafeError, ZafeErrorKind;
import '../rust/api/linked.dart' as linked_api;
import 'desk_onboarding.dart';
import 'desktop_kit.dart';

const _unlinkedPrefix = 'zafe_unlinked_';

bool isUnlinkedError(Object? e) =>
    e is ZafeError && e.kind == ZafeErrorKind.unlinked;

(String, String)? linkWait(Object? e) => switch (e) {
  ZafeError(kind: ZafeErrorKind.notLinkedHere) => (
    'Not linked on this server',
    'Open Zafe on your phone.',
  ),
  ZafeError(kind: ZafeErrorKind.linkedVaultMoved) => (
    'This vault moved servers',
    'Follow it to keep seeing new payments.',
  ),
  ZafeError(kind: ZafeErrorKind.linkedVaultPhoneFirst) => (
    'This vault changed signers',
    kFinishOnPhone,
  ),
  ZafeError(kind: ZafeErrorKind.linkedVaultChanged) => (kHasNewAddress, ''),
  _ => null,
};

bool canFollow(Object? e) =>
    e is ZafeError &&
    (e.kind == ZafeErrorKind.linkedVaultMoved ||
        e.kind == ZafeErrorKind.linkedVaultChanged);

String followLabel(Object? e) =>
    e is ZafeError && e.kind == ZafeErrorKind.linkedVaultChanged
    ? kSwitchLabel
    : 'Follow';

class UnlinkedDays extends Notifier<Map<String, DateTime>> {
  @override
  Map<String, DateTime> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final found = <String, DateTime>{};
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(_unlinkedPrefix)) continue;
      final at = DateTime.tryParse(prefs.getString(key) ?? '');
      if (at != null) found[key.substring(_unlinkedPrefix.length)] = at;
    }
    if (found.isNotEmpty) state = {...found, ...state};
  }

  Future<void> mark(String vaultId) async {
    if (state.containsKey(vaultId)) return;
    final now = DateTime.now();
    state = {...state, vaultId: now};
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('$_unlinkedPrefix$vaultId') == null) {
      await prefs.setString('$_unlinkedPrefix$vaultId', now.toIso8601String());
    }
  }

  Future<void> clear(String vaultId) async {
    state = {...state}..remove(vaultId);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_unlinkedPrefix$vaultId');
  }
}

final unlinkedDaysProvider =
    NotifierProvider<UnlinkedDays, Map<String, DateTime>>(UnlinkedDays.new);

class FollowError extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(vaultProvider.select((v) => v.vaultKey));
    return null;
  }

  void set(String? message) => state = message;
}

final followErrorProvider = NotifierProvider<FollowError, String?>(
  FollowError.new,
);

const kHasNewAddress = 'The vault has a new address';
const kFollowNotYet =
    'Your phone hasn\'t sent the move yet. Open Zafe on your phone, then try again.';

Future<void> followLinkedMove(WidgetRef ref) async {
  final vault = ref.read(vaultProvider);
  final seeds = vault.identity;
  final view = vault.view;
  final id = vault.activeId;
  if (seeds == null || view == null || id == null) return;
  ref.read(followErrorProvider.notifier).set(null);
  try {
    final next = await linked_api.followLinkedMove(
      seeds: seeds,
      view: view,
      lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
    );
    await ref.read(vaultProvider.notifier).replaceView(id, next);
    await ref.read(proposalsProvider.notifier).refreshFresh();
  } catch (e) {
    debugPrint('follow move: ${describeError(e)}');
    ref
        .read(followErrorProvider.notifier)
        .set(
          e is ZafeError &&
                  (e.kind == ZafeErrorKind.other ||
                      e.kind == ZafeErrorKind.linkedVaultPhoneFirst)
              ? kFollowNotYet
              : zafeErrorMessage(e, fallback: kFollowNotYet),
        );
  }
}

Future<void> deskUnlink(WidgetRef ref) async {
  final vault = ref.read(vaultProvider);
  final seeds = vault.identity;
  final view = vault.view;
  final id = vault.activeId;
  if (seeds == null || view == null || id == null) return;
  await linked_api.unlinkThisComputer(seeds: seeds, view: view);
  await ref.read(unlinkedDaysProvider.notifier).mark(id);
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String unlinkedDay(DateTime at) {
  final l = at.toLocal();
  return '${_months[l.month - 1]} ${l.day}';
}

class DeskUnlinkedView extends StatelessWidget {
  const DeskUnlinkedView({
    super.key,
    required this.vaultName,
    required this.on,
    required this.onLinkAgain,
    required this.onRemove,
    this.removing = false,
    this.error,
  });

  final String vaultName;
  final DateTime on;
  final VoidCallback onLinkAgain;
  final VoidCallback onRemove;
  final bool removing;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskSplit(
      art: 'link_window',
      muted: true,
      showBack: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DeskHeading(
            title: 'Unlinked on ${unlinkedDay(on)}',
            sub:
                '$vaultName no longer reaches this computer. What it already '
                'saw stays readable to whoever has it.',
          ),
          const SizedBox(height: 26),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DeskButton(
                label: 'Link again',
                large: true,
                onPressed: removing ? null : onLinkAgain,
              ),
              DeskButton(
                label: 'Remove vault',
                kind: DeskButtonKind.ghost,
                busy: removing,
                onPressed: removing ? null : onRemove,
              ),
            ],
          ),
          if (error != null) DeskNote(error!, color: d.destructiveText),
        ],
      ),
    );
  }
}

class DeskUnlinked extends ConsumerStatefulWidget {
  const DeskUnlinked({super.key, required this.vaultId, required this.on});

  final String vaultId;
  final DateTime on;

  @override
  ConsumerState<DeskUnlinked> createState() => _DeskUnlinkedState();
}

class _DeskUnlinkedState extends ConsumerState<DeskUnlinked> {
  bool _removing = false;
  String? _error;

  Future<void> _remove() async {
    setState(() {
      _removing = true;
      _error = null;
    });
    try {
      final left = await ref
          .read(vaultProvider.notifier)
          .removeVault(widget.vaultId, told: const ToldOfKey(KeyStage.linked));
      if (left != SetupLeft.gone) {
        if (!mounted) return;
        setState(() => _removing = false);
        return await openVault(context, ref, widget.vaultId);
      }
      await ref.read(unlinkedDaysProvider.notifier).clear(widget.vaultId);
      if (mounted) context.go('/home');
    } catch (e) {
      if (mounted) {
        setState(() {
          _removing = false;
          _error = zafeErrorMessage(
            e,
            fallback: 'Couldn\'t remove the vault. Try again.',
          );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final name =
        ref.watch(activeVaultNameProvider) ??
        ref.watch(vaultProvider).summary?.name ??
        'This vault';
    return DeskUnlinkedView(
      vaultName: name,
      on: widget.on,
      removing: _removing,
      error: _error,
      onLinkAgain: () => context.push('/link'),
      onRemove: () => unawaited(_remove()),
    );
  }
}
