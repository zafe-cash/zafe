import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../rust/api/vault_ops.dart' show UnloggedSpend;

void openProposal(BuildContext context, String id, {bool replace = false}) {
  if (replace) {
    context.pushReplacement('/proposal/$id');
  } else {
    context.push('/proposal/$id');
  }
}

void openLeft(BuildContext context, UnloggedSpend spend) =>
    context.push(spend.isUnapproved ? '/unapproved' : '/left/${spend.txid}');

void openReceived(BuildContext context, String txid) =>
    context.push('/received/$txid');
