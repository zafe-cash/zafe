import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/core/formatting/member_label.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/notifications/notice_board.dart';
import 'package:zafe/src/notifications/notice_route.dart';
import 'package:zafe/src/notifications/notices.dart';
import 'package:zafe/src/rust/api/members.dart';
import 'package:zafe/src/rust/api/payments.dart';
import 'package:zafe/src/rust/api/vault_ops.dart';

import 'support/fakes.dart' show change, joiner, nina;
import 'support/payments.dart'
    show atOld, clockAt, maya, me, ravi, spent, tipHeight, zat;
import 'support/proposals.dart';

const _day = 24 * 3600 ~/ kBlockSeconds;
const _short = 'uregtes…3456789';
final _now = DateTime(2026, 12, 22, 14, 5);
final _names = SignerNames(
  local: const {ravi: 'Ravi'},
  shared: const {maya: 'Maya'},
);

VaultFacts _facts({
  List<ProposalInfo>? proposals,
  List<PolicyChangeInfo>? policy,
  List<MemberChangeInfo>? changes,
  Set<String> savedBackups = const {},
  List<LateCoinsInfo>? late,
  List<ReceivedInfo>? received,
  List<UnapprovedSpendDetail>? unapproved,
  bool hide = false,
  bool hasClock = true,
  int? seatSince,
  bool isLinked = false,
}) => VaultFacts(
  proposals: proposals,
  policy: policy == null
      ? null
      : PolicyInfo(height: tipHeight, countedZat: BigInt.zero, changes: policy),
  changes: changes,
  savedBackups: savedBackups,
  late: late,
  received: received,
  unapproved: unapproved,
  clock: hasClock ? clockAt() : null,
  me: me,
  names: _names,
  vaultName: 'Grants',
  hideAmounts: hide,
  seatSince: seatSince,
  isLinked: isLinked,
);

class _Windows extends FlutterLocalNotificationsPlatform {
  _Windows(this.calls);
  final List<String> calls;

  @override
  Future<void> cancelAll() async => calls.add('cancelAll');
}

class _Phone {
  Told? told;
  DateTime now = _now;

  NoticePlan check(VaultFacts facts) {
    final plan = planNotices(told, facts, now: now);
    told = Told.fromJson(plan.told.toJson());
    return plan;
  }

  NoticePlan see(VaultFacts facts) {
    final plan = planSeen(told, facts, now: now);
    told = plan.told;
    return plan;
  }

  void nothingYet() => check(
    _facts(
      proposals: [],
      policy: [],
      changes: [],
      late: [],
      received: [],
      unapproved: [],
    ),
  );
}

_Phone _ready() => _Phone()..nothingYet();

ProposalInfo _pay({
  ProposalStage stage = ProposalStage.open,
  MyVote vote = MyVote.none,
  String author = maya,
  int? sendsIn,
  String? canceller,
  bool sentAnyway = false,
  bool cancels = true,
  bool nobodyAsked = false,
  int expiryHeight = 0,
  int? approveIn,
}) => proposal(
  'p1',
  stage: stage,
  myVote: vote,
  author: author,
  isMine: author == me,
  sendsAtHeight: sendsIn == null ? null : tipHeight + sendsIn,
  canceller: canceller,
  sentAnyway: sentAnyway,
  oneMemberCancels: cancels,
  approveByHeight: approveIn == null ? null : tipHeight + approveIn,
  nobodyAskedToCancel: nobodyAsked,
  expiryHeight: expiryHeight,
);

ProposalInfo _waiting(int days, {MyVote vote = MyVote.none}) =>
    _pay(stage: ProposalStage.waiting, sendsIn: days * _day, vote: vote);

PolicyChangeInfo _policyChange({
  bool accepted = false,
  bool lapsed = false,
  bool mine = false,
  int startsIn = 3 * _day,
}) => PolicyChangeInfo(
  id: 'c1',
  author: maya,
  createdAt: BigInt.zero,
  startsAtHeight: tipHeight + startsIn,
  approvals: const [],
  approvedByMe: mine,
  accepted: accepted,
  lapsed: lapsed,
);

ReceivedInfo _receipt(String txid, {bool coinbase = false, int height = 10}) =>
    ReceivedInfo(
      txid: txid,
      amountZat: BigInt.from(250000000),
      minedHeight: height,
      blockTimeSecs: 1700000000,
      confirmations: 3,
      memo: '',
      isCoinbase: coinbase,
    );

LateCoinsInfo _late({bool canSign = true, String? move}) => LateCoinsInfo(
  address: 'uold1',
  amountZat: zat(2),
  holders: 2,
  required_: 2,
  isStuck: false,
  canSign: canSign,
  movePayment: move,
);

NoticePlan _once(VaultFacts facts) => _ready().check(facts);

NoticePlan _payment(ProposalInfo p) => _once(_facts(proposals: [p]));

NoticePlan _signers(MemberChangeInfo c) => _once(_facts(changes: [c]));

void main() {
  test('a payment asks once, however often the phone checks', () {
    final phone = _ready();
    final facts = _facts(proposals: [_pay()]);
    final first = phone.check(facts).post.single;
    expect(first.locked, const NoticeText('A payment needs your approval'));
    expect(first.full.title, 'Grants: payment needs your approval');
    expect(first.full.body, contains('asks to send 1.5 TAZ to $_short.'));
    expect(first.full.body, startsWith('Maya (5e1'));
    for (var i = 0; i < 3; i++) {
      final again = phone.check(facts);
      expect(again.post, isEmpty);
      expect(again.remove, isEmpty);
    }
  });

  test('who hasn\'t voted is reminded once in the last hours', () {
    const hour = 3600 ~/ kBlockSeconds;
    List<ProposalInfo> asks(int hours, {MyVote vote = MyVote.none}) => [
      _pay(approveIn: hours * hour, vote: vote),
    ];
    final phone = _ready();
    expect(phone.check(_facts(proposals: asks(20))).post, hasLength(1));
    phone.now = _now.add(const Duration(hours: 16));
    expect(phone.check(_facts(proposals: asks(5))).post, isEmpty);
    phone.now = _now.add(const Duration(hours: 17));
    final last = phone.check(_facts(proposals: asks(3))).post.single;
    expect(last.locked.title, 'A payment needs your approval soon');
    expect(
      last.locked.body,
      matches(
        RegExp(r'^Time to approve ends (today|tomorrow), around\s\d\d:00\.$'),
      ),
    );
    expect(phone.check(_facts(proposals: asks(2))).post, isEmpty);

    final late = _ready();
    expect(late.check(_facts(proposals: asks(3))).post, hasLength(1));
    late.now = _now.add(const Duration(hours: 2));
    expect(late.check(_facts(proposals: asks(1))).post, isEmpty);

    final voted = _ready()..check(_facts(proposals: asks(20)));
    voted.now = _now.add(const Duration(hours: 17));
    expect(
      voted.check(_facts(proposals: asks(3, vote: MyVote.approved))).post,
      isEmpty,
    );
    final noClock = _ready();
    final asked = noClock.check(_facts(proposals: asks(3), hasClock: false));
    expect(asked.post.single.locked.title, 'A payment needs your approval');
  });

  test('a request on the very first check is told', () {
    expect(_Phone().check(_facts(proposals: [_pay()])).post, hasLength(1));
  });

  test('voting anywhere takes the request away', () {
    final phone = _ready()..check(_facts(proposals: [_pay()]));
    final after = phone.check(_facts(proposals: [_pay(vote: MyVote.approved)]));
    expect(after.post, isEmpty);
    expect(after.remove, {'p1'});
  });

  test('what the app showed first is never told', () {
    final phone = _ready();
    final facts = _facts(proposals: [_pay()]);
    expect(phone.see(facts).remove, {'p1'});
    expect(phone.check(facts).post, isEmpty);
    expect(phone.check(_facts(proposals: [_waiting(5)])).post, hasLength(1));
  });

  test('the app opening with an old list hides nothing newer', () {
    final phone = _ready();
    final old = _facts(proposals: [_pay()], policy: []);
    phone.see(old);
    phone.now = _now.add(const Duration(hours: 1));
    final newer = _facts(proposals: [_waiting(5)], policy: [_policyChange()]);
    expect(phone.check(newer).post, hasLength(2));
    phone.now = _now.add(const Duration(hours: 2));
    expect(phone.see(old).remove, isEmpty);
    expect(phone.check(newer).post, isEmpty);
    expect(phone.see(newer).remove, {'p1', policyItem('c1')});
  });

  test('my own or expired payments ask nothing', () {
    expect(_payment(_pay(author: me)).post, isEmpty);
    expect(_payment(_pay(expiryHeight: tipHeight - 1)).post, isEmpty);
  });

  group('a payment that waits', () {
    test('tells the signer who has not approved it, with the day', () {
      final n = _payment(_waiting(5)).post.single;
      expect(n.locked.title, 'A payment goes out Sun, Dec\u00a027');
      expect(n.locked.body, 'Any signer can cancel it.');
      expect(n.full.body, '1.5 TAZ to $_short. Any signer can cancel it.');
    });

    test('says nothing to those who approved it', () {
      expect(_payment(_waiting(5, vote: MyVote.approved)).post, isEmpty);
      expect(
        _payment(
          _pay(stage: ProposalStage.waiting, sendsIn: 9, author: me),
        ).post,
        isEmpty,
      );
    });

    test('never offers a cancel one signer cannot make', () {
      final p = _pay(
        stage: ProposalStage.waiting,
        sendsIn: 5 * _day,
        cancels: false,
      );
      expect(_payment(p).post.single.locked.body, isEmpty);
    });

    test('is told again the day before, but only after a longer wait', () {
      final phone = _ready()..check(_facts(proposals: [_waiting(5)]));
      phone.now = _now.add(const Duration(days: 4));
      final soon = phone.check(_facts(proposals: [_waiting(1)]));
      expect(soon.post.single.locked.title, contains('goes out soon'));
      expect(phone.check(_facts(proposals: [_waiting(1)])).post, isEmpty);

      final short = _ready()..check(_facts(proposals: [_waiting(2)]));
      short.now = _now.add(const Duration(hours: 23));
      final quiet = short.check(_facts(proposals: [_waiting(1)]));
      expect(quiet.post, isEmpty);
      expect(quiet.replace, hasLength(1));
    });

    test('a one day wait is told once', () {
      final phone = _ready();
      expect(phone.check(_facts(proposals: [_waiting(1)])).post, hasLength(1));
      expect(phone.check(_facts(proposals: [_waiting(1)])).post, isEmpty);
    });

    test('without the chain it names no time', () {
      final plan = _once(_facts(proposals: [_waiting(5)], hasClock: false));
      expect(
        plan.post.single.locked.title,
        'A payment is approved and waiting',
      );
    });
  });

  group('cancels', () {
    ProposalInfo cancel(ProposalStage stage, {String? by = ravi}) =>
        _pay(stage: stage, canceller: by);

    test('a cancel is told to the others, and its end replaces it', () {
      final phone = _ready();
      final asked = phone.check(
        _facts(proposals: [cancel(ProposalStage.cancelling)]),
      );
      expect(
        asked.post.single.locked.title,
        'A signer asked to cancel a payment',
      );
      expect(asked.post.single.locked.body, contains('can still go out'));
      expect(
        asked.post.single.full.body,
        startsWith('Ravi asked to cancel 1.5 TAZ to $_short.'),
      );
      final done = phone.check(
        _facts(proposals: [cancel(ProposalStage.cancelled)]),
      );
      expect(done.post, isEmpty);
      expect(done.replace.single.locked.body, isEmpty);
    });

    test('my own cancel and a payment taken back are not told', () {
      expect(_payment(cancel(ProposalStage.cancelling, by: me)).post, isEmpty);
      expect(
        _payment(cancel(ProposalStage.cancelling, by: maya)).post,
        isEmpty,
      );
      expect(_payment(_pay(stage: ProposalStage.stopped)).post, isEmpty);
    });

    test('a cancel nobody asked for is told to everyone', () {
      final p = _pay(
        stage: ProposalStage.cancelled,
        author: me,
        nobodyAsked: true,
      );
      expect(
        _payment(p).post.single.locked.body,
        contains('No signer has said'),
      );
    });

    test('cancelled, then sent: told again, even to who cancelled', () {
      for (final by in [ravi, me]) {
        final phone = _ready()
          ..check(
            _facts(proposals: [cancel(ProposalStage.cancelling, by: by)]),
          );
        final sent = phone.check(
          _facts(
            proposals: [
              _pay(stage: ProposalStage.sent, canceller: by, sentAnyway: true),
            ],
          ),
        );
        expect(
          sent.post.single.locked.title,
          'A cancelled payment went out anyway',
        );
      }
    });

    test('a chain that flips back repeats nothing', () {
      final phone = _ready();
      final asking = _facts(proposals: [cancel(ProposalStage.cancelling)]);
      final done = _facts(proposals: [cancel(ProposalStage.cancelled)]);
      phone
        ..check(asking)
        ..check(done);
      expect(phone.check(asking).post, isEmpty);
      expect(phone.check(done).post, isEmpty);
    });
  });

  group('how a payment ends', () {
    test('sent is told to its proposer once, not while sending', () {
      final phone = _ready();
      ProposalInfo mine(ProposalStage s) => _pay(stage: s, author: me);
      expect(
        phone.check(_facts(proposals: [mine(ProposalStage.sending)])).post,
        isEmpty,
      );
      final sent = _facts(proposals: [mine(ProposalStage.sent)]);
      expect(phone.check(sent).post.single.locked.title, 'A payment was sent');
      expect(phone.check(sent).post, isEmpty);
    });

    test('sent is told to a signer who never heard of the wait', () {
      final sent = _pay(stage: ProposalStage.sent, sendsIn: -10);
      expect(_payment(sent).post, hasLength(1));
      final knew = _ready()..check(_facts(proposals: [_waiting(5)]));
      expect(knew.check(_facts(proposals: [sent])).post, isEmpty);
    });

    test('declined, out of time or not sent matter to the proposer', () {
      for (final stage in [
        ProposalStage.rejected,
        ProposalStage.notApproved,
        ProposalStage.expired,
        ProposalStage.lost,
        ProposalStage.approved,
      ]) {
        expect(
          _payment(_pay(stage: stage, author: me)).post,
          hasLength(1),
          reason: '$stage',
        );
        expect(
          _payment(_pay(stage: stage, vote: MyVote.approved)).post,
          isEmpty,
          reason: '$stage',
        );
      }
    });

    test('one nobody sent is told to every signer once, on its last day', () {
      for (final (author, vote) in [
        (me, MyVote.approved),
        (maya, MyVote.approved),
        (maya, MyVote.none),
      ]) {
        ProposalInfo ready(int blocks) => _pay(
          stage: ProposalStage.approved,
          author: author,
          vote: vote,
          expiryHeight: tipHeight + blocks,
        );
        final phone = _ready();
        final early = phone.check(_facts(proposals: [ready(2 * _day)]));
        expect(early.post, author == me ? hasLength(1) : isEmpty);
        phone.now = phone.now.add(const Duration(hours: 30));
        final last = phone.check(_facts(proposals: [ready(_day ~/ 2)]));
        expect(last.post, hasLength(1), reason: '$author $vote');
        expect(
          last.post.single.full.body,
          contains('Any signer can send it. After'),
        );
        expect(
          phone.check(_facts(proposals: [ready(_day ~/ 4)])).post,
          isEmpty,
        );
      }
    });

    test('a first look tells no history', () {
      final plan = _Phone().check(
        _facts(
          proposals: [_pay(stage: ProposalStage.sent, author: me)],
          received: [_receipt('t1')],
        ),
      );
      expect(plan.post, isEmpty);
    });
  });

  group('policy changes', () {
    NoticePlan told(PolicyChangeInfo c) => _once(_facts(policy: [c]));

    test('ask for approval, then say the day to who has not approved', () {
      expect(
        told(_policyChange()).post.single.locked.title,
        'A limit change needs your approval',
      );
      expect(
        told(_policyChange(accepted: true)).post.single.locked.title,
        'A spending limit changes Fri, Dec\u00a025',
      );
      expect(
        told(
          _policyChange(accepted: true, startsIn: -5),
        ).post.single.locked.title,
        'A spending limit changed',
      );
    });

    test('are not told twice, nor to who approved, nor once lapsed', () {
      final phone = _ready()
        ..check(_facts(policy: [_policyChange(accepted: true)]));
      expect(
        phone
            .check(
              _facts(policy: [_policyChange(accepted: true, startsIn: -5)]),
            )
            .post,
        isEmpty,
      );
      expect(told(_policyChange(mine: true)).post, isEmpty);
      expect(told(_policyChange(accepted: true, mine: true)).post, isEmpty);
      expect(told(_policyChange(lapsed: true)).post, isEmpty);
    });
  });

  group('signer changes', () {
    test('every step that needs me is told once', () {
      final phone = _ready();
      final steps = {
        MemberChangeAction.compareWords:
            'Compare safety words with a new signer',
        MemberChangeAction.saveAndBackUp:
            'A signer change needs your new backup',
        MemberChangeAction.approve: 'A signer change needs your approval',
      };
      for (final MapEntry(key: action, value: title) in steps.entries) {
        final facts = _facts(
          changes: [
            change('m1', proposer: maya, action: action, joiners: [joiner()]),
          ],
        );
        expect(phone.check(facts).post.single.locked.title, title);
        expect(phone.check(facts).post, isEmpty);
      }
    });

    test('a saved backup asks to finish, once, and never to save again', () {
      final waiting = change(
        'm1',
        proposer: maya,
        action: MemberChangeAction.saveAndBackUp,
      );
      final phone = _ready()..check(_facts(changes: [waiting]));
      final saved = _facts(changes: [waiting], savedBackups: {'m1'});
      final said = phone.check(saved).post.single;
      expect(said.locked.title, 'A signer change needs you to finish');
      expect(said.full.title, 'Grants: finish your new backup');
      expect(phone.check(saved).post, isEmpty);
    });

    test('a second new signer to compare with is told too', () {
      MemberChangeInfo joining(List<String> keys) => change(
        'm1',
        proposer: maya,
        action: MemberChangeAction.compareWords,
        joiners: [for (final k in keys) joiner(key: k)],
      );
      final phone = _ready()
        ..check(
          _facts(
            changes: [
              joining([nina]),
            ],
          ),
        );
      expect(
        phone
            .check(
              _facts(
                changes: [
                  joining([nina, 'ffee']),
                ],
              ),
            )
            .post,
        hasLength(1),
      );
    });

    test('waiting for others is not told', () {
      for (final action in [
        MemberChangeAction.nothing,
        MemberChangeAction.waitForJoiners,
        MemberChangeAction.waitForOthers,
      ]) {
        expect(_signers(change('m1', action: action)).post, isEmpty);
      }
    });

    test('the move warns signers who have not approved it', () {
      MemberChangeInfo waiting(List<String> approvals) => change(
        'm1',
        stage: MemberChangeStage.waiting,
        approvals: approvals,
        movesAt: tipHeight + 3 * _day,
      );
      expect(
        _signers(waiting([maya, ravi])).post.single.locked.title,
        'A vault moves to a new address Fri, Dec\u00a025',
      );
      expect(_signers(waiting([maya, me])).post, isEmpty);
    });

    test('moved: switch, or you left', () {
      expect(
        _signers(
          change(
            'm1',
            stage: MemberChangeStage.done,
            action: MemberChangeAction.follow,
            canFollow: true,
          ),
        ).post.single.locked.title,
        'A vault has a new address',
      );
      expect(
        _signers(
          change(
            'm1',
            stage: MemberChangeStage.done,
            action: MemberChangeAction.left,
          ),
        ).post.single.locked.title,
        'You are no longer a signer of a vault',
      );
    });

    test('ended: only its proposer hears it ran out of time', () {
      MemberChangeInfo ended(MemberChangeStage s, String by) =>
          change('m1', stage: s, proposer: by);
      expect(_signers(ended(MemberChangeStage.lapsed, me)).post, hasLength(1));
      expect(_signers(ended(MemberChangeStage.lapsed, maya)).post, isEmpty);
      expect(_signers(ended(MemberChangeStage.takenBack, maya)).post, isEmpty);
      expect(_signers(ended(MemberChangeStage.calledOff, maya)).post, isEmpty);
    });

    test('money at an old address asks once, and only who can move it', () {
      final phone = _ready();
      final facts = _facts(late: [_late()]);
      expect(
        phone.check(facts).post.single.locked.title,
        'Money arrived at an old address',
      );
      expect(phone.check(facts).post, isEmpty);
      expect(phone.check(_facts(late: [_late(move: 'p9')])).remove, {
        oldAddressItem('uold1'),
      });
      expect(_once(_facts(late: [_late(canSign: false)])).post, isEmpty);
      final moved = [change('m1', stage: MemberChangeStage.done)];
      final told = _once(_facts(changes: moved, late: [_late()])).post;
      expect(
        told.where((n) => n.locked.title.contains('old address')),
        isEmpty,
      );
    });
  });

  group('money', () {
    test('received is told once', () {
      final phone = _ready();
      final facts = _facts(received: [_receipt('t1')]);
      final n = phone.check(facts).post.single;
      expect(n.locked, const NoticeText('Money received'));
      expect(n.full.body, '+2.5 TAZ');
      expect(phone.check(facts).post, isEmpty);
    });

    test('a newcomer hears only of money that came after their seat', () {
      final phone = _ready();
      final facts = _facts(
        received: [
          _receipt('move', height: tipHeight - 200),
          _receipt('mine', height: tipHeight - 20),
        ],
        seatSince: tipHeight - 100,
      );
      expect(phone.check(facts).post.single.item, receivedItem('mine'));
      expect(phone.check(facts).post, isEmpty);
    });

    test('money that left without approval is told even on a first look', () {
      final spend = spent('ab12', minedHeight: 0);
      final phone = _Phone();
      final facts = _facts(unapproved: [spend]);
      expect(phone.check(facts).post.single.item, unapprovedItem('ab12'));
      expect(phone.check(facts).post, isEmpty);
    });
  });

  final everything = [
    for (final stage in ProposalStage.values)
      for (final author in [me, maya])
        for (final by in [null, ravi])
          for (final anyway in [false, true])
            _facts(
              proposals: [
                _pay(
                  stage: stage,
                  author: author,
                  canceller: by,
                  sentAnyway: anyway,
                  sendsIn: 5 * _day,
                ),
              ],
              hide: anyway,
            ),
    for (final accepted in [false, true])
      _facts(policy: [_policyChange(accepted: accepted)]),
    for (final stage in MemberChangeStage.values)
      for (final action in MemberChangeAction.values)
        _facts(
          changes: [
            change(
              'm1',
              stage: stage,
              action: action,
              canFollow: true,
              movesAt: tipHeight + _day,
              joiners: [joiner()],
            ),
          ],
        ),
    _facts(late: [_late()]),
    _facts(received: [_receipt('t1'), _receipt('t2', coinbase: true)]),
    _facts(unapproved: [spent('ab', minedHeight: 0)]),
    setupFacts(vaultName: 'Grants', hasWords: true),
    computerFacts(vaultName: 'Grants', unknown: const ['aa']),
  ];

  test('the locked text names no vault, person, amount or payee', () {
    final notices = [
      for (final facts in everything) ..._once(facts).post,
      linkedComputerNotice(
        vaultName: 'Grants',
        computer: 'Linux computer',
        when: 'today',
      ),
      draftNotice(
        vaultName: 'Grants',
        cursor: '1',
        payments: [
          ScannedPayment(
            address: 'uregtest1abcdefghijklmnopqrstuvwxyz',
            amountZat: zat(2),
            memo: '',
            label: '',
            message: '',
          ),
        ],
        hideAmounts: false,
      ),
    ];
    expect(notices.length, greaterThan(40));
    for (final n in notices) {
      final text = '${n.locked.title} ${n.locked.body}';
      expect(shownText(n, onLockedScreen: true), n.locked);
      expect(shownText(n, onLockedScreen: false), n.full);
      for (final secret in [
        'Grants',
        'Maya',
        'Ravi',
        maya.substring(0, 3),
        'TAZ',
        'ZEC',
        'uregtes',
        'Linux',
        RegExp(r'\d\.\d'),
      ]) {
        expect(text, isNot(contains(secret)));
      }
      expect(n.full.title, startsWith('Grants: '));
    }
  });

  test('hidden amounts stay out of the full text', () {
    for (final facts in [
      _facts(proposals: [_pay()], hide: true),
      _facts(proposals: [_waiting(5)], hide: true),
      _facts(
        proposals: [_pay(stage: ProposalStage.cancelling, canceller: ravi)],
        hide: true,
      ),
      _facts(received: [_receipt('t1')], hide: true),
      _facts(late: [_late()], hide: true),
    ]) {
      final text = _once(facts).post.single.full.toString();
      expect(text, isNot(contains('TAZ')));
      expect(text, isNot(contains('uregtes')));
    }
  });

  test('a new signer hears of the words, then of the vault', () {
    JoinStep step({bool formed = false}) => JoinStep(
      peers: const [
        JoinPeer(member: maya, isProposer: true, words: 'one two three four'),
      ],
      wordsConfirmed: formed,
    );
    final phone = _Phone();
    VaultFacts at({required bool confirmed}) =>
        joinFacts(vaultName: 'Grants', step: step(), isConfirmed: confirmed);
    expect(
      phone.check(at(confirmed: false)).post.single.locked.title,
      'Compare your safety words',
    );
    expect(phone.check(at(confirmed: false)).post, isEmpty);
    expect(phone.check(at(confirmed: true)).remove, {kSetupItem});
  });

  test('a newcomer hears once that the seat is theirs, naming no vault', () {
    final step = JoinStep(
      peers: const [],
      wordsConfirmed: true,
      material: Uint8List(1),
    );
    final phone = _Phone();
    phone.check(joinFacts(vaultName: 'Grants', step: step, isConfirmed: true));
    final post = phone.check(seatFacts(vaultName: 'Grants')).post.single;
    expect(post.item, kSetupItem);
    expect(post.locked.title, 'You are now a signer');
    expect('${post.locked}', isNot(contains('Grants')));
    expect(post.full.title, 'Grants: you are now a signer');
    expect(phone.check(seatFacts(vaultName: 'Grants')).post, isEmpty);

    final here = _Phone()
      ..check(joinFacts(vaultName: 'Grants', step: step, isConfirmed: true))
      ..see(seatFacts(vaultName: ''));
    expect(here.check(seatFacts(vaultName: 'Grants')).post, isEmpty);
    expect(_Phone().check(seatFacts(vaultName: 'Grants')).post, isEmpty);
  });

  test('nothing asks for an approval while the vault moves', () {
    final phone = _ready();
    final moving = change(
      'c1',
      stage: MemberChangeStage.waiting,
      joiners: [joiner(confirmed: true)],
    );
    final plan = phone.check(_facts(proposals: [_pay()], changes: [moving]));
    expect(plan.post.where((n) => n.locked.title.contains('payment')), isEmpty);
  });

  test('an old payment nobody can approve any more asks for nothing', () {
    final phone = _ready()..check(_facts(proposals: [_pay()]));
    final plan = phone.check(VaultFacts(proposals: [atOld(_pay())], me: me));
    expect(plan.post, isEmpty);
    expect(plan.remove, {'p1'});
  });

  test('setup words and unknown computers are told once each', () {
    final phone = _Phone();
    expect(
      phone.check(setupFacts(vaultName: 'Grants', hasWords: false)).post,
      isEmpty,
    );
    final words = setupFacts(vaultName: 'Grants', hasWords: true);
    expect(phone.check(words).post, hasLength(1));
    expect(phone.check(words).post, isEmpty);
    VaultFacts computers(List<String> unknown) =>
        computerFacts(vaultName: 'Grants', unknown: unknown);
    expect(phone.check(computers(['aa'])).post, hasLength(1));
    expect(phone.check(computers(['aa'])).post, isEmpty);
    expect(phone.check(computers(['aa', 'bb'])).post, hasLength(1));
    expect(phone.check(computers([])).remove, {'linked-computers'});
  });

  test('a notification that failed is tried again', () {
    final before = _ready().told!;
    final plan = planNotices(before, _facts(proposals: [_pay()]), now: _now);
    final told = plan.told.without({'p1'}, before);
    expect(
      planNotices(told, _facts(proposals: [_pay()]), now: _now).post,
      hasLength(1),
    );
  });

  test('ids are stable and differ between vaults and items', () {
    expect(noticeId('v1', 'p1'), noticeId('v1', 'p1'));
    expect(noticeId('v1', 'p1'), 1549814681);
    expect({
      for (final v in ['v1', 'v2'])
        for (final i in ['p1', 'p2']) noticeId(v, i),
    }, hasLength(4));
  });

  test('a tap opens the item, and the payload carries the vault', () {
    final (vault, item) = parsePayload(notificationPayload('v2', 'mc:m1'))!;
    expect(vault, 'v2');
    expect(routeOfNotice(item).page, '/signers/change/m1');
    expect(routeOfNotice('p1').page, '/proposal/p1');
    expect(routeOfNotice(policyItem('c1')).page, '/spending-policy/change/c1');
    expect(routeOfNotice(receivedItem('t1')).page, '/received/t1');
    expect(routeOfNotice(unapprovedItem('t1')).tab, '/home');
    expect(routeOfNotice(oldAddressItem('u1')).tab, '/home');
    expect(routeOfNotice('draft:7').tab, '/home');
    for (final item in ['linked-computers', 'linked-computers:own']) {
      expect(routeOfNotice(item), (tab: '/signers', page: '/linked-computers'));
    }
  });

  group('a linked computer', () {
    Notice says(VaultFacts facts) => itemsNow(facts).single.notice!;

    test('says who asks and to approve on the phone', () {
      final n = says(
        _facts(proposals: [proposal('p', author: maya)], isLinked: true),
      );
      expect(
        n.full.body,
        '${memberLabel(maya, me: me, names: _names)} asks to send 1.5 TAZ '
        'to $_short. Approve on your phone.',
      );
      expect(n.locked.body, 'Approve on your phone.');
    });

    test('never says it can send, cancel or approve here', () {
      final facts = [
        _facts(
          proposals: [
            proposal(
              'p',
              stage: ProposalStage.waiting,
              sendsAtHeight: tipHeight + 3 * _day,
              oneMemberCancels: true,
            ),
          ],
          isLinked: true,
        ),
        _facts(
          proposals: [
            proposal('p', stage: ProposalStage.approved, isMine: true),
          ],
          isLinked: true,
        ),
      ];
      expect(says(facts.first).locked.body, 'You can cancel it on your phone.');
      expect(says(facts.last).locked.body, 'Send it on your phone.');
    });

    test('a change of signers waits on the phone until approved there', () {
      final open = change('c');
      final n = says(_facts(changes: [open], isLinked: true));
      expect(n.locked.title, 'A signer change needs you');
      expect(n.locked.body, 'Open Zafe on your phone.');
      expect(
        itemsNow(_facts(changes: [open])).single.notice,
        isNull,
        reason: 'the phone\'s own rules stay as they are',
      );
    });
  });

  test('on Windows the notices go away once the last one is settled', () async {
    final calls = <String>[];
    FlutterLocalNotificationsPlatform.instance = _Windows(calls);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const board = SystemNoticeBoard(isWindows: true);
    Notice n(String item) => Notice(
      item,
      locked: const NoticeText('A'),
      full: const NoticeText('B'),
    );
    await board.show('v', n('a'));
    await board.show('v', n('b'));
    await board.show('v', n('b'), isSilent: true);
    expect(await board.showing(), hasLength(2));
    await board.remove(noticeId('v', 'a'));
    expect(calls, isEmpty);
    await board.remove(noticeId('v', 'b'));
    expect(calls, ['cancelAll']);
  });
}
