import 'package:material_ui/material_ui.dart';

import '../core/formatting/member_label.dart' show shortKey;
import '../core/layout/mobile/seen_gate.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/mobile/zafe_detail.dart' show SignerTile;
import 'desktop_kit.dart';

class DeskWords extends StatelessWidget {
  const DeskWords(this.words, {super.key});

  final String words;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final list = words.split(RegExp(r'\s+'));
    return MustSee(
      what: words,
      child: Semantics(
        label: words,
        excludeSemantics: true,
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final (i, word) in list.indexed)
              Container(
                constraints: const BoxConstraints(minWidth: 160),
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
                decoration: BoxDecoration(
                  color: d.surface,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: deskRaisedShadow(d),
                ),
                child: IntrinsicWidth(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${i + 1}',
                        style: DesktopType.body.copyWith(color: d.muted),
                      ),
                      Text(
                        word,
                        textAlign: TextAlign.center,
                        style: DesktopType.word.copyWith(color: d.ink),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class DeskWordsWith extends StatelessWidget {
  const DeskWordsWith({
    super.key,
    required this.member,
    required this.words,
    this.tag,
    this.last = false,
  });

  final String member;
  final String words;
  final String? tag;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return MustSee(
      what: (member, words),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: last
            ? null
            : BoxDecoration(
                border: Border(bottom: BorderSide(color: d.line)),
              ),
        child: Row(
          children: [
            SignerTile(keyHex: member, size: 36),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    children: [
                      Text(
                        shortKey(member),
                        style: DesktopType.monoShort.copyWith(
                          color: d.inkSecondary,
                        ),
                      ),
                      if (tag case final text?)
                        Text(
                          text,
                          style: DesktopType.body.copyWith(color: d.muted),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    words,
                    style: DesktopType.section.copyWith(color: d.ink),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
