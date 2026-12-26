part of '../features/onboarding/join_vault_screen.dart';

extension _DeskJoin on _JoinVaultScreenState {
  Widget _desk() {
    final d = context.desk;
    final info = _info;
    final bad = info == null && _invite.text.trim().isNotEmpty;
    return DeskSplit(
      art: 'join_doorway',
      artAlignment: const Alignment(-0.4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DeskHeading(
            title: 'Join a vault',
            sub:
                'Open the invite a co-signer sent you. Next you compare safety '
                'words with them.',
          ),
          const DeskLabel('Invite'),
          DeskInput(
            controller: _invite,
            focusNode: _focus,
            autofocus: info == null,
            mono: true,
            invalid: bad,
            hint: 'Paste the invite or link you received',
            onChanged: (_) {
              _fromLink = false;
              _parse();
            },
            trailing: [
              DeskChip('Paste', onTap: _paste),
              DeskChip('Scan', onTap: _scan),
            ],
          ),
          if (bad)
            DeskNote(
              'This doesn\'t look like a Zafe invite.',
              color: d.destructiveText,
            ),
          if (info != null) ...[
            const SizedBox(height: 12),
            DeskCard(
              radius: 18,
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const ZafeLogoTile(size: 38, radius: 11, mark: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          info.name,
                          style: DesktopType.bodyStrong.copyWith(color: d.ink),
                        ),
                        Text(
                          '${info.threshold} of ${info.members} · '
                          '${relayHost(info.relayUrl)}',
                          style: DesktopType.body.copyWith(color: d.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_fromLink) const DeskNote(kFromALink),
            const DeskNote(kPublicVaultNote),
            if (info.policy case final policy?)
              DeskPolicyRule(
                policy: policy,
                threshold: info.threshold,
                members: info.members,
              ),
            const DeskLabel('Your name'),
            DeskInput(
              controller: _myName,
              focusNode: _myNameFocus,
              autofocus: true,
              hint: kOthersSeeIt,
              onSubmitted: (_) => _deskJoinButton.currentState?.run(),
              inputFormatters: [
                MemberNames.ownName,
                LengthLimitingTextInputFormatter(MemberNames.maxLength),
              ],
            ),
          ],
          const SizedBox(height: 22),
          Align(
            alignment: Alignment.centerLeft,
            child: DeskActionButton(
              key: _deskJoinButton,
              alignStart: true,
              label: info == null ? 'Join vault' : 'Join ${info.name}',
              large: true,
              enabled: info != null,
              errorFallback: 'Couldn\'t join. Try again.',
              onPressed: _join,
            ),
          ),
        ],
      ),
    );
  }
}
