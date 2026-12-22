import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:zafe/src/core/layout/mobile/app_mobile_sheet.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/app_switch.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/core/widgets/point_row.dart';
import 'package:zafe/src/features/home/needs_you.dart';
import 'package:zafe/src/features/onboarding/onboarding_art.dart';
import 'package:zafe/src/features/proposals/proposal_timeline.dart';

import 'ui3_kit.dart';
import 'ui3_parts.dart';
import 'ui3_payments.dart' show recentRows;

const _title = 'Spending policy';
const _applies = 'Thu, Dec 24, around 10:00';

Widget _settings({required String policy}) => Builder(
  builder: (context) => tabShell(
    tab: 3,
    body: SafeArea(
      bottom: false,
      child: Column(
        children: [
          const MobileTopNav.back(title: 'Settings'),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sm,
                AppSpacing.s,
                AppSpacing.sm,
                112,
              ),
              children: [
                SettingsGroup(
                  title: 'Privacy',
                  rows: [
                    settingsRow(
                      context,
                      icon: AppIcons.tor,
                      label: 'Use Tor',
                      trailing: AppSwitch(value: true, onChanged: (_) {}),
                    ),
                    settingsRow(
                      context,
                      icon: AppIcons.eye,
                      label: 'Hide amounts',
                      trailing: AppSwitch(value: false, onChanged: (_) {}),
                    ),
                  ],
                ),
                gapM,
                SettingsGroup(
                  title: 'Security',
                  rows: [
                    settingsRow(
                      context,
                      icon: AppIcons.lock,
                      label: 'Lock app',
                      value: 'After 1 minute',
                      chevron: true,
                    ),
                  ],
                ),
                gapM,
                SettingsGroup(
                  title: 'Grants',
                  rows: [
                    settingsRow(
                      context,
                      icon: AppIcons.lock,
                      label: 'Back up',
                      value: 'Saved',
                      chevron: true,
                    ),
                    settingsRow(
                      context,
                      icon: AppIcons.time,
                      label: _title,
                      value: policy,
                      chevron: true,
                    ),
                    settingsRow(
                      context,
                      icon: AppIcons.shieldKeyhole,
                      label: 'How it\'s protected',
                      chevron: true,
                    ),
                    settingsRow(
                      context,
                      icon: AppIcons.server,
                      label: 'Server',
                      value: 'relay.zafe.cash',
                      chevron: true,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  ),
);

Widget _headline(BuildContext context, String text) => Text(
  text,
  style: AppTypography.headlineSmall.copyWith(
    color: context.colors.text.accent,
  ),
);

Widget _editor({
  required String limit,
  String period = '7 days',
  String delay = '1 day',
  required Widget applies,
  String? was,
}) => ZafeScreen(
  title: _title,
  bottom: ActionButton(
    label: 'Propose and approve',
    onPressed: () async {},
  ),
  children: [
    const FieldLabel('Limit'),
    gap,
    Field(limit, suffix: kTicker),
    if (was != null) ...[gap, Note(was, start: true)],
    gapM,
    Choices(
      label: 'Counted over',
      options: const ['1 day', '7 days', '30 days'],
      selected: period,
    ),
    gapM,
    Choices(
      label: 'Wait above the limit',
      options: const ['1 day', '3 days', '7 days'],
      selected: delay,
    ),
    gapM,
    RuleCard(limit: limit, period: period, delay: delay),
    gapS,
    applies,
  ],
);

Widget _on({
  Widget? top,
  int k = 2,
  int n = 3,
  List<Widget> bottom = const [],
  Widget? under,
}) => Builder(
  builder: (context) => ZafeScreen(
    title: _title,
    bottom: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: bottom,
    ),
    children: [
      if (top != null) ...[top, gapM],
      RuleCard(k: k, n: n),
      if (under != null) ...[gapS, under],
      gapM,
      Rows(const [
        DetailRow(label: 'Sent in the last 7 days', value: '18.5 of 50 $kTicker'),
      ]),
      gapS,
      MobileSurfaceCard(
        cornerRadius: AppRadii.large,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        child: settingsRow(
          context,
          icon: AppIcons.help,
          label: 'How it\'s enforced',
          chevron: true,
        ),
      ),
    ],
  ),
);

Widget _enforced(BuildContext context) => MobileModalScaffold(
  title: 'How it\'s enforced',
  onClose: () {},
  child: const Column(
    children: [
      PointRow(
        icon: AppIcons.globe,
        title: 'The network holds the wait',
        body:
            'A payment that waits can\'t be confirmed before its date, whatever app anyone uses.',
      ),
      PointRow(
        icon: AppIcons.users,
        title: 'Signers\' apps count the limit',
        body:
            'Each Zafe adds up what left the vault and won\'t approve past the limit without the wait. Signers who all use other software can skip it.',
      ),
      PointRow(
        icon: AppIcons.cross,
        title: 'A cancel can fail',
        body:
            'It works when the signers approved in Zafe. Approvers on other software can hold back their part, and then a cancelled payment still goes out.',
        last: true,
      ),
    ],
  ),
);

Widget _policyAsk({
  required String what,
  required String was,
  required Widget strip,
  List<Widget> rows = const [],
}) => ZafeScreen(
  title: 'Policy change',
  bottom: approveDecline(),
  children: [
    ChangeAsk(
      asker: maya,
      line: 'Maya asks to change the spending policy',
      what: what,
      was: was,
      children: [
        strip,
        if (rows.isNotEmpty) ...[gapM, Rows(rows)],
        gapM,
        const ProposalTimeline(
          steps: [
            TimelineStep(stDone, 'Proposed by Maya', 'Dec 22, 10:00'),
            TimelineStep(stDone, 'Approved by Maya'),
            TimelineStep(stNow, 'Waiting for 1 more approval', 'You or Ravi'),
          ],
        ),
      ],
    ),
  ],
);

Widget _create({required bool policy}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'New vault',
      bottom: ActionButton(label: 'Create vault', onPressed: () async {}),
      children: [
        if (!policy) ...[const OnboardingBanner('create_stones'), gapM],
        if (!policy) ...[
          const FieldLabel('Vault name'),
          gap,
          const Field('Grants', hint: 'e.g. Grants committee'),
          gapM,
          const FieldLabel('Your name'),
          gap,
          const Field('', hint: 'Shown to the other signers'),
          gapM,
        ],
        const MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            children: [
              CountStepper(label: 'Signers', value: 3),
              SizedBox(height: AppSpacing.sm),
              CountStepper(
                label: 'Approvals needed',
                value: 2,
                canLower: false,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Payments need 2 of 3 signers. If more than 1 signer loses their key, the funds can\'t be recovered.',
          style: AppTypography.bodySmall.copyWith(color: colors.text.secondary),
        ),
        gapM,
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _title,
                      style: AppTypography.bodyMedium.copyWith(
                        color: colors.text.accent,
                      ),
                    ),
                  ),
                  AppSwitch(value: policy, onChanged: (_) {}),
                ],
              ),
              if (!policy) ...[
                gap,
                Text(
                  'Make payments past a limit wait, so any signer can cancel one nobody expected.',
                  style: AppTypography.bodySmall.copyWith(
                    color: colors.text.secondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (policy) ...[
          gapM,
          const FieldLabel('Limit'),
          gap,
          const Field('50', suffix: kTicker),
          gapM,
          const Choices(
            label: 'Counted over',
            options: ['1 day', '7 days', '30 days'],
            selected: '7 days',
          ),
          gapM,
          const Choices(
            label: 'Wait above the limit',
            options: ['1 day', '3 days', '7 days'],
            selected: '1 day',
          ),
          gapM,
          const RuleCard(),
        ],
        gapM,
        Center(
          child: AppButton(
            variant: AppButtonVariant.ghost,
            size: AppButtonSize.small,
            onPressed: () {},
            child: const Text('More options'),
          ),
        ),
      ],
    );
  },
);

Widget joinScreen({required String fact, String name = ''}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Join a vault',
      bottom: ActionButton(label: 'Join vault', onPressed: () async {}),
      children: [
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Grants',
                style: AppTypography.headlineSmall.copyWith(
                  color: colors.text.accent,
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                fact,
                style: AppTypography.bodyMedium.copyWith(
                  color: colors.text.secondary,
                ),
              ),
            ],
          ),
        ),
        gapS,
        const RuleCard(),
        gapM,
        const FieldLabel('Your name'),
        gap,
        Field(name, hint: 'Shown to the other signers'),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Join only if you expected this invite. You\'ll compare safety words with the signers first.',
          style: AppTypography.bodySmall.copyWith(color: colors.text.secondary),
        ),
      ],
    );
  },
);

List<Shot> policyShots() => [
  Shot('settings-off', baseOverrides(), child: () => _settings(policy: 'Off')),
  Shot(
    'settings-on',
    baseOverrides(),
    child: () => _settings(policy: '50 $kTicker in 7 days'),
  ),
  Shot(
    'policy-off',
    baseOverrides(),
    child: () => Builder(
      builder: (context) => ZafeScreen(
        title: _title,
        bottom: primary('Set a policy'),
        children: [
          _headline(context, 'Every payment goes out when 2 of 3 approve.'),
          gapM,
          const PointRow(
            icon: AppIcons.time,
            title: 'Make payments past a limit wait',
            body:
                'You set the limit and the wait: 1, 3 or 7 days before they go out.',
          ),
          const PointRow(
            icon: AppIcons.cross,
            title: 'Any signer can cancel one that waits',
            body: 'Time to notice a payment nobody expected.',
          ),
          const PointRow(
            icon: AppIcons.users,
            title: 'Setting or changing it takes 2 of 3',
            body: 'Every payment still needs 2 approvals.',
            last: true,
          ),
        ],
      ),
    ),
  ),
  Shot(
    'policy-set',
    baseOverrides(),
    child: () => _editor(
      limit: '50',
      applies: const NextStrip(
        'Applies when 2 of 3 approve',
        icon: AppIcons.checkCircle,
      ),
    ),
  ),
  Shot(
    'policy-on',
    baseOverrides(),
    child: () => _on(bottom: [secondary('Change'), gap, ghost('Turn off')]),
  ),
  Shot(
    'policy-on-2of2',
    baseOverrides(),
    child: () => _on(
      k: 2,
      n: 2,
      under: const Note(
        'With 2 of 2, a signer on other software can block a cancel.',
        start: true,
      ),
      bottom: [secondary('Change'), gap, ghost('Turn off')],
    ),
  ),
  Shot(
    'policy-enforced',
    baseOverrides(),
    child: () => Builder(
      builder: (context) => Stack(
        children: [
          _on(bottom: [secondary('Change'), gap, ghost('Turn off')]),
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () =>
                  showAppMobileSheet<void>(context: context, builder: _enforced),
            ),
          ),
        ],
      ),
    ),
    after: (tester) => tester.tapAt(const Offset(100, 300)),
  ),
  Shot(
    'policy-change-looser',
    baseOverrides(),
    child: () => _editor(
      limit: '200',
      was: 'Now 50 $kTicker',
      applies: const NextStrip(
        'Applies $_applies',
        detail:
            'Looser than now, so it waits like a payment over the limit. The current policy holds until then.',
      ),
    ),
  ),
  Shot(
    'policy-change-stricter',
    baseOverrides(),
    child: () => _editor(
      limit: '20',
      was: 'Now 50 $kTicker',
      applies: const NextStrip(
        'Applies when 2 of 3 approve',
        detail: 'Stricter than now, so it doesn\'t wait.',
        icon: AppIcons.checkCircle,
      ),
    ),
  ),
  Shot(
    'policy-pending',
    baseOverrides(),
    child: () => _on(
      top: const NextStrip(
        'A change needs 1 more approval',
        detail:
            'You asked: limit 200 $kTicker, now 50. If approved by $approveByDay it applies $goesOutDay.',
        icon: AppIcons.users,
      ),
    ),
  ),
  Shot(
    'policy-scheduled',
    baseOverrides(),
    child: () => _on(
      top: const NextStrip(
        'Changes $_applies',
        detail: 'Limit 200 $kTicker, now 50. Approved by Maya and you.',
      ),
      bottom: [ghost('Ask to keep the current policy')],
    ),
  ),
  Shot(
    'home-policy-ask',
    baseOverrides(),
    child: () => ProtoHome(
      needsYou: [
        RequestCard(
          tileKey: maya,
          who: 'Maya',
          detail: 'Spending policy: limit 200 $kTicker, now 50',
          action: 'Review',
          onTap: () {},
          onAction: () {},
          onDecline: () {},
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'policy-ask-looser',
    baseOverrides(),
    child: () => _policyAsk(
      what: 'Limit 200 $kTicker',
      was: 'Now 50 $kTicker in 7 days',
      strip: const NextStrip(
        'Would apply $_applies',
        detail: 'Looser than now. The current policy holds until then.',
      ),
    ),
  ),
  Shot(
    'policy-ask-stricter',
    baseOverrides(),
    child: () => _policyAsk(
      what: 'Limit 20 $kTicker',
      was: 'Now 50 $kTicker in 7 days',
      strip: const NextStrip(
        'Applies when 2 of 3 approve',
        detail: 'Stricter than now, so it doesn\'t wait.',
        icon: AppIcons.checkCircle,
      ),
    ),
  ),
  Shot(
    'policy-ask-off',
    baseOverrides(),
    child: () => _policyAsk(
      what: 'No spending policy',
      was: 'Now: past 50 $kTicker in 7 days, payments wait 1 day',
      strip: const NextStrip(
        'Would apply $_applies',
        detail:
            'After that every payment goes out when 2 of 3 approve, and none can be cancelled by one signer.',
      ),
    ),
  ),
];

List<Shot> setupShots() => [
  Shot('create-off', baseOverrides(), child: () => _create(policy: false)),
  Shot('create-on', baseOverrides(), child: () => _create(policy: true)),
  Shot(
    'join',
    baseOverrides(),
    child: () => joinScreen(fact: '2 of 3 signers · relay.zafe.cash'),
  ),
];
