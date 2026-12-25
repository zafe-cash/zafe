import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/formatting/member_label.dart' show shortKey;
import '../core/layout/mobile/seen_gate.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/mobile/zafe_detail.dart' show SignerTile;
import 'desktop_kit.dart';

class DeskWords extends StatelessWidget {
  const DeskWords(this.words, {super.key, this.fills = false});

  final String words;
  final bool fills;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final list = words.split(RegExp(r'\s+'));
    return MustSee(
      what: words,
      child: Semantics(
        label: words,
        excludeSemantics: true,
        child: LayoutBuilder(
          builder: (context, box) {
            const gap = 12.0;
            final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
            final room = box.maxWidth / scale;
            final columns = room >= 700
                ? 4
                : room >= 330
                ? 2
                : 1;
            final share = (box.maxWidth - gap * (columns - 1)) / columns;
            final width = fills
                ? share
                : math.min(columns == 4 ? 180.0 : 200 * scale, share);
            return Center(
              child: SizedBox(
                width: width * columns + gap * (columns - 1),
                child: Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final (i, word) in list.indexed)
                      Container(
                        width: width,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                        decoration: BoxDecoration(
                          color: d.surface,
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: deskRaisedShadow(d),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '${i + 1}',
                              style: DesktopType.body.copyWith(color: d.muted),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                word,
                                style: DesktopType.word.copyWith(color: d.ink),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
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
    return Container(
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
                Text(words, style: DesktopType.section.copyWith(color: d.ink)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
