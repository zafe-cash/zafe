import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:zafe/src/core/widgets/confirm_option.dart';
import 'package:zafe/src/core/widgets/dot_qr_shape.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_transaction_progress_screen.dart';
import 'package:zafe/src/features/onboarding/create_vault_screen.dart';
import 'package:zafe/src/features/proposals/proposal_timeline.dart';
import 'package:zafe/src/features/proposals/sent_art.dart';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/core/layout/mobile/app_mobile_tab_bar.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/needs_you.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';
import 'package:zafe/src/features/proposals/proposal_parts.dart';
import 'package:zafe/src/features/proposals/proposal_status.dart';
import 'package:zafe/src/features/received/received_row.dart';
import 'package:zafe/src/features/vaults/vault_emblem.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/rust/api/proposals.dart' as rust;
import 'package:zafe/src/rust/api/received.dart' as rust;

const _me = 'a3f09c41d2e87b5566c0de19f4a2b7c8e1d0937a6b5c4d3e2f1a0b9c8d7e6f50';
const _maya =
    '5e17b2c9a4d86f3310ab77e2c4d9f1086b3a2c5d7e9f0a1b2c3d4e5f6a7b8c9d';
const _ravi = 'c84d1e0f2a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f8091a2be8d7';
const _members = [_me, _maya, _ravi];
const _names = {_maya: 'Maya', _ravi: 'Ravi'};
const _vaultId =
    '7b2e9c41d0a8f3e6b5c4d3e2f1a0b9c8d7e6f5a4b3c2d1e0f9a8b7c6d5e4f3a2';
const _addr =
    'u1k3v8m2q9x7h5f4d6s8a0p2o4i6u8y0t2r4e6w8q0z9x7c5v3b1n2m4l6k8j0h2g4f6d8s0a';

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

final _asked = _proposal(
  'p1',
  1250000000,
  memo: 'Audit milestone 2',
  approvals: const [_maya],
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

Widget _home() => Builder(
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
                    totalZat: BigInt.from(4237485000),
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
                  const SizedBox(height: AppSpacing.md),
                  RequestCard(
                    tileKey: _maya,
                    who: 'Maya',
                    amount: '12.5',
                    detail: 'Audit milestone 2',
                    action: 'Approve',
                    onTap: () {},
                    onAction: () {},
                    onDecline: () {},
                  ),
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
                    ProposalRow(
                      proposal: _proposal(
                        'p4',
                        80000000,
                        stage: rust.ProposalStage.sent,
                        approvals: const [_maya, _me],
                        createdAt: 1789100000,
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

Widget _request() => ZafeScreen(
  title: 'Payment request',
  bottom: Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ActionButton(
        label: 'Approve',
        icon: AppIcons.check,
        onPressed: () async {},
      ),
      const SizedBox(height: AppSpacing.xs),
      ActionButton(
        label: 'Decline',
        variant: AppButtonVariant.ghost,
        onPressed: () async {},
      ),
    ],
  ),
  children: [
    PaymentRequestView(
      proposal: _asked,
      members: _members,
      me: _me,
      names: SignerNames(local: _names),
    ),
  ],
);

Widget _label(String s) => Builder(
  builder: (context) => Text(
    s,
    style: AppTypography.bodySmall.copyWith(
      color: context.colors.text.secondary,
    ),
  ),
);

Widget _card(List<Widget> children) => MobileSurfaceCard(
  cornerRadius: AppRadii.large,
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: children,
  ),
);

const _gap = SizedBox(height: AppSpacing.md);

Widget _create() => const CreateVaultScreen();

Widget _words() => ZafeScreen(
  title: 'Grants',
  bottom: ActionButton(label: 'Continue', onPressed: () async {}),
  children: [
    const SetupSafetyWordsCard(
      words: 'regular fancy about business',
      waiting: 0,
    ),
    _gap,
    ConfirmOption(
      selected: true,
      label: 'I compared these words with every member',
      onTap: () {},
    ),
  ],
);

Widget _receive() => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Receive',
      bottom: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppButton(
            expand: true,
            onPressed: () {},
            child: const Text('Share vault address'),
          ),
        ],
      ),
      children: [
        Center(
          child: Container(
            width: 260,
            height: 260,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.background.darkCard,
              borderRadius: BorderRadius.circular(AppRadii.xLarge),
              border: Border.all(color: colors.border.subtleOpacity),
            ),
            child: PrettyQrView.data(
              data: _vaultAddr,
              decoration: PrettyQrDecoration(
                shape: DotQrShape(color: colors.text.darkCard),
              ),
            ),
          ),
        ),
        _gap,
        Center(
          child: Text(
            'Grants',
            style: AppTypography.bodyLarge.copyWith(
              color: colors.text.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Center(child: _label('Public address: anyone can see its balance.')),
      ],
    );
  },
);

const _vaultAddr =
    'tu177nf0rhrj0txcyclxdvm6j2jva9cej3mylfxt628egvs5nxh249xratzqnem4x';

Widget _sent() => MobileTransactionProgressScreen(
  phase: MobileTransactionProgressPhase.succeeded,
  title: 'Sent!',
  body: 'It will confirm on-chain shortly. Track it in Activity.',
  canPop: true,
  bodyMaxWidth: 260,
  background: const SentArt(sent: true),
  primaryActionLabel: 'Done',
  onPrimaryAction: () {},
);

Widget _policy() => ZafeScreen(
  title: 'Spending policy',
  bottom: ActionButton(label: 'Ask signers to approve', onPressed: () async {}),
  children: [
    _card(const [
      DetailRow(label: 'Weekly limit', value: '50 ZEC'),
      DetailDivider(),
      DetailRow(label: 'Delay above it', value: '24 hours'),
    ]),
    _gap,
    _label('Payments within the limit go out as soon as they’re approved.'),
  ],
);

Widget _over() => ZafeScreen(
  title: 'Payment request',
  bottom: Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ActionButton(
        label: 'Approve',
        icon: AppIcons.check,
        onPressed: () async {},
      ),
      const SizedBox(height: AppSpacing.xs),
      ActionButton(
        label: 'Decline',
        variant: AppButtonVariant.ghost,
        onPressed: () async {},
      ),
    ],
  ),
  children: [
    const PaymentCard(amountText: '80', address: _addr),
    _gap,
    _card(const [
      DetailRow(label: 'From', value: 'Maya'),
      DetailDivider(),
      DetailRow(label: 'Message', value: 'Q1 grants'),
      DetailDivider(),
      DetailRow(label: 'Weekly limit', value: 'Over by 30 ZEC'),
      DetailDivider(),
      DetailRow(label: 'Goes out', value: 'Wed 10:00'),
    ]),
  ],
);

Widget _delayed() => ZafeScreen(
  title: 'Approved',
  bottom: ActionButton(
    label: 'Cancel payment',
    variant: AppButtonVariant.secondary,
    onPressed: () async {},
  ),
  children: [
    const PaymentCard(amountText: '80', address: _addr),
    _gap,
    _card(const [
      ProposalTimeline(
        steps: [
          TimelineStep(StepState.done, 'Proposed by Maya', 'Mon 10:00'),
          TimelineStep(StepState.done, 'Approved by Maya'),
          TimelineStep(StepState.done, 'Approved by You'),
          TimelineStep(StepState.current, 'Goes out Wed 10:00'),
        ],
      ),
    ]),
    _gap,
    _label('Cancelling needs 2 of 3 signers.'),
  ],
);

Widget _replace() => ZafeScreen(
  title: 'Replace a signer',
  bottom: Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ActionButton(label: 'Approve', onPressed: () async {}),
      const SizedBox(height: AppSpacing.xs),
      ActionButton(
        label: 'Decline',
        variant: AppButtonVariant.ghost,
        onPressed: () async {},
      ),
    ],
  ),
  children: [
    _card([
      const SignerRow(keyHex: _me, me: _me),
      const SignerRow(keyHex: _maya, me: _me, name: 'Maya'),
      SignerRow(
        keyHex: _ravi,
        me: _me,
        name: 'Ravi',
        trailing: _label('Leaves'),
      ),
      SignerRow(
        keyHex: _nina,
        me: _me,
        name: 'Nina',
        trailing: _label('Joins'),
      ),
    ]),
    _gap,
    _card(const [
      DetailRow(label: 'Moves', value: '42.3748 ZEC'),
      DetailDivider(),
      DetailRow(label: 'Goes out', value: 'Wed 10:00'),
    ]),
    _gap,
    _label('The vault gets a new address.'),
  ],
);

const _nina =
    '0b92e4f7c1a6d3588d2e1f0c9b8a7f6e5d4c3b2a19087f6e5d4c3b2a1f0e9d8c';

void main() {
  testWidgets('render the vault journey', (tester) async {
    await tester.runAsync(_loadFonts);
    final out = Directory(
      Platform.environment['SCREEN_PREVIEW_OUT'] ?? 'build/screen_preview',
    )..createSync(recursive: true);
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    addTearDown(tester.view.reset);

    for (final (name, screen) in [
      ('create', _create),
      ('words', _words),
      ('receive', _receive),
      ('home', _home),
      ('request', _request),
      ('sent', _sent),
      ('policy', _policy),
      ('over', _over),
      ('delayed', _delayed),
      ('replace', _replace),
    ]) {
      tester.view.physicalSize = Size(
        390 * 3,
        844 * 3,
      );
      for (final (theme, data) in [
        ('dark', AppThemeData.dark),
        ('light', AppThemeData.light),
      ]) {
        final boundary = GlobalKey();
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
                builder: (context, child) =>
                    AppTheme(data: data, child: child!),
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
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final bytes = await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 3);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          return data!.buffer.asUint8List();
        });
        final path = '${out.path}/journey_${name}_$theme.png';
        File(path).writeAsBytesSync(bytes!);
        stdout.writeln(path);
      }
    }
  });
}
