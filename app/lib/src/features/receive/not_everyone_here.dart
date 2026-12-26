import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/formatting/member_label.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/signers_without_vault_provider.dart';
import '../onboarding/setup_words.dart' show namesList;
import '../payments/payment_widgets.dart' show AlertCard;

typedef NotEveryone = ({String title, String body});

NotEveryone? notEveryoneHere(WidgetRef ref) {
  final asked = ref.watch(signersWithoutVaultProvider);
  final missing = asked.value;
  if (missing == null) {
    return asked.hasError
        ? (
            title: 'Don\'t pay in yet',
            body:
                'Zafe couldn\'t check that every signer has this vault. Ask '
                'each of them, or try again later.',
          )
        : null;
  }
  if (missing.isEmpty) return null;
  final names = ref.watch(signerNamesProvider);
  final who = namesList([
    for (final m in missing) memberLabel(m, names: names),
  ]);
  return (
    title: 'Don\'t pay in yet',
    body:
        '$who ${missing.length == 1 ? 'hasn\'t' : 'haven\'t'} opened this '
        'vault. Without their keys, money paid in could get stuck. Call them '
        'and ask them to open Zafe.',
  );
}

class NotEveryoneAlert extends StatelessWidget {
  const NotEveryoneAlert(this.words, {super.key});

  final NotEveryone words;

  @override
  Widget build(BuildContext context) =>
      AlertCard(words.title, body: words.body);
}
