import 'package:material_ui/material_ui.dart';

import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../core/theme/app_theme.dart';
import '../../core/storage/member_names.dart' show SignerNames;
import '../../core/formatting/member_label.dart' show memberLabel;
import '../../desktop/desk_dial.dart' show DeskTone;
import '../../desktop/desk_document.dart' show DeskNext;
import '../../desktop/desktop_kit.dart';
import '../../rust/api/members.dart' show MemberChangeInfo, RoomCrowd;
import '../payments/payment_widgets.dart' show AlertCard;
import 'safety_words.dart' show kWhoInvited;

String noWordsYet({required bool hasStarted}) => hasStarted
    ? 'Started, but didn\'t finish. Ask them to keep Zafe open.'
    : kTheirsClosed;

const kTheirsClosed = 'Zafe isn\'t open on their device yet';

const kWordsShowOnce =
    'Your safety words show once $kWhoInvited has Zafe open.';

String wordsShow({required bool hasStarted}) => hasStarted
    ? 'Almost there. Ask $kWhoInvited to keep Zafe open.'
    : kWordsShowOnce;

String crowdWay(
  MemberChangeInfo c, {
  required String? me,
  required SignerNames names,
}) => c.proposer == me
    ? 'take this change back and propose it again'
    : 'ask ${memberLabel(c.proposer, me: me, names: names)} to take this change back and propose it again';

class WordsBlock extends StatelessWidget {
  const WordsBlock(this.words, {super.key});
  final String words;

  static const _gap = AppSpacing.sm;

  bool _fitsInPairs(BuildContext context, List<String> each, double width) {
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    var widest = 0.0;
    for (final word in each) {
      painter
        ..text = TextSpan(text: word, style: AppTypography.headlineLarge)
        ..layout();
      if (painter.width > widest) widest = painter.width;
    }
    painter.dispose();
    return widest * 2 + _gap <= width;
  }

  @override
  Widget build(BuildContext context) {
    final each = words.split(' ');
    final style = AppTypography.headlineLarge.copyWith(
      color: context.colors.text.accent,
    );
    Widget cell(String word) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(word, maxLines: 1, softWrap: false, style: style),
    );
    return Semantics(
      label: words,
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final inPairs = _fitsInPairs(context, each, box.maxWidth);
          if (!inPairs) {
            return Column(children: [for (final word in each) cell(word)]);
          }
          return Column(
            children: [
              for (var i = 0; i < each.length; i += 2)
                Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 0 : AppSpacing.xxs),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      cell(each[i]),
                      if (i + 1 < each.length) ...[
                        const SizedBox(width: _gap),
                        cell(each[i + 1]),
                      ],
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class CrowdAlert extends StatelessWidget {
  const CrowdAlert(this.crowd, {super.key, required this.way});
  final RoomCrowd crowd;
  final String way;

  @override
  Widget build(BuildContext context) => switch (crowd) {
    RoomCrowd.usual => const SizedBox.shrink(),
    RoomCrowd.unusual => _card(
      'Many people opened this invite',
      'If you didn\'t expect that, $way.',
    ),
    RoomCrowd.full => _card(
      'Too many people opened this invite',
      'No more can compare words. ${way[0].toUpperCase()}${way.substring(1)}.',
    ),
  };

  Widget _card(String title, String body) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.s),
    child: isDesktopPlatform
        ? DeskNext(
            title,
            body: body,
            icon: DeskIcons.warn,
            tone: DeskTone.warn,
            lifted: true,
          )
        : AlertCard(title, body: body),
  );
}
