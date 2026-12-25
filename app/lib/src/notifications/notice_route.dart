import 'notices.dart';

export 'notices.dart' show kSetupItem;

({String? tab, String? page}) routeOfNotice(String item) {
  final kind = NoticeKind.of(item);
  final id = item.substring(kind.prefix.length);
  return switch (kind) {
    NoticeKind.setup ||
    NoticeKind.drafts ||
    NoticeKind.unapproved ||
    NoticeKind.oldAddress => (tab: '/home', page: null),
    NoticeKind.left || NoticeKind.unchecked => (tab: '/home', page: '/status'),
    NoticeKind.computers => (tab: '/signers', page: '/linked-computers'),
    NoticeKind.received => (tab: null, page: '/received/$id'),
    NoticeKind.policy => (tab: null, page: '/spending-policy/change/$id'),
    NoticeKind.signers => (tab: null, page: '/signers/change/$id'),
    NoticeKind.payments => (tab: null, page: '/proposal/$id'),
  };
}
