import 'package:url_launcher/url_launcher.dart';

import '../../core/config/docs_links.dart';

const kPayingWallets = 'Which wallets can pay this?';

Future<void> openPayingWallets() => launchUrl(
  Uri.parse(kDocsPayingWalletsUrl),
  mode: LaunchMode.externalApplication,
);
