import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:zafe/src/core/widgets/dot_qr_shape.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/desktop/desk_ask.dart' show DeskAsk;
import 'package:zafe/src/desktop/desk_scan.dart';
import 'package:zafe/src/desktop/desktop_page.dart';
import 'package:zafe/src/desktop/desk_sent.dart';
import 'package:zafe/src/desktop/desk_welcome.dart';
import 'package:zafe/src/desktop/desktop_kit.dart';
import 'package:zafe/src/features/onboarding/key_shards_art.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';

import 'desktop_render_test.dart' show shoot;

final previewSizes = [
  (const Size(1280, 800), 1.0, ''),
  if (Platform.environment['DESKTOP_ALL_SIZES'] != null) ...[
    (const Size(1440, 900), 1.0, '-1440'),
    (const Size(940, 560), 1.0, '-min'),
  ],
  (const Size(940, 560), 2.0, '-min-200'),
];

Future<void> renderDesktopCases(
  WidgetTester tester,
  Directory out,
  bool Function(String name) want,
) async {
  const window = Size(1280, 800);
  if (want('welcome')) {
    await shoot(
      tester,
      out,
      'welcome',
      window,
      () => DeskWelcome(adding: false, onCancel: () {}),
    );
    await shoot(
      tester,
      out,
      'welcome-min-200',
      const Size(940, 560),
      textScale: 2,
      () => DeskWelcome(adding: true, onCancel: () {}),
    );
  }
  if (want('sent')) {
    await shoot(
      tester,
      out,
      'sent',
      window,
      () => DeskSendMoment(
        phase: DeskSendPhase.sent,
        title: '3.00 TAZ is on its way',
        body: 'Approved by Maya and you.',
        actions: [
          DeskButton(
            label: 'Done',
            large: true,
            kind: DeskButtonKind.secondary,
            onPressed: () {},
          ),
        ],
      ),
    );
  }
  if (want('scan')) {
    await shoot(
      tester,
      out,
      'scan',
      window,
      () => DeskScan(
        title: 'Scan invite',
        rejected: 'That QR code isn\'t a Zafe invite.',
        accept: (_) => null,
      ),
    );
  }
  if (want('keys')) {
    await shoot(
      tester,
      out,
      'keys',
      window,
      () => DeskCeremony(
        step: 3,
        gold: true,
        backdrop: const KeyShardsArt(piecesOnly: true),
        child: Builder(
          builder: (context) => Column(
            children: [
              const Spacer(),
              Text(
                'Creating your vault keys',
                style: DesktopType.pageTitle.copyWith(color: context.desk.ink),
              ),
              const SizedBox(height: 60),
            ],
          ),
        ),
      ),
    );
  }
  if (want('wide')) {
    await shoot(
      tester,
      out,
      'bars-min-200',
      const Size(940, 560),
      textScale: 2,
      () => DeskPushedPage(
        title: 'Home',
        bar: DeskBarRow(
          note: 'The Zcash server didn\'t answer. Nothing was sent.',
          actions: [
            DeskButton(
              label: 'Cancel payment',
              kind: DeskButtonKind.ghost,
              onPressed: () {},
            ),
            DeskButton(
              label: 'Status',
              kind: DeskButtonKind.secondary,
              onPressed: () {},
            ),
            DeskButton(label: 'Try again', large: true, onPressed: () {}),
          ],
        ),
        child: const SingleChildScrollView(
          padding: EdgeInsets.all(40),
          child: DeskAsk(
            tileKey:
                'a3f09c41d2e87b5566c0de19f4a2b7c8e1d0937a6b5c4d3e2f1a0b9c8d7e6f50',
            who: 'Treasurer Alice with a long name asks you to approve',
            amount: '20999999.99999999',
            memo: 'Grant: Q4 audit milestone, with a longer message',
            meta: 'To u1k3v8m…f6d8s0a · expires in 6 days',
            action: 'Review payment',
            secondary: 'Not now',
            blocked: 'Approving needs the server',
          ),
        ),
      ),
    );
  }
  if (want('dotqr')) {
    await shoot(
      tester,
      out,
      'dotqr',
      const Size(480, 480),
      () => Container(
        color: const Color(0xFFFFFFFF),
        padding: const EdgeInsets.all(40),
        child: PrettyQrView.data(
          data: kDotQrSample,
          decoration: const PrettyQrDecoration(
            shape: DotQrShape(color: Color(0xFF0C0C0C)),
          ),
        ),
      ),
    );
  }
}

const kDotQrSample =
    'https://zafe.cash/join#zafe-invite-v3:1d0a93015c486a3b718935d46114733a0b07f030'
    'b77deab4a77f61db97e55c0f0116687474703a2f2f3132372e302e302e313a3338383030';
