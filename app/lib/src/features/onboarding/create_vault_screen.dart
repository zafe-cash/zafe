import '../send/send_screen.dart' show zecDecimal;
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../core/storage/member_names.dart';
import '../../core/storage/my_name.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/mobile/mobile_list_row.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../payments/payment_widgets.dart'
    show InfoStrip, PageNote, kPublicVaultNote;
import '../../core/widgets/mobile_text_field.dart';
import '../../providers/endpoints_provider.dart';
import '../../providers/vault_provider.dart';
import '../settings/relay_picker.dart';
import '../../core/config/network_config.dart';
import '../../core/widgets/app_switch.dart';
import '../../core/widgets/decimal_amount_input_formatter.dart';
import '../../rust/api/payments.dart' as rust_payments;
import '../../rust/api/vault.dart' as rust_vault;
import '../payments/payment_page_model.dart' show daysText;
import '../policy/spending_policy_screen.dart'
    show
        DeskPolicyRule,
        PolicyRuleCard,
        kLimitDelay,
        kLimitEvery,
        kLimitTitle,
        kPolicyDelays,
        kPolicyPeriods;
import 'onboarding_art.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_activity.dart' show DeskSegmented;
import '../../desktop/desk_onboarding.dart';
import '../settings/settings_screen.dart' show DeskSwitch;
import '../../desktop/desktop_kit.dart';
import 'setup_words.dart';

part '../../desktop/desk_create.dart';

class CreateVaultScreen extends ConsumerStatefulWidget {
  const CreateVaultScreen({super.key});

  @override
  ConsumerState<CreateVaultScreen> createState() => _CreateVaultScreenState();
}

class _CreateVaultScreenState extends ConsumerState<CreateVaultScreen> {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _myName = TextEditingController();
  final _myNameFocus = FocusNode();
  late final _sizes = rust_vault.vaultSizes();
  int _members = 3;
  int _threshold = 2;
  bool _busy = false;

  int _expiryDays = 7;
  static const _expiryChoices = [1, 3, 7, 14];

  bool _more = false;

  bool _policyOn = false;
  final _limit = TextEditingController(text: '50');
  final _limitFocus = FocusNode();
  int _period = 7;
  int _delay = 1;

  rust_vault.SpendingPolicy? get _policy {
    if (!_policyOn) return null;
    final zat = rust_payments.parseZec(text: _limit.text.trim());
    if (zat == null || zat <= BigInt.zero) return null;
    return rust_vault.SpendingPolicy(
      limitZat: zat,
      periodDays: _period,
      delayDays: _delay,
    );
  }

  Widget _policyChoices(
    String label,
    List<int> options,
    int selected,
    int Function(int) shown,
    ValueChanged<int> onPick,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: AppTypography.labelMedium.copyWith(
          color: context.colors.text.secondary,
        ),
      ),
      const SizedBox(height: AppSpacing.xs),
      Row(
        children: [
          for (final o in options) ...[
            if (o != options.first) const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: AppButton(
                expand: true,
                size: AppButtonSize.medium,
                variant: o == selected
                    ? AppButtonVariant.primary
                    : AppButtonVariant.secondary,
                onPressed: _busy ? null : () => setState(() => onPick(o)),
                child: Text(daysText(shown(o))),
              ),
            ),
          ],
        ],
      ),
    ],
  );
  String? _relayUrl;
  String? _createToken;

  final _windowKey = GlobalKey();
  final _limitKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    unawaited(
      MyName.lastUsed().then((n) {
        if (mounted && _myName.text.isEmpty) _myName.text = n;
      }),
    );
    final prefill = ref.read(createPrefillProvider);
    if (prefill != null) {
      _name.text = prefill.name;
      _members = prefill.members;
      _threshold = prefill.threshold;
      if (_expiryChoices.contains(prefill.expiryDays)) {
        _expiryDays = prefill.expiryDays;
      }
      _relayUrl = prefill.relayUrl;
      _createToken = prefill.createToken;
      if (prefill.policy case final policy?) {
        _policyOn = true;
        _limit.text = zecDecimal(policy.limitZat);
        _period = policy.periodDays;
        _delay = policy.delayDays;
      }
      _more =
          _relayUrl != null &&
          _relayUrl != ref.read(endpointsProvider).relayUrl;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(createPrefillProvider.notifier).set(null);
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    _myName.dispose();
    _myNameFocus.dispose();
    _limit.dispose();
    _limitFocus.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vaultProvider.notifier)
          .createVault(
            name: _name.text.trim(),
            threshold: _threshold,
            members: _members,
            expiryDays: _expiryDays,
            myName: _myName.text,
            relayUrl: _relayUrl,
            createToken: _createToken,
            policy: _policy,
          );
      if (mounted) context.go('/setup');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickRelay(String current) async {
    final choice = await showRelayPicker(
      context,
      title: 'Server',
      selectedUrl: current,
      token: _createToken,
    );
    if (choice == null || !mounted) return;
    setState(() {
      _relayUrl = choice.url;
      _createToken = choice.token;
    });
  }

  void _deskRefresh() => setState(() {});

  void _deskSet(VoidCallback change) => setState(change);

  @override
  Widget build(BuildContext context) {
    if (isDesktopPlatform) return _desk();
    final colors = context.colors;
    final relayUrl = _relayUrl ?? ref.watch(endpointsProvider).relayUrl;
    final valid =
        _name.text.trim().isNotEmpty &&
        _threshold >= 2 &&
        _threshold <= _members;
    return ZafeScreen(
      title: 'New vault',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ActionButton(
            label: 'Create vault',
            enabled: valid && (!_policyOn || _policy != null),
            errorFallback: 'Couldn\'t create the vault. Try again.',
            onPressed: _create,
          ),
          if (_name.text.trim().isEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            const PageNote('Name the vault first.'),
          ],
        ],
      ),
      children: [
        const OnboardingBanner('create_stones', aspectRatio: 1080 / 280),
        const SizedBox(height: AppSpacing.md),
        Text(
          'Vault name',
          style: AppTypography.labelMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        MobileTextField(
          controller: _name,
          focusNode: _nameFocus,
          hintText: 'e.g. Grants committee',
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          'Your name',
          style: AppTypography.labelMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        MobileTextField(
          controller: _myName,
          focusNode: _myNameFocus,
          hintText: kOthersSeeIt,
          inputFormatters: [
            MemberNames.ownName,
            LengthLimitingTextInputFormatter(MemberNames.maxLength),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            children: [
              _Stepper(
                label: 'Signers',
                counts: 'signers',
                value: _members,
                min: _sizes.fewestMembers,
                max: _sizes.mostMembers,
                onChanged: (v) => setState(() {
                  _members = v;
                  if (_threshold > v) _threshold = v;
                }),
              ),
              const SizedBox(height: AppSpacing.sm),
              _Stepper(
                label: 'Approvals needed',
                counts: 'approvals',
                value: _threshold,
                min: 2,
                max: _members,
                onChanged: (v) => setState(() => _threshold = v),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          whatLosingKeysMeans(threshold: _threshold, signers: _members),
          style: AppTypography.bodySmall.copyWith(color: colors.text.secondary),
        ),
        if (_threshold == _members) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            loseOneLoseAll(_members),
            style: AppTypography.bodySmall.copyWith(color: colors.text.warning),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        const InfoStrip(kPublicVaultNote, icon: AppIcons.globe),
        const SizedBox(height: AppSpacing.md),
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: _busy
                    ? null
                    : () => setState(() => _policyOn = !_policyOn),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Spending limit',
                        style: AppTypography.labelLarge.copyWith(
                          color: colors.text.accent,
                        ),
                      ),
                    ),
                    AppSwitch(
                      value: _policyOn,
                      semanticsLabel: 'Spending limit',
                      onChanged: _busy
                          ? null
                          : (on) => setState(() => _policyOn = on),
                    ),
                  ],
                ),
              ),
              if (_policyOn) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Payments past a limit wait, and any signer can cancel one.',
                  style: AppTypography.bodySmall.copyWith(
                    color: colors.text.secondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (_policyOn) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            'Limit',
            style: AppTypography.labelMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          MobileTextField(
            controller: _limit,
            focusNode: _limitFocus,
            hintText: '50',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              DecimalAmountInputFormatter(maxFractionDigits: 8, maxLength: 17),
            ],
            onChanged: (_) => setState(() {}),
            trailing: Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: Text(
                kZcashDefaultCurrencyTicker,
                style: AppTypography.labelLarge.copyWith(
                  color: colors.text.secondary,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          _policyChoices(
            'Every',
            kPolicyPeriods,
            _period,
            (d) => d,
            (d) => _period = d,
          ),
          const SizedBox(height: AppSpacing.md),
          _policyChoices(
            'Over the limit, goes out after',
            kPolicyDelays,
            _delay,
            (d) => d + 1,
            (d) => _delay = d,
          ),
          if (_policy case final policy?) ...[
            const SizedBox(height: AppSpacing.md),
            PolicyRuleCard(
              policy: policy,
              threshold: _threshold,
              members: _members,
            ),
          ],
        ],
        const SizedBox(height: AppSpacing.md),
        if (!_more)
          Center(
            child: AppButton(
              variant: AppButtonVariant.ghost,
              size: AppButtonSize.small,
              onPressed: () => setState(() => _more = true),
              child: const Text('More options'),
            ),
          )
        else ...[
          Text(
            'Unsent payments expire after',
            style: AppTypography.labelMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              for (final d in _expiryChoices) ...[
                if (d != _expiryChoices.first)
                  const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: AppButton(
                    expand: true,
                    size: AppButtonSize.medium,
                    variant: d == _expiryDays
                        ? AppButtonVariant.primary
                        : AppButtonVariant.secondary,
                    onPressed: _busy
                        ? null
                        : () => setState(() => _expiryDays = d),
                    child: Text('$d day${d == 1 ? '' : 's'}'),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'A payment nobody finishes is dropped after this. This can\'t be changed later.',
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          CreateRelayRow(
            host: relayHost(relayUrl),
            onTap: _busy ? null : () => _pickRelay(relayUrl),
          ),
        ],
      ],
    );
  }
}

class CreateRelayRow extends StatelessWidget {
  const CreateRelayRow({super.key, required this.host, this.onTap});

  final String host;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: MobileListRow(
        leading: AppIcon(AppIcons.endpoint, size: 20, color: colors.icon.muted),
        label: 'Server',
        value: host,
        valueColor: colors.text.secondary,
        showChevron: true,
        minRowHeight: 48,
        onTap: onTap,
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.label,
    required this.counts,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String counts;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget button(String icon, String does, bool enabled, int next) =>
        AppButton(
          variant: AppButtonVariant.secondary,
          size: AppButtonSize.mediumLarge,
          onPressed: enabled ? () => onChanged(next) : null,
          child: Semantics(
            label: '$does $counts',
            child: AppIcon(icon, size: 16),
          ),
        );
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: AppTypography.bodyMedium.copyWith(color: colors.text.accent),
          ),
        ),
        button(AppIcons.cancel, 'Fewer', value > min, value - 1),
        SizedBox(
          width: 44,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: AppTypography.headlineSmall.copyWith(
              color: colors.text.accent,
            ),
          ),
        ),
        button(AppIcons.plus, 'More', value < max, value + 1),
      ],
    );
  }
}
