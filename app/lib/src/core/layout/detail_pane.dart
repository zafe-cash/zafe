import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

void openProposal(BuildContext context, String id, {bool replace = false}) {
  if (replace) {
    context.pushReplacement('/proposal/$id');
  } else {
    context.push('/proposal/$id');
  }
}

void openReceived(BuildContext context, String txid) =>
    context.push('/received/$txid');
