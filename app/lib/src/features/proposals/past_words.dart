import '../../core/formatting/chain_day.dart';
import '../../core/security/desktop_secrets.dart' show thisDevice;
import '../../core/storage/member_names.dart';
import '../../rust/api/vault_ops.dart' as rust;
import '../home/home_model.dart';
import '../payments/payment_page_model.dart';

const kBeforeSignerChange = 'Before a signer change';
const kLeftWithoutApproval = 'Left without approval';

String get unloggedNote =>
    'Who approved it and where it went aren\'t on $thisDevice.';

bool _stayed(rust.PastPayment past) => switch (past.kind) {
  rust.PastKind.paid || rust.PastKind.cancelled => false,
  _ => true,
};

String? stayedTitle(rust.PastKind kind) => switch (kind) {
  rust.PastKind.paid || rust.PastKind.cancelled => null,
  rust.PastKind.movedToNewSigners => 'Moved to a new address',
  rust.PastKind.broughtFromOldAddress => 'Moved from an old address',
  rust.PastKind.stayedInTheVault => 'Moved within the vault',
};

String stayedBody(rust.PastKind kind) => switch (kind) {
  rust.PastKind.movedToNewSigners =>
    'The signers changed, so the money moved. Only the network fee left.',
  _ => 'The money stayed in the vault. Only the network fee left.',
};

PaymentPageModel pastPage(PaymentPageModel page, rust.PastKind? kind) {
  final title = kind == null ? null : stayedTitle(kind);
  return title == null ? page : page.copyWith(title: title, nextTitle: title);
}

String pastNote(rust.PastPayment past) {
  final at = recentTime(past.proposal);
  final when = at == null ? '' : ' ${momentOfSeconds(at)}';
  return switch (past.kind) {
    rust.PastKind.paid => 'Sent$when.',
    rust.PastKind.cancelled => 'Cancelled$when. It can\'t go out.',
    final kind => '${stayedTitle(kind)}$when.',
  };
}

String pastTitle(
  rust.PastPayment past, {
  required String? me,
  required SignerNames names,
}) =>
    stayedTitle(past.kind) ?? recentTitle(past.proposal, me: me, names: names);

String pastDetail(rust.PastPayment past) {
  final p = past.proposal;
  final at = recentTime(p);
  if (_stayed(past) || p.payments.isEmpty) {
    return at == null ? '' : momentOfSeconds(at);
  }
  return recentDetail(p);
}
