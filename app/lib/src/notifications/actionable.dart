import '../features/link/on_the_phone.dart' show changeWaitsOnPhone;
import '../features/proposals/proposal_status.dart' show needsMyAction;
import '../features/signers/change_model.dart' show changeHoldsPayments;
import '../rust/api/members.dart' as rust_members;
import '../rust/api/vault_ops.dart' as rust;

bool isDeclinedBy(String? me, List<rust.ChangeDeclineInfo> declined) =>
    declined.any((d) => d.member == me);

int changeStepsWaiting(
  List<rust_members.MemberChangeInfo> changes, {
  String? me,
}) => changes
    .where(
      (c) =>
          !c.isPutAway &&
          (c.action == rust_members.MemberChangeAction.follow ||
              !isDeclinedBy(me, c.declined)) &&
          switch (c.action) {
            rust_members.MemberChangeAction.compareWords ||
            rust_members.MemberChangeAction.saveAndBackUp => true,
            rust_members.MemberChangeAction.approve => c.blockers.isEmpty,
            rust_members.MemberChangeAction.follow => c.canFollow,
            _ => false,
          },
    )
    .length;

int actionableCount(
  List<rust.ProposalInfo> proposals, {
  int? height,
  String? me,
  rust.PolicyInfo? policy,
  List<rust_members.MemberChangeInfo> changes = const [],
  String? phoneOf,
}) =>
    (phoneOf == null
        ? changeStepsWaiting(changes, me: me)
        : changes.where((c) => changeWaitsOnPhone(c, phoneOf)).length) +
    proposals
        .where(
          (p) =>
              !p.isAtTheOldAddress &&
              needsMyAction(
                p,
                height: height,
                isMoving: changes.any(changeHoldsPayments),
              ),
        )
        .length +
    (policy?.changes
            .where(
              (c) =>
                  !c.accepted &&
                  !c.lapsed &&
                  !c.approvedByMe &&
                  !isDeclinedBy(me, c.declined),
            )
            .length ??
        0);
