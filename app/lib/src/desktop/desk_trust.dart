import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/home/server_trust.dart';
import 'desk_dial.dart' show DeskTone;
import 'desk_document.dart';
import 'desktop_kit.dart';

class DeskTrustStrips extends ConsumerWidget {
  const DeskTrustStrips({super.key, this.lifted = false});

  final bool lifted;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final news in trustNews(ref)) ...[
        DeskNext(
          news.title,
          body: news.body,
          icon: DeskIcons.warn,
          tone: DeskTone.warn,
          lifted: lifted,
          onTap: () => context.push('/status'),
        ),
        const SizedBox(height: 10),
      ],
    ],
  );
}
