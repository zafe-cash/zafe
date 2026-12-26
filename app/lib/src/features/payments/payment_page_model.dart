import '../../core/formatting/payee_key.dart';
import '../../core/config/network_config.dart';
import '../../core/errors/zafe_error_copy.dart' show kCantTellYet;
import '../../core/formatting/chain_day.dart';
import '../../core/formatting/joined.dart';
import '../../core/formatting/member_label.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/security/desktop_secrets.dart';
import '../../core/storage/member_names.dart';
import '../../core/widgets/app_icon.dart';
import '../../rust/api/vault.dart' show SpendingPolicy;
import '../../rust/api/payees.dart' show PayeeCheck, PayeeStanding;
import '../../rust/api/vault_ops.dart' as rust;
import '../proposals/proposal_status.dart' show blocksIn;
import 'cancel_words.dart';
import 'unapproved_words.dart';
import 'payee_words.dart';

export '../../core/formatting/joined.dart';

enum PageAct {
  approve,
  approveInstead,
  cancel,
  retryCancel,
  checkNow,
  pickServer,
  takeBack,
  proposeAgain,
  tellThem,
  sendNow,
}

enum PageButtonStyle { filled, quiet, ghost }

class PageButton {
  const PageButton(
    this.act,
    this.style, {
    this.sends = false,
    this.enabled = true,
  });

  bool get approves => act == PageAct.approve;
  final bool enabled;
  final PageAct act;
  final PageButtonStyle style;
  final bool sends;

  String get label => sends ? 'Approve and send' : _label;

  String get _label => switch (act) {
    PageAct.approve => 'Approve',
    PageAct.approveInstead => 'Approve instead',
    PageAct.cancel => 'Cancel payment',
    PageAct.retryCancel => 'Try again',
    PageAct.checkNow => kCheckNow,
    PageAct.pickServer => kPickAnotherServer,
    PageAct.takeBack => 'Take back',
    PageAct.proposeAgain => 'Propose again',
    PageAct.tellThem => 'Tell them',
    PageAct.sendNow => 'Send now',
  };

  @override
  bool operator ==(Object other) =>
      other is PageButton &&
      other.act == act &&
      other.style == style &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(act, style, enabled);

  @override
  String toString() => '${style.name} ${act.name}${enabled ? '' : ' (off)'}';
}

class PageAlert {
  const PageAlert(
    this.title,
    this.body, {
    this.opens,
    this.isFirst = false,
    this.isUrgent = false,
  });

  final bool isFirst;
  final bool isUrgent;
  final String title;
  final String body;
  final String? opens;
}

class PaymentPageModel {
  const PaymentPageModel({
    required this.title,
    required this.nextTitle,
    this.nextBody,
    this.icon = AppIcons.time,
    this.ring,
    this.struck = false,
    this.alert,
    this.note,
    this.approvalsWorkUntil,
    this.buttons = const [],
  });

  final String? approvalsWorkUntil;
  final String title;
  final String nextTitle;
  final String? nextBody;
  final String icon;
  final double? ring;
  final bool struck;
  final PageAlert? alert;
  final String? note;
  final List<PageButton> buttons;

  PaymentPageModel copyWith({
    String? title,
    String? nextTitle,
    String? nextBody,
    PageAlert? alert,
    String? note,
    List<PageButton>? buttons,
  }) => PaymentPageModel(
    title: title ?? this.title,
    nextTitle: nextTitle ?? this.nextTitle,
    nextBody: nextBody ?? this.nextBody,
    icon: icon,
    ring: ring,
    struck: struck,
    approvalsWorkUntil: approvalsWorkUntil,
    alert: alert ?? this.alert,
    note: note ?? this.note,
    buttons: buttons ?? this.buttons,
  );
}

String cancelLabel(rust.ProposalInfo p) =>
    p.oneMemberCancels ? 'Cancel for everyone' : 'Ask to cancel';

const kReplacesNote = 'Proposing again replaces this one.';
const kAgainAfterCancel =
    'You can propose it again once the cancel confirms. That $kCancelUsually.';
const kPaysFromOldAddress = 'It pays from the old address.';

bool paymentWaits(rust.ProposalInfo p) => p.sendsAtHeight != null;

String zecText(BigInt zat) =>
    '${ZecAmount.fromZatoshi(zat).activity.amountText} $kZcashDefaultCurrencyTicker';

String nameSome(List<String> names) =>
    names.length > 3 ? 'another signer' : joinOr(names);

String possessiveOr(List<String> names) =>
    joinOr([for (final n in names) "$n's"]);

class PaymentPageInput {
  const PaymentPageInput({
    required this.proposal,
    required this.me,
    required this.members,
    required this.names,
    required this.clock,
    this.all = const [],
    this.cancelFailed,
    this.replacesOld,
    this.cancelFirst,
    this.maySendTwiceUntil,
    this.asksASecond = false,
    this.hideAmounts = false,
    this.earlier,
    this.isServerDown = false,
    this.unapproved,
    this.hasReadHistory = true,
    this.hasLimit = false,
    this.payees = const [],
  });

  final bool hasLimit;
  final List<PayeeCheck> payees;

  final rust.UnapprovedSpendDetail? unapproved;
  final bool hasReadHistory;

  final bool isServerDown;

  final rust.EarlierPayments? earlier;

  final rust.ProposalInfo proposal;
  final String? me;
  final List<String> members;
  final SignerNames names;
  final ChainClock? clock;
  final List<rust.ProposalInfo> all;
  final CancelFailure? cancelFailed;
  final bool? replacesOld;
  final String? cancelFirst;
  final int? maySendTwiceUntil;
  final bool asksASecond;
  final bool hideAmounts;

  String amount(BigInt zat) =>
      hideAmounts ? '*** $kZcashDefaultCurrencyTicker' : zecText(zat);

  String who(String key) => memberLabel(key, me: me, names: names);

  String whoInline(String key) => key == me ? 'you' : who(key);

  String did(String key, String mine, String theirs) =>
      key == me ? mine : '$theirs by ${who(key)}';

  List<String> others(Iterable<String> keys) => [
    for (final k in keys)
      if (k != me) who(k),
  ];

  String day(int? height) =>
      height == null || clock == null ? '' : clock!.day(height);

  rust.ProposalInfo? find(String id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }

  String describe(String id) {
    final other = find(id);
    if (other == null) return 'Another payment';
    final owner = other.author == me ? 'Your' : "${who(other.author)}'s";
    return '$owner ${amount(other.totalZat)}';
  }
}

const kWontSend = 'Zafe won\'t send it.';
const kAnyCanCancel = 'Any signer can cancel.';
const kCancelUsually = 'usually takes a minute or two';
const kCancelTakes = 'It $kCancelUsually, and needs a connection.';
const kFromBeforeCanCancel = 'Any signer from before the change can cancel.';

String _whyItComesFirst(PaymentPageInput input, String rival) {
  final ended = switch (input.find(rival)?.stage) {
    rust.ProposalStage.stopped => 'It was taken back',
    rust.ProposalStage.rejected => 'It was declined',
    rust.ProposalStage.notApproved => 'It wasn\'t approved in time',
    _ => null,
  };
  return switch (ended) {
    final ended? =>
      '${input.describe(rival)} uses the same money. $ended, but could still go out.',
    null => '${input.describe(rival)} was approved first.',
  };
}

String? _approvalsWorkUntil(PaymentPageInput input) {
  final p = input.proposal;
  if (p.approvals.isEmpty || p.threshold - p.approvals.length > 1) return null;
  final day = input.day(p.expiryHeight);
  return day.isEmpty ? null : day;
}

String stillSendsLine(rust.ProposalInfo p, String day) {
  final risk = p.approvals.length < p.threshold
      ? 'If another signer approves it in other software, it can still go out until $day.'
      : 'Other software can still send it until $day.';
  final ends =
      p.oneMemberCancels &&
      (p.stage == rust.ProposalStage.rejected ||
          p.stage == rust.ProposalStage.notApproved);
  return ends ? '$risk ${cancelLabel(p)} ends that.' : risk;
}

String cancelWarning(rust.ProposalInfo p, String? me) {
  if (!p.oneMemberCancels) {
    return 'The cancel needs ${p.threshold} approvals. Until then this payment can still be sent.';
  }
  final missing = p.threshold - {...p.approvals, ?me}.length;
  return missing <= 0
      ? 'It can still go out until the cancel confirms. That $kCancelUsually, and needs a connection.'
      : '$kWontSend The cancel isn\'t final until ${missing == 1 ? 'another signer\'s device signs it' : '$missing more signers\' devices sign it'}.';
}

String _howItGoesOut(PaymentPageInput input) {
  final last = input.day(input.proposal.expiryHeight);
  return last.isEmpty
      ? 'A signer\'s device sends it.'
      : 'A signer\'s device sends it. If none has, open Zafe before $last.';
}

String? _callBefore(PaymentPageInput input, List<String> rest) {
  if (rest.isEmpty) return null;
  final clock = input.clock;
  final at = input.proposal.sendsAtHeight;
  final day = clock == null || at == null || clock.height >= at
      ? ''
      : input.day(at);
  return 'Call ${nameSome(rest)} to open Zafe${day.isEmpty ? '' : ' before $day'}.';
}

const _slowCancel = Duration(days: 1);

DateTime? _slowSince(PaymentPageInput input) {
  final clock = input.clock;
  if (clock == null) return null;
  for (final s in input.proposal.steps) {
    if (s.step != rust.ProposalStep.cancelAsked) continue;
    final at = DateTime.fromMillisecondsSinceEpoch(s.at.toInt() * 1000);
    return clock.now.difference(at) >= _slowCancel ? at : null;
  }
  return null;
}

String _canStillGoOut(PaymentPageInput input) {
  final p = input.proposal;
  if (p.approvals.length < p.threshold) return kWontSend;
  final day = input.day(input.proposal.sendsAtHeight);
  return day.isEmpty ? 'It can still go out.' : 'It can still go out $day.';
}

String? _byThenOut(PaymentPageInput input) {
  final p = input.proposal;
  final by = input.day(p.approveByHeight);
  final out = input.day(p.sendsAtHeight);
  final text = [
    if (by.isNotEmpty) 'By $by.',
    if (out.isNotEmpty) 'Would go out $out.',
  ].join(' ');
  return text.isEmpty ? null : text;
}

double? _approvalShare(PaymentPageInput input) {
  final p = input.proposal;
  final clock = input.clock;
  final by = p.approveByHeight;
  if (clock == null || by == null) return null;
  return clock.share(clock.heightAt(p.createdAt), by);
}

double? waitShare(PaymentPageInput input) {
  final p = input.proposal;
  final clock = input.clock;
  final at = p.sendsAtHeight;
  if (clock == null || at == null) return null;
  return clock.share(clock.heightAt(p.createdAt), at);
}

String? onlyOneLine(PaymentPageInput input) {
  final rivals = input.proposal.competesWith;
  return rivals.isEmpty
      ? null
      : 'Only this or ${input.describe(rivals.first)} can go out.';
}

String? approveByLine(PaymentPageInput input) {
  final by = input.day(input.proposal.approveByHeight);
  return by.isEmpty ? null : 'Approve by $by.';
}

String _needs(rust.ProposalInfo p) {
  final missing = p.threshold - p.approvals.length;
  return 'Needs $missing more approval${missing == 1 ? '' : 's'}';
}

const _againLater = PageButton(
  PageAct.proposeAgain,
  PageButtonStyle.ghost,
  enabled: false,
);

List<PageButton> _again(PageButtonStyle style) => [
  PageButton(PageAct.proposeAgain, style),
];

String? _againNote(PaymentPageInput input) => switch (input.replacesOld) {
  true => kReplacesNote,
  false when input.proposal.approvals.length < input.proposal.threshold =>
    'A new one doesn\'t replace it.',
  false when input.day(input.proposal.expiryHeight).isNotEmpty =>
    'The old one can still go out until ${input.day(input.proposal.expiryHeight)}.',
  _ => null,
};

String waitsForTheFirst(
  ChainClock? clock,
  int until, {
  required bool asksASecond,
}) => clock == null || clock.reached(until)
    ? kTakeBackTheOther
    : 'Zafe can\'t rule out that both go out. You can propose this after ${clock.day(until)}${asksASecond ? ', or once a second Zcash server confirms the cancel' : ''}.';

const kTakeBackTheOther =
    'Zafe can\'t rule out that it was sent. Cancel the payment that holds its money, then propose this.';

String _approvableOnce(PaymentPageInput input, int until) {
  final clock = input.clock;
  if (clock == null || clock.reached(until)) {
    return 'This one can be approved once that is settled.';
  }
  final or = input.asksASecond
      ? ', or once a second Zcash server confirms the cancel'
      : '';
  return 'This one can be approved after ${clock.day(until)}$or.';
}

String _againAfter(PaymentPageInput input, String cancelling) {
  if (input.maySendTwiceUntil case final until?) {
    return '${input.describe(cancelling)} may still go out. ${waitsForTheFirst(input.clock, until, asksASecond: input.asksASecond)}';
  }
  final other = input.find(cancelling);
  final needsPhone =
      other != null && other.cancelSigners.length < other.threshold;
  return '${input.describe(cancelling)} is being cancelled${needsPhone ? ', which needs another signer\'s device' : ''}. You can propose again once that confirms.';
}

const kServersDiffer = 'Zcash servers disagree';
const kSecondShowsItSent =
    'Another Zcash server shows this payment as sent. Don\'t pay it again. Pick another Zcash server to compare.';
const kSecondDoesntShowIt =
    'Another Zcash server doesn\'t show this payment. Ask who you paid, or pick another Zcash server to compare.';

String? _joined(List<String> lines) => lines.isEmpty ? null : lines.join(' ');

String? cancelDoubt(PaymentPageInput input) {
  final p = input.proposal;
  final clock = input.clock;
  final day = clock == null || clock.reached(p.expiryHeight)
      ? ''
      : clock.day(p.expiryHeight);
  return switch (p.serverDoubt) {
    null => null,
    rust.ServerDoubt.oneServer =>
      'If that server is wrong, the payment could still go out${day.isEmpty ? '' : ' until $day'}.',
    rust.ServerDoubt.secondDiffers => kSecondShowsItSent,
  };
}

PaymentPageModel _atOldAddress(PaymentPageInput input) {
  final p = input.proposal;
  final cancel = [
    if (p.oneMemberCancels)
      const PageButton(PageAct.cancel, PageButtonStyle.quiet),
  ];
  final model = _pageOf(input);
  return switch (p.stage) {
    rust.ProposalStage.open => PaymentPageModel(
      title: 'Not approved',
      nextTitle: 'Can\'t be approved any more',
      nextBody: 'The vault moved to a new address before it had its approvals.',
      icon: AppIcons.warningCircle,
      buttons: [
        if (p.isMine)
          const PageButton(PageAct.proposeAgain, PageButtonStyle.filled),
        ...cancel,
      ],
    ),
    rust.ProposalStage.approved => PaymentPageModel(
      title: 'Not sent yet',
      nextTitle: 'Approved, but no device has sent it yet',
      nextBody:
          '$kPaysFromOldAddress Zafe sends it by itself while it is open.',
      icon: AppIcons.plane,
      buttons: cancel,
    ),
    rust.ProposalStage.waiting => model.copyWith(
      nextBody: '$kPaysFromOldAddress ${model.nextBody}',
      note: '$kFromBeforeCanCancel $kCancelTakes',
    ),
    rust.ProposalStage.cancelling => model.copyWith(
      nextBody: '${model.nextBody} $kPaysFromOldAddress',
    ),
    _ => model,
  };
}

bool pastExpiry(rust.ProposalInfo p, ChainClock? clock) =>
    (p.stage == rust.ProposalStage.open ||
        p.stage == rust.ProposalStage.approved) &&
    p.expiryHeight > 0 &&
    clock != null &&
    clock.height >= p.expiryHeight;

bool cantTellYet(rust.ProposalInfo p, ChainClock? clock) =>
    p.stage == rust.ProposalStage.cantTellYet || pastExpiry(p, clock);

PaymentPageModel _cantTellYet(rust.ProposalInfo p) => PaymentPageModel(
  title: kCantTellTitle,
  nextTitle: p.approvals.length >= p.threshold
      ? 'It may have gone out'
      : 'Its time is over',
  nextBody: kCantTellYet,
  icon: AppIcons.time,
  buttons: const [PageButton(PageAct.pickServer, PageButtonStyle.quiet)],
);

const kCantTellTitle = 'Can\'t tell yet';

bool _onlyIKnowOfTheCancel(PaymentPageInput input) =>
    input.isServerDown && input.proposal.canceller == input.me;

PageAlert cancelAlert(PaymentPageInput input, CancelFailure failed) {
  final p = input.proposal;
  return PageAlert(
    failed.title,
    failed.body(
      day: p.stage == rust.ProposalStage.waiting
          ? input.day(p.sendsAtHeight)
          : '',
      others: nameSome(input.others(input.members)),
      othersSeeIt:
          p.stage == rust.ProposalStage.cancelling &&
          !_onlyIKnowOfTheCancel(input),
    ),
    isFirst: true,
  );
}

List<PageButton> _afterFailedCancel(CancelFailure failed) => [
  if (failed.mayBeOut)
    const PageButton(PageAct.checkNow, PageButtonStyle.filled),
  PageButton(
    PageAct.retryCancel,
    failed.mayBeOut ? PageButtonStyle.quiet : PageButtonStyle.filled,
  ),
  if (!failed.mayBeOut && failed.isAboutServer)
    const PageButton(PageAct.pickServer, PageButtonStyle.quiet),
];

PaymentPageModel paymentPage(PaymentPageInput input) {
  final own =
      input.proposal.isAtTheOldAddress &&
          !pastExpiry(input.proposal, input.clock)
      ? _atOldAddress(input)
      : _pageOf(input);
  final first = input.cancelFirst;
  final model =
      first == null ||
          !own.buttons.any((b) => b.act == PageAct.proposeAgain && b.enabled)
      ? own
      : own.copyWith(
          note: _againAfter(input, first),
          buttons: [
            for (final b in own.buttons)
              b.act == PageAct.proposeAgain
                  ? PageButton(b.act, b.style, enabled: false)
                  : b,
          ],
        );
  if (_proposedAgain(input, model) case final again?) return again;
  final cancel = input.proposal.replacedBy;
  final live = switch (input.proposal.stage) {
    rust.ProposalStage.open ||
    rust.ProposalStage.approved ||
    rust.ProposalStage.waiting => true,
    _ => false,
  };
  final failed = input.cancelFailed;
  if (failed != null && live && model.alert == null) {
    return model.copyWith(alert: cancelAlert(input, failed));
  }
  if (cancel == null || !live || model.alert != null) return model;
  return model.copyWith(
    alert: PageAlert(
      'A cancel is waiting for approvals',
      'Until it has them, this payment can still be sent.',
      opens: cancel,
    ),
    buttons: [
      for (final b in model.buttons)
        if (b.act != PageAct.cancel && b.act != PageAct.takeBack) b,
    ],
  );
}

const kOnlyOneGoesOut = 'Only one of the two can go out.';

String _proposedItAgain(PaymentPageInput input, rust.ProposedAgainInfo again) =>
    '${again.author == input.me ? 'You' : input.who(again.author)} proposed it again';

PaymentPageModel? _proposedAgain(
  PaymentPageInput input,
  PaymentPageModel model,
) {
  final again = input.proposal.proposedAgain;
  if (again == null || model.alert != null) return null;
  return PaymentPageModel(
    title: model.title,
    nextTitle: model.nextTitle,
    icon: model.icon,
    approvalsWorkUntil: model.approvalsWorkUntil,
    alert: PageAlert(
      _proposedItAgain(input, again),
      again.iApproved ? kOnlyOneGoesOut : 'Approve that one. $kOnlyOneGoesOut',
      opens: again.id,
      isFirst: true,
    ),
    buttons: [
      for (final b in model.buttons)
        if (b.act != PageAct.proposeAgain && b.act != PageAct.tellThem) b,
    ],
  );
}

String? _askWhy(PaymentPageInput input) {
  final who = [
    for (final r in input.proposal.rejections)
      if (r != input.me) input.who(r),
  ];
  return who.isEmpty
      ? null
      : 'Ask ${joinAnd(who)} why before you propose it again.';
}

const _quietAfter = Duration(hours: 4);

String? _askThem(PaymentPageInput input, List<String> undecided) {
  final p = input.proposal;
  final clock = input.clock;
  if (clock == null || !p.isMine || p.approvals.length > 1) return null;
  final proposed = DateTime.fromMillisecondsSinceEpoch(
    p.createdAt.toInt() * 1000,
  );
  if (clock.now.difference(proposed) < _quietAfter) return null;
  final rest = input.others(undecided);
  if (rest.isEmpty) return null;
  return 'Nobody else has approved it yet. Ask ${nameSome(rest)} what Zafe shows them.';
}

String? _askWhyNobody(PaymentPageInput input) {
  final p = input.proposal;
  if (p.approvals.any((m) => m != input.me)) return null;
  final rest = input.others(input.members);
  return rest.isEmpty
      ? null
      : 'Nobody else approved it. Ask ${nameSome(rest)} why before you propose it again.';
}

PaymentPageModel _pageOf(PaymentPageInput input) {
  final p = input.proposal;
  final me = input.me;
  final waits = paymentWaits(p);
  final onlyMine = p.approvals.length == 1 && p.approvals.single == me;
  if (pastExpiry(p, input.clock)) return _cantTellYet(p);
  switch (p.stage) {
    case rust.ProposalStage.open:
      final undecided = [
        for (final m in input.members)
          if (!p.approvals.contains(m) && !p.rejections.contains(m)) m,
      ];
      final pair = onlyOneLine(input);
      if (p.myVote == rust.MyVote.rejected) {
        final rest = input.others(undecided);
        return PaymentPageModel(
          title: 'Proposed',
          nextTitle: rest.isEmpty
              ? _needs(p)
              : '${joinOr(rest)} can still approve it',
          nextBody: _byThenOut(input),
          ring: _approvalShare(input),
          buttons: [
            if (waits) const PageButton(PageAct.cancel, PageButtonStyle.quiet),
            PageButton(
              PageAct.approveInstead,
              PageButtonStyle.ghost,
              sends: !waits && p.threshold - p.approvals.length <= 1,
            ),
          ],
        );
      }
      if (p.myVote == rust.MyVote.none) {
        return PaymentPageModel(
          title: 'Proposed',
          nextTitle: 'Not approved by you yet',
          nextBody: approveByLine(input),
          icon: AppIcons.warningCircle,
          buttons: [
            PageButton(
              PageAct.approve,
              PageButtonStyle.filled,
              sends: !waits && p.threshold - p.approvals.length <= 1,
            ),
          ],
        );
      }
      if (waits) {
        return PaymentPageModel(
          title: 'Proposed',
          nextTitle: _needs(p),
          nextBody: pair ?? _byThenOut(input),
          note: _askThem(input, undecided),
          ring: _approvalShare(input),
          buttons: const [
            PageButton(PageAct.tellThem, PageButtonStyle.quiet),
            PageButton(PageAct.cancel, PageButtonStyle.ghost),
          ],
        );
      }
      final rest = input.others(undecided);
      return PaymentPageModel(
        title: 'Proposed',
        nextTitle: _needs(p),
        nextBody:
            pair ??
            (rest.isEmpty
                ? null
                : p.threshold - p.approvals.length > 1
                ? 'Goes out when ${p.threshold - p.approvals.length} more approve.'
                : 'Goes out when ${nameSome(rest)} approves.'),
        note: _askThem(input, undecided),
        icon: AppIcons.users,
        buttons: [
          const PageButton(PageAct.tellThem, PageButtonStyle.quiet),
          if (p.isMine && onlyMine)
            const PageButton(PageAct.takeBack, PageButtonStyle.ghost),
        ],
      );
    case rust.ProposalStage.rejected:
      return PaymentPageModel(
        title: 'Declined',
        nextTitle: p.rejections.length == 1 && p.rejections.single == me
            ? 'You declined'
            : 'Declined by ${joinAnd([for (final r in p.rejections)
                if (r != me) input.who(r), if (p.rejections.contains(me)) 'you'])}',
        nextBody: kWontSend,
        approvalsWorkUntil: _approvalsWorkUntil(input),
        icon: AppIcons.cross,
        note: p.isMine ? _joined([?_askWhy(input), ?_againNote(input)]) : null,
        buttons: [
          if (waits) const PageButton(PageAct.cancel, PageButtonStyle.quiet),
          if (p.isMine)
            const PageButton(PageAct.proposeAgain, PageButtonStyle.ghost),
        ],
      );
    case rust.ProposalStage.notApproved:
      return PaymentPageModel(
        title: 'Not approved',
        nextTitle: 'Not approved in time',
        nextBody: kWontSend,
        approvalsWorkUntil: _approvalsWorkUntil(input),
        note: p.isMine
            ? _joined([?_askWhyNobody(input), ?_againNote(input)])
            : null,
        buttons: [
          if (p.isMine)
            const PageButton(PageAct.proposeAgain, PageButtonStyle.filled),
          if (waits) const PageButton(PageAct.cancel, PageButtonStyle.ghost),
        ],
      );
    case rust.ProposalStage.stopped:
      String? taker;
      for (final s in p.steps) {
        if (s.step == rust.ProposalStep.takenBack) taker = s.author;
      }
      return PaymentPageModel(
        title: 'Taken back',
        nextTitle: input.did(
          taker ?? p.author,
          'You took it back',
          'Taken back',
        ),
        nextBody: kWontSend,
        approvalsWorkUntil: _approvalsWorkUntil(input),
        icon: AppIcons.cross,
        note: p.isMine ? _againNote(input) : null,
        buttons: p.isMine ? _again(PageButtonStyle.quiet) : const [],
      );
    case rust.ProposalStage.waiting:
      final day = input.day(p.sendsAtHeight);
      final failed = input.cancelFailed;
      return PaymentPageModel(
        title: 'Waiting',
        nextTitle: day.isEmpty ? 'Waiting to go out' : 'Goes out $day',
        nextBody: _howItGoesOut(input),
        note: failed == null ? '$kAnyCanCancel $kCancelTakes' : null,
        ring: waitShare(input) ?? 0,
        alert: failed == null ? null : cancelAlert(input, failed),
        buttons: failed == null
            ? const [PageButton(PageAct.cancel, PageButtonStyle.quiet)]
            : _afterFailedCancel(failed),
      );
    case rust.ProposalStage.cancelling:
      final failed = input.cancelFailed;
      if (p.cancelSigners.length < p.threshold) {
        final slow = _slowSince(input);
        final rest = p.isAtTheOldAddress
            ? const <String>[]
            : input.others(
                input.members.where((m) => !p.cancelSigners.contains(m)),
              );
        return PaymentPageModel(
          title: 'Cancelling',
          nextTitle: p.threshold - p.cancelSigners.length > 1
              ? 'Waiting for ${p.threshold - p.cancelSigners.length} more signers\' devices'
              : rest.isEmpty || rest.length > 3
              ? 'Waiting for another signer\'s device'
              : 'Waiting for ${possessiveOr(rest)} device',
          nextBody: [
            _canStillGoOut(input),
            'The cancel isn\'t final until Zafe runs there.',
            if (slow != null) 'It was asked ${dayOf(slow)}.',
          ].join(' '),
          icon: AppIcons.renew,
          note: [
            if (slow == null)
              'Zafe checks by itself. Tell them only if it takes longer.'
            else
              ?_callBefore(input, rest),
            if (p.isMine) 'You can propose it again once the cancel confirms.',
          ].join(' '),
          buttons: [
            const PageButton(PageAct.tellThem, PageButtonStyle.quiet),
            if (p.isMine) _againLater,
          ],
        );
      }
      return PaymentPageModel(
        title: 'Cancelling',
        nextTitle: 'Not confirmed yet',
        nextBody: [
          _canStillGoOut(input),
          if (_onlyIKnowOfTheCancel(input))
            'The other signers see the cancel once the server is back.',
        ].join(' '),
        icon: AppIcons.renew,
        alert: failed == null ? null : cancelAlert(input, failed),
        note: p.isMine && failed == null ? kAgainAfterCancel : null,
        buttons: [
          if (failed != null)
            ..._afterFailedCancel(failed)
          else if (p.isMine)
            _againLater,
        ],
      );
    case rust.ProposalStage.cancelled:
      final at = p.settledTimeSecs;
      return PaymentPageModel(
        title: 'Cancelled',
        nextTitle: switch (p.serverDoubt) {
          null => 'It can\'t go out',
          rust.ServerDoubt.oneServer => 'One Zcash server confirmed it',
          rust.ServerDoubt.secondDiffers => kServersDiffer,
        },
        nextBody: _joined([
          if (at != null && at != BigInt.zero)
            'Cancelled ${momentOfSeconds(at)}.',
          ?cancelDoubt(input),
        ]),
        icon: AppIcons.cross,
        struck: true,
        alert: p.nobodyAskedToCancel
            ? PageAlert(
                'No signer has said they cancelled this',
                'Their device may not have reached the server yet. ${_ask(input, now: false)}'
                    .trim(),
              )
            : null,
        buttons: p.nobodyAskedToCancel
            ? const []
            : _again(PageButtonStyle.quiet),
      );
    case rust.ProposalStage.expired:
      return _expired(input);
    case rust.ProposalStage.cantTellYet:
      return _cantTellYet(p);
    case rust.ProposalStage.lost:
      final spender = p.spender;
      final at = p.settledTimeSecs;
      final when = at == null || at == BigInt.zero ? '' : momentOfSeconds(at);
      if (spender == null || spender.kind == rust.SpenderKind.unknown) {
        return PaymentPageModel(
          title: 'Not sent',
          nextTitle: 'It can\'t go out',
          icon: AppIcons.cross,
          struck: true,
          alert: PageAlert(
            (input.hasReadHistory ? unapprovedTitle : moneyLeftTitle)(
              _sentInstead(input),
            ),
            [
              if (when.isNotEmpty) sentAround(when),
              'It used this payment\'s money, so this one can\'t go out.',
              askOthersNow(input.others(input.members)),
            ].join(' '),
            opens: input.unapproved?.txid,
            isFirst: true,
            isUrgent: true,
          ),
        );
      }
      return PaymentPageModel(
        title: 'Not sent',
        nextTitle: 'It can\'t go out',
        nextBody: spender.kind == rust.SpenderKind.memberChange
            ? 'Dropped when the signers changed${when.isEmpty ? '' : ', $when'}.'
            : '${input.describe(spender.id)} went out instead${when.isEmpty ? '' : ', $when'}.',
        icon: AppIcons.cross,
        struck: true,
        buttons: _again(PageButtonStyle.filled),
      );
    case rust.ProposalStage.approved:
      final day = input.day(p.expiryHeight);
      return PaymentPageModel(
        title: 'Ready to send',
        nextTitle: 'Approved, but no device has sent it yet',
        nextBody: day.isEmpty
            ? 'Any signer can send it now.'
            : 'Any signer can send it now. After $day it can\'t go out.',
        icon: AppIcons.plane,
        buttons: const [
          PageButton(PageAct.sendNow, PageButtonStyle.filled),
          PageButton(PageAct.cancel, PageButtonStyle.ghost),
        ],
      );
    case rust.ProposalStage.sending:
      BigInt? sent;
      for (final s in p.steps) {
        if (s.step == rust.ProposalStep.sent) sent = s.at;
      }
      return PaymentPageModel(
        title: 'Sending',
        nextTitle: 'On its way',
        nextBody: sent == null
            ? 'Not confirmed yet.'
            : 'Sent ${momentOfSeconds(sent)}. Not confirmed yet.',
        icon: AppIcons.plane,
      );
    case rust.ProposalStage.sent:
      final at = p.settledTimeSecs;
      return PaymentPageModel(
        title: p.sentAnyway ? 'Sent anyway' : 'Sent',
        nextTitle: 'Sent',
        nextBody: at == null || at == BigInt.zero ? null : momentOfSeconds(at),
        icon: AppIcons.checkCircle,
        alert: p.sentAnyway
            ? PageAlert(
                '${input.amount(p.totalZat)} went out',
                'The cancel was too late, or another app sent it. ${_ask(input, now: false)}',
              )
            : p.serverDoubt == rust.ServerDoubt.secondDiffers
            ? const PageAlert(kServersDiffer, kSecondDoesntShowIt)
            : null,
      );
  }
}

String _sentInstead(PaymentPageInput input) {
  final sent = input.unapproved?.leftZat ?? BigInt.zero;
  return sent > BigInt.zero && !input.hideAmounts ? input.amount(sent) : '';
}

String _ask(PaymentPageInput input, {required bool now}) {
  final rest = input.others(input.members);
  if (rest.isEmpty) return '';
  return 'Ask ${joinAnd(rest)}${now ? ' now' : ''}.';
}

PaymentPageModel _expired(PaymentPageInput input) {
  final day = input.day(input.proposal.expiryHeight);
  return PaymentPageModel(
    title: 'Expired',
    nextTitle: 'Not sent in time',
    nextBody: day.isEmpty ? null : 'Expired $day.',
    icon: AppIcons.cross,
    struck: true,
    buttons: _again(PageButtonStyle.quiet),
  );
}

String? countedStill(PaymentPageInput input) {
  final p = input.proposal;
  final until = p.mayGoOutUntilHeight;
  if (until == null || !input.hasLimit || paymentWaits(p)) return null;
  final clock = input.clock;
  final isKnown = clock != null && until - clock.height <= kLongestLateCount;
  return isKnown ? blocksIn(clock.height, until) : '';
}

const kLongestLateCount = 86400 ~/ kBlockSeconds;

class HistoryLine {
  const HistoryLine(this.title, this.at, {this.failed = false});
  final String title;
  final BigInt? at;
  final bool failed;
}

List<HistoryLine> paymentHistory(PaymentPageInput input) {
  final p = input.proposal;
  final lines = <HistoryLine>[
    if (p.author.isNotEmpty)
      HistoryLine(
        input.did(p.author, 'You proposed', 'Proposed'),
        p.createdAt > BigInt.zero ? p.createdAt : null,
      ),
  ];
  final seen = <String>{};
  for (final s in p.steps) {
    switch (s.step) {
      case rust.ProposalStep.approved:
        seen.add(s.author);
        lines.add(
          HistoryLine(input.did(s.author, 'You approved', 'Approved'), s.at),
        );
      case rust.ProposalStep.declined:
        seen.add(s.author);
        lines.add(
          HistoryLine(
            input.did(s.author, 'You declined', 'Declined'),
            s.at,
            failed: true,
          ),
        );
      case rust.ProposalStep.cancelAsked:
        lines.add(
          HistoryLine(
            input.did(s.author, 'You asked to cancel', 'Cancel asked'),
            s.at,
          ),
        );
      case rust.ProposalStep.cancelSigned:
        break;
      case rust.ProposalStep.takenBack:
        lines.add(
          HistoryLine(
            input.did(s.author, 'You took it back', 'Taken back'),
            s.at,
            failed: true,
          ),
        );
      case rust.ProposalStep.sent:
        lines.add(HistoryLine('Sent', s.at));
    }
  }
  for (final a in p.approvals) {
    if (seen.add(a)) {
      lines.insert(
        lines.isEmpty ? 0 : 1,
        HistoryLine(input.did(a, 'You approved', 'Approved'), null),
      );
    }
  }
  for (final r in p.rejections) {
    if (seen.add(r)) {
      lines.add(
        HistoryLine(
          input.did(r, 'You declined', 'Declined'),
          null,
          failed: true,
        ),
      );
    }
  }
  final settled = p.settledTimeSecs;
  if (p.stage == rust.ProposalStage.cancelled &&
      p.spender?.kind == rust.SpenderKind.itsCancel) {
    lines.add(
      HistoryLine(
        'Cancelled for good',
        settled == BigInt.zero ? null : settled,
      ),
    );
  }
  return lines;
}

enum RequestKind { fine, checking, dontApprove, cantCheck, over }

class RequestModel {
  const RequestModel({
    required this.kind,
    required this.approveLabel,
    this.pill,
    this.line,
    this.waitPill,
    this.waitLine,
    this.canCancel = false,
    this.note,
    this.isCareful = false,
    this.newPayees = const {},
    this.firstLine,
    this.paidBefore,
    this.lookalikes = const [],
    this.opensStatus = false,
    this.opens,
    this.again,
    this.isRefusedForAnother = false,
  });

  final bool isRefusedForAnother;

  final String? opens;

  final PageButton? again;

  final List<LookalikeWarning> lookalikes;

  final bool opensStatus;

  final String? paidBefore;

  final RequestKind kind;
  final String approveLabel;
  final String? pill;
  final String? line;
  final String? waitPill;
  final String? waitLine;
  final bool canCancel;
  final String? note;
  final bool isCareful;
  final Set<String> newPayees;
  final String? firstLine;

  bool get canApprove => kind == RequestKind.fine;
  bool get asksToApprove =>
      kind != RequestKind.dontApprove && kind != RequestKind.over;
}

bool _countsAsEarlier(rust.ProposalInfo p, rust.EarlierPayments? earlier) =>
    p.isAtTheOldAddress && (earlier?.isKnown ?? false);

bool firstPaymentTo(
  String address,
  List<rust.ProposalInfo> all, [
  rust.EarlierPayments? earlier,
]) {
  if (earlier != null && !earlier.isKnown) return false;
  final before = earlier?.payments ?? const <rust.EarlierPayment>[];
  if (before.any((x) => isSamePayee(x.address, address))) return false;
  final sent = all.where((p) => p.stage == rust.ProposalStage.sent);
  final wanted = sent.where((p) => !p.sentAnyway);
  if (wanted.any(
    (p) => p.payments.any((x) => isSamePayee(x.address, address)),
  )) {
    return false;
  }
  return before.isNotEmpty || sent.isNotEmpty;
}

class PaidBefore {
  const PaidBefore({
    required this.address,
    required this.times,
    required this.last,
    required this.memo,
  });
  final String address;
  final int times;
  final BigInt? last;
  final String memo;

  String get line => paidLine(times, last);
}

List<PaidBefore> paidBefore(
  List<rust.ProposalInfo> all, [
  rust.EarlierPayments? earlier,
]) {
  final found = <PayeeKey, PaidBefore>{};
  final sent = [
    for (final p in all)
      if (p.stage == rust.ProposalStage.sent &&
          !p.sentAnyway &&
          !_countsAsEarlier(p, earlier))
        p,
  ];
  BigInt at(rust.ProposalInfo p) => p.settledTimeSecs ?? p.createdAt;
  sent.sort((a, b) => at(b).compareTo(at(a)));
  for (final p in sent) {
    final when = at(p) > BigInt.zero ? at(p) : null;
    final paid = {
      for (final x in p.payments.reversed) PayeeKey.of(x.address): x,
    };
    for (final MapEntry(:key, value: x) in paid.entries) {
      final before = found[key];
      found[key] = PaidBefore(
        address: x.address,
        times: (before?.times ?? 0) + 1,
        last: before == null ? when : before.last,
        memo: before == null ? x.memo : before.memo,
      );
    }
  }
  final before = [...?earlier?.payments]
    ..sort((a, b) => b.minedHeight.compareTo(a.minedHeight));
  for (final x in before) {
    final key = PayeeKey.of(x.address);
    final known = found[key];
    found[key] = PaidBefore(
      address: x.address,
      times: (known?.times ?? 0) + 1,
      last:
          known?.last ??
          (x.blockTimeSecs > 0 ? BigInt.from(x.blockTimeSecs) : null),
      memo: known?.memo ?? '',
    );
  }
  return found.values.toList();
}

String? _paidBeforeLine(
  List<String> addresses,
  List<rust.ProposalInfo> all,
  rust.EarlierPayments? earlier,
  List<PayeeCheck> checks,
) {
  if (addresses.length != 1) return null;
  if (checks.elementAtOrNull(0)?.known case final known?
      when known.standing == PayeeStanding.paid) {
    return paidLine(known.times, known.lastPaidSecs);
  }
  for (final known in paidBefore(all, earlier)) {
    if (isSamePayee(known.address, addresses.single)) return known.line;
  }
  return null;
}

List<LookalikeWarning> lookalikesWhileOpen(PaymentPageInput input) {
  final p = input.proposal;
  final canStop = switch (p.stage) {
    rust.ProposalStage.open => p.oneMemberCancels || p.isMine,
    rust.ProposalStage.waiting => p.oneMemberCancels,
    rust.ProposalStage.approved => false,
    _ => null,
  };
  if (canStop == null) return const [];
  return lookalikeWarnings(
    input.payees,
    body: askWhileItWaits(canCancel: canStop),
    describe: input.describe,
  );
}

List<String> quoteChanges(
  rust.PaymentQuote before,
  rust.PaymentQuote now,
  ChainClock? clock,
) {
  final (was, at) = (before.sendsAtHeight, now.sendsAtHeight);
  String day(int height) => clock?.day(height) ?? '';
  final replaced = {...before.replaces};
  final changes = [
    if (now.feeZat != before.feeZat)
      'The network fee is ${feeText(now.feeZat)} now, not ${feeText(before.feeZat)}.',
    if (was == null && at != null)
      clock == null
          ? 'It waits before it goes out now.'
          : 'It waits until ${day(at)} now.',
    if (was != null && at == null)
      'It doesn\'t wait any more: it goes out once approved.',
    if (was != null && at != null && day(was) != day(at))
      'It waits until ${day(at)} now, not ${day(was)}.',
    if (!replaced.containsAll(now.replaces))
      'It replaces another payment now.'
    else if (replaced.length > now.replaces.length)
      'The payment it replaced can still go out.',
  ];
  return changes.isEmpty ? const ['Look at it once more.'] : changes;
}

String feeText(BigInt zat) =>
    '${ZecAmount.fromZatoshi(zat).fee.amountText} $kZcashDefaultCurrencyTicker';

String policyLine(SpendingPolicy policy) =>
    'Over ${zecText(policy.limitZat)} in ${daysText(policy.periodDays)}.';

String limitReason(
  BigInt amount,
  BigInt counted,
  SpendingPolicy? policy, {
  required String fallback,
}) {
  if (policy == null ||
      amount > policy.limitZat ||
      amount + counted <= policy.limitZat) {
    return fallback;
  }
  return 'With ${zecText(counted)} already counted, this is ${zecText(amount + counted)}. $fallback';
}

String limitLeft(SpendingPolicy policy, BigInt counted) {
  final left = policy.limitZat - counted;
  return left <= BigInt.zero
      ? 'The spending limit is used up. A payment now waits.'
      : '${zecText(left)} left of the ${zecText(policy.limitZat)} limit';
}

String daysText(int days) => days == 1 ? '1 day' : '$days days';

String? _firstLine(List<String> to, Set<String> newPayees, String? caller) {
  if (newPayees.isEmpty) return null;
  final all = to.length;
  final rows = to.where(newPayees.contains).length;
  final isOne = rows == 1;
  final what = all == 1
      ? 'First payment to this address.'
      : isOne
      ? '1 of $all is a first payment.'
      : '${rows == all ? 'All $all' : '$rows of $all'} are first payments.';
  final check = switch ((caller, isOne)) {
    (null, true) =>
      'Call the payee on a number you already have and compare it.',
    (null, false) =>
      'Call each payee on a number you already have and compare the address.',
    (final who?, true) => 'Ask $who if the payee confirmed it on a call.',
    (final who?, false) =>
      'Ask $who if each payee confirmed their address on a call.',
  };
  return '$what $check';
}

class PayeeLines {
  const PayeeLines({
    required this.isNew,
    this.firstLine,
    this.paidBefore,
    this.lookalikes = const [],
  });

  factory PayeeLines.of(PaymentPageInput input) {
    final caller = input.proposal.author == input.me
        ? null
        : input.who(input.proposal.author);
    return PayeeLines.to(
      [for (final x in input.proposal.payments) x.address],
      all: input.all,
      earlier: input.earlier,
      caller: caller,
      checks: input.payees,
      lookalikes: lookalikeWarnings(
        input.payees,
        body: askBeforeApproving(caller),
        describe: input.describe,
      ),
    );
  }

  factory PayeeLines.to(
    List<String> addresses, {
    required List<rust.ProposalInfo> all,
    rust.EarlierPayments? earlier,
    String? caller,
    List<PayeeCheck> checks = const [],
    List<LookalikeWarning> lookalikes = const [],
  }) {
    final isNew = {
      for (final (i, address) in addresses.indexed)
        if (checks.elementAtOrNull(i)?.known == null &&
            firstPaymentTo(address, all, earlier))
          address,
    };
    return PayeeLines(
      isNew: isNew,
      firstLine: lookalikes.isNotEmpty && addresses.length == 1
          ? null
          : _firstLine(addresses, isNew, caller),
      paidBefore: _paidBeforeLine(addresses, all, earlier, checks),
      lookalikes: lookalikes,
    );
  }

  factory PayeeLines.whileOpen(PaymentPageInput input) {
    final asked = PayeeLines.of(input);
    return PayeeLines(
      isNew: asked.isNew,
      firstLine: asked.firstLine,
      paidBefore: asked.paidBefore,
      lookalikes: lookalikesWhileOpen(input),
    );
  }

  final Set<String> isNew;
  final String? firstLine;
  final String? paidBefore;
  final List<LookalikeWarning> lookalikes;

  bool looksLikeAnother(int position) =>
      lookalikes.any((w) => w.position == position);
}

const kDeclineOnly = 'Declining won\'t stop it.';

String checkedIt(String? who, String act) => '${who ?? 'I'} checked it. $act';

String? declineNote(PaymentPageInput input) {
  final p = input.proposal;
  final undecided = input.others([
    for (final m in input.members)
      if (!p.approvals.contains(m) && !p.rejections.contains(m)) m,
  ]);
  final myDeclineCloses = p.rejections.length + 1 >= p.rejectionThreshold;
  return undecided.isEmpty || myDeclineCloses
      ? null
      : p.oneMemberCancels
      ? kDeclineOnly
      : 'If you decline, ${nameSome(undecided)} can still approve it.';
}

RequestModel requestModel(
  PaymentPageInput input, {
  required rust.ReviewInfo? review,
  SpendingPolicy? policy,
  BigInt? counted,
  bool isMoving = false,
  bool isAuthorLeaving = false,
}) {
  final p = input.proposal;
  final waits = paymentWaits(p) || (review?.waits ?? false);
  final last = p.threshold - p.approvals.length <= 1;
  final label = last && !waits ? 'Approve and send' : 'Approve';
  final day = input.day(p.sendsAtHeight);
  final waitPill = !waits
      ? null
      : day.isEmpty
      ? 'Waits before it goes out'
      : 'Waits until $day';
  final waitLine = waits && policy != null
      ? limitReason(
          p.totalZat,
          counted ?? BigInt.zero,
          policy,
          fallback: policyLine(policy),
        )
      : null;
  final payees = PayeeLines.of(input);
  final note = declineNote(input);
  final isDoubted = payees.lookalikes.isNotEmpty;
  RequestModel of(
    RequestKind kind, {
    String? pill,
    String? line,
    bool opensStatus = false,
    String? opens,
    PageButton? again,
    bool isRefusedForAnother = false,
  }) => RequestModel(
    kind: kind,
    isRefusedForAnother: isRefusedForAnother,
    opens: opens,
    again: again,
    opensStatus: opensStatus,
    approveLabel: isDoubted
        ? checkedIt(p.author == input.me ? null : input.who(p.author), label)
        : label,
    isCareful: isDoubted,
    pill: pill,
    line: line,
    waitPill: kind == RequestKind.over ? null : waitPill,
    waitLine: kind == RequestKind.over ? null : waitLine,
    canCancel: p.oneMemberCancels && kind != RequestKind.over,
    note: kind == RequestKind.over || kind == RequestKind.dontApprove
        ? null
        : note,
    newPayees: payees.isNew,
    firstLine: payees.firstLine,
    lookalikes: payees.lookalikes,
    paidBefore: payees.paidBefore,
  );
  if (isMoving) {
    return of(
      RequestKind.over,
      pill: 'Can\'t be approved now',
      line:
          'The vault is moving to a new address. After that, ${isAuthorLeaving ? 'another signer' : input.whoInline(p.author)} must propose it again.',
    );
  }
  if (review == null) return of(RequestKind.checking);
  if (review.verified) return of(RequestKind.fine);
  final again = p.author == input.me
      ? 'Propose it again.'
      : 'Nothing to do. ${input.who(p.author)} must propose it again.';
  if (review.refusal == rust.RefusalReason.over) {
    if (p.proposedAgain case final again?) {
      return of(
        RequestKind.over,
        pill: _proposedItAgain(input, again),
        line: again.iApproved
            ? kOnlyOneGoesOut
            : 'Approve that one. $kOnlyOneGoesOut',
        opens: again.id,
      );
    }
    if (review.detail == rust.RefusalDetail.maySendTwice &&
        review.rival != null) {
      final before = input.find(review.rival!) == null
          ? 'An earlier payment to this address may still go out.'
          : '${input.describe(review.rival!)} pays the same address and may still go out.';
      return switch (input.maySendTwiceUntil) {
        final until? => of(
          RequestKind.over,
          isRefusedForAnother: true,
          pill: 'Can\'t be approved yet',
          line: '$before ${_approvableOnce(input, until)}',
        ),
        null => of(
          RequestKind.over,
          isRefusedForAnother: true,
          pill: 'Can\'t be approved as it is',
          line: '$before Propose this one again, so only one of them can.',
          again: const PageButton(PageAct.proposeAgain, PageButtonStyle.filled),
        ),
      };
    }
  }
  switch (review.refusal) {
    case rust.RefusalReason.dontApprove:
      final rest = input.others(input.members);
      return of(
        RequestKind.dontApprove,
        pill: 'Don\'t approve this',
        line: [
          'Zafe doesn\'t build payments this way. It could pay something this page doesn\'t show.',
          if (rest.isNotEmpty) 'Call ${joinAnd(rest)}.',
        ].join(' '),
      );
    case rust.RefusalReason.over:
      return of(
        RequestKind.over,
        pill: 'Can\'t be approved',
        line: switch (review.detail) {
          rust.RefusalDetail.rival when review.rival != null =>
            '${_whyItComesFirst(input, review.rival!)} $again',
          rust.RefusalDetail.overTheLimit => 'It is over the limit now. $again',
          rust.RefusalDetail.policyChanged => 'The limit changed. $again',
          rust.RefusalDetail.tooLate =>
            'Its time to approve has passed. $again',
          _ => again,
        },
      );
    case rust.RefusalReason.cantJudge || null:
      return of(
        RequestKind.cantCheck,
        pill: '$thisDeviceTitle can\'t check it now',
        opensStatus: review.detail == rust.RefusalDetail.clock,
        line: switch (review.detail) {
          rust.RefusalDetail.clock =>
            'The Zcash server and $thisDevice disagree on the time. $tapWord to see which is off.',
          rust.RefusalDetail.unknownMoney => 'It hasn\'t seen this money yet.',
          rust.RefusalDetail.newerFormat => 'Update Zafe.',
          rust.RefusalDetail.policyChanged =>
            'It follows the older limit for now.',
          _ => 'Try again in a few minutes.',
        },
      );
  }
}
