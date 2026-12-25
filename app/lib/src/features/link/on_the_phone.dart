import '../../core/errors/zafe_error_copy.dart' show kFinishOnPhone;
import '../../rust/api/members.dart' as rust;
import '../signers/change_model.dart';

enum PhoneStep {
  approve('Approve on your phone'),
  backUp('Back up on your phone'),
  compare('Compare words on your phone'),
  invite('Invite and compare words on your phone'),
  cancel('Cancel on your phone'),
  follow(kFinishOnPhone);

  const PhoneStep(this.label);
  final String label;
}

PhoneStep? changeStepOnPhone(rust.MemberChangeInfo c, String? me) {
  final stays = c.staying.contains(me);
  if (c.stage == rust.MemberChangeStage.done) {
    return stays ? PhoneStep.follow : null;
  }
  if (changeHoldsPayments(c)) return PhoneStep.cancel;
  if (changeEnded(c) ||
      c.approvals.contains(me) ||
      declinersOf(c).contains(me)) {
    return null;
  }
  if (c.stage == rust.MemberChangeStage.waitingForJoiners) {
    return c.proposer == me ? PhoneStep.invite : PhoneStep.compare;
  }
  if (c.blockers.isNotEmpty) return null;
  return stays && !c.ready.contains(me) ? PhoneStep.backUp : PhoneStep.approve;
}

bool changeWaitsOnPhone(rust.MemberChangeInfo change, String? me) =>
    !change.isPutAway &&
    switch (changeStepOnPhone(change, me)) {
      PhoneStep.approve || PhoneStep.backUp => true,
      _ => false,
    };
