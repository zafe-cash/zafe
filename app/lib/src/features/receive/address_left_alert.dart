import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/unapproved_spends_provider.dart';
import '../payments/payment_widgets.dart' show AlertCard;

const kAddressLeft = 'This may be an old address';
const kAddressLeftBody =
    'The vault\'s money moved to an address this phone doesn\'t know. Ask another signer before you share this one.';

class AddressLeftAlert extends ConsumerWidget {
  const AddressLeftAlert({super.key, required this.txid});
  final String txid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isListed = ref
        .watch(unapprovedSpendsProvider)
        .any((spend) => spend.txid == txid);
    return AlertCard(
      kAddressLeft,
      body: kAddressLeftBody,
      onTap: isListed ? () => context.push('/unapproved') : null,
    );
  }
}
