import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/security/desktop_secrets.dart' show thisDevice;
import '../../providers/unapproved_spends_provider.dart';
import '../payments/payment_widgets.dart' show AlertCard;

const kAddressLeft = 'This may be an old address';
String get kAddressLeftBody =>
    'The vault\'s money moved to an address $thisDevice doesn\'t know. Ask another signer before you share this one.';

bool isUnapproved(WidgetRef ref, String txid) =>
    ref.watch(unapprovedSpendsProvider).any((spend) => spend.txid == txid);

class AddressLeftAlert extends ConsumerWidget {
  const AddressLeftAlert({super.key, required this.txid});
  final String txid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AlertCard(
      kAddressLeft,
      body: kAddressLeftBody,
      onTap: isUnapproved(ref, txid) ? () => context.push('/unapproved') : null,
    );
  }
}
