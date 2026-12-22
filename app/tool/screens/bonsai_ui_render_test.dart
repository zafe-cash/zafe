import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:zafe/src/core/layout/mobile/app_mobile_tab_bar.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/confirm_option.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_list_row.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/core/widgets/mobile_text_field.dart';
import 'package:zafe/src/core/widgets/row_amount.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/needs_you.dart';
import 'package:zafe/src/features/proposals/proposal_parts.dart';
import 'package:zafe/src/features/proposals/proposal_status.dart';
import 'package:zafe/src/features/proposals/proposal_timeline.dart';
import 'package:zafe/src/features/proposals/sent_art.dart';
import 'package:zafe/src/features/received/received_row.dart';
import 'package:zafe/src/features/vaults/vault_emblem.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/rust/api/proposals.dart' as rust;
import 'package:zafe/src/rust/api/received.dart' as rust;

const _me = 'a3f09c41d2e87b5566c0de19f4a2b7c8e1d0937a6b5c4d3e2f1a0b9c8d7e6f50';
const _maya =
    '5e17b2c9a4d86f3310ab77e2c4d9f1086b3a2c5d7e9f0a1b2c3d4e5f6a7b8c9d';
const _ravi = 'c84d1e0f2a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f8091a2be8d7';
const _nina =
    '0b92e4f7c1a6d3588d2e1f0c9b8a7f6e5d4c3b2a19087f6e5d4c3b2a1f0e9d8c';
const _members = [_me, _maya, _ravi];
const _names = {_maya: 'Maya', _ravi: 'Ravi', _nina: 'Nina'};
const _vaultId =
    '7b2e9c41d0a8f3e6b5c4d3e2f1a0b9c8d7e6f5a4b3c2d1e0f9a8b7c6d5e4f3a2';
const _addr =
    'u1k3v8m2q9x7h5f4d6s8a0p2o4i6u8y0t2r4e6w8q0z9x7c5v3b1n2m4l6k8j0h2g4f6d8s0a';

const _goes = 'Dec 24, 10:00';

rust.ProposalInfo _proposal(
  String id,
  int zat, {
  String memo = '',
  rust.ProposalStage stage = rust.ProposalStage.open,
  List<String> approvals = const [],
  rust.MyVote myVote = rust.MyVote.none,
  String author = _maya,
  int createdAt = 1790000000,
}) => rust.ProposalInfo(
  id: id,
  author: author,
  isMine: author == _me,
  payments: [
    rust.PaymentInfo(address: _addr, amountZat: BigInt.from(zat), memo: memo),
  ],
  totalZat: BigInt.from(zat),
  stage: stage,
  approvals: approvals,
  rejections: const [],
  myVote: myVote,
  threshold: 2,
  rejectionThreshold: 2,
  createdAt: BigInt.from(createdAt),
  txid: null,
  signingStarted: false,
  oneTap: true,
  ready: false,
  completedByMe: false,
  autoSend: true,
  expiryHeight: 0,
  needsReapproval: false,
  stillSendable: false,
  maybeSigned: false,
  sentAnyway: false,
  needsNewProposal: false,
  canApproveAgain: false,
);

final _big = _proposal(
  'p1',
  8000000000,
  memo: 'Q1 grants',
  approvals: const [_maya],
);

final _bigApproved = _proposal(
  'p1',
  8000000000,
  memo: 'Q1 grants',
  stage: rust.ProposalStage.approved,
  approvals: const [_maya, _me],
  myVote: rust.MyVote.approved,
);

final _review = rust.ReviewInfo(
  verified: true,
  problem: '',
  feeZat: BigInt.from(15000),
  changeZat: BigInt.from(237485000),
  inputZat: BigInt.from(1487500000),
  spends: 2,
  expiryHeight: 12000,
  tipHeight: 2000,
);

Future<void> _loadFonts() async {
  final families = <String, List<String>>{
    'DM Sans': ['Regular', 'Medium', 'SemiBold'],
    'JetBrains Mono': ['Regular', 'Medium'],
    'Space Grotesk': ['Medium', 'SemiBold'],
  };
  for (final MapEntry(key: family, value: weights) in families.entries) {
    final loader = FontLoader(family);
    final file = family.replaceAll(' ', '');
    for (final w in weights) {
      final bytes = File('assets/fonts/$file-$w.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

const _gap = SizedBox(height: AppSpacing.md);
const _gapS = SizedBox(height: AppSpacing.s);
const _gapXs = SizedBox(height: AppSpacing.xs);

Widget _quiet(String s, {TextAlign align = TextAlign.start}) => Builder(
  builder: (context) => Text(
    s,
    textAlign: align,
    style: AppTypography.bodySmall.copyWith(
      color: context.colors.text.secondary,
    ),
  ),
);

Widget _card(List<Widget> children, {EdgeInsets? padding}) => MobileSurfaceCard(
  cornerRadius: AppRadii.large,
  padding: padding ?? const EdgeInsets.all(AppSpacing.sm),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: children,
  ),
);

Widget _buttons(
  String primary, {
  String? ghost,
  String? icon,
  AppButtonVariant variant = AppButtonVariant.primary,
  bool enabled = true,
}) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    ActionButton(
      label: primary,
      icon: icon,
      variant: variant,
      enabled: enabled,
      onPressed: () async {},
    ),
    if (ghost != null) ...[
      _gapXs,
      ActionButton(
        label: ghost,
        variant: AppButtonVariant.ghost,
        onPressed: () async {},
      ),
    ],
  ],
);

class _GoesOut extends StatelessWidget {
  const _GoesOut({this.why, this.label = 'Goes out $_goes'});
  final String? why;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.s,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: colors.background.valueAlpha,
            borderRadius: BorderRadius.circular(AppRadii.full),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(AppIcons.time, size: 16, color: colors.icon.value),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (why != null) ...[_gapXs, _quiet(why!, align: TextAlign.center)],
      ],
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule({
    required this.amount,
    required this.delay,
    this.was,
    this.center = false,
    this.chips = true,
  });
  final String amount;
  final String delay;
  final String? was;
  final bool center;
  final bool chips;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final base = AppTypography.title.copyWith(color: colors.text.accent);
    InlineSpan value(String s) => chips
        ? WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
              decoration: BoxDecoration(
                color: colors.background.brandAlpha,
                borderRadius: BorderRadius.circular(AppRadii.small),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  s,
                  maxLines: 1,
                  softWrap: false,
                  style: base.copyWith(color: colors.text.brand),
                ),
              ),
            ),
          )
        : TextSpan(
            text: s,
            style: base.copyWith(color: colors.text.brand),
          );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Text.rich(
        TextSpan(
          children: [
            const TextSpan(text: 'Over '),
            if (was != null) ...[
              TextSpan(
                text: was,
                style: base.copyWith(
                  color: colors.text.muted,
                  decoration: TextDecoration.lineThrough,
                ),
              ),
              const TextSpan(text: ' '),
            ],
            value(amount),
            const TextSpan(text: ' a week, a payment goes out '),
            value(delay),
            const TextSpan(text: ' after it’s proposed.'),
          ],
        ),
        textAlign: center ? TextAlign.center : TextAlign.start,
        style: base.copyWith(height: 1.5),
      ),
    );
  }
}

Widget _a1On({String cancel = 'Any 2 of 3 can cancel it before then'}) =>
    ZafeScreen(
      title: 'Large payments',
      bottom: _buttons('Turn off', variant: AppButtonVariant.secondary),
      children: [
        _gapS,
        const _Rule(amount: '50 ZEC', delay: '2 days'),
        _gap,
        _Fact(AppIcons.users, cancel),
        _gap,
        _quiet(
          'The network holds the wait. Each signer’s Zafe checks the amount.',
        ),
      ],
    );

Widget _a1Edit() => Builder(
  builder: (context) {
    final colors = context.colors;
    Widget label(String s) => Text(
      s,
      style: AppTypography.labelMedium.copyWith(color: colors.text.secondary),
    );
    return ZafeScreen(
      title: 'Large payments',
      bottom: _buttons('Done'),
      children: [
        _gapS,
        const _Rule(amount: '50 ZEC', delay: '2 days'),
        _gap,
        label('Over, in a week'),
        _gapXs,
        MobileTextField(
          controller: TextEditingController(text: '50'),
          focusNode: FocusNode(),
          trailing: Text(
            'ZEC',
            style: AppTypography.labelLarge.copyWith(color: colors.text.value),
          ),
        ),
        _gap,
        label('Goes out after'),
        _gapXs,
        _dayPicks(2),
      ],
    );
  },
);

Widget _a1Off() => Builder(
  builder: (context) => ZafeScreen(
    title: 'Large payments',
    bottom: _buttons('Add a wait'),
    children: [
      _gapS,
      Text(
        'Every payment goes out as soon as 2 of 3 approve.',
        style: AppTypography.title.copyWith(
          color: context.colors.text.accent,
          height: 1.5,
        ),
      ),
    ],
  ),
);

Widget _a1Change() => Builder(
  builder: (context) => ZafeScreen(
    title: 'Large payments',
    bottom: _buttons('Ask signers', ghost: 'Turn off'),
    children: [
      _gapS,
      const _Rule(amount: '200 ZEC', delay: '2 days', was: '50'),
      _gap,
      const _GoesOutLeft('Applies $_goes, once 2 of 3 approve'),
      _gapXs,
      _quiet('A lower amount or a longer wait applies at once.'),
    ],
  ),
);

class _GoesOutLeft extends StatelessWidget {
  const _GoesOutLeft(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      children: [
        AppIcon(AppIcons.time, size: 16, color: colors.icon.value),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            label,
            style: AppTypography.labelLarge.copyWith(color: colors.text.accent),
          ),
        ),
      ],
    );
  }
}

Widget _a1Request() => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Rule change',
      bottom: _buttons('Approve', icon: AppIcons.check, ghost: 'Decline'),
      children: [
        _gap,
        const Center(child: SignerTile(keyHex: _maya, size: 56)),
        _gapS,
        Text(
          'Maya asks to change the rule',
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        _gap,
        const _Rule(
          amount: '200 ZEC',
          delay: '2 days',
          was: '50',
          center: true,
          chips: false,
        ),
        _gap,
        const _GoesOut(label: 'Applies $_goes'),
      ],
    );
  },
);

Widget _createTail({required Widget policy}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'New vault',
      bottom: _buttons('Create vault'),
      children: [
        Text(
          'Approval window',
          style: AppTypography.labelMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        _gapXs,
        Row(
          children: [
            for (final d in [1, 3, 7, 14]) ...[
              if (d != 1) const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: AppButton(
                  expand: true,
                  size: AppButtonSize.medium,
                  variant: d == 7
                      ? AppButtonVariant.primary
                      : AppButtonVariant.secondary,
                  onPressed: () {},
                  child: Text('$d day${d == 1 ? '' : 's'}'),
                ),
              ),
            ],
          ],
        ),
        _gapXs,
        _quiet(
          'Unsent payments expire after 7 days. This can\'t be changed later.',
        ),
        _gap,
        policy,
      ],
    );
  },
);

Widget _a1Create() => Builder(
  builder: (context) {
    final colors = context.colors;
    return _createTail(
      policy: MobileSurfaceCard(
        cornerRadius: AppRadii.large,
        child: Column(
          children: [
            MobileListRow(
              leading: AppIcon(
                AppIcons.endpoint,
                size: 20,
                color: colors.icon.muted,
              ),
              label: 'Server',
              value: 'relay.zafe.cash',
              valueColor: colors.text.secondary,
              showChevron: true,
              minRowHeight: 48,
              onTap: () {},
            ),
            MobileListRow(
              leading: AppIcon(
                AppIcons.time,
                size: 20,
                color: colors.icon.muted,
              ),
              label: 'Large payments',
              value: 'No wait',
              valueColor: colors.text.secondary,
              showChevron: true,
              minRowHeight: 48,
              onTap: () {},
            ),
          ],
        ),
      ),
    );
  },
);

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.at,
    required this.go,
    required this.wait,
    required this.track,
    required this.knob,
  });
  final double at;
  final Color go;
  final Color wait;
  final Color track;
  final Color knob;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    const h = 14.0;
    final x = size.width * at;
    final all = RRect.fromLTRBR(
      0,
      y - h / 2,
      size.width,
      y + h / 2,
      const Radius.circular(h / 2),
    );
    canvas.save();
    canvas.clipRRect(all);
    canvas.drawRect(Rect.fromLTRB(0, 0, x, size.height), Paint()..color = go);
    canvas.drawRect(
      Rect.fromLTRB(x, 0, size.width, size.height),
      Paint()..color = track,
    );
    final stripe = Paint()
      ..color = wait
      ..strokeWidth = 3;
    for (var sx = x - h; sx < size.width + h; sx += 9) {
      canvas.drawLine(
        Offset(sx, y + h / 2 + 2),
        Offset(sx + h, y - h / 2 - 2),
        stripe,
      );
    }
    canvas.restore();
    canvas.drawCircle(Offset(x, y), 13, Paint()..color = knob);
    canvas.drawCircle(Offset(x, y), 5, Paint()..color = go);
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.at != at;
}

class _Line extends StatelessWidget {
  const _Line();
  static const amount = '50';
  static const delay = '2 days';

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const at = 0.42;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: const Alignment(at * 2 - 1, 0),
          child: FractionalTranslation(
            translation: const Offset(0, 0),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: amount),
                  TextSpan(
                    text: ' ZEC',
                    style: AppTypography.heroTicker.copyWith(
                      color: colors.text.value,
                    ),
                  ),
                ],
              ),
              style: AppTypography.hero.copyWith(color: colors.text.accent),
            ),
          ),
        ),
        Align(
          alignment: const Alignment(at * 2 - 1, 0),
          child: Text(
            'a week',
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ),
        _gapS,
        SizedBox(
          height: 30,
          child: CustomPaint(
            painter: _LinePainter(
              at: at,
              go: colors.icon.brand,
              wait: colors.icon.value.withValues(alpha: 0.55),
              track: colors.background.valueAlpha,
              knob: colors.background.raised,
            ),
          ),
        ),
        _gapXs,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 42,
              child: Text(
                'Goes out\nwhen approved',
                style: AppTypography.labelMedium.copyWith(
                  color: colors.text.secondary,
                ),
              ),
            ),
            Expanded(
              flex: 58,
              child: Text(
                'Goes out $delay later,\nsigners can cancel',
                textAlign: TextAlign.end,
                style: AppTypography.labelMedium.copyWith(
                  color: colors.text.accent,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

Widget _dayPicks(int selected) => Row(
  children: [
    for (final d in [2, 4, 8]) ...[
      if (d != 2) const SizedBox(width: AppSpacing.xs),
      Expanded(
        child: AppButton(
          expand: true,
          size: AppButtonSize.medium,
          variant: d == selected
              ? AppButtonVariant.primary
              : AppButtonVariant.secondary,
          onPressed: () {},
          child: Text('$d days'),
        ),
      ),
    ],
  ],
);

Widget _a2On() => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Large payments',
      bottom: _buttons('Turn off', variant: AppButtonVariant.secondary),
      children: [
        _card([const _Line()], padding: const EdgeInsets.all(AppSpacing.md)),
        _gap,
        Text(
          'Goes out after',
          style: AppTypography.labelMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        _gapXs,
        _dayPicks(2),
        _gap,
        _quiet(
          'The network holds the wait. Each signer’s Zafe checks the amount.',
        ),
      ],
    );
  },
);

Widget _a2Create() => Builder(
  builder: (context) {
    final colors = context.colors;
    return _createTail(
      policy: _card([
        Row(
          children: [
            Expanded(
              child: Text(
                'Make large payments wait',
                style: AppTypography.bodyMedium.copyWith(
                  color: colors.text.accent,
                ),
              ),
            ),
            Container(
              width: 44,
              height: 26,
              padding: const EdgeInsets.all(3),
              alignment: Alignment.centerRight,
              decoration: BoxDecoration(
                color: colors.background.brandStrong,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: colors.text.inverse,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ],
        ),
        _gap,
        const _Line(),
        _gap,
        _dayPicks(2),
      ]),
    );
  },
);

Widget _a3On() => ZafeScreen(
  title: 'Large payments',
  bottom: _buttons('Ask signers', enabled: false),
  children: [
    _card(const [
      DetailRow(label: 'Over, in a week', value: '50 ZEC'),
      DetailDivider(),
      DetailRow(label: 'Goes out after', value: '2 days'),
    ]),
    _gapS,
    _quiet('Payments under it go out as soon as 2 of 3 approve.'),
  ],
);

Widget _b1Request() => ZafeScreen(
  title: 'Payment request',
  bottom: _buttons('Approve', icon: AppIcons.check, ghost: 'Decline'),
  children: [
    PaymentRequestView(
      proposal: _big,
      members: _members,
      me: _me,
      names: SignerNames(local: _names),
      note: const _GoesOut(why: 'Over 50 ZEC this week'),
    ),
  ],
);

Widget _b1Waiting({String? cancel}) => ZafeScreen(
  title: 'Approved',
  bottom: _buttons('Cancel payment', variant: AppButtonVariant.secondary),
  children: [
    PaymentRequestView(
      proposal: _bigApproved,
      members: _members,
      me: _me,
      names: SignerNames(local: _names),
      note: _GoesOut(why: cancel ?? 'Any 2 of 3 can cancel before then'),
    ),
  ],
);

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.amount,
    this.value = false,
  });
  final String icon;
  final String title;
  final String subtitle;
  final String? amount;
  final bool value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: value
                    ? colors.background.valueAlpha
                    : colors.background.neutralSubtleOpacity,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: AppIcon(
                icon,
                size: 18,
                color: value ? colors.icon.value : colors.icon.regular,
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    subtitle,
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
                ],
              ),
            ),
            if (amount != null)
              RowAmount(
                '$amount ZEC',
                color: colors.text.accent,
                tickerColor: colors.text.value,
              ),
          ],
        ),
      ),
    );
  }
}

Widget _homeShell({
  List<Widget> needs = const [],
  List<Widget> first = const [],
  int balance = 14237485000,
}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.background.window,
      body: SafeArea(
        child: Column(
          children: [
            const MobileTopNav.account(
              accountName: 'Grants',
              syncLabel: 'Synced',
              avatar: VaultEmblem(vaultId: _vaultId),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                children: [
                  BalanceCard(
                    totalZat: BigInt.from(balance),
                    fiatText: null,
                    hidden: false,
                    onToggle: () {},
                    threshold: 2,
                    members: 3,
                  ),
                  const SizedBox(height: AppSpacing.s),
                  Row(
                    children: [
                      Expanded(
                        child: AppButton(
                          expand: true,
                          onPressed: () {},
                          leading: const AppIcon(AppIcons.plane, size: 20),
                          child: const Text('New payment'),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: AppButton(
                          expand: true,
                          variant: AppButtonVariant.secondary,
                          onPressed: () {},
                          leading: const AppIcon(
                            AppIcons.arrowDownCircle,
                            size: 20,
                          ),
                          child: const Text('Receive'),
                        ),
                      ),
                    ],
                  ),
                  for (final n in needs) ...[
                    const SizedBox(height: AppSpacing.md),
                    n,
                  ],
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Recent activity',
                          style: AppTypography.labelLarge.copyWith(
                            color: colors.text.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        'See all',
                        style: AppTypography.labelLarge.copyWith(
                          color: colors.button.ghost.label,
                        ),
                      ),
                      AppIcon(
                        AppIcons.chevronForward,
                        size: 16,
                        color: colors.button.ghost.label,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  for (final row in <Widget>[
                    ...first,
                    ReceivedRow(
                      received: rust.ReceivedInfo(
                        txid: 'aa',
                        amountZat: BigInt.from(2500000000),
                        minedHeight: 1200,
                        blockTimeSecs: 1789850000,
                        confirmations: 12,
                        memo: '',
                        isCoinbase: false,
                      ),
                      onTap: () {},
                    ),
                    ProposalRow(
                      proposal: _proposal(
                        'p3',
                        300000000,
                        stage: rust.ProposalStage.sent,
                        approvals: const [_ravi, _me],
                        author: _ravi,
                        createdAt: 1789600000,
                      ),
                      onTap: () {},
                    ),
                  ]) ...[row, const SizedBox(height: AppSpacing.s)],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: AppMobileTabBar(
                items: const [
                  AppMobileTabItem(iconName: AppIcons.home, label: 'Home'),
                  AppMobileTabItem(
                    iconName: AppIcons.history,
                    label: 'Activity',
                  ),
                  AppMobileTabItem(iconName: AppIcons.users, label: 'Signers'),
                  AppMobileTabItem(iconName: AppIcons.cog, label: 'Settings'),
                ],
                currentIndex: 0,
                onSelect: (_) {},
              ),
            ),
          ],
        ),
      ),
    );
  },
);

Widget _b1Late() => ZafeScreen(
  title: 'Payment request',
  bottom: _buttons('Propose again', ghost: 'Decline'),
  children: [
    PaymentRequestView(
      proposal: _big,
      members: _members,
      me: _me,
      names: SignerNames(local: _names),
      note: Builder(
        builder: (context) => Text(
          'Approvals closed Dec 23, 10:00',
          textAlign: TextAlign.center,
          style: AppTypography.bodySmall.copyWith(
            color: context.colors.text.warning,
          ),
        ),
      ),
    ),
  ],
);

Widget _c3Request() => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Signer change',
      bottom: _buttons('Approve and save backup', ghost: 'Decline'),
      children: [
        _gap,
        const Center(child: SignerTile(keyHex: _maya, size: 56)),
        _gapS,
        Text(
          'Maya asks to move the vault',
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        _gapXs,
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '142.3748',
                  style: AppTypography.hero.copyWith(color: colors.text.accent),
                ),
                TextSpan(
                  text: ' ZEC',
                  style: AppTypography.heroTicker.copyWith(
                    color: colors.text.value,
                  ),
                ),
              ],
            ),
            maxLines: 1,
          ),
        ),
        _gapXs,
        const _GoesOut(),
        _gapS,
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.s,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: colors.background.neutralSubtleOpacity,
              borderRadius: BorderRadius.circular(AppRadii.full),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SignerTile(keyHex: _me, size: 22),
                const SizedBox(width: 4),
                const SignerTile(keyHex: _maya, size: 22),
                const SizedBox(width: 4),
                const SignerTile(keyHex: _nina, size: 22),
                const SizedBox(width: AppSpacing.xs),
                Flexible(
                  child: Text(
                    'To You, Maya and Nina',
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        _gapS,
        Text(
          'Ravi leaves. Still 2 of 3.',
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(color: colors.text.accent),
        ),
        const SizedBox(height: AppSpacing.lg),
        _card([
          Text(
            'Nina’s words',
            style: AppTypography.labelMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            'regular fancy about business',
            style: AppTypography.heading.copyWith(color: colors.text.accent),
          ),
          _gapS,
          ConfirmOption(
            selected: true,
            label: 'Nina sees the same words',
            onTap: () {},
          ),
        ]),
      ],
    );
  },
);

Widget _baseRequest() => ZafeScreen(
  title: 'Payment request',
  bottom: _buttons('Approve', icon: AppIcons.check, ghost: 'Decline'),
  children: [
    PaymentRequestView(
      proposal: _big,
      members: _members,
      me: _me,
      names: SignerNames(local: _names),
    ),
  ],
);

Widget _b1Home() => _homeShell(
  first: const [
    _ActivityRow(
      icon: AppIcons.time,
      title: 'Goes out $_goes',
      subtitle: 'Approved',
      amount: '80',
      value: true,
    ),
  ],
);

Widget _b1HomeCancel() => _homeShell(
  needs: [
    RequestCard(
      tileKey: _ravi,
      who: 'Ravi asks to cancel',
      amount: '80',
      detail: 'Goes out $_goes',
      action: 'Cancel payment',
      declineLabel: 'Let it go out',
      onTap: () {},
      onAction: () {},
      onDecline: () {},
    ),
  ],
);

class _TrackPainter extends CustomPainter {
  _TrackPainter({
    required this.done,
    required this.rest,
    required this.gold,
    required this.window,
  });
  final Color done;
  final Color rest;
  final Color gold;
  final Color window;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    const r = 7.0;
    final xs = [r + 2, size.width / 2, size.width - r - 2];
    canvas.drawLine(
      Offset(xs[0], y),
      Offset(xs[1], y),
      Paint()
        ..color = done
        ..strokeWidth = 2,
    );
    final dash = Paint()
      ..color = rest
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var x = xs[1] + 12; x < xs[2] - 10; x += 8) {
      canvas.drawLine(Offset(x, y), Offset(x + 3, y), dash);
    }
    canvas.drawCircle(Offset(xs[0], y), r, Paint()..color = done);
    canvas.drawCircle(Offset(xs[1], y), r, Paint()..color = done);
    canvas.drawCircle(Offset(xs[1], y), r - 3, Paint()..color = window);
    canvas.drawCircle(Offset(xs[2], y), r + 2, Paint()..color = gold);
    canvas.drawCircle(
      Offset(xs[2], y),
      r + 7,
      Paint()
        ..color = gold.withValues(alpha: 0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_TrackPainter old) => false;
}

class _Track extends StatelessWidget {
  const _Track({this.step = 1});
  final int step;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget label(String a, String b, CrossAxisAlignment x, bool strong) =>
        Expanded(
          child: Column(
            crossAxisAlignment: x,
            children: [
              Text(
                a,
                style: AppTypography.labelMedium.copyWith(
                  color: strong ? colors.text.accent : colors.text.secondary,
                  fontWeight: strong ? FontWeight.w600 : null,
                ),
              ),
              Text(
                b,
                style: AppTypography.labelMedium.copyWith(
                  color: colors.text.secondary,
                ),
              ),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 32,
          child: CustomPaint(
            painter: _TrackPainter(
              done: colors.icon.brand,
              rest: colors.border.strong,
              gold: colors.icon.value,
              window: colors.background.window,
            ),
          ),
        ),
        _gapXs,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            label('Proposed', 'Dec 22', CrossAxisAlignment.start, false),
            label(
              step == 1 ? 'Approve by' : 'Approved',
              step == 1 ? 'Dec 23, 10:00' : '2 of 3',
              CrossAxisAlignment.center,
              false,
            ),
            label('Goes out', _goes, CrossAxisAlignment.end, true),
          ],
        ),
      ],
    );
  }
}

Widget _b2Request() => ZafeScreen(
  title: 'Payment request',
  bottom: _buttons('Approve', icon: AppIcons.check, ghost: 'Decline'),
  children: [
    PaymentRequestView(
      proposal: _big,
      members: _members,
      me: _me,
      names: SignerNames(local: _names),
      note: const Padding(
        padding: EdgeInsets.symmetric(horizontal: AppSpacing.xs),
        child: _Track(),
      ),
    ),
  ],
);

Widget _b2Held() => Builder(
  builder: (context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.background.window,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const Positioned.fill(child: SentArt(sent: false)),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.md,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: const BoxDecoration(
                        color: Color(0xFFAE7C00),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: const AppIcon(
                        AppIcons.time,
                        size: 32,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    Text(
                      'Approved',
                      style: AppTypography.bodyMediumStrong.copyWith(
                        color: colors.text.secondary,
                      ),
                    ),
                    _gapXs,
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _goes,
                        maxLines: 1,
                        style: AppTypography.displayLarge.copyWith(
                          color: colors.text.accent,
                        ),
                      ),
                    ),
                    _gapS,
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 260),
                      child: Text(
                        '80 ZEC goes out then. Any 2 of 3 can cancel it first.',
                        textAlign: TextAlign.center,
                        style: AppTypography.bodyMediumStrong.copyWith(
                          color: colors.text.primary,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    SizedBox(
                      width: 230,
                      child: AppButton(
                        expand: true,
                        onPressed: () {},
                        child: const Text('Done'),
                      ),
                    ),
                    _gapXs,
                    AppButton(
                      variant: AppButtonVariant.ghost,
                      onPressed: () {},
                      child: const Text('Cancel payment'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  },
);

Widget _b2Home() => _homeShell(
  needs: [
    Builder(
      builder: (context) {
        final colors = context.colors;
        return _card([
          Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: '80'),
                      TextSpan(
                        text: ' ZEC',
                        style: AppTypography.amountTicker.copyWith(
                          color: colors.text.value,
                        ),
                      ),
                    ],
                  ),
                  style: AppTypography.amount.copyWith(
                    color: colors.text.accent,
                  ),
                ),
              ),
              Text(
                'Q1 grants',
                style: AppTypography.bodySmall.copyWith(
                  color: colors.text.secondary,
                ),
              ),
            ],
          ),
          _gapS,
          const _Track(step: 2),
        ]);
      },
    ),
  ],
);

class _Swap extends StatelessWidget {
  const _Swap();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget who(String key, String name, String tag, bool leaving) => Column(
      children: [
        Opacity(
          opacity: leaving ? 0.6 : 1,
          child: SignerTile(keyHex: key, size: 64),
        ),
        _gapXs,
        Text(
          name,
          style: AppTypography.labelLarge.copyWith(
            color: leaving ? colors.text.secondary : colors.text.accent,
            fontWeight: FontWeight.w600,
            decoration: leaving ? TextDecoration.lineThrough : null,
          ),
        ),
        Text(
          tag,
          style: AppTypography.labelMedium.copyWith(
            color: leaving ? colors.text.secondary : colors.text.brand,
          ),
        ),
      ],
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        who(_ravi, 'Ravi', 'Leaves', true),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            44,
          ),
          child: Transform.rotate(
            angle: math.pi,
            child: AppIcon(
              AppIcons.chevronBackward,
              size: 22,
              color: colors.icon.muted,
            ),
          ),
        ),
        who(_nina, 'Nina', 'Joins', false),
      ],
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.title, [this.sub]);
  final String icon;
  final String title;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIcon(icon, size: 20, color: colors.icon.regular),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                  ),
                ),
                if (sub != null)
                  Text(
                    sub!,
                    style: AppTypography.bodySmall.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget _c1Request() => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Signer change',
      bottom: _buttons('Approve and save backup', ghost: 'Decline'),
      children: [
        _gapS,
        const _Swap(),
        _gap,
        Text(
          'Maya asks to replace Ravi',
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        _gapXs,
        Text(
          'Still 2 of 3',
          textAlign: TextAlign.center,
          style: AppTypography.title.copyWith(color: colors.text.accent),
        ),
        _gap,
        const _GoesOut(
          label: '142.3748 ZEC moves $_goes',
          why: 'To a new vault address',
        ),
        const SizedBox(height: AppSpacing.lg),
        _card([
          Text(
            'Nina’s words',
            style: AppTypography.labelMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            'regular fancy about business',
            style: AppTypography.heading.copyWith(color: colors.text.accent),
          ),
          _gapS,
          ConfirmOption(
            selected: true,
            label: 'Nina sees the same words',
            onTap: () {},
          ),
        ]),
      ],
    );
  },
);

Widget _tag(String s, {bool brand = false}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: brand
            ? colors.background.brandAlpha
            : colors.background.neutralSubtleOpacity,
        borderRadius: BorderRadius.circular(AppRadii.xSmall),
      ),
      child: Text(
        s,
        style: AppTypography.labelMedium.copyWith(
          color: brand ? colors.text.brand : colors.text.secondary,
        ),
      ),
    );
  },
);

Widget _c2Request() => ZafeScreen(
  title: 'Signer change',
  bottom: _buttons('Approve and save backup', ghost: 'Decline'),
  children: [
    _quiet('Maya asks to change the signers'),
    _gapS,
    _card([
      const SignerRow(keyHex: _me, me: _me),
      const SignerRow(keyHex: _maya, me: _me, name: 'Maya'),
      Opacity(
        opacity: 0.55,
        child: SignerRow(
          keyHex: _ravi,
          me: _me,
          name: 'Ravi',
          trailing: _tag('Leaves'),
        ),
      ),
      SignerRow(
        keyHex: _nina,
        me: _me,
        name: 'Nina',
        trailing: _tag('Joins', brand: true),
      ),
    ]),
    _gapS,
    Builder(
      builder: (context) => _card([
        Text(
          'Nina’s words',
          style: AppTypography.labelMedium.copyWith(
            color: context.colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xxs),
        Text(
          'regular fancy about business',
          style: AppTypography.heading.copyWith(
            color: context.colors.text.accent,
          ),
        ),
        _gapS,
        ConfirmOption(
          selected: true,
          label: 'Nina sees the same words',
          onTap: () {},
        ),
      ]),
    ),
    _gapS,
    _card(const [
      _Fact(AppIcons.users, '2 of 3 signers to send', 'As before'),
      _Fact(
        AppIcons.time,
        '142.3748 ZEC moves $_goes',
        'To a new vault address',
      ),
    ]),
  ],
);

Widget _cPropose() => Builder(
  builder: (context) {
    final colors = context.colors;
    Widget step(String icon, bool on) => AppButton(
      variant: AppButtonVariant.secondary,
      size: AppButtonSize.mediumLarge,
      onPressed: on ? () {} : null,
      child: AppIcon(icon, size: 16),
    );
    return ZafeScreen(
      title: 'Change signers',
      bottom: _buttons('Invite Nina and ask signers'),
      children: [
        _card([
          const SignerRow(keyHex: _me, me: _me),
          const SignerRow(keyHex: _maya, me: _me, name: 'Maya'),
          Opacity(
            opacity: 0.55,
            child: SignerRow(
              keyHex: _ravi,
              me: _me,
              name: 'Ravi',
              trailing: _tag('Leaves'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: colors.background.brandAlpha,
                    borderRadius: BorderRadius.circular(AppRadii.small),
                  ),
                  alignment: Alignment.center,
                  child: AppIcon(
                    AppIcons.plus,
                    size: 16,
                    color: colors.icon.brand,
                  ),
                ),
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: Text(
                    'Nina',
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                _tag('Joins', brand: true),
              ],
            ),
          ),
        ]),
        _gapS,
        _card([
          Row(
            children: [
              Expanded(
                child: Text(
                  'Signatures needed',
                  style: AppTypography.bodyMedium.copyWith(
                    color: colors.text.accent,
                  ),
                ),
              ),
              step(AppIcons.cancel, false),
              SizedBox(
                width: 44,
                child: Text(
                  '2',
                  textAlign: TextAlign.center,
                  style: AppTypography.headlineSmall.copyWith(
                    color: colors.text.accent,
                  ),
                ),
              ),
              step(AppIcons.plus, true),
            ],
          ),
        ]),
        _gap,
        const _Fact(
          AppIcons.time,
          '142.3748 ZEC moves $_goes',
          'To a new address, once 2 of 3 approve',
        ),
      ],
    );
  },
);

Widget _cMoving() => ZafeScreen(
  title: 'Signer change',
  bottom: _buttons('Cancel change', variant: AppButtonVariant.secondary),
  children: [
    _gapS,
    const _Swap(),
    _gap,
    const ProposalTimeline(
      steps: [
        TimelineStep(StepState.done, 'Nina joined', 'Words match'),
        TimelineStep(StepState.done, 'Approved by Maya'),
        TimelineStep(StepState.done, 'Approved by You', 'Backup saved'),
        TimelineStep(StepState.current, 'Money moves $_goes'),
      ],
    ),
    _gapS,
    _quiet('Any 2 of 3 can cancel before then.'),
  ],
);

Widget _cHomeDone() => _homeShell(
  needs: [
    RequestCard(
      tileKey: _nina,
      who: 'New vault address',
      detail: 'Nina replaced Ravi. Don’t use the old address.',
      action: 'Share new address',
      onTap: () {},
      onAction: () {},
    ),
  ],
  first: const [
    _ActivityRow(
      icon: AppIcons.users,
      title: 'Nina replaced Ravi',
      subtitle: _goes,
    ),
  ],
);

Widget _cSigners() => Builder(
  builder: (context) {
    final colors = context.colors;
    Widget state(String s) => Text(
      s,
      style: AppTypography.labelLarge.copyWith(color: colors.text.secondary),
    );
    return ZafeScreen(
      title: 'Signers',
      showBack: false,
      bottom: _buttons('Change signers', variant: AppButtonVariant.secondary),
      children: [
        _card([
          const _Fact(
            AppIcons.checkCircle,
            'Backups: 3 of 3',
            'Saved again for the new address.',
          ),
        ]),
        _gapS,
        _card([
          SignerRow(keyHex: _me, me: _me, trailing: state('Backed up')),
          SignerRow(
            keyHex: _maya,
            me: _me,
            name: 'Maya',
            trailing: state('Backed up'),
          ),
          SignerRow(
            keyHex: _nina,
            me: _me,
            name: 'Nina',
            trailing: state('Backed up'),
          ),
        ]),
      ],
    );
  },
);

final _screens = <String, Widget Function()>{
  'a1_on': _a1On,
  'a1_off': _a1Off,
  'a1_edit': _a1Edit,
  'a1_on_2of2': () => _a1On(cancel: 'Cancelling takes both signers'),
  'a1_change': _a1Change,
  'a1_request': _a1Request,
  'a1_create': _a1Create,
  'a2_on': _a2On,
  'a2_create': _a2Create,
  'a3_on': _a3On,
  'b1_request': _b1Request,
  'b1_waiting': _b1Waiting,
  'b1_cancelling': () => _b1Waiting(cancel: 'Ravi asked to cancel: 1 of 2'),
  'b1_late': _b1Late,
  'b1_home': _b1Home,
  'base_request': _baseRequest,
  'b1_home_cancel': _b1HomeCancel,
  'b2_request': _b2Request,
  'b2_held': _b2Held,
  'b2_home': _b2Home,
  'c_propose': _cPropose,
  'c1_request': _c1Request,
  'c2_request': _c2Request,
  'c3_request': _c3Request,
  'c_moving': _cMoving,
  'c_home_done': _cHomeDone,
  'c_signers': _cSigners,
};

void main() {
  testWidgets('render bonsai ui options', (tester) async {
    await tester.runAsync(_loadFonts);
    final env = Platform.environment;
    final out = Directory(env['SCREEN_PREVIEW_OUT'] ?? 'build/screen_preview')
      ..createSync(recursive: true);
    final only = (env['ONLY'] ?? '').split(',').where((s) => s.isNotEmpty);
    final matrix = env['MATRIX'] == '1';
    final sizes = matrix
        ? const [(Size(360, 640), 1.0), (Size(360, 640), 2.0)]
        : const [(Size(390, 844), 1.0)];
    final themes = [
      ('dark', AppThemeData.dark),
      if (matrix || env['LIGHT'] == '1') ('light', AppThemeData.light),
    ];
    addTearDown(tester.view.reset);
    final overflows = <String>[];

    for (final MapEntry(key: name, value: screen) in _screens.entries) {
      if (only.isNotEmpty && !only.any(name.startsWith)) continue;
      for (final (size, scale) in sizes) {
        tester.view.devicePixelRatio = 3;
        tester.view.physicalSize = size * 3;
        for (final (theme, data) in themes) {
          final boundary = GlobalKey();
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                proposalReviewProvider.overrideWith((ref, id) async => _review),
              ],
              child: RepaintBoundary(
                key: boundary,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  scrollBehavior: const MaterialScrollBehavior().copyWith(
                    scrollbars: false,
                  ),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: AppTheme(data: data, child: child!),
                  ),
                  home: screen(),
                ),
              ),
            ),
          );
          for (var i = 0; i < 12; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await tester.pump(const Duration(milliseconds: 300));
          }
          final tag = matrix
              ? '_${size.width.toInt()}x${size.height.toInt()}_${scale == 1.0 ? '1x' : '2x'}'
              : '';
          Object? error;
          while ((error = tester.takeException()) != null) {
            overflows.add('$name$tag $theme: ${'$error'.split('\n').first}');
          }
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final bytes = await tester.runAsync(() async {
            final image = await render.toImage(pixelRatio: 3);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            return data!.buffer.asUint8List();
          });
          final path = '${out.path}/$name${tag}_$theme.png';
          File(path).writeAsBytesSync(bytes!);
          stdout.writeln(path);
        }
      }
    }
    for (final o in overflows) {
      stdout.writeln('OVERFLOW $o');
    }
    expect(overflows, isEmpty);
  });
}
