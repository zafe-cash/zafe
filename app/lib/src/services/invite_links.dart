import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import '../features/onboarding/invite_link.dart';
import '../features/relay_move/move_link.dart';
import '../features/send/payment_link.dart';

final inviteLinks = ValueNotifier<String?>(null);

final paymentLinks = ValueNotifier<PendingPaymentLink?>(null);

final moveLinks = ValueNotifier<String?>(null);

StreamSubscription<String>? _subscription;

void initInviteLinks() {
  _subscription ??= AppLinks().stringLinkStream.listen((raw) {
    final link = raw.trim();
    if (isPaymentLink(link)) {
      paymentLinks.value = PendingPaymentLink(link, DateTime.now());
      return;
    }
    final uri = Uri.tryParse(link);
    if (uri == null) return;
    if (isMoveLink(uri)) {
      moveLinks.value = link;
      return;
    }
    if (!isInviteLink(uri)) return;
    inviteLinks.value = inviteFromLink(uri) ?? link;
  }, onError: (Object e) => debugPrint('app link: $e'));
}
