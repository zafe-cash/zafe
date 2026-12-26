import '../core/config/network_config.dart';
import '../core/formatting/chain_day.dart';
import '../core/formatting/joined.dart';
import '../core/formatting/member_label.dart';
import '../core/storage/member_names.dart';
import '../features/link/link_records.dart'
    show kDraftPrefix, kLinkedComputersPayload;
import '../features/link/on_the_phone.dart' show changeWaitsOnPhone;
import '../features/payments/payment_page_model.dart' show zecText;
import '../features/payments/unapproved_words.dart'
    show kUnapprovedLocked, kUnapprovedTitleBelow;
import '../features/signers/change_model.dart'
    show
        ChangeInput,
        changeEnded,
        changeHeadline,
        changeHoldsPayments,
        changeOpen,
        joinersToCompare,
        leftKeyNote;
import '../rust/api/link.dart' as rust_link;
import '../rust/api/members.dart' as rust_members;
import '../rust/api/payments.dart' as rust;
import '../rust/api/vault_ops.dart' as rust;
import 'actionable.dart' show isDeclinedBy;

const kUnapprovedSpendText = 'Check with the other signers now.';

const kSetupItem = 'setup';

String receivedItem(String txid) => '${NoticeKind.received.prefix}$txid';
String unapprovedItem(String txid) => '${NoticeKind.unapproved.prefix}$txid';
String policyItem(String id) => '${NoticeKind.policy.prefix}$id';
String signersItem(String id) => '${NoticeKind.signers.prefix}$id';
String leftItem(String txid) => '${NoticeKind.left.prefix}$txid';
String oldAddressItem(String address) =>
    '${NoticeKind.oldAddress.prefix}$address';

enum NoticeKind {
  setup(kSetupItem),
  drafts(kDraftPrefix),
  computers(kLinkedComputersPayload),
  received('rx:'),
  unapproved('sp:'),
  left('out:'),
  unchecked('unchecked'),
  policy('pc:'),
  signers('mc:'),
  oldAddress('lc:'),
  payments('');

  const NoticeKind(this.prefix);
  final String prefix;

  static NoticeKind of(String item) =>
      values.firstWhere((k) => item.startsWith(k.prefix));
}

class NoticeText {
  const NoticeText(this.title, [this.body = '']);
  final String title;
  final String body;

  @override
  bool operator ==(Object other) =>
      other is NoticeText && other.title == title && other.body == body;

  @override
  int get hashCode => Object.hash(title, body);

  @override
  String toString() => body.isEmpty ? title : '$title | $body';
}

class Notice {
  const Notice(this.item, {required this.locked, required this.full});
  final String item;

  final NoticeText locked;

  final NoticeText full;

  @override
  String toString() => 'Notice($item, $locked, $full)';
}

class VaultFacts {
  VaultFacts({
    this.proposals,
    this.policy,
    this.changes,
    this.savedBackups = const {},
    this.late,
    this.received,
    this.unapproved,
    this.clock,
    this.me,
    SignerNames? names,
    this.vaultName = '',
    this.hideAmounts = false,
    this.seatSince,
    this.isLinked = false,
    this.others = const {},
  }) : names = names ?? SignerNames.none;

  final List<rust.ProposalInfo>? proposals;
  final rust.PolicyInfo? policy;
  final List<rust_members.MemberChangeInfo>? changes;
  final Set<String> savedBackups;
  final List<rust_members.LateCoinsInfo>? late;
  final List<rust.ReceivedInfo>? received;
  final List<rust.UnapprovedSpendDetail>? unapproved;
  final ChainClock? clock;
  final String? me;
  final SignerNames names;
  final String vaultName;
  final bool hideAmounts;
  final int? seatSince;

  final bool isLinked;

  final Map<NoticeKind, List<ItemNow>> others;

  Set<NoticeKind> get kinds => {
    if (proposals != null) NoticeKind.payments,
    if (policy != null) NoticeKind.policy,
    if (changes != null) NoticeKind.signers,
    if (late != null) NoticeKind.oldAddress,
    if (received != null) NoticeKind.received,
    if (unapproved != null) NoticeKind.unapproved,
    ...others.keys,
  };

  String who(String key) => memberLabel(key, me: me, names: names);
}

class ItemNow {
  const ItemNow(
    this.item,
    this.steps, {
    this.notice,
    this.isPast = false,
    this.quietAfter = const {},
    this.quietWithin,
    this.isBeforeMe,
  });

  final bool? isBeforeMe;

  final String item;

  final List<String> steps;

  final Notice? notice;

  final bool isPast;

  final Set<String> quietAfter;

  final Duration? quietWithin;

  bool isQuiet(Map<String, int> told, int nowSecs) {
    final within = quietWithin;
    return quietAfter.any((step) {
      final at = told[step];
      return at != null && (within == null || nowSecs - at < within.inSeconds);
    });
  }
}

class Told {
  const Told({this.kinds = const {}, this.items = const {}});

  final Set<String> kinds;

  final Map<String, Map<String, int>> items;

  Map<String, Object> toJson() => {
    'version': 1,
    'kinds': kinds.toList(),
    'items': items,
  };

  static Told? fromJson(Object? json) {
    if (json is! Map || json['version'] != 1) return null;
    final kinds = json['kinds'];
    final items = json['items'];
    if (kinds is! List || items is! Map) return null;
    return Told(
      kinds: {for (final k in kinds) '$k'},
      items: {
        for (final e in items.entries)
          '${e.key}': {
            if (e.value is Map)
              for (final s in (e.value as Map).entries)
                if (s.value is int) '${s.key}': s.value as int,
          },
      },
    );
  }

  Told without(Iterable<String> failed, Told before) => Told(
    kinds: kinds,
    items: {
      for (final e in items.entries)
        if (!failed.contains(e.key))
          e.key: e.value
        else
          e.key: ?before.items[e.key],
    },
  );
}

class NoticePlan {
  const NoticePlan({
    required this.told,
    this.post = const [],
    this.replace = const [],
    this.remove = const {},
  });

  final Told told;

  final List<Notice> post;

  final List<Notice> replace;

  final Set<String> remove;
}

NoticePlan planNotices(
  Told? before,
  VaultFacts facts, {
  required DateTime now,
}) {
  final old = before ?? const Told();
  final secs = now.millisecondsSinceEpoch ~/ 1000;
  final read = facts.kinds;
  final post = <Notice>[];
  final replace = <Notice>[];
  final remove = <String>{};
  final items = <String, Map<String, int>>{
    for (final e in old.items.entries)
      if (!read.contains(NoticeKind.of(e.key))) e.key: e.value,
  };
  for (final it in itemsNow(facts)) {
    final kind = NoticeKind.of(it.item);
    final told = old.items[it.item] ?? const <String, int>{};
    final notice = it.notice;
    if (notice == null) {
      if (told.isNotEmpty) remove.add(it.item);
    } else if (it.steps.any((step) => !told.containsKey(step))) {
      final isHistory =
          it.isPast && (it.isBeforeMe ?? !old.kinds.contains(kind.name));
      if (!isHistory) {
        (it.isQuiet(told, secs) ? replace : post).add(notice);
      }
    }
    items[it.item] = {
      ...told,
      for (final step in it.steps)
        if (!told.containsKey(step)) step: secs,
    };
  }
  remove.addAll(old.items.keys.where((item) => !items.containsKey(item)));
  return NoticePlan(
    told: Told(
      kinds: {...old.kinds, for (final k in read) k.name},
      items: items,
    ),
    post: post,
    replace: replace,
    remove: remove,
  );
}

NoticePlan planSeen(Told? before, VaultFacts facts, {required DateTime now}) {
  final old = before ?? const Told();
  final secs = now.millisecondsSinceEpoch ~/ 1000;
  final items = {...old.items};
  final remove = <String>{};
  for (final it in itemsNow(facts)) {
    final told = old.items[it.item] ?? const <String, int>{};
    if (!_isOldNews(told, it.steps)) remove.add(it.item);
    items[it.item] = {
      ...told,
      for (final step in it.steps)
        if (!told.containsKey(step)) step: secs,
    };
  }
  return NoticePlan(
    told: Told(
      kinds: {...old.kinds, for (final k in facts.kinds) k.name},
      items: items,
    ),
    remove: remove,
  );
}

bool _isOldNews(Map<String, int> told, List<String> steps) {
  var latest = 0;
  for (final step in steps) {
    final at = told[step];
    if (at == null) return false;
    if (at > latest) latest = at;
  }
  return told.values.any((at) => at > latest);
}

List<ItemNow> itemsNow(VaultFacts f) => [
  for (final s in f.unapproved ?? const <rust.UnapprovedSpendDetail>[])
    _unapproved(f, s),
  for (final p in f.proposals ?? const <rust.ProposalInfo>[]) _payment(f, p),
  for (final c in f.policy?.changes ?? const <rust.PolicyChangeInfo>[])
    _policy(f, c),
  for (final c in f.changes ?? const <rust_members.MemberChangeInfo>[])
    _signers(f, c),
  for (final l in f.late ?? const <rust_members.LateCoinsInfo>[])
    _oldAddress(f, l),
  for (final r in f.received ?? const <rust.ReceivedInfo>[]) _received(f, r),
  for (final items in f.others.values) ...items,
];

const _approveOnPhone = 'Approve on your phone.';

const _blocksInADay = 24 * 3600 ~/ kBlockSeconds;

const _lastCallBlocks = 4 * 3600 ~/ kBlockSeconds;

String? _lastCall(ChainClock? clock, int? height) {
  if (clock == null || height == null || height <= 0) return null;
  final left = height - clock.height;
  if (left <= 0 || left > _lastCallBlocks) return null;
  return clock.day(height);
}

String? _onLastDay(ChainClock? clock, int? height) {
  if (clock == null || height == null || height <= 0) return null;
  final left = height - clock.height;
  return left <= 0 || left > _blocksInADay ? null : clock.day(height);
}

String? _dayAhead(ChainClock? clock, int? height) =>
    clock == null || height == null || clock.reached(height)
    ? null
    : '${clock.behind ? 'about ' : ''}${dayOf(clock.at(height))}';

Notice _notice(
  VaultFacts f,
  String item, {
  required NoticeText locked,
  required String title,
  required String body,
}) => Notice(
  item,
  locked: locked,
  full: NoticeText('${f.vaultName}: $title', body),
);

ItemNow _unapproved(VaultFacts f, rust.UnapprovedSpendDetail s) {
  final item = unapprovedItem(s.txid);
  return ItemNow(
    item,
    const ['left'],
    notice: _notice(
      f,
      item,
      locked: const NoticeText(kUnapprovedLocked, kUnapprovedSpendText),
      title: kUnapprovedTitleBelow,
      body: kUnapprovedSpendText,
    ),
  );
}

List<ItemNow> knownToHaveLeft(List<String> txids) => [
  for (final txid in txids) ItemNow(leftItem(txid), const ['left']),
];

List<ItemNow> leftUnchecked(
  List<rust.MoneyOut> left, {
  required String vaultName,
  required bool hideAmounts,
}) => [
  for (final out in left)
    ItemNow(
      leftItem(out.txid),
      const ['left'],
      isPast: true,
      notice: Notice(
        leftItem(out.txid),
        locked: const NoticeText(
          'Money left a vault',
          'Open Zafe to check it.',
        ),
        full: NoticeText(
          '$vaultName: money left',
          [
            if (!hideAmounts) '${zecText(out.leftZat)}.',
            'Open Zafe to check it.',
          ].join(' '),
        ),
      ),
    ),
];

ItemNow cannotCheck(String vaultName) => ItemNow(
  NoticeKind.unchecked.prefix,
  const ['failing'],
  notice: Notice(
    NoticeKind.unchecked.prefix,
    locked: const NoticeText(
      'Zafe can\'t check a vault',
      'Open Zafe to see why.',
    ),
    full: NoticeText(
      '$vaultName: Zafe can\'t check it',
      'Open Zafe to see why.',
    ),
  ),
);

ItemNow _received(VaultFacts f, rust.ReceivedInfo r) {
  final item = receivedItem(r.txid);
  final (locked, title) = r.isCoinbase
      ? ('Mining reward received', 'mining reward received')
      : ('Money received', 'money received');
  return ItemNow(
    item,
    const ['received'],
    isPast: true,
    isBeforeMe: f.seatSince == null || r.minedHeight == 0
        ? null
        : r.minedHeight < f.seatSince!,
    notice: _notice(
      f,
      item,
      locked: NoticeText(locked),
      title: title,
      body: f.hideAmounts ? '' : '+${zecText(r.amountZat)}',
    ),
  );
}

ItemNow _payment(VaultFacts f, rust.ProposalInfo p) {
  final clock = f.clock;
  final approved = p.isMine || p.myVote == rust.MyVote.approved;
  final what = p.payments.isEmpty
      ? 'A move of money to the vault'
      : f.hideAmounts
      ? 'A payment'
      : p.payments.length == 1
      ? '${zecText(p.totalZat)} to ${compactAddress(p.payments.first.address)}'
      : '${zecText(p.totalZat)} to ${p.payments.length} recipients';
  final object = what.startsWith('A ') ? 'a${what.substring(1)}' : what;
  bool passed(int? height) =>
      height != null && height > 0 && (clock?.reached(height) ?? false);

  Notice says(NoticeText locked, String title, String body) =>
      _notice(f, p.id, locked: locked, title: title, body: body);

  Notice same(String subject, [String lockedBody = '', String? fullBody]) =>
      says(
        NoticeText('A $subject', lockedBody),
        subject,
        fullBody ?? [what, if (lockedBody.isNotEmpty) lockedBody].join('. '),
      );

  ItemNow quiet(String step) => ItemNow(p.id, [step]);

  ItemNow mineOnly(String step, String subject, [String body = '']) => ItemNow(
    p.id,
    [step],
    isPast: true,
    notice: p.isMine ? same(subject, body) : null,
  );

  final cancelNote = !p.oneMemberCancels
      ? ''
      : f.isLinked
      ? 'You can cancel it on your phone.'
      : 'Any signer can cancel it.';

  switch (p.stage) {
    case rust.ProposalStage.open:
      if (approved || p.myVote != rust.MyVote.none) return quiet('voted');
      if (passed(p.expiryHeight) || passed(p.approveByHeight)) {
        return quiet('late');
      }
      if (p.isAtTheOldAddress) return quiet('old');
      if (f.changes?.any(changeHoldsPayments) ?? false) return quiet('moving');
      final out = _dayAhead(clock, p.sendsAtHeight);
      final by = _lastCall(clock, p.approveByHeight);
      return ItemNow(
        p.id,
        ['asks', if (by != null) 'last'],
        quietAfter: by == null ? const {} : const {'asks'},
        quietWithin: const Duration(hours: 1),
        notice: same(
          by == null
              ? 'payment needs your approval'
              : 'payment needs your approval soon',
          [
            if (by != null) 'Time to approve ends $by.',
            if (f.isLinked) _approveOnPhone,
          ].join(' '),
          [
            p.payments.isEmpty
                ? '${f.who(p.author)} asks to move money to the vault.'
                : '${f.who(p.author)} asks to send $object.',
            if (by != null)
              'Time to approve ends $by.'
            else if (out != null)
              'It would wait until $out.',
            if (f.isLinked) _approveOnPhone,
          ].join(' '),
        ),
      );
    case rust.ProposalStage.waiting:
      final at = p.sendsAtHeight;
      final day = _dayAhead(clock, at);
      final isSoon =
          clock != null && at != null && at - clock.height <= _blocksInADay;
      return ItemNow(
        p.id,
        [isSoon ? 'soon' : 'waiting'],
        quietAfter: isSoon ? const {'waiting'} : const {},
        quietWithin: const Duration(hours: 24),
        notice: approved
            ? null
            : same(
                clock == null
                    ? 'payment is approved and waiting'
                    : day == null
                    ? 'payment is about to go out'
                    : isSoon
                    ? 'payment goes out soon, $day'
                    : 'payment goes out $day',
                cancelNote,
              ),
      );
    case rust.ProposalStage.approved:
      if (passed(p.expiryHeight)) return quiet('late');
      final last = _onLastDay(clock, p.expiryHeight);
      return ItemNow(
        p.id,
        ['ready', if (last != null) 'lastDay'],
        quietAfter: last == null ? const {} : const {'ready'},
        quietWithin: const Duration(hours: 1),
        notice: last != null
            ? same(
                'payment is approved but not sent',
                f.isLinked
                    ? 'Send it on your phone. After $last it can\'t go out.'
                    : 'Any signer can send it. After $last it can\'t go out.',
              )
            : p.isMine
            ? same(
                'payment is approved but not sent',
                f.isLinked ? 'Send it on your phone.' : 'Open Zafe to send it.',
              )
            : null,
      );
    case rust.ProposalStage.sending:
      return quiet('sending');
    case rust.ProposalStage.sent:
      if (p.sentAnyway) {
        final how = p.canceller == null ? 'declined' : 'cancelled';
        return ItemNow(
          p.id,
          const ['sentAnyway'],
          isPast: true,
          notice: same('$how payment went out anyway', kUnapprovedSpendText),
        );
      }
      final unseen = p.sendsAtHeight != null && !approved;
      return ItemNow(
        p.id,
        const ['sent'],
        isPast: true,
        quietAfter: unseen ? const {'waiting', 'soon'} : const {},
        notice: p.isMine || unseen ? same('payment was sent') : null,
      );
    case rust.ProposalStage.rejected:
      return mineOnly('declined', 'payment was declined');
    case rust.ProposalStage.notApproved:
      return mineOnly(
        'notApproved',
        'payment ran out of time',
        'Not enough signers approved it.',
      );
    case rust.ProposalStage.expired:
      return mineOnly(
        'expired',
        'payment ran out of time',
        'It was approved but not sent.',
      );
    case rust.ProposalStage.lost:
      return mineOnly(
        'lost',
        'payment was not sent',
        'Its money was already spent.',
      );
    case rust.ProposalStage.cantTellYet:
      return quiet('cantTellYet');
    case rust.ProposalStage.stopped:
      return quiet('stopped');
    case rust.ProposalStage.cancelling:
    case rust.ProposalStage.cancelled:
      final isSettled = p.stage == rust.ProposalStage.cancelled;
      if (isSettled && p.nobodyAskedToCancel) {
        return ItemNow(
          p.id,
          const ['cancelledByNobody'],
          isPast: true,
          notice: same(
            'payment was cancelled',
            'No signer has said they did it. Ask them.',
          ),
        );
      }
      final by = p.canceller;
      final expected = by != null && (by == f.me || by == p.author);
      final who = by == null ? 'A signer' : f.who(by);
      final note = isSettled ? '' : 'It can still go out until that confirms.';
      return ItemNow(
        p.id,
        [isSettled ? 'cancelled' : 'cancelling'],
        isPast: isSettled,
        quietAfter: isSettled ? const {'cancelling'} : const {},
        notice: expected
            ? null
            : says(
                NoticeText(
                  isSettled
                      ? 'A signer cancelled a payment'
                      : 'A signer asked to cancel a payment',
                  note,
                ),
                isSettled ? 'payment cancelled' : 'payment is being cancelled',
                [
                  isSettled
                      ? '$who cancelled $object.'
                      : '$who asked to cancel $object.',
                  if (note.isNotEmpty) note,
                ].join(' '),
              ),
      );
  }
}

ItemNow? _declined(
  VaultFacts f,
  String item,
  List<String> steps,
  List<rust.ChangeDeclineInfo> declined, {
  required String what,
  required String body,
}) {
  final others = [
    for (final d in declined)
      if (d.member != f.me) d.member,
  ];
  if (others.isEmpty) return null;
  final who = joinAnd([for (final key in others) f.who(key)]);
  return ItemNow(
    item,
    [...steps, for (final key in others) 'declined:$key'],
    notice: _notice(
      f,
      item,
      locked: NoticeText('A signer declined a $what'),
      title: '$what declined',
      body: '$who declined it. $body',
    ),
  );
}

ItemNow _policy(VaultFacts f, rust.PolicyChangeInfo c) {
  final item = policyItem(c.id);
  final approved = c.approvedByMe || c.author == f.me;
  if (c.accepted) {
    final day = _dayAhead(f.clock, c.startsAtHeight);
    final text = f.clock == null
        ? 'spending limit change was approved'
        : day == null
        ? 'spending limit changed'
        : 'spending limit changes $day';
    return ItemNow(
      item,
      const ['accepted'],
      isPast: f.clock != null && day == null,
      notice: approved
          ? null
          : _notice(
              f,
              item,
              locked: NoticeText('A $text'),
              title: text,
              body: 'You have not approved this change.',
            ),
    );
  }
  if (c.lapsed) return ItemNow(item, const ['over']);
  final isMine = isDeclinedBy(f.me, c.declined);
  final asks = [approved || isMine ? 'open' : 'asks'];
  final what = '${c.policy == null ? 'turn off' : 'change'} the spending limit';
  if (_declined(
        f,
        item,
        asks,
        c.declined,
        what: 'limit change',
        body: '${f.who(c.author)} asked to $what.',
      )
      case final said?) {
    return said;
  }
  if (approved || isMine) return ItemNow(item, asks);
  return ItemNow(
    item,
    const ['asks'],
    notice: _notice(
      f,
      item,
      locked: NoticeText(
        'A limit change needs your approval',
        f.isLinked ? _approveOnPhone : '',
      ),
      title: 'limit change needs your approval',
      body: [
        '${f.who(c.author)} asks to ${c.policy == null ? 'turn off' : 'change'} the spending limit.',
        if (f.isLinked) _approveOnPhone,
      ].join(' '),
    ),
  );
}

ItemNow _signers(VaultFacts f, rust_members.MemberChangeInfo c) {
  final now = _signersNow(f, c);
  if (!changeOpen(c) || changeEnded(c) || c.isPutAway) return now;
  final asks = isDeclinedBy(f.me, c.declined) ? const ['waits'] : now.steps;
  return _declined(
        f,
        now.item,
        asks,
        c.declined,
        what: 'signer change',
        body: '${_headline(f, c)}.',
      ) ??
      (asks == now.steps ? now : ItemNow(now.item, asks));
}

String _headline(VaultFacts f, rust_members.MemberChangeInfo c) =>
    changeHeadline(
      ChangeInput(
        change: c,
        me: f.me,
        names: f.names,
        clock: f.clock,
        vaultName: f.vaultName,
      ),
    );

Iterable<String> waitingForBackup(
  List<rust_members.MemberChangeInfo> changes,
) => [
  for (final c in changes)
    if (c.action == rust_members.MemberChangeAction.saveAndBackUp) c.id,
];

ItemNow _signersNow(VaultFacts f, rust_members.MemberChangeInfo c) {
  final item = signersItem(c.id);
  if (c.isPutAway) return ItemNow(item, const ['away']);
  final headline = _headline(f, c);
  ItemNow step(
    List<String> steps, {
    required String locked,
    required String title,
    String lockedBody = '',
    String? body,
    bool isPast = false,
  }) => ItemNow(
    item,
    steps,
    isPast: isPast,
    notice: _notice(
      f,
      item,
      locked: NoticeText(locked, lockedBody),
      title: title,
      body: body ?? '$headline.',
    ),
  );

  switch (c.stage) {
    case rust_members.MemberChangeStage.takenBack:
      return ItemNow(item, const ['takenBack']);
    case rust_members.MemberChangeStage.calledOff:
      return ItemNow(item, const ['calledOff']);
    case rust_members.MemberChangeStage.lapsed:
      if (c.proposer != f.me) return ItemNow(item, const ['lapsed']);
      return step(
        const ['lapsed'],
        isPast: true,
        locked: 'A signer change ran out of time',
        lockedBody: 'Nothing moved.',
        title: 'signer change ran out of time',
        body: '$headline: nothing moved.',
      );
    case rust_members.MemberChangeStage.approved:
    case rust_members.MemberChangeStage.waiting:
      if (c.approvals.contains(f.me)) return ItemNow(item, const ['approved']);
      final day = _dayAhead(f.clock, c.movesAtHeight);
      final when = day == null ? '' : ' $day';
      return step(
        const ['approved'],
        locked: 'A vault moves to a new address$when',
        lockedBody: 'You have not approved this change of signers.',
        title: 'moves to a new address$when',
        body: '$headline. You have not approved this.',
      );
    case rust_members.MemberChangeStage.done:
      if (c.action == rust_members.MemberChangeAction.left) {
        return step(
          const ['left'],
          isPast: true,
          locked: 'You are no longer a signer of a vault',
          lockedBody: f.isLinked
              ? 'Open Zafe on your phone.'
              : 'Open Zafe to see what is left to do.',
          title: 'you are no longer a signer',
          body: c.lateCoinsCanFollow
              ? leftKeyNote(c)
              : '${leftKeyNote(c)} Keep a backup of it.',
        );
      }
      if (!c.canFollow) return ItemNow(item, const ['moved']);
      return step(
        const ['follow'],
        locked: 'A vault has a new address',
        lockedBody: 'Open Zafe to switch to it.',
        title: 'the vault has a new address',
        body: 'Open Zafe to switch to it.',
      );
    case rust_members.MemberChangeStage.waitingForJoiners:
    case rust_members.MemberChangeStage.open:
      break;
  }
  switch (c.action) {
    case rust_members.MemberChangeAction.compareWords:
      return step(
        [for (final j in joinersToCompare(c)) 'words:${j.member}'],
        locked: 'Compare safety words with a new signer',
        title: 'compare safety words',
        body: 'Someone joined with the invite.',
      );
    case rust_members.MemberChangeAction.saveAndBackUp
        when f.savedBackups.contains(c.id):
      return step(
        const ['finish'],
        locked: 'A signer change needs you to finish',
        title: 'finish your new backup',
      );
    case rust_members.MemberChangeAction.saveAndBackUp:
      return step(
        const ['backup'],
        locked: 'A signer change needs your new backup',
        title: 'save your new backup',
      );
    case rust_members.MemberChangeAction.approve when c.blockers.isEmpty:
      return step(
        const ['approve'],
        locked: 'A signer change needs your approval',
        title: 'signer change needs your approval',
      );
    case _ when f.isLinked && changeWaitsOnPhone(c, f.me):
      return step(
        const ['phone'],
        locked: 'A signer change needs you',
        lockedBody: 'Open Zafe on your phone.',
        title: 'signer change needs you',
        body: '$headline. Open Zafe on your phone.',
      );
    default:
      return ItemNow(item, const ['waits']);
  }
}

ItemNow _oldAddress(VaultFacts f, rust_members.LateCoinsInfo l) {
  final item = oldAddressItem(l.address);
  final hasMoved = (f.changes ?? const <rust_members.MemberChangeInfo>[]).any(
    (c) => c.stage == rust_members.MemberChangeStage.done,
  );
  if (hasMoved || l.isStuck || !l.canSign || l.movePayment != null) {
    return ItemNow(item, const ['waits']);
  }
  return ItemNow(
    item,
    const ['late'],
    notice: _notice(
      f,
      item,
      locked: const NoticeText(
        'Money arrived at an old address',
        'Open Zafe to move it.',
      ),
      title: 'money at an old address',
      body: [
        if (!f.hideAmounts) '${zecText(l.amountZat)}.',
        'Open Zafe to move it.',
      ].join(' '),
    ),
  );
}

VaultFacts setupFacts({required String vaultName, required bool hasWords}) =>
    VaultFacts(
      others: {
        NoticeKind.setup: [
          if (hasWords)
            ItemNow(
              kSetupItem,
              const ['words'],
              notice: Notice(
                kSetupItem,
                locked: const NoticeText(
                  'Compare safety words',
                  'Everyone has joined.',
                ),
                full: NoticeText(
                  '$vaultName: compare safety words',
                  'Everyone has joined.',
                ),
              ),
            ),
        ],
      },
    );

VaultFacts madeFacts({required String vaultName}) {
  const backUp = 'Back up your key before anyone pays in.';
  return VaultFacts(
    others: {
      NoticeKind.setup: [
        ItemNow(
          kSetupItem,
          const ['ready'],
          isPast: true,
          notice: Notice(
            kSetupItem,
            locked: const NoticeText('Your new vault is ready', backUp),
            full: NoticeText('$vaultName: the vault is ready', backUp),
          ),
        ),
      ],
    },
  );
}

VaultFacts seatFacts({required String vaultName}) {
  const done = 'The change of signers is done.';
  return VaultFacts(
    others: {
      NoticeKind.setup: [
        ItemNow(
          kSetupItem,
          const ['signer'],
          isPast: true,
          notice: Notice(
            kSetupItem,
            locked: const NoticeText('You are now a signer', done),
            full: NoticeText('$vaultName: you are now a signer', done),
          ),
        ),
      ],
    },
  );
}

VaultFacts joinFacts({
  required String vaultName,
  required rust_members.JoinStep step,
  required bool isConfirmed,
}) {
  final hasWords = step.peers.any((p) => p.isProposer && p.words != null);
  const backUp = 'Save its backup to finish joining.';
  return VaultFacts(
    others: {
      NoticeKind.setup: [
        if (step.material != null)
          ItemNow(
            kSetupItem,
            const ['ready'],
            notice: Notice(
              kSetupItem,
              locked: const NoticeText('Your new vault is ready', backUp),
              full: NoticeText('$vaultName: the vault is ready', backUp),
            ),
          )
        else if (isConfirmed)
          const ItemNow(kSetupItem, ['confirmed'])
        else if (hasWords)
          ItemNow(
            kSetupItem,
            const ['words'],
            notice: Notice(
              kSetupItem,
              locked: const NoticeText('Compare your safety words'),
              full: NoticeText('$vaultName: compare your safety words'),
            ),
          ),
      ],
    },
  );
}

VaultFacts draftFacts({
  required String vaultName,
  required bool hideAmounts,
  required List<rust_link.LinkDraft> drafts,
}) => VaultFacts(
  others: {
    NoticeKind.drafts: [
      for (final d in drafts)
        ItemNow('$kDraftPrefix${d.cursor}', const [
          'draft',
        ], notice: _draftNotice(vaultName, d, hideAmounts: hideAmounts)),
    ],
  },
);

Notice _draftNotice(
  String vaultName,
  rust_link.LinkDraft draft, {
  required bool hideAmounts,
}) {
  final request = rust.parsePaymentRequest(
    networkName: kZafeNetwork,
    text: draft.uri,
  );
  return draftNotice(
    vaultName: vaultName,
    cursor: draft.cursor.toString(),
    payments: request.problem.isEmpty ? request.payments : const [],
    hideAmounts: hideAmounts,
  );
}

Notice draftNotice({
  required String vaultName,
  required String cursor,
  required List<rust.ScannedPayment> payments,
  required bool hideAmounts,
}) {
  final total = payments.fold(BigInt.zero, (sum, p) => sum + p.amountZat);
  final what = payments.length == 1
      ? compactAddress(payments.first.address)
      : '${payments.length} recipients';
  const open = 'Open Zafe to check it.';
  return Notice(
    '$kDraftPrefix$cursor',
    locked: const NoticeText('A payment from your computer', open),
    full: NoticeText(
      '$vaultName: payment from your computer',
      hideAmounts || payments.isEmpty
          ? open
          : '${zecText(total)} to $what. $open',
    ),
  );
}

VaultFacts computerFacts({
  required String vaultName,
  required List<String> unknown,
}) => VaultFacts(
  others: {
    NoticeKind.computers: [
      if (unknown.isNotEmpty)
        ItemNow(kLinkedComputersPayload, [
          for (final reader in unknown) 'unknown:$reader',
        ], notice: unknownComputerNotice(vaultName)),
    ],
  },
);

Notice unknownComputerNotice(String vaultName) => Notice(
  kLinkedComputersPayload,
  locked: const NoticeText(
    'A computer you didn\'t link',
    'It can see a vault\'s balance and payments. Open Zafe to check.',
  ),
  full: NoticeText(
    '$vaultName: a computer you didn\'t link',
    'It can see the balance and payments. If you restored this phone, it may be your own computer. Open Zafe to check.',
  ),
);

Notice linkedComputerNotice({
  required String vaultName,
  required String computer,
  required String when,
}) => Notice(
  '$kLinkedComputersPayload:own',
  locked: const NoticeText(
    'You linked a computer',
    'Not you? Open Zafe to unlink it.',
  ),
  full: NoticeText(
    '$vaultName: you linked a computer',
    '$computer, $when. Not you? Open Zafe to unlink it.',
  ),
);
